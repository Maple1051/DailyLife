package com.dailylife.daily_life.payments;

import android.content.ContentValues;
import android.content.Context;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;

final class TrialStore extends SQLiteOpenHelper {
    TrialStore(Context context) { this(context, "trial-candidates.sqlite"); }
    private TrialStore(Context context, String name) { super(context, name, null, 1); }

    @Override public void onCreate(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE candidates (id INTEGER PRIMARY KEY, source TEXT NOT NULL, event TEXT NOT NULL, "
            + "seen INTEGER NOT NULL, cents INTEGER NOT NULL, direction TEXT NOT NULL, kind TEXT NOT NULL, "
            + "payment TEXT NOT NULL, reason TEXT NOT NULL, mark TEXT NOT NULL DEFAULT '', UNIQUE(source,event))");
    }

    @Override public void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        throw new IllegalStateException("No trial schema migration yet");
    }

    static String digest(String value) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8)));
        } catch (java.security.NoSuchAlgorithmException error) { throw new IllegalStateException(error); }
    }

    void submit(String source, String event, long seen, long cents, String direction, String kind, String payment) {
        if (cents <= 0) return;
        var db = getWritableDatabase();
        db.beginTransaction();
        try {
            var row = new ContentValues();
            row.put("source", source);
            row.put("event", event);
            row.put("seen", seen);
            row.put("cents", cents);
            row.put("direction", direction);
            row.put("kind", kind);
            row.put("payment", payment);
            row.put("reason", "unknown".equals(direction) ? "方向待核对"
                : "通知".equals(source) && !"普通消费".equals(kind) ? "次选来源" : "");
            long id = db.insertWithOnConflict("candidates", null, row, SQLiteDatabase.CONFLICT_IGNORE);
            if (id != -1) {
                // A nearby matching amount only flags both observations for review.
                String condition = "source<>? AND cents=? AND seen BETWEEN ? AND ? "
                    + "AND (direction=? OR direction='unknown' OR ?='unknown')";
                var args = new String[]{source, Long.toString(cents), Long.toString(seen - 30000),
                    Long.toString(seen + 30000), direction, direction};
                var conflict = new ContentValues();
                conflict.put("reason", "两路可能重叠，未合并");
                if (db.update("candidates", conflict, condition, args) > 0)
                    db.update("candidates", conflict, "id=?", new String[]{Long.toString(id)});
            }
            db.setTransactionSuccessful();
        } finally { db.endTransaction(); }
    }
}
