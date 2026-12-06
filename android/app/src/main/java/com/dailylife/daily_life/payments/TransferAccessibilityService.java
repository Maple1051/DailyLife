package com.dailylife.daily_life.payments;

import android.accessibilityservice.AccessibilityService;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.accessibility.AccessibilityEvent;

public final class TransferAccessibilityService extends AccessibilityService {
    static final String WECHAT = "com.tencent.mm";
    static final String FIXTURE = "com.dailylife.paymentfixture";
    public static volatile boolean connected;
    public static volatile long lastEventAt;
    private JointTransferProbe probe;

    @Override protected void onServiceConnected() {
        if (Build.VERSION.SDK_INT >= 34) {
            probe = new JointTransferProbe(this, new Handler(Looper.getMainLooper()));
            connected = true;
        }
    }

    @Override public void onAccessibilityEvent(AccessibilityEvent event) {
        if (probe == null) return;
        if (TransactionIntake.accessibilityEnabled(this) && WECHAT.equals(event.getPackageName()))
            lastEventAt = System.currentTimeMillis();
        probe.capture(event);
    }

    @Override public void onInterrupt() { if (probe != null) probe.stop(); }
    @Override public void onDestroy() { onInterrupt(); connected = false; super.onDestroy(); }
}
