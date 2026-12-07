package app.laicuiba

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hands a downloaded release APK to the system installer.
 *
 * Only the trigger lives here: the system package installer owns the actual
 * install UI and result. On Android 8+ a sideloaded APK additionally needs
 * "install unknown apps" consent; we report that as a distinct error code so
 * the Dart side can point the user at Settings instead of claiming failure.
 *
 * API 24+ forbids exposing a `file://` URI across apps, so the APK path is
 * converted to a FileProvider `content://` URI with a read grant.
 */
object ApkInstaller {
    const val CHANNEL = "app.laicuiba/installer"
    private const val ERR_BAD_PATH = "BAD_PATH"
    private const val ERR_NEED_PERMISSION = "NEED_INSTALL_PERMISSION"
    private const val ERR_INSTALL = "INSTALL_FAILED"

    fun attach(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "downloadDir" -> result.success(downloadDir(context))
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error(ERR_BAD_PATH, "No APK path supplied", null)
                        return@setMethodCallHandler
                    }
                    try {
                        install(context, path)
                        result.success(true)
                    } catch (e: InstallConsentException) {
                        result.error(ERR_NEED_PERMISSION, e.message, null)
                    } catch (e: Throwable) {
                        result.error(ERR_INSTALL, e.message ?: "Install failed", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** App-owned external directory; no storage permission required. */
    private fun downloadDir(context: Context): String {
        val dir = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: context.filesDir
        dir.mkdirs()
        return dir.absolutePath
    }

    private class InstallConsentException : Exception("需要允许安装未知应用")

    private fun install(context: Context, path: String) {
        val apk = File(path)
        if (!apk.exists()) throw IllegalArgumentException("APK 文件不存在：$path")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !context.packageManager.canRequestPackageInstalls()
        ) {
            throw InstallConsentException()
        }

        val uri: Uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            apk,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }
}
