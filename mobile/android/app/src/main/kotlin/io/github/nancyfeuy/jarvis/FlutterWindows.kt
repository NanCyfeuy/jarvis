package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngineGroup
import io.flutter.embedding.engine.FlutterEngineGroupCache
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

/** What [AppActivity] and [VoicePanelActivity] have in common. */
object FlutterWindows {
    /** Engines of one group share the code, the fonts and the graphics memory. */
    const val ENGINE_GROUP = "jarvis"

    /** To be called before an activity creates its engine. */
    fun prepareEngines(context: Context) {
        val groups = FlutterEngineGroupCache.getInstance()
        if (!groups.contains(ENGINE_GROUP)) {
            groups.put(ENGINE_GROUP, FlutterEngineGroup(context.applicationContext))
        }
    }

    /** Answers questions about the phone. Any other call goes to [others]. */
    fun listen(
        activity: Activity,
        messenger: BinaryMessenger,
        others: (MethodCall, MethodChannel.Result) -> Unit = { _, result ->
            result.notImplemented()
        },
    ) {
        FocusStatus.listen(activity.applicationContext, messenger)
        MethodChannel(messenger, "jarvis/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "timeZone" -> result.success(TimeZone.getDefault().id)
                "restartApp" -> restartApp(activity)
                "timeSinceStart" -> result.success(SystemClock.elapsedRealtime())
                "hidePreview" -> {
                    hidePreview(activity, call.arguments as Boolean)
                    result.success(null)
                }
                else -> others(call, result)
            }
        }
    }

    /** Before Android 13 this also stops screenshots, as only one flag covers both. */
    private fun hidePreview(activity: Activity, isHidden: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.setRecentsScreenshotEnabled(!isHidden)
        } else if (isHidden) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    /** Opens the app in a new process, because Python can only start once in each. */
    private fun restartApp(activity: Activity) {
        activity.startActivity(
            Intent.makeRestartActivityTask(ComponentName(activity, AppActivity::class.java)),
        )
        Runtime.getRuntime().exit(0)
    }
}
