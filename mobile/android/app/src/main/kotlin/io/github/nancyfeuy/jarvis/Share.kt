package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread
import kotlin.math.max
import kotlin.math.min

/**
 * "Share" in other apps leads here, and on to the app with the right to read what came. A task of
 * its own would be a second entry of the app, and the app itself would open a second time inside
 * the other app.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val isOld = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        val app = packageManager.getLaunchIntentForPackage(packageName)
        if (!isOld && app != null) {
            app.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            app.putExtra(ShareReader.SHARED, intent)
            // The right to read goes on only with the addresses named here.
            val uris = ShareReader.uris(this, intent)
            val granting = Intent(app)
            if (uris.isNotEmpty()) {
                val clip = ClipData.newRawUri("", uris.first())
                uris.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
                granting.clipData = clip
                granting.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            // Refused for an address that this app may not read itself.
            runCatching { startActivity(granting) }.onFailure { startActivity(app) }
        }
        finish()
    }
}

/** Reads what was shared, at once, as the right to read it does not last. */
class ShareReader private constructor(private val context: Context) {
    private fun problem(code: String): Map<String, Any?> = mapOf("problem" to code)

    private fun read(intent: Intent): Map<String, Any?> {
        val type = intent.type.orEmpty()
        if (type.startsWith("image/")) {
            return readImages(intent)
        }
        if (type != "text/plain") {
            return problem("type")
        }
        var text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        if (text == null) {
            // Some apps share a text file and no text.
            val uri = uris(context, intent).firstOrNull() ?: return problem("empty")
            text = String(bytesOf(uri, MOST_TEXT * 4) ?: return problem("size"))
        }
        if (text.length > MOST_TEXT) {
            return problem("size")
        }
        val title = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.take(MOST_TITLE)
        if (text.isBlank() && title.isNullOrBlank()) {
            return problem("empty")
        }
        return mapOf("text" to text, "title" to title)
    }

    private fun readImages(intent: Intent): Map<String, Any?> {
        val all = uris(context, intent)
        val images = mutableListOf<ByteArray>()
        var failure: String? = null
        for (uri in all.take(MOST_IMAGES)) {
            val bytes = runCatching { bytesOf(uri, MOST_FILE) }
            val image = bytes.getOrNull()?.let {
                runCatching { SharedImage.scale(it, SIDE, QUALITY) }.getOrNull()
            }
            when {
                image != null -> images.add(image)
                bytes.isSuccess && bytes.getOrNull() == null -> failure = "size"
                else -> failure = "type"
            }
        }
        return mapOf(
            "images" to images,
            "problem" to (failure ?: if (images.isEmpty()) "empty" else null),
            "dropped" to (all.size > MOST_IMAGES),
        )
    }

    /** Null when the file is larger than [most]. */
    private fun bytesOf(uri: Uri, most: Int): ByteArray? {
        val stream = context.contentResolver.openInputStream(uri) ?: error("No input stream")
        stream.use { input ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) {
                    return out.toByteArray()
                }
                if (out.size() + count > most) {
                    return null
                }
                out.write(buffer, 0, count)
            }
        }
    }

    companion object {
        /** The extra of the app's intent that holds the intent of the other app. */
        const val SHARED = "io.github.nancyfeuy.jarvis.SHARED"

        /**
         * Only what another app hands over through Android. A file path, or an address of this app,
         * could make it show its own private files.
         */
        fun uris(context: Context, intent: Intent): List<Uri> {
            @Suppress("DEPRECATION")
            val found = if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            } else {
                listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            }
            return found.filter {
                it.scheme == "content" && it.authority?.contains(context.packageName) == false
            }
        }

        /** Reads what [intent] of the app carries, once, and then calls [onRead]. */
        fun take(activity: Activity, intent: Intent, onRead: () -> Unit) {
            @Suppress("DEPRECATION")
            val shared = intent.getParcelableExtra<Intent>(SHARED) ?: return
            intent.removeExtra(SHARED)
            if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) {
                return
            }
            thread {
                val read = runCatching { ShareReader(activity.applicationContext).read(shared) }
                    .getOrNull() ?: mapOf("problem" to "type")
                activity.runOnUiThread {
                    ShareChannel.waiting = read
                    onRead()
                }
            }
        }

        private const val MOST_IMAGES = 5
        private const val MOST_FILE = 20 * 1024 * 1024
        private const val MOST_TEXT = 20000
        private const val MOST_TITLE = 255

        /** As the photo picker of the chat scales. */
        private const val SIDE = 1600
        private const val QUALITY = 85
    }
}

/** Makes a picture small and upright, in memory: nothing is written to a file. */
object SharedImage {
    /** A JPEG with no side over [side], or null when [bytes] are no picture. */
    fun scale(bytes: ByteArray, side: Int, quality: Int): ByteArray? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        val longest = max(options.outWidth, options.outHeight)
        if (longest <= 0) {
            return null
        }
        options.inSampleSize = 1
        while (longest / (options.inSampleSize * 2) >= side) {
            options.inSampleSize *= 2
        }
        options.inJustDecodeBounds = false
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        val factor = min(1f, side.toFloat() / max(decoded.width, decoded.height))
        val matrix = Matrix().apply { setScale(factor, factor) }
        turn(bytes, matrix)
        val bounds = RectF(0f, 0f, decoded.width.toFloat(), decoded.height.toFloat())
        matrix.mapRect(bounds)
        matrix.postTranslate(-bounds.left, -bounds.top)
        val result = Bitmap.createBitmap(
            max(1, Math.round(bounds.width())),
            max(1, Math.round(bounds.height())),
            Bitmap.Config.ARGB_8888,
        )
        val canvas = Canvas(result)
        // A JPEG has no see-through parts.
        canvas.drawColor(Color.WHITE)
        canvas.drawBitmap(decoded, matrix, Paint(Paint.FILTER_BITMAP_FLAG))
        decoded.recycle()
        val out = ByteArrayOutputStream()
        result.compress(Bitmap.CompressFormat.JPEG, quality, out)
        result.recycle()
        return out.toByteArray()
    }

    /** What a camera notes beside the picture about how it was held. */
    private fun turn(bytes: ByteArray, matrix: Matrix) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            return
        }
        val orientation = runCatching {
            ExifInterface(ByteArrayInputStream(bytes))
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(-90f)
        }
    }
}

/** Hands what was shared to the app, which asks for it when it is ready. */
class ShareChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "jarvis/share")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    result.success(waiting)
                    waiting = null
                }
                "shrink" -> {
                    val bytes = call.argument<ByteArray>("bytes")!!
                    val side = call.argument<Int>("side")!!
                    val quality = call.argument<Int>("quality")!!
                    thread {
                        val small =
                            runCatching { SharedImage.scale(bytes, side, quality) }.getOrNull()
                        activity.runOnUiThread { result.success(small) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun announce() {
        if (waiting != null) {
            channel.invokeMethod("arrived", null)
        }
    }

    companion object {
        /** Only in memory, so it is gone when Android ends the app before it was taken. */
        var waiting: Map<String, Any?>? = null
    }
}
