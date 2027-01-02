package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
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
    private var phoneCalendar: PhoneCalendar? = null
    private var homeWidgets: HomeWidgetsChannel? = null
    private var notificationSounds: NotificationSounds? = null
    private var share: ShareChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        FlutterWindows.prepareEngines(this)
        // Android builds an app that it closed again with the intent of its first start. A
        // notification that was touched then has been opened already. One that is touched now
        // comes later, as a new intent.
        if (savedInstanceState != null && intent.action == NOTIFICATION_ACTION) {
            intent = Intent(intent).setAction(Intent.ACTION_MAIN)
        }
        super.onCreate(savedInstanceState)
        AppTasks.keepOnly(this)
        if (savedInstanceState == null) {
            HomeWidgetsChannel.readPage(intent)
            ShareReader.take(this, intent) { share?.announce() }
        }
    }

    override fun getCachedEngineGroupId() = FlutterWindows.ENGINE_GROUP

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        HomeShortcut.listen(this, flutterEngine.dartExecutor.binaryMessenger)
        quickVoice = QuickVoice(this, flutterEngine.dartExecutor.binaryMessenger)
        share = ShareChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        backupFolder = BackupFolder(this, flutterEngine.dartExecutor.binaryMessenger)
        // Only here, so that the voice panel never writes the calendar.
        phoneCalendar = PhoneCalendar(this, flutterEngine.dartExecutor.binaryMessenger)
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
        FlutterWindows.listen(this, flutterEngine.dartExecutor.binaryMessenger) { call, result ->
            when (call.method) {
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
        ShareReader.take(this, intent) { share?.announce() }
        HomeWidgetsChannel.readPage(intent)
    }

    override fun onStart() {
        super.onStart()
        isInSight = true
    }

    /** Home screens may move the icon or close the app when it changes, so not while it is used. */
    override fun onStop() {
        super.onStop()
        isInSight = false
        notificationSounds?.stop()
        val isWaiting = pendingSave != null || backupFolder?.isWaiting == true ||
            notificationSounds?.isWaiting == true
        if (!isChangingConfigurations && !isWaiting) {
            runCatching { LauncherIcon.apply(applicationContext) }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        homeWidgets?.close()
        quickVoice?.close()
        phoneCalendar?.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        if (phoneCalendar?.onRequestPermissionsResult(requestCode) != true) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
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
            notificationSounds?.onActivityResult(requestCode, resultCode, data) == true ||
            phoneCalendar?.onActivityResult(requestCode, resultCode) == true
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

    companion object {
        private const val SAVE_FILE_REQUEST = 7301

        /** The action that flutter_local_notifications gives the intent of a touch. */
        private const val NOTIFICATION_ACTION = "SELECT_NOTIFICATION"

        /** Whether the app can be seen, so that no panel has to stand over it. */
        var isInSight = false
            private set
    }
}
