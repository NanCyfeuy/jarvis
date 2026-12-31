package io.github.nancyfeuy.jarvis

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Listens in a small panel over the app in front. The window is see-through and has a task of its
 * own, which is not among the recent apps. Its engine runs `voicePanelMain` in `main.dart`.
 */
class VoicePanelActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    private var homeWidgets: HomeWidgetsChannel? = null

    /** The user is back in the app behind it, while the panel ends its work. */
    private var isPutAway = false

    override fun onCreate(savedInstanceState: Bundle?) {
        FlutterWindows.prepareEngines(this)
        super.onCreate(savedInstanceState)
    }

    override fun getCachedEngineGroupId() = FlutterWindows.ENGINE_GROUP

    override fun getDartEntrypointFunctionName() = "voicePanelMain"

    override fun getBackgroundMode() = BackgroundMode.transparent

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        FlutterWindows.listen(this, messenger)
        homeWidgets = HomeWidgetsChannel(applicationContext, messenger, isApp = false)
        channel = MethodChannel(messenger, "jarvis/voice_panel").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "hide" -> {
                        isPutAway = true
                        moveTaskToBack(true)
                    }
                    "finish" -> if (isPutAway) finishAndRemoveTask()
                    "openApp" -> openApp(call.arguments as String?)
                    "openSettings" -> openSettings()
                    "noteChange" -> QuickVoice.noteChange()
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        isPutAway = false
        channel?.invokeMethod("requested", null)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        homeWidgets?.close()
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun openApp(conversation: String?) {
        QuickVoice.conversation = conversation
        startActivity(QuickVoice.appIntent(this))
    }

    /** The page of the phone with the permissions of the app. */
    private fun openSettings() {
        val page = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", packageName, null),
        )
        runCatching { startActivity(page.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }
}
