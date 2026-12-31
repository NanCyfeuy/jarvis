package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Tells the app that the user wants to talk, and adds the buttons that do so. */
class QuickVoice(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "jarvis/quick_voice")

    init {
        current = this
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeRequest" -> {
                    result.success(isRequested)
                    isRequested = false
                }
                "takeConversation" -> {
                    result.success(conversation)
                    conversation = null
                }
                "takeChanges" -> {
                    result.success(hasChanges)
                    hasChanges = false
                }
                "leaveApp" -> result.success(activity.moveTaskToBack(true))
                "addToHomeScreen" -> result.success(addToHomeScreen())
                "addToQuickSettings" -> addToQuickSettings(result)
                else -> result.notImplemented()
            }
        }
    }

    /** Lets the app ask what is new. It does so by itself when it starts. */
    fun announceRequest() {
        if (isRequested || conversation != null) {
            channel.invokeMethod("requested", null)
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        if (current == this) {
            current = null
        }
    }

    /** Android asks the user to confirm. False when the launcher takes no shortcuts. */
    private fun addToHomeScreen(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        val manager = activity.getSystemService(ShortcutManager::class.java) ?: return false
        return manager.isRequestPinShortcutSupported &&
            manager.requestPinShortcut(ShortcutInfo.Builder(activity, "quick_voice").build(), null)
    }

    /**
     * Answers "added", "present" when it was there before, "declined", or "manual" where the user
     * has to add the tile by hand.
     */
    private fun addToQuickSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success("manual")
            return
        }
        activity.getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(activity, QuickVoiceTileService::class.java),
            activity.getString(R.string.quick_voice),
            Icon.createWithResource(activity, R.drawable.ic_mic),
            activity.mainExecutor,
        ) { status ->
            result.success(
                when (status) {
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED -> "added"
                    // Android shows nothing in this case.
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED -> "present"
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED -> "declined"
                    else -> "manual"
                },
            )
        }
    }

    companion object {
        private var current: QuickVoice? = null

        /** Set by [QuickVoiceActivity], which runs in the same process. */
        var isRequested = false

        /** The conversation of the voice panel that goes on in the app. */
        var conversation: String? = null

        /** Whether the voice panel changed what the app has loaded. */
        private var hasChanges = false

        /** An app out of sight asks when it comes back. */
        fun noteChange() {
            hasChanges = true
            if (AppActivity.isInSight) {
                current?.channel?.invokeMethod("requested", null)
            }
        }

        /** Brings the app to the front as it was left, or starts it. */
        fun appIntent(context: Context): Intent =
            Intent(context, AppActivity::class.java).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
    }
}
