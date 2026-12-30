package app.laicuiba

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Saves a backup bundle through Android's system document picker (SAF).
 *
 * `file_selector_android` ships no getSavePath implementation, so the shared
 * getSaveLocation() call throws UnimplementedError on Android. This channel
 * opens ACTION_CREATE_DOCUMENT and streams the bytes into the chosen Uri,
 * which works across internal storage, SD cards and cloud providers without
 * requesting any storage permission.
 */
object BackupExport {
    const val CHANNEL = "app.laicuiba/backup_export"
    const val REQUEST_CODE = 4713
    private const val ERR_BAD_ARGUMENT = "BAD_ARGUMENT"
    private const val ERR_BUSY = "BUSY"
    private const val ERR_NO_PICKER = "NO_PICKER"
    private const val ERR_NO_ACTIVITY = "NO_ACTIVITY"
    private const val ERR_WRITE = "WRITE_FAILED"

    private class PendingSave(
        val resolver: ContentResolver,
        val bytes: ByteArray,
        val fileName: String,
        val result: MethodChannel.Result,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private var pending: PendingSave? = null

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        // A new engine means the previous Dart side is gone: release any
        // request whose result can no longer be delivered instead of leaving
        // every later export stuck on ERR_BUSY.
        cancelStalePending()
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveBytes" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val fileName = call.argument<String>("fileName")
                    if (bytes == null || fileName.isNullOrBlank()) {
                        result.error(ERR_BAD_ARGUMENT, "Missing backup bytes or file name", null)
                        return@setMethodCallHandler
                    }
                    if (pending != null) {
                        result.error(ERR_BUSY, "Another backup export is in progress", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/json"
                        putExtra(Intent.EXTRA_TITLE, fileName)
                    }
                    try {
                        pending = PendingSave(activity.contentResolver, bytes, fileName, result)
                        activity.startActivityForResult(intent, REQUEST_CODE)
                    } catch (e: ActivityNotFoundException) {
                        pending = null
                        result.error(ERR_NO_PICKER, "No system document picker is available", null)
                    } catch (e: Throwable) {
                        pending = null
                        result.error(ERR_NO_ACTIVITY, e.message ?: "Cannot open document picker", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Returns true when [requestCode] belongs to this channel. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val job = pending ?: return true
        pending = null
        val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            job.result.success(null)
            return true
        }
        // The target can be a cloud provider, where opening and writing the
        // stream takes seconds; keep it off the UI thread so a large backup
        // cannot jank the app or trigger an ANR.
        Thread({
            try {
                val resolver = job.resolver
                resolver.openOutputStream(uri)?.use { out ->
                    out.write(job.bytes)
                    out.flush()
                } ?: throw IllegalStateException("Cannot open the selected document")
                val name = displayName(resolver, uri) ?: job.fileName
                reply {
                    job.result.success(
                        mapOf(
                            "name" to name,
                            "uri" to uri.toString(),
                            "bytes" to job.bytes.size,
                        ),
                    )
                }
            } catch (e: Throwable) {
                // ACTION_CREATE_DOCUMENT already created the document, so a
                // failed write would otherwise leave an empty file behind.
                try {
                    DocumentsContract.deleteDocument(job.resolver, uri)
                } catch (_: Throwable) {
                    // Best effort: not every provider exposes document delete.
                }
                reply {
                    job.result.error(ERR_WRITE, e.message ?: "Failed to write backup", null)
                }
            }
        }, "lcb-backup-export").start()
        return true
    }

    /**
     * Answers a request left over from a previous engine with "cancelled" so
     * a Dart caller awaiting it is never stranded and the channel is reusable.
     */
    private fun cancelStalePending() {
        val job = pending ?: return
        pending = null
        try {
            job.result.success(null)
        } catch (_: Throwable) {
            // The previous engine may already be detached; nothing to notify.
        }
    }

    /** Replies on the UI thread, tolerating an engine that went away meanwhile. */
    private fun reply(work: () -> Unit) {
        mainHandler.post {
            try {
                work()
            } catch (_: Throwable) {
                // The Dart side is gone; there is nobody left to receive it.
            }
        }
    }

    private fun displayName(resolver: ContentResolver, uri: Uri): String? =
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (_: Throwable) {
            null
        }
}
