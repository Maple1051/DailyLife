package com.dailylife.daily_life.payments

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread

internal class StatementBridge(private val activity: FlutterActivity, messenger: BinaryMessenger) {
    private var picker: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "dailylife/wechat_statement").setMethodCallHandler { call, reply ->
            when (call.method) {
                "pick" -> pick(reply)
                "snapshot" -> LedgerRuntime.run(activity, reply) { StatementImport.snapshot(it.readableDatabase) }
                "batches" -> LedgerRuntime.run(activity, reply) { StatementImport.batches(it.readableDatabase) }
                "apply" -> LedgerRuntime.run(activity, reply) {
                    StatementImport.apply(it.writableDatabase, requireNotNull(call.argument<String>("revision")),
                        requireNotNull(call.argument<List<Map<String, Any?>>>("changes")))
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun pick(reply: MethodChannel.Result) {
        if (picker != null) {
            reply.error("picker_busy", "已有文件选择窗口", null)
            return
        }
        picker = reply
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }, PICK_REQUEST)
        } catch (_: android.content.ActivityNotFoundException) {
            picker = null
            reply.error("picker_unavailable", "无法打开文件选择器", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_REQUEST) return
        val reply = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            reply.success(null)
            return
        }
        thread(name = "DailyLifeStatementRead") {
            try {
                val bytes = requireNotNull(activity.contentResolver.openInputStream(uri)).use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val size = input.read(buffer)
                        if (size < 0) break
                        require(output.size() + size <= 10 * 1024 * 1024)
                        output.write(buffer, 0, size)
                    }
                    output.toByteArray()
                }
                activity.runOnUiThread { reply.success(bytes) }
            } catch (_: Exception) {
                activity.runOnUiThread { reply.error("file_read_failed", "无法读取文件，请选择 10 MB 以内的账单", null) }
            }
        }
    }

    private companion object {
        const val PICK_REQUEST = 4819
    }
}
