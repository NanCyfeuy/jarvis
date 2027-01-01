package io.github.nancyfeuy.jarvis

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build

/**
 * One stack in the shade for each kind of notification. The notifications carry the group, but
 * flutter_local_notifications cannot post a summary when an alarm rings while the app is closed.
 */
object NotificationStacks {
    /** As in reminder_notification_service.dart. */
    private const val PREFIX = "jarvis_group_"
    private const val TAG = "jarvis_group"

    fun tidy(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        val stacks = manager.activeNotifications
            .filter { it.notification.group?.startsWith(PREFIX) == true }
            .groupBy { it.notification.group!! }
        for ((group, shown) in stacks) {
            val (summaries, children) = shown.partition { it.tag == TAG }
            if (children.isEmpty()) {
                manager.cancel(TAG, group.hashCode())
            } else if (children.size > 1 && summaries.isEmpty()) {
                val newest = children.maxByOrNull { it.notification.`when` }!!.notification
                manager.notify(TAG, group.hashCode(), summary(context, manager, group, newest))
            }
        }
    }

    private fun summary(
        context: Context,
        manager: NotificationManager,
        group: String,
        child: Notification,
    ): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, child.channelId)
                .setContentTitle(manager.getNotificationChannel(child.channelId)?.name)
                // Only the notifications themselves make a sound.
                .setGroupAlertBehavior(Notification.GROUP_ALERT_CHILDREN)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val open = PendingIntent.getActivity(
            context,
            0,
            context.packageManager.getLaunchIntentForPackage(context.packageName),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return builder
            .setSmallIcon(child.smallIcon)
            .setColor(child.color)
            .setWhen(child.`when`)
            .setShowWhen(true)
            .setContentIntent(open)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setGroup(group)
            .setGroupSummary(true)
            .build()
    }
}
