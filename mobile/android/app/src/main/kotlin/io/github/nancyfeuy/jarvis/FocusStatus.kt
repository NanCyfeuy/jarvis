package io.github.nancyfeuy.jarvis

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The silent notification of a running focus session or break. It is built here because
 * flutter_local_notifications cannot ask for a Live Update of Android 16.
 */
object FocusStatus {
    private const val TAG = "jarvis_session"

    /** Not starting with the id of an alert channel, which would be removed with its sounds. */
    private const val CHANNEL = "jarvis_session"
    private const val ID = 1

    /** The rest of a training, which can run next to a focus session. */
    private const val REST_TAG = "jarvis_rest"
    private const val REST_CHANNEL = "jarvis_training"
    private const val REST_ID = 2

    fun listen(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "jarvis/focus_status").setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    show(context, call)
                    result.success(null)
                }
                "cancel" -> {
                    if (call.argument<String>("kind") == "rest") {
                        manager(context).cancel(REST_TAG, REST_ID)
                    } else {
                        manager(context).cancel(TAG, ID)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun manager(context: Context) =
        context.getSystemService(NotificationManager::class.java)

    private fun show(context: Context, call: MethodCall) {
        val isRest = call.argument<String>("kind") == "rest"
        val tag = if (isRest) REST_TAG else TAG
        val id = if (isRest) REST_ID else ID
        val channelId = if (isRest) REST_CHANNEL else CHANNEL
        val endsAt = call.argument<Number>("endsAt")?.toLong()
        val left = endsAt?.minus(System.currentTimeMillis())
        if (left != null && left <= 0) {
            manager(context).cancel(tag, id)
            return
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                call.argument<String>("channelName"),
                NotificationManager.IMPORTANCE_LOW,
            )
            channel.description = call.argument<String>("channelDescription")
            channel.setSound(null, null)
            channel.enableVibration(false)
            channel.setShowBadge(false)
            manager(context).createNotificationChannel(channel)
            Notification.Builder(context, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }
        builder
            .setSmallIcon(if (isRest) R.drawable.ic_workout else R.drawable.ic_notify_focus)
            .setColor(0xFF2456E6.toInt())
            .setContentTitle(call.argument<String>("title"))
            .setContentText(call.argument<String>("text"))
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(opening(context, call.argument<String>("payload")!!, id))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setGroup(tag)
            .setShowWhen(endsAt != null)
        if (endsAt != null) {
            builder
                .setWhen(endsAt)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setTimeoutAfter(left!!)
            }
        }
        if (Build.VERSION.SDK_INT >= 36) {
            // The method for this came with API 36.1, the extra works from 36.
            builder.extras.putBoolean("android.requestPromotedOngoing", true)
            // Replaces the countdown in the chip, so only while it stands still.
            call.argument<String>("shortText")?.let { builder.setShortCriticalText(it) }
        }
        manager(context).notify(tag, id, builder.build())
    }

    /** As a touch on a notification of the plugin, which then reports the [payload]. */
    private fun opening(context: Context, payload: String, id: Int): PendingIntent {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)!!
            .setAction("SELECT_NOTIFICATION")
            .putExtra("notificationId", id)
            .putExtra("payload", payload)
        return PendingIntent.getActivity(
            context,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** Before Android 8 nothing removes it at its end, and the app may be closed then. */
    fun removeIfOver(context: Context) {
        val now = System.currentTimeMillis()
        val manager = manager(context)
        manager.activeNotifications
            .filter {
                (it.tag == TAG || it.tag == REST_TAG) &&
                    it.notification.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER) &&
                    it.notification.`when` <= now
            }
            .forEach { manager.cancel(it.tag, it.id) }
    }
}
