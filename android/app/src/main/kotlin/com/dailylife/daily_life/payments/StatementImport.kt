package com.dailylife.daily_life.payments

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

internal object StatementImport {
    fun createTables(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE wechat_statement_batches (
            id INTEGER PRIMARY KEY, created INTEGER NOT NULL,
            added INTEGER NOT NULL, updated INTEGER NOT NULL
        )""")
        db.execSQL("""CREATE TABLE wechat_statement_rows (
            transaction_id TEXT PRIMARY KEY, entry_id INTEGER NOT NULL UNIQUE,
            state TEXT NOT NULL, direction TEXT NOT NULL, kind TEXT NOT NULL,
            payment_method TEXT, merchant_id TEXT, official_note TEXT,
            batch_id INTEGER NOT NULL
        )""")
    }

    fun hasTransaction(db: SQLiteDatabase, id: String): Boolean = db.rawQuery(
        "SELECT 1 FROM wechat_statement_rows WHERE transaction_id=?", arrayOf(id),
    ).use { it.moveToFirst() }

    fun snapshot(db: SQLiteDatabase): Map<String, Any> {
        val rows = db.rawQuery(
            """SELECT e.id,e.name,e.cents,e.occurred,e.source,e.type,e.status,e.reference_hash,
                e.allowance,e.category,s.transaction_id,s.state,s.direction
                FROM entries e LEFT JOIN wechat_statement_rows s ON s.entry_id=e.id ORDER BY e.id""", null,
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(linkedMapOf(
                    "id" to cursor.getLong(0), "name" to cursor.getString(1), "cents" to cursor.getLong(2),
                    "occurred" to cursor.getLong(3), "source" to cursor.getString(4), "type" to cursor.getString(5),
                    "status" to cursor.getString(6), "hash" to cursor.getString(7),
                    "allowance" to (cursor.getInt(8) != 0), "category" to cursor.getString(9),
                    "transactionId" to cursor.getString(10), "officialStatus" to cursor.getString(11),
                    "direction" to cursor.getString(12),
                ))
            }
        }
        val encoded = JSONArray(rows.map { JSONObject(it) }).toString()
        val revision = MessageDigest.getInstance("SHA-256").digest(encoded.toByteArray()).joinToString("") { "%02x".format(it) }
        return mapOf("entries" to rows, "revision" to revision)
    }

    fun batches(db: SQLiteDatabase): List<Map<String, Long>> = db.rawQuery(
        "SELECT created,added,updated FROM wechat_statement_batches ORDER BY id DESC LIMIT 100", null,
    ).use { rows ->
        buildList {
            while (rows.moveToNext()) add(mapOf(
                "created" to rows.getLong(0), "added" to rows.getLong(1), "updated" to rows.getLong(2),
            ))
        }
    }

    fun apply(db: SQLiteDatabase, revision: String, changes: List<Map<String, Any?>>): String {
        require(changes.size in 1..10000)
        db.beginTransaction()
        try {
            if (snapshot(db)["revision"] != revision) return "stale"
            val additions = changes.count { it["entryId"] == null }
            val batch = db.insertOrThrow("wechat_statement_batches", null, ContentValues().apply {
                put("created", System.currentTimeMillis())
                put("added", additions)
                put("updated", changes.size - additions)
            })
            for (change in changes) {
                val external = change["transactionId"] as String
                require(external.matches(Regex("[A-Za-z0-9_-]{1,128}")))
                val cents = (change["cents"] as Number).toLong()
                val type = change["type"] as String
                require(cents > 0 && type in setOf("expense", "income", "transfer", "nonExpense"))
                val occurred = (change["occurred"] as Number).toLong()
                val existing = (change["entryId"] as Number?)?.toLong()
                val values = ContentValues().apply {
                    put("cents", cents)
                    put("type", type)
                    put("occurred", occurred)
                    put("status", "confirmed")
                    putNull("reason")
                }
                val id = if (existing == null) {
                    values.put("source", "WECHAT")
                    values.put("name", (change["name"] as String).take(60).ifBlank { "微信支付" })
                    db.insertOrThrow("entries", null, values)
                } else {
                    check(db.update("entries", values, "id=? AND status!='discarded' AND allowance=0 AND cents=?",
                        arrayOf(existing.toString(), cents.toString())) == 1)
                    existing
                }
                val metadata = ContentValues().apply {
                    put("state", change["state"] as String)
                    put("direction", change["direction"] as String)
                    put("kind", change["kind"] as String)
                    put("payment_method", change["paymentMethod"] as String?)
                    put("merchant_id", change["merchantId"] as String?)
                    put("batch_id", batch)
                }
                if (db.update("wechat_statement_rows", metadata, "transaction_id=? AND entry_id=?",
                        arrayOf(external, id.toString())) == 0) {
                    metadata.put("transaction_id", external)
                    metadata.put("entry_id", id)
                    metadata.put("official_note", change["note"] as String?)
                    db.insertOrThrow("wechat_statement_rows", null, metadata)
                }
            }
            db.setTransactionSuccessful()
            return "saved"
        } finally {
            db.endTransaction()
        }
    }
}
