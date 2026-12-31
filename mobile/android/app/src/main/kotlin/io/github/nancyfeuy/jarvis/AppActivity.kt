package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.DocumentsContract
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.TimeZone
import kotlin.concurrent.thread

/**
 * The app itself. `MainActivity` in the manifest is only an alias of it, see [LauncherIcon].
 * A fragment activity, because the system question of the app lock is a fragment.
 */
class AppActivity : FlutterFragmentActivity() {
    private class PendingSave(val bytes: ByteArray, val result: MethodChannel.Result)

    private var pendingSave: PendingSave? = null
    private var quickVoice: QuickVoice? = null
    private var backupFolder: BackupFolder? = null
    private var homeWidgets: HomeWidgetsChannel? = null
    private var notificationSounds: NotificationSounds? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Android builds an app that it closed again with the intent of its first start. A
        // notification that was touched then has been opened already. One that is touched now
        // comes later, as a new intent.
        if (savedInstanceState != null && intent.action == NOTIFICATION_ACTION) {
            intent = Intent(intent).setAction(Intent.ACTION_MAIN)
        }
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            HomeWidgetsChannel.readPage(intent)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        HomeShortcut.listen(this, flutterEngine.dartExecutor.binaryMessenger)
        quickVoice = QuickVoice(this, flutterEngine.dartExecutor.binaryMessenger)
        backupFolder = BackupFolder(this, flutterEngine.dartExecutor.binaryMessenger)
        notificationSounds =
            NotificationSounds(this, flutterEngine.dartExecutor.binaryMessenger)
        homeWidgets =
            HomeWidgetsChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jarvis/launcher_icon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "choose" -> result.success(LauncherIcon.choose(this, call.arguments as String))
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jarvis/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "timeZone" -> result.success(TimeZone.getDefault().id)
                    "restartApp" -> restartApp()
                    "timeSinceStart" -> result.success(SystemClock.elapsedRealtime())
                    "hidePreview" -> {
                        hidePreview(call.arguments as Boolean)
                        result.success(null)
                    }
                    "saveFile" -> saveFile(
                        call.argument<String>("name")!!,
                        call.argument<ByteArray>("bytes")!!,
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        quickVoice?.announceRequest()
        HomeWidgetsChannel.readPage(intent)
    }

    /** Home screens may move the icon or close the app when it changes, so not while it is used. */
    override fun onStop() {
        super.onStop()
        notificationSounds?.stop()
        val isWaiting = pendingSave != null || backupFolder?.isWaiting == true ||
            notificationSounds?.isWaiting == true
        if (!isChangingConfigurations && !isWaiting) {
            runCatching { LauncherIcon.apply(applicationContext) }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        homeWidgets?.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Before Android 13 this also stops screenshots, as only one flag covers both. */
    private fun hidePreview(isHidden: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!isHidden)
        } else if (isHidden) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    /** Opens the app in a new process, because Python can only start once in each. */
    private fun restartApp() {
        startActivity(Intent.makeRestartActivityTask(ComponentName(this, AppActivity::class.java)))
        Runtime.getRuntime().exit(0)
    }

    /** Lets the user choose where to save a file. Answers false when they cancel. */
    private fun saveFile(name: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (pendingSave != null) {
            result.error("BUSY", "Another file is being saved", null)
            return
        }
        pendingSave = PendingSave(bytes, result)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            startActivityForResult(intent, SAVE_FILE_REQUEST)
        } catch (error: ActivityNotFoundException) {
            pendingSave = null
            result.error("NO_FILE_PICKER", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (backupFolder?.onActivityResult(requestCode, resultCode, data) == true ||
            notificationSounds?.onActivityResult(requestCode, resultCode, data) == true
        ) {
            return
        }
        if (requestCode != SAVE_FILE_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val save = pendingSave ?: return
        pendingSave = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            save.result.success(false)
            return
        }
        thread {
            val error = runCatching { write(uri, save.bytes) }.exceptionOrNull()
            if (error != null) {
                // An incomplete file could be mistaken for a backup.
                runCatching { DocumentsContract.deleteDocument(contentResolver, uri) }
            }
            runOnUiThread {
                if (error == null) {
                    save.result.success(true)
                } else {
                    save.result.error("NOT_SAVED", error.message, null)
                }
            }
        }
    }

    private fun write(uri: Uri, bytes: ByteArray) {
        val stream = contentResolver.openOutputStream(uri) ?: throw IOException("No output stream")
        stream.use { it.write(bytes) }
    }

    private companion object {
        const val SAVE_FILE_REQUEST = 7301

        /** The action that flutter_local_notifications gives the intent of a touch. */
        const val NOTIFICATION_ACTION = "SELECT_NOTIFICATION"
    }
}
