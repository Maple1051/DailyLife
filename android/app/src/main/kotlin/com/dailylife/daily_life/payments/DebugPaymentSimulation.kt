package com.dailylife.daily_life.payments

import android.os.Handler
import android.os.Looper
import android.database.sqlite.SQLiteDatabase
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

internal class DebugPaymentSimulation(private val activity: FlutterActivity, messenger: BinaryMessenger) {
    private val session = PaymentProbeSession().apply { connected = true }
    private val handler = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "dailylife/debug_payment_simulation").setMethodCallHandler { call, reply ->
            when (call.method) {
                "start" -> {
                    val channel = PaymentChannel.fromPackage(call.arguments as? String ?: "")
                    if (channel == null) {
                        reply.error("invalid_channel", "Unknown synthetic payment channel", null)
                    } else {
                        session.start(channel)
                        reply.success(null)
                    }
                }
                "state" -> reply.success(session.state() + ("source" to "simulation"))
                "statementPreviewSnapshot" -> LedgerRuntime.run(context = activity, reply = reply) { ledger ->
                    ledger.readableDatabase.rawQuery(
                        "SELECT id,name,cents,occurred,source,type,status,reference_hash,allowance FROM entries",
                        null,
                    ).use { rows ->
                        buildList {
                            while (rows.moveToNext()) add(mapOf(
                                "id" to rows.getLong(0), "name" to rows.getString(1),
                                "cents" to rows.getLong(2), "occurred" to rows.getLong(3),
                                "source" to rows.getString(4), "type" to rows.getString(5),
                                "status" to rows.getString(6), "hash" to rows.getString(7),
                                "allowance" to (rows.getInt(8) != 0),
                            ))
                        }
                    }
                }
                "checkAllowanceMigration" -> LedgerRuntime.run(activity, reply) {
                    checkAllowanceMigration()
                    null
                }
                "checkCombinedCapture" -> LedgerRuntime.run(activity, reply) {
                    val context = activity.applicationContext
                    val name = "combined-${UUID.randomUUID()}.db"
                    val transfer = PaymentFields("转账", 100L, null, null, null, null)
                    try {
                        LocalLedger(context, name).use { ledger ->
                            ledger.capture(PaymentChannel.WECHAT, transfer, "screen:one", 100_000, origin = "screen", combined = true)
                            ledger.capture(PaymentChannel.WECHAT, transfer, "screen:two", 100_001, origin = "screen", combined = true)
                        }
                        LocalLedger(context, name).use { ledger ->
                            ledger.capture(PaymentChannel.WECHAT, transfer, "screen:one", 100_000, origin = "screen", combined = true)
                            ledger.capture(PaymentChannel.WECHAT, transfer.copy(type = "消费"), "notice", 100_002, combined = true)
                            val rows = ledger.list()
                            check(rows.size == 3 && rows.count { it["pending"] == true } == 1)
                            check(rows.filter { it["pending"] == false }.all { it["type"] == "transfer" })
                        }
                    } finally { context.deleteDatabase(name) }
                    null
                }
                "emitLedger", "emitLedgerWhileStopped" -> {
                    val channel = PaymentChannel.fromPackage(call.argument<String>("package") ?: "")
                    val lines = call.argument<List<String>>("lines").orEmpty()
                    val key = call.argument<String>("key").orEmpty()
                    val posted = call.argument<Number>("posted")?.toLong() ?: System.currentTimeMillis()
                    val deliver: () -> Unit = {
                        LedgerRuntime.run(activity, reply) { ledger ->
                            if (channel != null) PaymentParser.parse(channel, lines)?.let {
                                ledger.capture(channel, it, key, posted)
                            }
                            null
                        }
                    }
                    if (call.method == "emitLedgerWhileStopped") emitWhileStopped(reply, deliver) else deliver()
                }
                "emit", "emitWhileStopped" -> {
                    val channel = PaymentChannel.fromPackage(call.argument<String>("package") ?: "")
                    val lines = call.argument<List<String>>("lines").orEmpty()
                    val deliver = {
                        if (channel != null && session.accepts(channel)) {
                            PaymentParser.parse(channel, lines)?.let {
                                session.record(channel, it, System.currentTimeMillis())
                            }
                        }
                        reply.success(null)
                    }
                    if (call.method == "emitWhileStopped") {
                        emitWhileStopped(reply, deliver)
                    } else {
                        handler.post { deliver() }
                    }
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun checkAllowanceMigration() {
        val context = activity.applicationContext
        val name = "migration-${UUID.randomUUID()}.db"
        val event = java.security.MessageDigest.getInstance("SHA-256")
            .digest("WECHAT:legacy-match:7000".toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(java.util.Locale.ROOT, it) }
        try {
            context.openOrCreateDatabase(name, 0, null).use { old ->
                old.execSQL("""
                    CREATE TABLE entries (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        name TEXT NOT NULL, cents INTEGER NOT NULL CHECK(cents > 0),
                        occurred INTEGER NOT NULL, posted INTEGER, source TEXT NOT NULL,
                        type TEXT, status TEXT NOT NULL, reason TEXT,
                        event_hash TEXT UNIQUE, reference_hash TEXT UNIQUE
                    )
                """.trimIndent())
                old.execSQL("CREATE INDEX recent_source ON entries(source, cents, posted)")
                old.execSQL("INSERT INTO entries VALUES (7,'legacy income',25000,5000,NULL,'manual','income','confirmed',NULL,NULL,NULL)")
                old.execSQL("INSERT INTO entries VALUES (8,'legacy pending',2500,6000,6000,'WECHAT',NULL,'pending','type','original-event',NULL)")
                old.execSQL("INSERT INTO entries VALUES (9,'legacy match',1,7000,7000,'WECHAT',NULL,'pending','type',?,NULL)",
                    arrayOf<Any>(event))
                old.version = 1
            }
            LocalLedger(context, name).use { ledger ->
                val rows = ledger.list()
                check(rows.size == 3)
                check(rows.all { it["allowance"] == false })
                check(rows.single { it["id"] == 7L }["cents"] == 25000L)
                check(rows.single { it["id"] == 8L }["pending"] == true)
                val matched = requireNotNull(PaymentParser.parse(PaymentChannel.WECHAT, listOf("[5条]微信支付：已支付¥0.01")))
                repeat(2) { ledger.capture(PaymentChannel.WECHAT, matched, "legacy-match", 7000L, reconcileOnly = true) }
                ledger.capture(PaymentChannel.WECHAT, matched, "unseen-active", 8000L, reconcileOnly = true)
                check(ledger.list().size == 3)
                check(ledger.list().single { it["id"] == 9L }["type"] == "expense")
                check(ledger.list().single { it["id"] == 8L }["pending"] == true)
                ledger.save(null, "new allowance", 500L, "income", 5000L, true)
            }
            SQLiteDatabase.openDatabase(context.getDatabasePath(name).path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
                check(db.version == 5)
                db.rawQuery("SELECT event_hash FROM entries WHERE id=8", null).use { cursor ->
                    check(cursor.moveToFirst() && cursor.getString(0) == "original-event")
                }
                db.rawQuery("SELECT COUNT(*) FROM entries WHERE allowance=1 AND type='income'", null).use { cursor ->
                    check(cursor.moveToFirst() && cursor.getInt(0) == 1)
                }
            }
        } finally {
            context.deleteDatabase(name)
        }
    }

    private fun emitWhileStopped(reply: MethodChannel.Result, deliver: () -> Unit) {
        val observer = object : DefaultLifecycleObserver {
            val timeout = Runnable {
                activity.lifecycle.removeObserver(this)
                reply.error("background_timeout", "Automation activity did not stop", null)
            }

            override fun onStop(owner: LifecycleOwner) {
                owner.lifecycle.removeObserver(this)
                handler.removeCallbacks(timeout)
                handler.post { deliver() }
            }
        }
        activity.lifecycle.addObserver(observer)
        if (activity.moveTaskToBack(true)) {
            handler.postDelayed(observer.timeout, 8000)
        } else {
            activity.lifecycle.removeObserver(observer)
            reply.error("background_rejected", "Automation task could not move to background", null)
        }
    }
}
