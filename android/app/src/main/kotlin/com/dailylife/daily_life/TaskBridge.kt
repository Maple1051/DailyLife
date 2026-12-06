package com.dailylife.daily_life

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executors

internal class TaskBridge(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext

    init {
        MethodChannel(messenger, "dailylife/tasks").setMethodCallHandler { call, reply ->
            worker.execute {
                try {
                    val result = TaskDatabase(app).use { database ->
                        when (call.method) {
                            "list" -> database.list(call.arguments as String? ?: TaskDates.today())
                            "save" -> { database.save(call.arguments as Map<*, *>); null }
                            "complete" -> {
                                database.complete(
                                    (call.argument<Number>("id")!!).toLong(),
                                    call.argument<String>("day")!!,
                                    call.argument<Boolean>("done") == true,
                                )
                                null
                            }
                            "delete" -> {
                                database.delete((call.argument<Number>("id")!!).toLong(),
                                    call.argument<String>("day")!!, call.argument<Boolean>("future") == true)
                                null
                            }
                            "testLegacyTasks" -> {
                                check(app.packageName == "com.dailylife.daily_life.automation" &&
                                    app.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0)
                                checkLegacyTasks(app)
                                null
                            }
                            else -> error("Unknown task operation")
                        }
                    }
                    main.post { reply.success(result) }
                } catch (_: TaskDayFull) {
                    main.post { reply.error("day_full", "这项安排会让某天超过三件事，请调整任务或重复设置。", null) }
                } catch (_: Exception) {
                    main.post { reply.error("task_operation", "本地任务操作失败", null) }
                }
            }
        }
    }

    private companion object {
        val worker = Executors.newSingleThreadExecutor()
        val main = Handler(Looper.getMainLooper())
    }

    private fun checkLegacyTasks(context: Context) {
        val name = "task-migration-${UUID.randomUUID()}.db"
        val day = "2020-07-01"
        try {
            context.openOrCreateDatabase(name, 0, null).use { old ->
                old.execSQL("""
                    CREATE TABLE tasks (
                        id INTEGER PRIMARY KEY, title TEXT NOT NULL, day TEXT NOT NULL,
                        start TEXT, end TEXT, done INTEGER NOT NULL, important INTEGER NOT NULL
                    )
                """.trimIndent())
                repeat(4) { index ->
                    old.execSQL("INSERT INTO tasks VALUES (?, ?, ?, '09:00', '10:00', ?, 1)",
                        arrayOf<Any>(index + 1, "Legacy task $index", day, index % 2))
                }
                old.version = 1
            }
            TaskDatabase(context, name).use { database ->
                val list = database.list(day)
                check(list.size == 4 && list.count { it["done"] == true } == 2)
                check(list.all { it["repeat"] == "none" })
                database.save(mapOf("id" to 1L, "title" to "Edited", "day" to day))
                check(runCatching { database.save(mapOf("title" to "Extra", "day" to day)) }
                    .exceptionOrNull() is TaskDayFull)
            }
            TaskDatabase(context, name).use { reopened ->
                check(reopened.list(day).any { it["title"] == "Edited" })
                reopened.readableDatabase.rawQuery("SELECT start,end,important FROM tasks WHERE id=1", null).use {
                    check(it.moveToFirst() && it.getString(0) == "09:00" &&
                        it.getString(1) == "10:00" && it.getInt(2) == 1)
                }
            }
        } finally {
            context.deleteDatabase(name)
        }
    }
}

internal object TaskDates {
    private const val DAY_MILLIS = 86400000L
    private fun utc() = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
        timeZone = TimeZone.getTimeZone("UTC")
        isLenient = false
    }

    fun number(day: String): Long {
        require(day.matches(Regex("\\d{4}-\\d{2}-\\d{2}")))
        return Math.floorDiv(requireNotNull(utc().parse(day)).time, DAY_MILLIS)
    }

    fun label(day: Long): String = utc().format(Date(day * DAY_MILLIS))
    fun today(): String = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(Date())
}

private class TaskDayFull : RuntimeException()

private data class TaskSeries(
    val id: Long, val title: String, val start: Long, val done: Boolean,
    val repeat: String, val until: Long?,
) {
    fun occurs(day: Long): Boolean = day >= start && (until == null || day < until) &&
        when (repeat) {
            "daily" -> true
            "weekly" -> (day - start) % 7 == 0L
            else -> day == start
        }
}

