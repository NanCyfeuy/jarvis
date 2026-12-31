package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import kotlin.concurrent.thread

/**
 * The sounds of the phone, and what Android knows about the notification channels of the app.
 *
 * Android plays the sound of a channel only when the app itself may read it, and takes the default
 * otherwise. It then gives the reader of the notification access by itself. So a sound that
 * [isPlayable] finds readable needs no other permission.
 */
class NotificationSounds(private val activity: Activity, messenger: BinaryMessenger) {
    private var pendingPick: MethodChannel.Result? = null
    private var playing: Ringtone? = null

    /** Whether the user is choosing a sound. */
    val isWaiting get() = pendingPick != null

    init {
        MethodChannel(messenger, "jarvis/notification_sounds")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> pick(call.arguments as String?, result)
                    "isPlayable" -> answer(result) { isPlayable(Uri.parse(call.arguments as String)) }
                    "play" -> {
                        play(uriOf(call.arguments as String))
                        result.success(null)
                    }
                    "stop" -> {
                        stop()
                        result.success(null)
                    }
                    "busyChannels" -> answer(result, ::busyChannels)
                    "openChannel" -> result.success(openChannel(call.arguments as String))
                    else -> result.notImplemented()
                }
            }
    }

    private fun answer(result: MethodChannel.Result, work: () -> Any?) {
        thread {
            val answer = runCatching(work)
            activity.runOnUiThread {
                answer.fold(result::success) { result.error("FAILED", it.message, null) }
            }
        }
    }

    private fun pick(selected: String?, result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "A sound is being chosen", null)
            return
        }
        stop()
        val types = RingtoneManager.TYPE_NOTIFICATION or RingtoneManager.TYPE_ALARM
        val intent = Intent(RingtoneManager.ACTION_RINGTONE_PICKER)
            .putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, types)
            .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, false)
            .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
        selected?.let {
            intent.putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, Uri.parse(it))
        }
        pendingPick = result
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (error: ActivityNotFoundException) {
            pendingPick = null
            result.error("NO_SOUND_PICKER", error.message, null)
        }
    }

    /** True when the result belongs to this class. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) {
            return false
        }
        val result = pendingPick ?: return true
        pendingPick = null
        @Suppress("DEPRECATION")
        val uri = data?.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        answer(result) {
            val title = runCatching {
                RingtoneManager.getRingtone(activity, uri).getTitle(activity)
            }.getOrNull()
            mapOf("uri" to uri.toString(), "title" to title.orEmpty())
        }
        return true
    }

    /** Fails when that is not known, as while the storage of the phone is not ready. */
    private fun isPlayable(uri: Uri): Boolean = try {
        activity.contentResolver.openAssetFileDescriptor(uri, "r").use { it != null }
    } catch (_: FileNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    private fun uriOf(sound: String): Uri = when {
        ':' in sound -> Uri.parse(sound)
        sound == "default" -> RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        else -> Uri.parse("android.resource://${activity.packageName}/raw/sound_$sound")
    }

    private fun play(uri: Uri) {
        stop()
        runCatching {
            playing = RingtoneManager.getRingtone(activity, uri)?.apply {
                audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                play()
            }
        }
    }

    fun stop() {
        runCatching { playing?.stop() }
        playing = null
    }

    private fun busyChannels(): Map<String, List<String>> {
        val shown = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.getSystemService(NotificationManager::class.java).activeNotifications
                .mapNotNull { it.notification.channelId }
        } else {
            emptyList()
        }
        return mapOf("planned" to AlarmGuard.channels(activity).toList(), "shown" to shown)
    }

    private fun openChannel(id: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        val intent = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, id)
        return runCatching { activity.startActivity(intent) }.isSuccess
    }

    private companion object {
        const val PICK_REQUEST = 7303
    }
}
