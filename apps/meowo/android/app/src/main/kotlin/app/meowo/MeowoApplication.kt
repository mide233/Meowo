package app.meowo

import android.app.Application
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/// Owns the single FlutterEngine (and therefore the single Dart isolate and
/// native workspace handle/flock) for this app process.
///
/// FlutterActivity is destroyed when the user backs out of the library, but
/// the engine must survive so a same-process relaunch reattaches to the same
/// writable workspace instead of opening a second handle and falling into
/// read-only mode. A real second process still contends on the native flock.
class MeowoApplication : Application() {
    private var cachedFlutterEngine: FlutterEngine? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pickedCleanupRunning = AtomicBoolean(false)
    @Volatile
    private var activeActivityOwnerToken: Long = 0L

    @Synchronized
    fun claimActivityOwner(): Long {
        activeActivityOwnerToken += 1L
        return activeActivityOwnerToken
    }

    fun isCurrentActivityOwner(token: Long): Boolean = activeActivityOwnerToken == token

    /// Process-scoped background executor for SAF/temp cleanup that must
    /// survive Activity destruction (e.g. deleting an orphan SAF export URI
    /// after MainActivity.onDestroy).
    val backgroundCleanupExecutor: ExecutorService = Executors.newFixedThreadPool(2)

    @Synchronized
    fun getOrCreateFlutterEngine(): FlutterEngine {
        cachedFlutterEngine?.let { return it }
        // FlutterEngine(context) registers the generated plugins automatically.
        // Dart is started by the first FlutterActivity attach (the host-provided
        // engine is not marked as a cachedEngineId, so the delegate runs main()).
        val engine = FlutterEngine(this)
        cachedFlutterEngine = engine
        return engine
    }

    fun deleteSafDocumentBlocking(uri: Uri): Boolean {
        try {
            if (DocumentsContract.isDocumentUri(this, uri)) {
                if (DocumentsContract.deleteDocument(contentResolver, uri)) return true
            }
        } catch (_: Exception) {
        }
        return try {
            contentResolver.delete(uri, null, null) > 0
        } catch (_: Exception) {
            false
        }
    }

    /// Installs a detached Application-scoped MethodChannel handler when
    /// MainActivity is destroyed so the Activity is never leaked and post-destroy
    /// orphan SAF cleanup (`deleteDocument` / `cancelCopy`) still succeeds.
    fun installDetachedFilesChannelHandler(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "deleteDocument" -> {
                    val uriText = call.argument<String>("uri")
                    if (uriText.isNullOrEmpty()) {
                        result.error("invalid_argument", "Missing uri.", null)
                        return@setMethodCallHandler
                    }
                    val uri = Uri.parse(uriText)
                    try {
                        backgroundCleanupExecutor.execute {
                            val deleted = deleteSafDocumentBlocking(uri)
                            mainHandler.post {
                                try {
                                    result.success(deleted)
                                } catch (_: Exception) {
                                }
                            }
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "cancelCopy" -> result.success(true)
                else -> result.error(
                    "activity_destroyed",
                    "Activity is no longer available.",
                    null,
                )
            }
        }
    }

    /// Best-effort bounded cleanup of stale (>24h) `meowo-picked-*` import
    /// cache directories left behind by crashes or OOM kills.
    fun schedulePickedCacheCleanup() {
        if (!pickedCleanupRunning.compareAndSet(false, true)) return
        try {
            backgroundCleanupExecutor.execute {
                try {
                    val pickedRoot = File(cacheDir, "meowo-picked")
                    if (!pickedRoot.isDirectory) return@execute
                    val cutoff = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
                    val entries = pickedRoot.listFiles() ?: return@execute
                    var scanned = 0
                    var deleted = 0
                    for (entry in entries) {
                        if (scanned >= 128 || deleted >= 32) break
                        scanned++
                        if (java.nio.file.Files.isSymbolicLink(entry.toPath())) continue
                        if (!entry.isDirectory || !entry.name.startsWith("meowo-picked-")) continue
                        if (entry.lastModified() in 1L..cutoff) {
                            if (entry.deleteRecursively()) deleted++
                        }
                    }
                } catch (_: Exception) {
                } finally {
                    pickedCleanupRunning.set(false)
                }
            }
        } catch (_: Exception) {
            pickedCleanupRunning.set(false)
        }
    }
}
