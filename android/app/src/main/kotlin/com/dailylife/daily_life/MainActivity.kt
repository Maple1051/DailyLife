package com.dailylife.daily_life

import android.content.pm.ApplicationInfo
import android.content.Intent
import com.dailylife.daily_life.payments.DebugPaymentSimulation
import com.dailylife.daily_life.payments.LedgerBridge
import com.dailylife.daily_life.payments.PaymentProbeBridge
import com.dailylife.daily_life.payments.StatementBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var statementBridge: StatementBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PaymentProbeBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        LedgerBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        statementBridge = StatementBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        TaskBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        ReminderBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        if (packageName == "com.dailylife.daily_life.automation" &&
            applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        ) {
            DebugPaymentSimulation(this, flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    @Deprecated("Activity result is forwarded to the statement document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        statementBridge?.onActivityResult(requestCode, resultCode, data)
    }
}
