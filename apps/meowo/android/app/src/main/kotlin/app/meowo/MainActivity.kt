package app.meowo

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

/// Small platform bridge for files that must leave the app sandbox:
/// - Storage Access Framework "create document" for exports (PDF/PNG/.meowo)
/// - copy a produced temp file into the user-chosen content URI
/// - open an extracted attachment through a FileProvider content URI
class MainActivity : FlutterActivity() {
    private val channelName = "app.meowo/files"
    private var pendingCreateResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "createDocument" -> createDocument(call.argument("name"), call.argument("mime"), result)
                    "copyFileToUri" -> copyFileToUri(call.argument("uri"), call.argument("path"), result)
                    "openFile" -> openFile(call.argument("path"), call.argument("mime"), result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun createDocument(name: String?, mime: String?, result: MethodChannel.Result) {
        if (pendingCreateResult != null) {
            result.error("busy", "Another save dialog is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime ?: "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, name ?: "export")
        }
        pendingCreateResult = result
        try {
            startActivityForResult(intent, REQUEST_CREATE_DOCUMENT)
        } catch (error: Exception) {
            pendingCreateResult = null
            result.error("create_failed", error.message, null)
        }
    }

    private fun copyFileToUri(uriText: String?, path: String?, result: MethodChannel.Result) {
        if (uriText.isNullOrEmpty() || path.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing uri or path.", null)
            return
        }
        try {
            val uri = Uri.parse(uriText)
            val output = contentResolver.openOutputStream(uri, "wt")
                ?: throw IllegalStateException("Unable to open destination.")
            output.use { out ->
                FileInputStream(File(path)).use { input ->
                    val buffer = ByteArray(1024 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        out.write(buffer, 0, read)
                    }
                }
            }
            result.success(true)
        } catch (error: Exception) {
            result.error("copy_failed", error.message, null)
        }
    }

    private fun openFile(path: String?, mime: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing file path.", null)
            return
        }
        try {
            val file = File(path)
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this,
                "${applicationContext.packageName}.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime ?: "application/octet-stream")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, file.name))
            result.success(true)
        } catch (error: Exception) {
            result.error("open_failed", error.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CREATE_DOCUMENT) return
        val pending = pendingCreateResult ?: return
        pendingCreateResult = null
        if (resultCode == Activity.RESULT_OK) {
            pending.success(data?.data?.toString())
        } else {
            pending.success(null)
        }
    }

    companion object {
        private const val REQUEST_CREATE_DOCUMENT = 4201
    }
}
