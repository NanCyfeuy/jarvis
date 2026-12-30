package io.github.nancyfeuy.jarvis

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.IOException
import kotlin.concurrent.thread

/**
 * Files in a folder that the user chose once. Android remembers the choice, also after a restart
 * of the phone, and asks for no permission.
 */
class BackupFolder(private val activity: Activity, messenger: BinaryMessenger) {
    private class Gone : Exception("The folder is gone or no longer allowed")

    private val resolver: ContentResolver get() = activity.contentResolver
    private var pendingPick: MethodChannel.Result? = null

    /** Whether the user is choosing a folder. */
    val isWaiting get() = pendingPick != null

    init {
        MethodChannel(messenger, "jarvis/backup_folder").setMethodCallHandler { call, result ->
            fun folder() = Uri.parse(call.argument<String>("folder")!!)
            fun name() = call.argument<String>("name")!!
            when (call.method) {
                "pick" -> pick(result)
                "list" -> answer(result, folder()) { children(it).keys.toList() }
                "read" -> answer(result, folder()) { read(it, name()) }
                "write" -> {
                    val bytes = call.argument<ByteArray>("bytes")!!
                    answer(result, folder()) { write(it, name(), bytes) }
                }
                "delete" -> answer(result, folder()) { tree ->
                    children(tree)[name()]?.let { DocumentsContract.deleteDocument(resolver, it) }
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "A folder is being chosen", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            ACCESS or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            intent.putExtra(
                DocumentsContract.EXTRA_INITIAL_URI,
                DocumentsContract.buildDocumentUri(STORAGE, "primary:Documents"),
            )
        }
        pendingPick = result
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (error: ActivityNotFoundException) {
            pendingPick = null
            result.error("NO_FILE_PICKER", error.message, null)
        }
    }

    /** True when the result belongs to this class. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) {
            return false
        }
        val result = pendingPick ?: return true
        pendingPick = null
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            result.success(null)
            return true
        }
        try {
            resolver.takePersistableUriPermission(tree, ACCESS)
            for (old in resolver.persistedUriPermissions) {
                if (old.uri != tree) {
                    resolver.releasePersistableUriPermission(old.uri, ACCESS)
                }
            }
            result.success(mapOf("folder" to tree.toString(), "name" to nameOf(tree)))
        } catch (error: SecurityException) {
            result.error("NO_FOLDER", error.message, null)
        }
        return true
    }

    /** Such as `Documents/JARVIS`, or only the last part for storage that is not on the phone. */
    private fun nameOf(tree: Uri): String {
        val id = DocumentsContract.getTreeDocumentId(tree)
        val path = id.substringAfter(':', "")
        if (tree.authority == STORAGE && path.isNotEmpty()) {
            return path
        }
        return runCatching { queryName(directory(tree)) }.getOrNull() ?: id
    }

    private fun answer(result: MethodChannel.Result, tree: Uri, work: (Uri) -> Any?) {
        thread {
            val outcome = runCatching {
                if (!isUsable(tree)) {
                    throw Gone()
                }
                work(tree)
            }
            activity.runOnUiThread {
                outcome.fold(result::success) { error ->
                    result.error(
                        if (error is Gone) "NO_FOLDER" else "FAILED",
                        error.message,
                        null,
                    )
                }
            }
        }
    }

    private fun isUsable(tree: Uri): Boolean =
        resolver.persistedUriPermissions.any { it.uri == tree && it.isWritePermission } &&
            runCatching { queryName(directory(tree)) }.getOrNull() != null

    private fun directory(tree: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun queryName(document: Uri): String? =
        resolver.query(document, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }

    private fun children(tree: Uri): Map<String, Uri> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree,
            DocumentsContract.getTreeDocumentId(tree),
        )
        val columns = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_DOCUMENT_ID)
        val found = mutableMapOf<String, Uri>()
        val rows = resolver.query(children, columns, null, null, null)
            ?: throw IOException("The folder does not answer")
        rows.use {
            while (it.moveToNext()) {
                val name = it.getString(0) ?: continue
                found[name] = DocumentsContract.buildDocumentUriUsingTree(tree, it.getString(1))
            }
        }
        return found
    }

    private fun read(tree: Uri, name: String): ByteArray {
        val document = children(tree)[name] ?: throw FileNotFoundException(name)
        val stream = resolver.openInputStream(document) ?: throw IOException("No input stream")
        return stream.use { it.readBytes() }
    }

    /** Answers with the name of the new file, which the storage may have changed. */
    private fun write(tree: Uri, name: String, bytes: ByteArray): String {
        val document = DocumentsContract.createDocument(
            resolver,
            directory(tree),
            "application/octet-stream",
            name,
        ) ?: throw IOException("The file was not created")
        try {
            val stream = resolver.openOutputStream(document)
                ?: throw IOException("No output stream")
            stream.use { it.write(bytes) }
        } catch (error: Exception) {
            // An incomplete file could be mistaken for a backup.
            runCatching { DocumentsContract.deleteDocument(resolver, document) }
            throw error
        }
        return queryName(document) ?: name
    }

    private companion object {
        const val PICK_REQUEST = 7302
        const val STORAGE = "com.android.externalstorage.documents"
        const val ACCESS =
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    }
}
