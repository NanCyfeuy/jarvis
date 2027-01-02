package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.app.ActivityManager
import android.os.Build

/**
 * Keeps the app once in the list of recent apps.
 *
 * Android finds the task of the app whichever icon, widget or notification opens it. But a task
 * that has ended, as with the back button or a restart of the phone, stays in the list, and a new
 * one replaces it there only when both have the same affinity or were started by the same intent.
 * The app has no affinity, so that no other app can join its task, and its ways in use different
 * intents. So the app takes the old entries away itself.
 */
object AppTasks {
    /** These never show a page of the app, and have tasks of their own. */
    private val helpers = setOf(
        QuickVoiceActivity::class.java.name,
        VoicePanelActivity::class.java.name,
        OpenAppActivity::class.java.name,
        ShareActivity::class.java.name,
    )

    /** Removes every other task of the app than the one of [app]. */
    fun keepOnly(app: Activity) {
        val manager = app.getSystemService(ActivityManager::class.java) ?: return
        for (task in manager.appTasks) {
            // A task can end while this runs.
            runCatching {
                val info = task.taskInfo
                @Suppress("DEPRECATION")
                val id = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    info.taskId
                } else {
                    info.persistentId
                }
                // Not by the name of the app's own screen: older versions had another one.
                if (id != app.taskId && info.baseIntent.component?.className !in helpers) {
                    task.finishAndRemoveTask()
                }
            }
        }
    }
}
