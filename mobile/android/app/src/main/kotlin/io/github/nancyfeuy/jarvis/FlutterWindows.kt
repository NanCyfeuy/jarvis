package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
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
                "keepScreenOn" -> {
                    keepScreenOn(activity, call.arguments as Boolean)
                    result.success(null)
                }
                "timerSignal" -> {
                    signal(
                        activity,
                        call.argument<Boolean>("vibrate") == true,
                        call.argument<String>("sound"),
                    )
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

    private fun keepScreenOn(activity: Activity, isKept: Boolean) {
        if (isKept) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    /** The end of a rest or hold while the app is in front. [sound] as the Dart side names it. */
    private fun signal(activity: Activity, vibrates: Boolean, sound: String?) {
        if (vibrates) {
            @Suppress("DEPRECATION")
            val vibrator = activity.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            val pattern = longArrayOf(0, 250, 150, 250)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, -1)
            }
        }
        if (sound == null) {
            return
        }
        val uri = when {
            ':' in sound -> Uri.parse(sound)
            sound == "default" -> RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            else -> Uri.parse("android.resource://${activity.packageName}/raw/sound_$sound")
        }
        runCatching {
            RingtoneManager.getRingtone(activity, uri)?.apply {
                audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                play()
            }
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