internal class TaskDatabase(context: Context, name: String = "tasks.db") : SQLiteOpenHelper(context, name, null, 2) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""
            CREATE TABLE tasks (
                id INTEGER PRIMARY KEY, title TEXT NOT NULL, day TEXT NOT NULL,
                start TEXT, end TEXT, done INTEGER NOT NULL, important INTEGER NOT NULL
            )
        """.trimIndent())
        addRecurrence(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        check(oldVersion == 1 && newVersion == 2)
        addRecurrence(db)
    }

    private fun addRecurrence(db: SQLiteDatabase) {
        db.execSQL("ALTER TABLE tasks ADD COLUMN repeat_kind TEXT NOT NULL DEFAULT 'none'")
        db.execSQL("ALTER TABLE tasks ADD COLUMN until_day TEXT")
        db.execSQL("""
            CREATE TABLE task_occurrences (
                task_id INTEGER NOT NULL, day TEXT NOT NULL, state TEXT NOT NULL,
                PRIMARY KEY(task_id, day)
            )
        """.trimIndent())
    }

    private fun series(db: SQLiteDatabase) = db.rawQuery(
        "SELECT id,title,day,done,repeat_kind,until_day FROM tasks ORDER BY day,id", null,
    ).use { cursor ->
        buildList {
            while (cursor.moveToNext()) add(TaskSeries(
                cursor.getLong(0), cursor.getString(1), TaskDates.number(cursor.getString(2)),
                cursor.getInt(3) != 0, cursor.getString(4), cursor.getString(5)?.let(TaskDates::number),
            ))
        }
    }

    private fun occurrences(db: SQLiteDatabase) = db.rawQuery(
        "SELECT task_id,day,state FROM task_occurrences", null,
    ).use { cursor ->
        buildMap {
            while (cursor.moveToNext()) {
                put(cursor.getLong(0) to TaskDates.number(cursor.getString(1)), cursor.getString(2))
            }
        }
    }

    fun list(through: String, onlyDay: Boolean = false): List<Map<String, Any?>> {
        val db = readableDatabase
        val last = TaskDates.number(through)
        val states = occurrences(db)
        return buildList {
            for (task in series(db)) {
                val days = when {
                    onlyDay -> if (task.occurs(last)) listOf(last) else emptyList()
                    task.repeat == "none" -> if (task.start <= last) listOf(task.start) else emptyList()
                    else -> (task.start..minOf(last, (task.until ?: Long.MAX_VALUE) - 1))
                        .step(if (task.repeat == "weekly") 7 else 1).asIterable()
                }
                for (day in days) {
                    val state = states[task.id to day]
                    if (state != "skip") add(mapOf(
                        "id" to task.id, "title" to task.title, "day" to TaskDates.label(day),
                        "done" to if (task.repeat == "none") task.done else (state == "done"),
                        "repeat" to task.repeat,
                    ))
                }
            }
        }
    }

    fun save(row: Map<*, *>) {
        val id = (row["id"] as? Number)?.toLong()
        val title = (row["title"] as String).trim()
        val day = TaskDates.number(row["day"] as String)
        val repeat = row["repeat"] as? String ?: "none"
        require(title.isNotEmpty() && title.length <= 80 && repeat in setOf("none", "daily", "weekly"))
        val db = writableDatabase
        db.beginTransaction()
        try {
            val all = series(db)
            val old = id?.let { key -> all.single { it.id == key } }
            val states = occurrences(db).toMutableMap()
            val candidate = TaskSeries(-1, title, day, row["done"] == true, repeat, null)
            val others = if (old?.repeat == "none") all.filter { it.id != id } else all
            if (old != null && old.repeat != "none") {
                val occurrence = TaskDates.number(row["originDay"] as String)
                require(old.occurs(occurrence) && states[id to occurrence] != "skip")
                states[old.id to occurrence] = "skip"
                setOccurrence(db, old.id, TaskDates.label(occurrence), "skip")
            }

            // Active series change only at their start/end, then repeat on a seven-day cycle.
            // One-off tasks are checked on their own dates. Exceptions only free a slot,
            // but their outgoing boundary can expose an otherwise full recurring week.
            val boundaries = mutableSetOf(day)
            if (repeat != "none") {
                for (task in others) {
                    if (task.start >= day) boundaries.add(task.start)
                    task.until?.takeIf { it >= day }?.let(boundaries::add)
                }
                states.keys.forEach { (_, date) -> if (date >= day) boundaries.add(date + 1) }
            }
            val leavesCountUnchanged = old != null && old.repeat == "none" &&
                repeat == "none" && old.start == day
            val replacesOccurrence = old != null && old.repeat != "none" && repeat == "none" &&
                TaskDates.number(row["originDay"] as String) == day
            if (!leavesCountUnchanged && !replacesOccurrence &&
                boundaries.any { boundary -> (boundary..boundary + if (repeat == "none") 0 else 6).any { checked ->
                    candidate.occurs(checked) && others.count {
                        it.occurs(checked) && states[it.id to checked] != "skip"
                    } >= 3
                } }
            ) throw TaskDayFull()

            val values = ContentValues().apply {
                put("title", title)
                put("day", TaskDates.label(day))
                put("done", if (candidate.done && repeat == "none") 1 else 0)
                put("repeat_kind", repeat)
            }
            val savedId = if (old == null || old.repeat != "none") {
                values.put("important", 0)
                db.insertOrThrow("tasks", null, values)
            } else {
                check(db.update("tasks", values, "id=?", arrayOf(old.id.toString())) == 1)
                old.id
            }
            if (candidate.done && repeat != "none") setOccurrence(db, savedId, TaskDates.label(day), "done")
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun complete(id: Long, day: String, done: Boolean) {
        val db = writableDatabase
        val task = series(db).single { it.id == id }
        val date = TaskDates.number(day)
        require(task.occurs(date) && occurrences(db)[id to date] != "skip")
        if (task.repeat == "none") {
            db.update("tasks", ContentValues().apply { put("done", if (done) 1 else 0) },
                "id=?", arrayOf(id.toString()))
        } else {
            setOccurrence(db, id, day, if (done) "done" else "open")
        }
    }

    fun delete(id: Long, day: String, future: Boolean) {
        val db = writableDatabase
        val task = series(db).firstOrNull { it.id == id } ?: return
        if (task.repeat == "none") {
            db.delete("tasks", "id=?", arrayOf(id.toString()))
            return
        }
        val date = TaskDates.number(day)
        require(task.occurs(date))
        if (future) {
            require(date >= TaskDates.number(TaskDates.today()))
            db.update("tasks", ContentValues().apply { put("until_day", day) },
                "id=?", arrayOf(id.toString()))
        } else {
            setOccurrence(db, id, day, "skip")
        }
    }

    private fun setOccurrence(db: SQLiteDatabase, id: Long, day: String, state: String) {
        check(db.insertWithOnConflict("task_occurrences", null, ContentValues().apply {
            put("task_id", id)
            put("day", day)
            put("state", state)
        }, SQLiteDatabase.CONFLICT_REPLACE) != -1L)
    }
}
