package com.dailylife.daily_life.payments

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Locale

internal class LocalLedger(context: Context, name: String = "ledger.db") : SQLiteOpenHelper(context, name, null, 5) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""
            CREATE TABLE entries (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL, cents INTEGER NOT NULL CHECK(cents > 0),
                occurred INTEGER NOT NULL, posted INTEGER, source TEXT NOT NULL,
                type TEXT, status TEXT NOT NULL, reason TEXT,
                event_hash TEXT UNIQUE, reference_hash TEXT UNIQUE,
                allowance INTEGER NOT NULL DEFAULT 0,
                category TEXT NOT NULL DEFAULT '其他',
                notification_key TEXT, notification_count INTEGER
            )
        """.trimIndent())
        db.execSQL("CREATE INDEX recent_source ON entries(source, cents, posted)")
        db.execSQL("CREATE INDEX recent_notification ON entries(notification_key, posted, id)")
        StatementImport.createTables(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        check(oldVersion in 1..4 && newVersion == 5)
        if (oldVersion == 1) db.execSQL("ALTER TABLE entries ADD COLUMN allowance INTEGER NOT NULL DEFAULT 0")
        if (oldVersion < 3) db.execSQL("ALTER TABLE entries ADD COLUMN category TEXT NOT NULL DEFAULT '其他'")
        if (oldVersion < 4) {
            db.execSQL("ALTER TABLE entries ADD COLUMN notification_key TEXT")
            db.execSQL("ALTER TABLE entries ADD COLUMN notification_count INTEGER")
            db.execSQL("CREATE INDEX recent_notification ON entries(notification_key, posted, id)")
        }
        StatementImport.createTables(db)
    }

    fun capture(channel: PaymentChannel, fields: PaymentFields, key: String, posted: Long, reconcileOnly: Boolean = false,
                origin: String = "notification", combined: Boolean = false, forceReview: Boolean = false) {
        val cents = fields.cents ?: return
        val type = when (fields.type) {
            "消费" -> "expense"
            "退款" -> "refund"
            "转账" -> "transfer"
            "非消费" -> "nonExpense"
            else -> null
        }
        val db = writableDatabase
        val eventHash = digest("${channel.name}:$key:$posted")
        val notificationKey = if (origin == "screen") "screen:${digest(key)}" else digest("${channel.name}:$key")
        var referenceHash = fields.transactionId?.takeIf { fields.isPaymentReference && type != null }
            ?.let { digest("${channel.name}:$type:$it") }
        db.beginTransaction()
        try {
            if (channel == PaymentChannel.WECHAT && type != "refund" && referenceHash != null &&
                StatementImport.hasTransaction(db, requireNotNull(fields.transactionId))) return
            val previousReference = referenceHash?.let { hash -> db.rawQuery(
                "SELECT cents,type FROM entries WHERE reference_hash=? AND event_hash!=?",
                arrayOf(hash, eventHash),
            ).use { if (it.moveToFirst()) Pair(it.getLong(0), it.getString(1)) else null } }
            val referenceConflict = previousReference != null && previousReference != (cents to type)
            if (previousReference != null && !referenceConflict) return
            if (referenceConflict) referenceHash = null

            val existing = db.rawQuery(
                "SELECT status,reason,cents FROM entries WHERE event_hash=?", arrayOf(eventHash),
            ).use { row ->
                if (!row.moveToFirst()) null else
                    Triple(row.getString(0), row.getString(1), row.getLong(2))
            }
            if (existing != null) {
                if (!combined && !referenceConflict && type == "expense" &&
                    existing == Triple("pending", "type", cents)) {
                    db.update("entries", ContentValues().apply {
                        put("type", "expense")
                        put("status", "confirmed")
                        putNull("reason")
                        put("category", "其他")
                        put("notification_key", notificationKey)
                        put("notification_count", fields.messageCount)
                        put("reference_hash", referenceHash)
                    }, "event_hash=?", arrayOf(eventHash))
                    db.setTransactionSuccessful()
                }
                return
            }
            if (reconcileOnly) return

            // Distinct Android notification keys can represent genuine same-amount payments.
            // Reused keys without a transaction reference or advancing message count need review.
            val similar = referenceHash == null && db.rawQuery(
                """SELECT notification_count FROM entries
                   WHERE notification_key=? AND posted<=?
                   ORDER BY posted DESC,id DESC LIMIT 1""",
                arrayOf(notificationKey, posted.toString()),
            ).use { row ->
                row.moveToFirst() && (row.isNull(0) || fields.messageCount == null ||
                    fields.messageCount <= row.getInt(0))
            }
            val overlap = combined && db.rawQuery(
                """SELECT 1 FROM entries WHERE source=? AND cents=? AND posted BETWEEN ? AND ?
                   AND (COALESCE(notification_key,'') LIKE 'screen:%') <> CAST(? AS INTEGER)
                   AND (reference_hash IS NULL OR ? = '') LIMIT 1""",
                arrayOf(channel.name, cents.toString(), (posted - 30_000).toString(), (posted + 30_000).toString(),
                    if (origin == "screen") "1" else "0", referenceHash.orEmpty()),
            ).use { it.moveToFirst() }
            val reason = when {
                similar || overlap || referenceConflict -> "similar"
                forceReview || type == null -> "type"
                else -> null
            }
            val values = ContentValues().apply {
                put("name", fields.merchant?.take(60) ?: if (channel == PaymentChannel.WECHAT) "微信支付" else "支付宝")
                put("cents", cents)
                put("occurred", parseTime(fields.transactionTime) ?: posted)
                put("posted", posted)
                put("source", channel.name)
                put("type", type)
                put("status", if (reason == null) "confirmed" else "pending")
                put("reason", reason)
                put("event_hash", eventHash)
                put("reference_hash", referenceHash)
                put("notification_key", notificationKey)
                put("notification_count", fields.messageCount)
            }
            db.insertWithOnConflict("entries", null, values, SQLiteDatabase.CONFLICT_IGNORE)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun releaseNotification(channel: PaymentChannel, key: String, posted: Long) {
        writableDatabase.update("entries", ContentValues().apply { putNull("notification_key") },
            "notification_key=? AND posted<=?", arrayOf(digest("${channel.name}:$key"), posted.toString()))
    }

    fun save(id: Long?, name: String, cents: Long, type: String, occurred: Long?, allowance: Boolean, category: String = "其他") {
        require(name.isNotBlank() && name.length <= 60 && cents in 1..99999999999L && type in types)
        require(category.isNotBlank() && category.length <= 40)
        require(!allowance || type == "income")
        val values = ContentValues().apply {
            put("name", name)
            put("cents", cents)
            put("type", type)
            put("category", category)
            put("allowance", if (allowance) 1 else 0)
            if (occurred != null) put("occurred", occurred)
        }
        if (id == null) {
            values.put("occurred", occurred ?: System.currentTimeMillis())
            values.put("source", "manual")
            values.put("status", "confirmed")
            writableDatabase.insertOrThrow("entries", null, values)
        } else {
            check(writableDatabase.update(
                "entries", values, "id=? AND status='confirmed' AND allowance=?",
                arrayOf(id.toString(), if (allowance) "1" else "0"),
            ) == 1)
        }
    }

    fun delete(id: Long) {
        val db = writableDatabase
        if (db.delete("entries", "id=? AND source='manual' AND status='confirmed' AND id NOT IN (SELECT entry_id FROM wechat_statement_rows)", arrayOf(id.toString())) == 0) {
            // Keep existing deduplication keys for dismissed notification events.
            db.update("entries", ContentValues().apply { put("status", "discarded") },
                "id=? AND status='confirmed'", arrayOf(id.toString()))
        }
    }

    fun review(id: Long, type: String?) {
        require(type == null || type in types)
        writableDatabase.update("entries", ContentValues().apply {
            put("status", if (type == null) "discarded" else "confirmed")
            put("type", type)
            putNull("reason")
        }, "id=? AND status!='discarded' AND source!='manual'", arrayOf(id.toString()))
    }

    fun list(): List<Map<String, Any?>> = readableDatabase.rawQuery(
        """SELECT e.id,e.name,e.cents,e.occurred,e.source,e.type,e.status,e.reason,
           e.posted IS NOT NULL AND e.occurred=e.posted,e.allowance,e.category,s.state
           FROM entries e LEFT JOIN wechat_statement_rows s ON s.entry_id=e.id
           WHERE e.status!='discarded' ORDER BY e.occurred DESC,e.id DESC""", null,
    ).use { cursor ->
        buildList {
            while (cursor.moveToNext()) {
                add(mapOf(
                    "id" to cursor.getLong(0), "name" to cursor.getString(1), "cents" to cursor.getLong(2),
                    "occurredAt" to cursor.getLong(3), "source" to cursor.getString(4),
                    "type" to cursor.getString(5), "pending" to (cursor.getString(6) == "pending"),
                    "reason" to cursor.getString(7), "usesPostTime" to (cursor.getInt(8) != 0),
                    "allowance" to (cursor.getInt(9) != 0),
                    "category" to cursor.getString(10),
                    "officialStatus" to cursor.getString(11),
                ))
            }
        }
    }

    private fun parseTime(raw: String?): Long? {
        if (raw == null) return null
        val normalized = raw.replace(Regex("[-/.年月]"), "-").replace("日", "")
        val pattern = if (normalized.count { it == ':' } == 2) "yyyy-M-d H:mm:ss" else "yyyy-M-d H:mm"
        return SimpleDateFormat(pattern, Locale.ROOT).apply { isLenient = false }
            .parse(normalized, java.text.ParsePosition(0))?.time
    }

    private fun digest(value: String) = MessageDigest.getInstance("SHA-256")
        .digest(value.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(Locale.ROOT, it) }

    private companion object {
        val types = setOf("expense", "income", "refund", "transfer", "nonExpense")
    }
}
