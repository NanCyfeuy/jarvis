package io.github.nancyfeuy.jarvis

import android.app.AlarmManager
import android.app.Application
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import java.time.LocalDateTime
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONObject

/**
 * Makes sure that an alarm of flutter_local_notifications is shown.
 *
 * Some phones freeze an app in the background and throw away the broadcast of its alarm a few
 * milliseconds before they wake it for that same alarm. So a second alarm follows shortly after
 * the first, while the app is still awake, and shows what the first one could not. The plugin
 * takes an alarm off its list, or moves it to its next time, when it shows it. An alarm that is
 * still on the list with a time that has passed was therefore never shown.
 */
object AlarmGuard {
    private const val TAG = "AlarmGuard"
    private const val PLUGIN_LIST = "scheduled_notifications"
    private const val PLUGIN_EXTRA = "notificationDetails"

    /** Frozen again after about 5 seconds, so the second alarm must come before that. */
    private const val DELAY_MS = 2_000L

    /** An alarm older than this was missed for another reason, such as a phone that was off. */
    private const val OLDEST_MS = 60 * 60 * 1_000L

    private fun list(context: Context) =
        context.getSharedPreferences(PLUGIN_LIST, Context.MODE_PRIVATE)

    /** Lets [app] follow the list of the plugin, whichever part of the app changes it. */
    fun start(app: JarvisApplication) {
        list(app).registerOnSharedPreferenceChangeListener(app)
        plan(app)
    }

    private fun stored(context: Context) =
        JSONArray(list(context).getString(PLUGIN_LIST, null) ?: "[]")

    /** The notification channels that the planned alarms name. */
    fun channels(context: Context): Set<String> {
        val stored = stored(context)
        return (0 until stored.length())
            .map { stored.getJSONObject(it).getString("channelId") }
            .toSet()
    }

    private fun alarms(context: Context): List<Pair<Long, JSONObject>> {
        val stored = runCatching { stored(context) }.getOrElse { JSONArray() }
        return (0 until stored.length()).mapNotNull { index ->
            runCatching {
                val alarm = stored.getJSONObject(index)
                val time = LocalDateTime.parse(alarm.getString("scheduledDateTime"))
                    .atZone(ZoneId.of(alarm.getString("timeZoneName")))
                time.toInstant().toEpochMilli() to alarm
            }.getOrNull()
        }
    }

    /** Sets the second alarm for the next one on the list. */
    fun plan(context: Context) {
        val manager = context.getSystemService(AlarmManager::class.java)
        val second = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, AlarmGuardReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val now = System.currentTimeMillis()
        val next = alarms(context).map { it.first + DELAY_MS }.filter { it > now }.minOrNull()
        val isAllowed =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()
        if (next == null || !isAllowed) {
            manager.cancel(second)
            return
        }
        // Only an alarm clock wakes an app that such a phone has frozen.
        manager.setAlarmClock(AlarmManager.AlarmClockInfo(next, null), second)
    }

    /** Shows the alarms that were thrown away, through the plugin itself. */
    fun showMissed(context: Context) {
        val now = System.currentTimeMillis()
        for ((time, alarm) in alarms(context)) {
            if (time > now || time < now - OLDEST_MS) {
                continue
            }
            Log.i(TAG, "Showing an alarm that the phone did not deliver")
            runCatching {
                ScheduledNotificationReceiver()
                    .onReceive(context, Intent().putExtra(PLUGIN_EXTRA, alarm.toString()))
            }.onFailure { Log.e(TAG, "The alarm could not be shown", it) }
        }
        plan(context)
    }
}

class AlarmGuardReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) =
        AlarmGuard.showMissed(context.applicationContext)
}

/**
 * Listens itself: preferences keep only a weak reference to a listener, and a field that nothing
 * reads is removed from a release build, so another object would be gone after a while.
 */
class JarvisApplication : Application(), SharedPreferences.OnSharedPreferenceChangeListener {
    override fun onCreate() {
        super.onCreate()
        AlarmGuard.start(this)
    }

    private val handler = Handler(Looper.getMainLooper())

    private val tidy = Runnable {
        runCatching {
            NotificationStacks.tidy(this)
            FocusStatus.removeIfOver(this)
        }.onFailure { Log.e("JarvisApplication", "Notifications could not be tidied", it) }
    }

    override fun onSharedPreferenceChanged(preferences: SharedPreferences, key: String?) {
        AlarmGuard.plan(this)
        // The plugin changes its list when an alarm rang. Shortly after, Android lists it.
        handler.removeCallbacks(tidy)
        handler.postDelayed(tidy, 500)
    }
}
