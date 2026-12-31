package io.github.nancyfeuy.jarvis

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * What the widgets on the home screen show. The app writes a snapshot that reaches some days ahead,
 * so they are right without it. The to-dos ticked here wait until the app takes them.
 */
object HomeWidgets {
    private const val SNAPSHOT = "snapshot"
    private const val TICKS = "ticks"
    private const val LATEST_REFRESH_MILLIS = 10 * 60 * 1000L

    private fun store(context: Context): SharedPreferences =
        context.getSharedPreferences("home_widgets", Context.MODE_PRIVATE)

    fun show(context: Context, snapshot: String) {
        store(context).edit().putString(SNAPSHOT, snapshot).apply()
        refresh(context)
    }

    fun reset(context: Context, snapshot: String) {
        store(context).edit().clear().putString(SNAPSHOT, snapshot).apply()
        refresh(context)
    }

    fun ticks(context: Context): Set<String> =
        store(context).getStringSet(TICKS, null).orEmpty().toSet()

    /** Ticks a to-do, or takes the tick back. */
    fun toggleTick(context: Context, id: String) {
        val ticks = ticks(context)
        // Written before the answer: Android may end the process right after it.
        store(context).edit()
            .putStringSet(TICKS, if (id in ticks) ticks - id else ticks + id)
            .commit()
        refresh(context)
    }

    /** Forgets a tick together with its to-do. False when there is no such tick. */
    fun takeTick(context: Context, id: String): Boolean {
        val ticks = ticks(context)
        if (id !in ticks) {
            return false
        }
        val edit = store(context).edit().putStringSet(TICKS, ticks - id)
        val snapshot = store(context).getString(SNAPSHOT, null)?.let(::JSONObject)
        val todos = snapshot?.optJSONArray("todos")
        if (todos != null) {
            snapshot.put("todos", JSONArray(todos.objects().filter { it.getString("id") != id }))
            edit.putString(SNAPSHOT, snapshot.toString())
        }
        edit.commit()
        refresh(context)
        return true
    }

    /** Null until the app was opened once, or when an older version wrote it differently. */
    fun snapshot(context: Context): WidgetSnapshot? = runCatching {
        WidgetSnapshot(
            JSONObject(store(context).getString(SNAPSHOT, null)!!),
            LocalDateTime.now(),
        )
    }.getOrNull()

    fun refresh(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val snapshot = snapshot(context)
        var isPlaced = false
        for (widget in listOf(TodayWidget(), NextClassWidget(), TodoWidget())) {
            for (id in manager.getAppWidgetIds(ComponentName(context, widget.javaClass))) {
                isPlaced = true
                widget.update(context, manager, id, snapshot)
            }
        }
        refreshAt(context, if (isPlaced) snapshot?.nextChange else null)
    }

    /** Does not wake the phone, because nobody looks at a dark screen. */
    private fun refreshAt(context: Context, time: LocalDateTime?) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val refresh = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, HomeWidgetReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        if (time == null) {
            alarms.cancel(refresh)
            return
        }
        val millis = time.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()) {
            alarms.setExact(AlarmManager.RTC, millis, refresh)
        } else {
            alarms.setWindow(AlarmManager.RTC, millis, LATEST_REFRESH_MILLIS, refresh)
        }
    }
}

fun JSONArray.objects(): List<JSONObject> = List(length(), ::getJSONObject)

/** One snapshot at one time. `home_widget_snapshot.dart` in the app writes it. */
class WidgetSnapshot(json: JSONObject, now: LocalDateTime) {
    private val frames = json.getJSONArray("frames").objects()
    private val current = frames.indexOfLast { startOf(it)?.isAfter(now) != true }

    val frame: JSONObject = frames[current.coerceAtLeast(0)]
    val nextChange: LocalDateTime? = frames.getOrNull(current + 1)?.let(::startOf)

    /** Stands in place of the content when there is none to show. */
    val message: String? = frame.optString("message").ifEmpty { null }

    /** Null after signing out. */
    val todos: List<JSONObject>? = json.optJSONArray("todos")?.objects()

    private val texts = json.optJSONObject("texts")
    private val accent = json.optJSONArray("accent")

    fun text(name: String): String = texts?.optString(name).orEmpty()

    /** Icon and circle of the main colour, for the light and the dark design. */
    val accentColors: IconColors? = accent?.let(::IconColors)

    private fun startOf(frame: JSONObject): LocalDateTime? =
        frame.getString("from").ifEmpty { null }?.let(LocalDateTime::parse)
}

class IconColors(json: JSONArray) {
    val icon = json.getLong(0).toInt()
    val circle = json.getLong(1).toInt()
    val nightIcon = json.getLong(2).toInt()
    val nightCircle = json.getLong(3).toInt()
}

/** Draws the widgets again when the time asks for it, and keeps what was ticked. */
class HomeWidgetReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action?.startsWith(TICK) == true) {
            HomeWidgets.toggleTick(context, intent.action!!.removePrefix(TICK))
            HomeWidgetsChannel.announceTouch()
        } else {
            HomeWidgets.refresh(context)
        }
    }

    companion object {
        private const val TICK = "jarvis.tick."

        fun tick(context: Context, todoId: String): PendingIntent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, HomeWidgetReceiver::class.java).setAction(TICK + todoId),
            PendingIntent.FLAG_IMMUTABLE,
        )
    }
}

/** Connects the widgets with the running app, or with the voice panel, which opens no pages. */
class HomeWidgetsChannel(context: Context, messenger: BinaryMessenger, isApp: Boolean = true) {
    private val channel = MethodChannel(messenger, "jarvis/home_widgets")

    init {
        if (isApp) {
            current = this
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    HomeWidgets.show(context, call.arguments()!!)
                    result.success(null)
                }
                "reset" -> {
                    HomeWidgets.reset(context, call.arguments()!!)
                    result.success(null)
                }
                "ticks" -> result.success(HomeWidgets.ticks(context).toList())
                "takeTick" -> result.success(HomeWidgets.takeTick(context, call.arguments()!!))
                "takePage" -> {
                    result.success(page.takeIf { isApp })
                    if (isApp) {
                        page = null
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        if (current == this) {
            current = null
        }
    }

    companion object {
        private const val OPEN = "jarvis.open."
        private var current: HomeWidgetsChannel? = null

        /** The page of the app that was touched and is not open yet. */
        private var page: String? = null

        fun open(context: Context, page: String): PendingIntent = PendingIntent.getActivity(
            context,
            0,
            Intent(context, AppActivity::class.java).setAction(OPEN + page).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            ),
            PendingIntent.FLAG_IMMUTABLE,
        )

        /** Remembers the page when [intent] comes from a widget. */
        fun readPage(intent: Intent) {
            // Android repeats the last intent when the app is opened from the recent apps.
            val isRepeated = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
            val action = intent.action.orEmpty()
            if (!isRepeated && action.startsWith(OPEN)) {
                page = action.removePrefix(OPEN)
                announceTouch()
            }
        }

        fun announceTouch() {
            current?.channel?.invokeMethod("touched", null)
        }
    }
}
