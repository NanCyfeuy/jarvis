package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** A button on the home screen that opens the app and has the name that the user typed. */
object HomeShortcut {
    fun listen(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "jarvis/home_shortcut").setMethodCallHandler { call, result ->
            when (call.method) {
                "add" -> {
                    val name = call.arguments as String
                    result.success(runCatching { add(activity, name) }.getOrDefault(false))
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Android asks the user to confirm. False when the home screen takes no shortcuts. */
    private fun add(context: Context, name: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        val manager = context.getSystemService(ShortcutManager::class.java) ?: return false
        if (!manager.isRequestPinShortcutSupported) {
            return false
        }
        // A new id each time: Android keeps the name of a shortcut that is there already.
        val shortcut = ShortcutInfo.Builder(context, "open_${System.currentTimeMillis()}")
            .setShortLabel(name)
            .setLongLabel(name)
            .setIcon(Icon.createWithResource(context, iconOf(context)))
            .setIntent(Intent(context, OpenAppActivity::class.java).setAction(Intent.ACTION_VIEW))
            .build()
        return manager.requestPinShortcut(shortcut, null)
    }

    /** The icon that the home screen shows for the app now. */
    private fun iconOf(context: Context): Int {
        val launcher = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setPackage(context.packageName)
        @Suppress("DEPRECATION")
        val shown = context.packageManager
            .queryIntentActivities(launcher, 0)
        return shown.firstOrNull()?.activityInfo?.iconResource?.takeIf { it != 0 }
            ?: R.mipmap.ic_launcher
    }
}

/**
 * Opens the app where it was left. A shortcut clears the task it starts in, so it must not point
 * at the app itself, whose screen would be lost.
 */
class OpenAppActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        packageManager.getLaunchIntentForPackage(packageName)?.let {
            startActivity(
                it.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
        }
        finish()
    }
}
