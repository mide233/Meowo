package app.meowo

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.WindowManager
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.FutureTask
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

/// Small platform bridge for files that must leave the app sandbox:
/// - Storage Access Framework "create document" for exports (PDF/PNG/.meowo)
/// - copy a produced temp file into the user-chosen content URI (background thread)
/// - delete a SAF document when an export is cancelled/fails
/// - Storage Access Framework "open document" for imports/attachments, streamed to cache
/// - open an extracted attachment through a FileProvider content URI
class MainActivity : FlutterActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor: ExecutorService = Executors.newFixedThreadPool(4)
    private val clipboardLock = Any()
    private val activeCopyUris: MutableSet<String> = ConcurrentHashMap.newKeySet()
    private val activeCopyFutures: MutableMap<String, Future<*>> = ConcurrentHashMap()
    private val cancelledCopyUris: MutableSet<String> = ConcurrentHashMap.newKeySet()
    private val stagedCleanupInFlight = AtomicBoolean(false)
    private var filesChannel: MethodChannel? = null
    private val audioBridge: AudioNoteBridge by lazy { AudioNoteBridge(this) }

    private var pendingCreateResult: MethodChannel.Result? = null
    private var pendingOpenResult: MethodChannel.Result? = null
    private var pendingOpenMultipleResult: MethodChannel.Result? = null
    private val pendingAsyncResults: MutableSet<MethodChannel.Result> = mutableSetOf()
    private var engineOwnerToken: Long = 0L

    override fun provideFlutterEngine(context: Context): FlutterEngine {
        return (application as MeowoApplication).getOrCreateFlutterEngine()
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun shouldRestoreAndSaveState(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureEdgeToEdge()
        scheduleStagedCleanup()
        (application as? MeowoApplication)?.schedulePickedCacheCleanup()
    }

    private fun configureEdgeToEdge() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        engineOwnerToken = (application as? MeowoApplication)?.claimActivityOwner() ?: 0L
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        filesChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "createDocument" -> createDocument(
                        call.argument<String>("name"),
                        call.argument<String>("mime"),
                        result,
                    )
                    "openDocument" -> openDocument(
                        call.argument<List<*>>("mimeTypes")?.mapNotNull { it as? String },
                        call.argument<List<*>>("extensions")?.mapNotNull { it as? String },
                        result,
                    )
                    "openDocuments" -> openDocuments(
                        call.argument<List<*>>("mimeTypes")?.mapNotNull { it as? String },
                        call.argument<List<*>>("extensions")?.mapNotNull { it as? String },
                        result,
                    )
                    "copyFileToUri" -> copyFileToUri(
                        call.argument<String>("uri"),
                        call.argument<String>("path"),
                        result,
                    )
                    "deleteDocument" -> deleteDocument(call.argument<String>("uri"), result)
                    "cancelCopy" -> cancelCopy(call.argument<String>("uri"), result)
                    "openFile" -> openFile(
                        call.argument<String>("path"),
                        call.argument<String>("mime"),
                        result,
                    )
                    "openUrl" -> openUrl(
                        call.argument<String>("url"),
                        result,
                    )
                    "copyImageToClipboard" -> copyImageToClipboard(
                        call.argument<String>("path"),
                        result,
                    )
                    "getDynamicPalette" -> getDynamicPalette(result)
                    else -> result.notImplemented()
                }
            }
        audioBridge.attach(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (audioBridge.onRequestPermissionsResult(requestCode, grantResults)) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun getDynamicPalette(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            result.success(null)
            return
        }
        try {
            val palette = hashMapOf<String, Int>(
                "accent1" to getColor(android.R.color.system_accent1_500),
                "accent2" to getColor(android.R.color.system_accent2_500),
                "accent3" to getColor(android.R.color.system_accent3_500),
                "lightPrimary" to getColor(android.R.color.system_accent1_600),
                "darkPrimary" to getColor(android.R.color.system_accent1_200),
            )
            result.success(palette)
        } catch (_: Exception) {
            result.success(null)
        }
    }

    override fun onDestroy() {
        val create = pendingCreateResult
        pendingCreateResult = null
        if (create != null) {
            try {
                create.error("activity_destroyed", "Activity was destroyed before the picker returned.", null)
            } catch (_: Exception) {
            }
        }
        val open = pendingOpenResult
        pendingOpenResult = null
        if (open != null) {
            try {
                open.error("activity_destroyed", "Activity was destroyed before the document was ready.", null)
            } catch (_: Exception) {
            }
        }
        val openMultiple = pendingOpenMultipleResult
        pendingOpenMultipleResult = null
        if (openMultiple != null) {
            try {
                openMultiple.error("activity_destroyed", "Activity was destroyed before the documents were ready.", null)
            } catch (_: Exception) {
            }
        }
        // With the Application-owned FlutterEngine the Dart isolate survives
        // Activity destruction, so background callers must receive a terminal
        // result instead of a dropped callback that would leave their Future
        // pending forever.
        val async = pendingAsyncResults.toList()
        pendingAsyncResults.clear()
        for (pending in async) {
            try {
                pending.error(
                    "activity_destroyed",
                    "Activity was destroyed before the operation completed.",
                    null,
                )
            } catch (_: Exception) {
            }
        }
        activeCopyUris.clear()
        for (future in activeCopyFutures.values) {
            future.cancel(true)
        }
        val app = application as? MeowoApplication
        val ownsEngineChannels = app == null || app.isCurrentActivityOwner(engineOwnerToken)
        if (ownsEngineChannels) {
            audioBridge.dispose()
        } else {
            audioBridge.dispose(clearChannel = false)
        }
        activeCopyFutures.clear()
        cancelledCopyUris.clear()
        // Detach this Activity from the process-wide FlutterEngine MethodChannel
        // and hand off orphan SAF cleanup to MeowoApplication only if a newer
        // MainActivity has not already rebound the shared engine channels.
        val channel = filesChannel
        filesChannel = null
        if (channel != null && ownsEngineChannels) {
            app?.installDetachedFilesChannelHandler(channel)
                ?: channel.setMethodCallHandler(null)
        }
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun runBackgroundCleanup(task: () -> Unit) {
        val app = application as? MeowoApplication
        val executor = app?.backgroundCleanupExecutor ?: ioExecutor
        try {
            executor.execute {
                try {
                    task()
                } catch (_: Exception) {
                }
            }
        } catch (_: RejectedExecutionException) {
        }
    }

    private fun scheduleStagedCleanup() {
        if (!stagedCleanupInFlight.compareAndSet(false, true)) return
        try {
            ioExecutor.execute {
                try {
                    cleanupStaleStagedDirs()
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                } catch (_: Exception) {
                } finally {
                    stagedCleanupInFlight.set(false)
                }
            }
        } catch (_: RejectedExecutionException) {
            stagedCleanupInFlight.set(false)
        }
    }

    private fun cleanupStaleStagedDirs() {
        if (Thread.currentThread().isInterrupted) return
        try {
            val cacheRoot = cacheDir.canonicalFile
            val rawRoot = File(cacheDir, OPEN_DIR_NAME)
            if (Files.isSymbolicLink(rawRoot.toPath())) return
            val root = rawRoot.canonicalFile
            if (root == cacheRoot || !isInside(root, cacheRoot)) return
            if (!Files.isDirectory(root.toPath(), LinkOption.NOFOLLOW_LINKS)) return
            val now = System.currentTimeMillis()
            var scanned = 0
            var deleted = 0
            try {
                Files.newDirectoryStream(root.toPath()).use { stream ->
                    for (entry in stream) {
                        if (Thread.currentThread().isInterrupted) return
                        if (scanned >= MAX_CLEANUP_ENTRIES || deleted >= MAX_CLEANUP_DELETIONS) break
                        scanned++
                        try {
                            val name = entry.fileName?.toString() ?: continue
                            if (!STAGED_DIR_REGEX.matches(name)) continue
                            if (Files.isSymbolicLink(entry)) continue
                            if (!Files.isDirectory(entry, LinkOption.NOFOLLOW_LINKS)) continue
                            val child = entry.toFile().canonicalFile
                            if (child.parentFile?.canonicalPath != root.path) continue
                            if (!isInside(child, root) || child == root) continue
                            if (openedStagedPaths.contains(child.path)) continue
                            val modified = try {
                                Files.getLastModifiedTime(entry, LinkOption.NOFOLLOW_LINKS).toMillis()
                            } catch (_: Exception) {
                                continue
                            }
                            if (modified > now) continue
                            val age = now - modified
                            if (age < 0 || age < STAGED_RETENTION_MS) continue
                            if (deleteStagedDirSafely(entry)) {
                                deleted++
                            }
                        } catch (_: Exception) {
                        }
                    }
                }
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            } catch (_: Exception) {
            }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        } catch (_: Exception) {
        }
    }

    private fun deleteStagedDirSafely(dir: Path): Boolean {
        if (Thread.currentThread().isInterrupted) return false
        var safe = true
        var visited = 0
        try {
            Files.walkFileTree(dir, object : SimpleFileVisitor<Path>() {
                override fun preVisitDirectory(directory: Path, attrs: BasicFileAttributes): FileVisitResult {
                    if (Thread.currentThread().isInterrupted) {
                        safe = false
                        return FileVisitResult.TERMINATE
                    }
                    visited++
                    if (visited > MAX_CLEANUP_ENTRIES ||
                        Files.isSymbolicLink(directory) ||
                        !Files.isDirectory(directory, LinkOption.NOFOLLOW_LINKS)) {
                        safe = false
                        return FileVisitResult.TERMINATE
                    }
                    return FileVisitResult.CONTINUE
                }

                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    if (Thread.currentThread().isInterrupted) {
                        safe = false
                        return FileVisitResult.TERMINATE
                    }
                    visited++
                    if (visited > MAX_CLEANUP_ENTRIES ||
                        Files.isSymbolicLink(file) ||
                        !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
                        safe = false
                        return FileVisitResult.TERMINATE
                    }
                    return FileVisitResult.CONTINUE
                }

                override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult {
                    safe = false
                    return FileVisitResult.TERMINATE
                }

                override fun postVisitDirectory(directory: Path, exc: IOException?): FileVisitResult {
                    if (exc != null) {
                        safe = false
                        return FileVisitResult.TERMINATE
                    }
                    return FileVisitResult.CONTINUE
                }
            })
        } catch (_: Exception) {
            safe = false
        }
        if (!safe || Thread.currentThread().isInterrupted) return false
        var deleteVisited = 0
        return try {
            Files.walkFileTree(dir, object : SimpleFileVisitor<Path>() {
                override fun preVisitDirectory(directory: Path, attrs: BasicFileAttributes): FileVisitResult {
                    deleteVisited++
                    if (deleteVisited > MAX_CLEANUP_ENTRIES ||
                        Thread.currentThread().isInterrupted) {
                        throw IOException("Staged cleanup limit reached.")
                    }
                    if (Files.isSymbolicLink(directory)) throw IOException("Unsafe staged directory.")
                    return FileVisitResult.CONTINUE
                }

                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    deleteVisited++
                    if (deleteVisited > MAX_CLEANUP_ENTRIES ||
                        Thread.currentThread().isInterrupted) {
                        throw IOException("Staged cleanup limit reached.")
                    }
                    if (Files.isSymbolicLink(file) ||
                        !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) {
                        throw IOException("Unsafe staged entry.")
                    }
                    Files.delete(file)
                    return FileVisitResult.CONTINUE
                }

                override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult {
                    throw exc
                }

                override fun postVisitDirectory(directory: Path, exc: IOException?): FileVisitResult {
                    if (exc != null) throw exc
                    if (Thread.currentThread().isInterrupted) throw IOException("Interrupted.")
                    if (Files.isSymbolicLink(directory)) throw IOException("Unsafe staged directory.")
                    Files.delete(directory)
                    return FileVisitResult.CONTINUE
                }
            })
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun cleanupStagedDirOnFailure(dir: File?) {
        if (dir == null) return
        val key = try {
            dir.canonicalPath
        } catch (_: Exception) {
            dir.absolutePath
        }
        val path = try {
            dir.toPath()
        } catch (_: Exception) {
            return
        }
        val removed = deleteStagedDirSafely(path)
        if (removed) {
            openedStagedPaths.remove(key)
        }
    }

    private fun createDocument(name: String?, mime: String?, result: MethodChannel.Result) {
        if (pendingCreateResult != null || pendingOpenResult != null || pendingOpenMultipleResult != null) {
            result.error("busy", "Another file picker is already open.", null)
            return
        }
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = normalizeMime(mime)
            putExtra(Intent.EXTRA_TITLE, name?.trim()?.takeIf { it.isNotEmpty() } ?: "export")
        }
        pendingCreateResult = result
        try {
            startActivityForResult(intent, REQUEST_CREATE_DOCUMENT)
        } catch (error: Exception) {
            pendingCreateResult = null
            result.error("create_failed", error.message, null)
        }
    }

    private fun openDocument(
        mimeTypes: List<String>?,
        extensions: List<String>?,
        result: MethodChannel.Result,
    ) {
        if (pendingCreateResult != null || pendingOpenResult != null || pendingOpenMultipleResult != null) {
            result.error("busy", "Another file picker is already open.", null)
            return
        }
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        val intent = buildOpenDocumentIntent(mimeTypes, extensions)
        pendingOpenResult = result
        try {
            startActivityForResult(intent, REQUEST_OPEN_DOCUMENT)
        } catch (error: Exception) {
            pendingOpenResult = null
            result.error("open_failed", error.message, null)
        }
    }

    private fun openDocuments(
        mimeTypes: List<String>?,
        extensions: List<String>?,
        result: MethodChannel.Result,
    ) {
        if (pendingCreateResult != null || pendingOpenResult != null || pendingOpenMultipleResult != null) {
            result.error("busy", "Another file picker is already open.", null)
            return
        }
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        val intent = buildOpenDocumentIntent(mimeTypes, extensions).apply {
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        pendingOpenMultipleResult = result
        try {
            startActivityForResult(intent, REQUEST_OPEN_DOCUMENTS)
        } catch (error: Exception) {
            pendingOpenMultipleResult = null
            result.error("open_failed", error.message, null)
        }
    }

    private fun buildOpenDocumentIntent(
        mimeTypes: List<String>?,
        extensions: List<String>?,
    ): Intent {
        val mimes = LinkedHashSet<String>()
        mimeTypes?.forEach { raw ->
            val cleaned = raw.substringBefore(';').trim().lowercase()
            if (cleaned.isNotEmpty()) mimes.add(cleaned)
        }
        extensions?.forEach { raw ->
            val ext = raw.trim().trimStart('.').lowercase()
            if (ext.isNotEmpty()) {
                mimeForExtension(ext)?.let { mimes.add(it) }
            }
        }
        return Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            when {
                mimes.isEmpty() -> type = "*/*"
                mimes.size == 1 -> type = mimes.first()
                else -> {
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, mimes.toTypedArray())
                }
            }
        }
    }

    private fun copyFileToUri(uriText: String?, path: String?, result: MethodChannel.Result) {
        if (uriText.isNullOrEmpty() || path.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing uri or path.", null)
            return
        }
        val uri = Uri.parse(uriText)
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        pendingAsyncResults.add(result)
        activeCopyUris.add(uriText)
        try {
            val task = FutureTask<Unit> {
                var cancelled = false
                try {
                    if (Thread.currentThread().isInterrupted || cancelledCopyUris.contains(uriText)) {
                        cancelled = true
                        throw IOException("Copy cancelled.")
                    }
                    val source = File(path)
                    if (!source.isFile || !source.canRead()) {
                        throw IOException("Source file is not readable.")
                    }
                    val output = contentResolver.openOutputStream(uri, "wt")
                        ?: throw IOException("Unable to open destination.")
                    output.use { out ->
                        FileInputStream(source).use { input ->
                            val buffer = ByteArray(1024 * 1024)
                            while (true) {
                                if (Thread.currentThread().isInterrupted || cancelledCopyUris.contains(uriText)) {
                                    cancelled = true
                                    throw IOException("Copy cancelled.")
                                }
                                val read = input.read(buffer)
                                if (read < 0) break
                                if (read == 0) continue
                                out.write(buffer, 0, read)
                            }
                            out.flush()
                        }
                    }
                    if (Thread.currentThread().isInterrupted || cancelledCopyUris.contains(uriText)) {
                        cancelled = true
                        throw IOException("Copy cancelled.")
                    }
                    val displayName = queryDocumentDisplayName(uri)
                    if (Thread.currentThread().isInterrupted || cancelledCopyUris.contains(uriText)) {
                        cancelled = true
                        throw IOException("Copy cancelled.")
                    }
                    mainHandler.post {
                        if (!pendingAsyncResults.remove(result)) {
                            // Activity was destroyed while copying; remove the
                            // unclaimed target off the main thread.
                            runBackgroundCleanup { deleteDocumentBlocking(uri) }
                            return@post
                        }
                        try {
                            result.success(hashMapOf<String, Any?>("displayName" to displayName))
                        } catch (_: Exception) {
                            runBackgroundCleanup { deleteDocumentBlocking(uri) }
                        }
                    }
                } catch (error: Exception) {
                    deleteDocumentBlocking(uri)
                    val code = if (cancelled || cancelledCopyUris.contains(uriText)) "cancelled" else "copy_failed"
                    val message = error.message ?: "Unable to copy file."
                    mainHandler.post {
                        if (!pendingAsyncResults.remove(result)) return@post
                        try {
                            result.error(code, message, null)
                        } catch (_: Exception) {
                        }
                    }
                } finally {
                    activeCopyFutures.remove(uriText)
                    activeCopyUris.remove(uriText)
                    cancelledCopyUris.remove(uriText)
                }
            }
            activeCopyFutures[uriText] = task
            ioExecutor.execute(task)
        } catch (_: RejectedExecutionException) {
            activeCopyFutures.remove(uriText)
            activeCopyUris.remove(uriText)
            cancelledCopyUris.remove(uriText)
            finishAsyncResult(result) {
                result.error("copy_failed", "Activity is no longer available.", null)
            }
        }
    }

    private fun deleteDocument(uriText: String?, result: MethodChannel.Result) {
        if (uriText.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing uri.", null)
            return
        }
        val uri = Uri.parse(uriText)
        val app = application as? MeowoApplication
        val executor = app?.backgroundCleanupExecutor ?: ioExecutor
        try {
            executor.execute {
                val deleted = deleteDocumentBlocking(uri)
                mainHandler.post {
                    try {
                        result.success(deleted)
                    } catch (_: Exception) {
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            result.success(false)
        }
    }

    private fun deleteDocumentBlocking(uri: Uri): Boolean {
        val app = application as? MeowoApplication
        if (app != null) return app.deleteSafDocumentBlocking(uri)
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

    private fun cancelCopy(uriText: String?, result: MethodChannel.Result) {
        if (!uriText.isNullOrBlank() && activeCopyUris.contains(uriText)) {
            // Let the queued/running copy task observe this flag and complete its
            // MethodChannel result; cancelling a queued FutureTask would skip its
            // finally block and leave the Dart Future pending forever.
            cancelledCopyUris.add(uriText)
        }
        result.success(true)
    }

    private fun openUrl(rawUrl: String?, result: MethodChannel.Result) {
        val trimmed = rawUrl?.trim()
        if (trimmed.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing URL.", null)
            return
        }
        val uri = try {
            Uri.parse(trimmed)
        } catch (error: Exception) {
            result.error("invalid_url", error.message ?: "Invalid URL.", null)
            return
        }
        val scheme = uri.scheme?.lowercase()
        if ((scheme != "http" && scheme != "https") || uri.host.isNullOrEmpty()) {
            result.error("invalid_url", "Only http/https URLs are supported.", null)
            return
        }
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("no_handler", error.message ?: "No browser installed.", null)
        } catch (error: Exception) {
            result.error("open_failed", error.message ?: "Unable to open URL.", null)
        }
    }

    private fun copyImageToClipboard(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing image path.", null)
            return
        }
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        val source = File(path)
        if (!source.isFile) {
            result.error("file_not_found", "Screenshot file not found.", null)
            return
        }
        val canonicalSource = try {
            source.canonicalFile
        } catch (error: Exception) {
            result.error("clipboard_failed", error.message ?: "Invalid image path.", null)
            return
        }
        if (!isAppPrivate(canonicalSource)) {
            result.error("invalid_argument", "Image path must be inside app storage.", null)
            return
        }
        pendingAsyncResults.add(result)
        try {
            ioExecutor.execute {
                try {
                    val staged = synchronized(clipboardLock) {
                        val clipDir = File(File(cacheDir, OPEN_DIR_NAME), "clipboard")
                        if (!clipDir.exists() && !clipDir.mkdirs()) {
                            null
                        } else {
                            // Rotate filename with UUID so Android/IM apps never serve stale cached URI content.
                            clipDir.listFiles()?.forEach { existing ->
                                if (existing.isFile && existing.name.startsWith("clip-")) {
                                    existing.delete()
                                }
                            }
                            val nextFile = File(clipDir, "clip-${UUID.randomUUID()}.png")
                            canonicalSource.copyTo(nextFile, overwrite = true)
                            nextFile
                        }
                    }
                    if (staged == null) {
                        mainHandler.post {
                            if (pendingAsyncResults.remove(result)) {
                                result.error("io_failed", "Unable to prepare clipboard cache.", null)
                            }
                        }
                        return@execute
                    }
                    mainHandler.post {
                        if (!pendingAsyncResults.remove(result)) {
                            runBackgroundCleanup { staged.delete() }
                            return@post
                        }
                        try {
                            val uri = FileProvider.getUriForFile(
                                this,
                                FILE_PROVIDER_AUTHORITY,
                                staged,
                            )
                            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            clipboard.setPrimaryClip(
                                ClipData.newUri(contentResolver, "Meowo Screenshot", uri),
                            )
                            result.success(true)
                        } catch (error: Exception) {
                            runBackgroundCleanup { staged.delete() }
                            result.error("clipboard_failed", error.message ?: "Unable to copy image.", null)
                        }
                    }
                } catch (error: Exception) {
                    mainHandler.post {
                        if (pendingAsyncResults.remove(result)) {
                            result.error("clipboard_failed", error.message ?: "Unable to copy image.", null)
                        }
                    }
                }
            }
        } catch (error: Exception) {
            if (pendingAsyncResults.remove(result)) {
                result.error("clipboard_failed", error.message ?: "Unable to copy image.", null)
            }
        }
    }

    private fun openFile(path: String?, mime: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("invalid_argument", "Missing file path.", null)
            return
        }
        if (isDestroyed || isFinishing) {
            result.error("activity_destroyed", "Activity is no longer available.", null)
            return
        }
        scheduleStagedCleanup()
        val source = File(path)
        if (!source.isFile) {
            result.error("file_not_found", "Attachment file is not readable.", null)
            return
        }
        val canonicalSource = try {
            source.canonicalFile
        } catch (error: Exception) {
            result.error("open_failed", error.message ?: "Invalid attachment path.", null)
            return
        }
        val cacheOpenRoot = try {
            File(cacheDir, OPEN_DIR_NAME).canonicalFile
        } catch (error: Exception) {
            result.error("open_failed", error.message ?: "Unable to resolve cache directory.", null)
            return
        }
        val resolvedMime = normalizeOpenMime(mime, canonicalSource.name)

        // Preferred path: the Dart side already extracted under cacheDir/meowo-open.
        if (isInside(canonicalSource, cacheOpenRoot)) {
            launchViewChooser(canonicalSource, resolvedMime, null, result)
            return
        }

        // Compatibility path: Dart's Directory.systemTemp currently maps to code_cache.
        // Stage app-private temp files into cacheDir/meowo-open in the background so the
        // minimized FileProvider root can share them.
        if (!isAppPrivate(canonicalSource)) {
            result.error("invalid_argument", "Source file is outside app-private storage.", null)
            return
        }
        pendingAsyncResults.add(result)
        try {
            ioExecutor.execute {
                var stagedDir: File? = null
                try {
                    if (!cacheOpenRoot.exists() && !cacheOpenRoot.mkdirs() && !cacheOpenRoot.isDirectory) {
                        throw IOException("Unable to create attachment cache directory.")
                    }
                    val rawDir = File(cacheOpenRoot, "staged-${UUID.randomUUID()}")
                    if (!rawDir.mkdirs()) throw IOException("Unable to create attachment cache directory.")
                    stagedDir = rawDir
                    val dir = rawDir.canonicalFile
                    if (!isInside(dir, cacheOpenRoot) || dir == cacheOpenRoot ||
                        dir.parentFile?.canonicalPath != cacheOpenRoot.path ||
                        Files.isSymbolicLink(rawDir.toPath()) ||
                        !Files.isDirectory(dir.toPath(), LinkOption.NOFOLLOW_LINKS)) {
                        throw IOException("Invalid attachment cache directory.")
                    }
                    stagedDir = dir
                    openedStagedPaths.add(dir.path)
                    val dest = File(dir, sanitizeFileName(canonicalSource.name, resolvedMime))
                    if (!dest.canonicalPath.startsWith(dir.canonicalPath + File.separator)) {
                        throw IOException("Invalid attachment file name.")
                    }
                    copyFileStream(canonicalSource, dest)
                    mainHandler.post {
                        if (!pendingAsyncResults.remove(result)) {
                            runBackgroundCleanup { cleanupStagedDirOnFailure(dir) }
                            return@post
                        }
                        if (isDestroyed || isFinishing) {
                            runBackgroundCleanup { cleanupStagedDirOnFailure(dir) }
                            try {
                                result.error("activity_destroyed", "Activity is no longer available.", null)
                            } catch (_: Exception) {
                            }
                            return@post
                        }
                        launchViewChooser(dest, resolvedMime, dir, result)
                    }
                } catch (error: Exception) {
                    stagedDir?.let { cleanupStagedDirOnFailure(it) }
                    val message = error.message ?: "Unable to prepare attachment."
                    finishAsyncResult(result) {
                        result.error("open_failed", message, null)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            finishAsyncResult(result) {
                result.error("open_failed", "Activity is no longer available.", null)
            }
        }
    }

    private fun launchViewChooser(
        file: File,
        mime: String,
        cleanupDirOnFailure: File?,
        result: MethodChannel.Result,
    ) {
        val uri = try {
            FileProvider.getUriForFile(this, FILE_PROVIDER_AUTHORITY, file)
        } catch (error: Exception) {
            runBackgroundCleanup { cleanupStagedDirOnFailure(cleanupDirOnFailure) }
            result.error("open_failed", error.message ?: "Unable to share attachment.", null)
            return
        }
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime.ifBlank { "application/octet-stream" })
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            setClipData(ClipData.newRawUri(file.name, uri))
        }
        var hasHandler = false
        try {
            val resolved = packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            hasHandler = resolved.isNotEmpty()
        } catch (_: Exception) {
        }
        if (!hasHandler) {
            // Package visibility can hide query results on some devices; attempt the
            // implicit launch so a truly missing handler is reported as no_handler.
            try {
                startActivity(intent)
                result.success(true)
                scheduleStagedCleanup()
            } catch (_: ActivityNotFoundException) {
                runBackgroundCleanup { cleanupStagedDirOnFailure(cleanupDirOnFailure) }
                result.error("no_handler", "No application can open this file.", null)
            } catch (error: Exception) {
                runBackgroundCleanup { cleanupStagedDirOnFailure(cleanupDirOnFailure) }
                result.error("open_failed", error.message ?: "Unable to open attachment.", null)
            }
            return
        }
        try {
            startActivity(Intent.createChooser(intent, file.name))
            result.success(true)
            scheduleStagedCleanup()
        } catch (_: ActivityNotFoundException) {
            runBackgroundCleanup { cleanupStagedDirOnFailure(cleanupDirOnFailure) }
            result.error("no_handler", "No application can open this file.", null)
        } catch (error: Exception) {
            runBackgroundCleanup { cleanupStagedDirOnFailure(cleanupDirOnFailure) }
            result.error("open_failed", error.message ?: "Unable to open attachment.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQUEST_CREATE_DOCUMENT -> {
                val pending = pendingCreateResult ?: return
                pendingCreateResult = null
                if (resultCode != Activity.RESULT_OK) {
                    pending.success(null)
                    return
                }
                val uri = data?.data
                if (uri == null) {
                    pending.error("create_failed", "No document URI was returned.", null)
                } else {
                    pendingAsyncResults.add(pending)
                    try {
                        ioExecutor.execute {
                            val displayName = queryDocumentDisplayName(uri)
                            mainHandler.post {
                                if (!pendingAsyncResults.remove(pending)) {
                                    runBackgroundCleanup { deleteDocumentBlocking(uri) }
                                    return@post
                                }
                                try {
                                    pending.success(
                                        hashMapOf<String, Any?>(
                                            "uri" to uri.toString(),
                                            "displayName" to displayName,
                                        ),
                                    )
                                } catch (_: Exception) {
                                    runBackgroundCleanup { deleteDocumentBlocking(uri) }
                                }
                            }
                        }
                    } catch (_: RejectedExecutionException) {
                        finishAsyncResult(pending) {
                            pending.error("activity_destroyed", "Activity is no longer available.", null)
                        }
                    }
                }
            }
            REQUEST_OPEN_DOCUMENT -> {
                val pending = pendingOpenResult ?: return
                if (resultCode != Activity.RESULT_OK) {
                    pendingOpenResult = null
                    pending.success(null)
                    return
                }
                val uri = data?.data
                if (uri == null) {
                    pendingOpenResult = null
                    pending.error("open_failed", "No document URI was returned.", null)
                    return
                }
                copySelectedDocumentToCache(uri, pending)
            }
            REQUEST_OPEN_DOCUMENTS -> {
                val pending = pendingOpenMultipleResult ?: return
                if (resultCode != Activity.RESULT_OK) {
                    pendingOpenMultipleResult = null
                    pending.success(emptyList<Map<String, Any?>>())
                    return
                }
                val uris = mutableListOf<Uri>()
                val clip = data?.clipData
                if (clip != null && clip.itemCount > 0) {
                    for (i in 0 until clip.itemCount) {
                        clip.getItemAt(i)?.uri?.let { uris.add(it) }
                    }
                } else {
                    data?.data?.let { uris.add(it) }
                }
                if (uris.isEmpty()) {
                    pendingOpenMultipleResult = null
                    pending.error("open_failed", "No document URI was returned.", null)
                    return
                }
                copySelectedDocumentsToCache(uris, pending)
            }
        }
    }

    private fun copySelectedDocumentsToCache(uris: List<Uri>, pending: MethodChannel.Result) {
        try {
            ioExecutor.execute {
                val stagedDirs = mutableListOf<File>()
                val responses = mutableListOf<HashMap<String, Any?>>()
                try {
                    val pickedRoot = File(cacheDir, PICKED_ROOT_NAME)
                    if (!pickedRoot.exists() && !pickedRoot.mkdirs() && !pickedRoot.isDirectory) {
                        throw IOException("Unable to create import cache directory.")
                    }
                    val buffer = ByteArray(1024 * 1024)
                    for (uri in uris) {
                        if (Thread.currentThread().isInterrupted) {
                            throw IOException("Cancelled.")
                        }
                        val metadata = resolvePickedDocumentMetadata(uri)
                        val dir = File(pickedRoot, "meowo-picked-${UUID.randomUUID()}")
                        if (!dir.mkdirs()) throw IOException("Unable to create import cache directory.")
                        stagedDirs.add(dir)
                        val outputFile = File(dir, metadata.name)
                        if (!outputFile.canonicalPath.startsWith(dir.canonicalPath + File.separator)) {
                            throw IOException("Invalid picked file name.")
                        }
                        var copied = 0L
                        val input = contentResolver.openInputStream(uri)
                            ?: throw IOException("The selected provider returned no stream.")
                        input.use { stream ->
                            FileOutputStream(outputFile).use { out ->
                                while (true) {
                                    if (Thread.currentThread().isInterrupted) {
                                        throw IOException("Cancelled.")
                                    }
                                    val read = stream.read(buffer)
                                    if (read < 0) break
                                    if (read == 0) continue
                                    out.write(buffer, 0, read)
                                    copied += read
                                }
                                out.flush()
                            }
                        }
                        responses.add(
                            hashMapOf<String, Any?>(
                                "path" to outputFile.absolutePath,
                                "name" to metadata.name,
                                "mime" to metadata.mime,
                                "size" to copied,
                            )
                        )
                    }
                    mainHandler.post {
                        if (pendingOpenMultipleResult !== pending) {
                            runBackgroundCleanup { stagedDirs.forEach { it.deleteRecursively() } }
                            return@post
                        }
                        pendingOpenMultipleResult = null
                        if (isDestroyed || isFinishing) {
                            runBackgroundCleanup { stagedDirs.forEach { it.deleteRecursively() } }
                            try {
                                pending.error("activity_destroyed", "Activity is no longer available.", null)
                            } catch (_: Exception) {
                            }
                            return@post
                        }
                        try {
                            pending.success(responses)
                        } catch (_: Exception) {
                            runBackgroundCleanup { stagedDirs.forEach { it.deleteRecursively() } }
                        }
                    }
                } catch (error: Exception) {
                    stagedDirs.forEach { it.deleteRecursively() }
                    val message = error.message ?: "Unable to copy the selected documents."
                    mainHandler.post {
                        if (pendingOpenMultipleResult !== pending) return@post
                        pendingOpenMultipleResult = null
                        if (isDestroyed || isFinishing) {
                            try {
                                pending.error(
                                    "activity_destroyed",
                                    "Activity is no longer available.",
                                    null,
                                )
                            } catch (_: Exception) {
                            }
                            return@post
                        }
                        try {
                            pending.error("read_failed", message, null)
                        } catch (_: Exception) {
                        }
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            pendingOpenMultipleResult = null
            try {
                pending.error("activity_destroyed", "Activity is no longer available.", null)
            } catch (_: Exception) {
            }
        }
    }

    private fun copySelectedDocumentToCache(uri: Uri, pending: MethodChannel.Result) {
        try {
            ioExecutor.execute {
                var outputDir: File? = null
                try {
                    val metadata = resolvePickedDocumentMetadata(uri)
                    val pickedRoot = File(cacheDir, PICKED_ROOT_NAME)
                    if (!pickedRoot.exists() && !pickedRoot.mkdirs() && !pickedRoot.isDirectory) {
                        throw IOException("Unable to create import cache directory.")
                    }
                    val dir = File(pickedRoot, "meowo-picked-${UUID.randomUUID()}")
                    if (!dir.mkdirs()) throw IOException("Unable to create import cache directory.")
                    outputDir = dir
                    val outputFile = File(dir, metadata.name)
                    if (!outputFile.canonicalPath.startsWith(dir.canonicalPath + File.separator)) {
                        throw IOException("Invalid picked file name.")
                    }
                    var copied = 0L
                    val input = contentResolver.openInputStream(uri)
                        ?: throw IOException("The selected provider returned no stream.")
                    input.use { stream ->
                        FileOutputStream(outputFile).use { out ->
                            val buffer = ByteArray(1024 * 1024)
                            while (true) {
                                if (Thread.currentThread().isInterrupted) {
                                    throw IOException("Cancelled.")
                                }
                                val read = stream.read(buffer)
                                if (read < 0) break
                                if (read == 0) continue
                                out.write(buffer, 0, read)
                                copied += read
                            }
                            out.flush()
                        }
                    }
                    val response = hashMapOf<String, Any?>(
                        "path" to outputFile.absolutePath,
                        "name" to metadata.name,
                        "mime" to metadata.mime,
                        "size" to copied,
                    )
                    mainHandler.post {
                        if (pendingOpenResult !== pending) {
                            runBackgroundCleanup { dir.deleteRecursively() }
                            return@post
                        }
                        pendingOpenResult = null
                        if (isDestroyed || isFinishing) {
                            runBackgroundCleanup { dir.deleteRecursively() }
                            try {
                                pending.error("activity_destroyed", "Activity is no longer available.", null)
                            } catch (_: Exception) {
                            }
                            return@post
                        }
                        try {
                            pending.success(response)
                        } catch (_: Exception) {
                            runBackgroundCleanup { dir.deleteRecursively() }
                        }
                    }
                } catch (error: Exception) {
                    outputDir?.deleteRecursively()
                    val message = error.message ?: "Unable to copy the selected document."
                    mainHandler.post {
                        if (pendingOpenResult !== pending) return@post
                        pendingOpenResult = null
                        if (isDestroyed || isFinishing) {
                            try {
                                pending.error(
                                    "activity_destroyed",
                                    "Activity is no longer available.",
                                    null,
                                )
                            } catch (_: Exception) {
                            }
                            return@post
                        }
                        try {
                            pending.error("read_failed", message, null)
                        } catch (_: Exception) {
                        }
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            pendingOpenResult = null
            try {
                pending.error("activity_destroyed", "Activity is no longer available.", null)
            } catch (_: Exception) {
            }
        }
    }

    private data class PickedDocumentInfo(val name: String, val mime: String)

    private fun queryDocumentDisplayName(uri: Uri): String? {
        var result: String? = null
        try {
            val cursor = contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )
            cursor?.use { c ->
                if (c.moveToFirst()) {
                    val index = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0 && !c.isNull(index)) {
                        result = c.getString(index)?.trim()?.takeIf { it.isNotEmpty() }
                    }
                }
            }
        } catch (_: Exception) {
        }
        return result
    }

    private fun resolvePickedDocumentMetadata(uri: Uri): PickedDocumentInfo {
        val displayName = queryDocumentDisplayName(uri)
        val rawMime = try {
            contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        }
        val mime = resolvePickedMime(rawMime, displayName)
        val rawCandidate = displayName?.trim()?.takeIf { it.isNotEmpty() }
        val candidate = when {
            rawCandidate == null -> {
                val ext = extensionForMime(mime)
                if (ext.isNotEmpty()) "document.$ext" else "document"
            }
            !rawCandidate.contains('.') -> {
                val ext = extensionForMime(mime)
                if (ext.isNotEmpty()) "$rawCandidate.$ext" else rawCandidate
            }
            else -> rawCandidate
        }
        return PickedDocumentInfo(sanitizeFileName(candidate, mime), mime)
    }

    private fun resolvePickedMime(rawMime: String?, displayName: String?): String {
        val normalized = rawMime?.substringBefore(';')?.trim()?.lowercase()
        if (!normalized.isNullOrEmpty() && normalized != "application/octet-stream") {
            return normalized
        }
        val ext = displayName?.substringAfterLast('.', "")?.lowercase().orEmpty()
        val guessed = if (ext.isNotEmpty()) mimeForExtension(ext) else null
        return guessed ?: normalized?.takeIf { it.isNotEmpty() } ?: "application/octet-stream"
    }

    private fun normalizeMime(mime: String?): String {
        val cleaned = mime?.substringBefore(';')?.trim()?.lowercase()
        return if (cleaned.isNullOrEmpty()) "application/octet-stream" else cleaned
    }

    private fun normalizeOpenMime(mime: String?, fileName: String): String {
        val cleaned = normalizeMime(mime)
        if (cleaned != "application/octet-stream") return cleaned
        val ext = fileName.substringAfterLast('.', "").lowercase()
        return if (ext.isNotEmpty()) mimeForExtension(ext) ?: cleaned else cleaned
    }

    private fun mimeForExtension(extension: String): String? {
        EXTENSION_MIME_TYPES[extension]?.let { return it }
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
    }

    private fun extensionForMime(mime: String): String {
        MIME_EXTENSIONS[mime]?.let { return it }
        return MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: ""
    }

    private fun sanitizeFileName(rawName: String?, mime: String): String {
        val base = (rawName ?: "").trim().ifEmpty { "document" }
        val replaced = buildString(base.length) {
            for (ch in base) {
                if (ch == '/' || ch == '\\' || ch == ':' || ch == '*' || ch == '?' || ch == '"' ||
                    ch == '<' || ch == '>' || ch == '|' || ch.code < 0x20 || ch.code == 0x7F
                ) {
                    append('_')
                } else {
                    append(ch)
                }
            }
        }
        var name = replaced.trim().trimEnd('.', ' ')
        if (name.isEmpty() || name == "." || name == "..") name = "document"
        val dot = name.lastIndexOf('.')
        var stem = if (dot > 0) name.substring(0, dot) else name
        var ext = if (dot > 0) name.substring(dot) else ""
        if (ext.toByteArray(Charsets.UTF_8).size > 32 || ext.contains(' ')) {
            if (dot > 0) {
                stem = name
                ext = ""
            }
        }
        if (ext.isEmpty()) {
            val inferred = extensionForMime(mime)
            if (inferred.isNotEmpty()) ext = ".$inferred"
        }
        val extBytes = ext.toByteArray(Charsets.UTF_8).size
        val maxStemBytes = (200 - extBytes).coerceAtLeast(1)
        stem = truncateUtf8(stem, maxStemBytes).trim().trimEnd('.', ' ')
        if (stem.isEmpty() || stem == "." || stem == "..") stem = "document"
        return stem + ext
    }

    private fun truncateUtf8(value: String, maxBytes: Int): String {
        val builder = StringBuilder()
        var used = 0
        var index = 0
        while (index < value.length) {
            val codePoint = value.codePointAt(index)
            val charCount = Character.charCount(codePoint)
            val part = String(Character.toChars(codePoint))
            val bytes = part.toByteArray(Charsets.UTF_8).size
            if (used + bytes > maxBytes) break
            builder.appendCodePoint(codePoint)
            used += bytes
            index += charCount
        }
        return builder.toString()
    }

    private fun copyFileStream(source: File, dest: File) {
        FileInputStream(source).use { input ->
            FileOutputStream(dest).use { out ->
                val buffer = ByteArray(1024 * 1024)
                while (true) {
                    if (Thread.currentThread().isInterrupted) throw IOException("Cancelled.")
                    val read = input.read(buffer)
                    if (read < 0) break
                    if (read == 0) continue
                    out.write(buffer, 0, read)
                }
                out.flush()
            }
        }
    }

    private fun isInside(child: File, root: File): Boolean {
        val rootPath = root.canonicalPath.trimEnd(File.separatorChar)
        val childPath = child.canonicalPath
        return childPath == rootPath || childPath.startsWith(rootPath + File.separator)
    }

    private fun isAppPrivate(file: File): Boolean {
        return try {
            isInside(file, cacheDir) || isInside(file, filesDir) || isInside(file, codeCacheDir)
        } catch (_: Exception) {
            false
        }
    }

    private fun finishAsyncResult(result: MethodChannel.Result, action: () -> Unit) {
        val run = Runnable {
            if (pendingAsyncResults.remove(result)) {
                try {
                    action()
                } catch (_: Exception) {
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            run.run()
        } else {
            mainHandler.post(run)
        }
    }

    companion object {
        private const val CHANNEL_NAME = "app.meowo/files"
        private const val FILE_PROVIDER_AUTHORITY = "app.meowo.fileprovider"
        private const val OPEN_DIR_NAME = "meowo-open"
        private const val PICKED_ROOT_NAME = "meowo-picked"
        private const val REQUEST_CREATE_DOCUMENT = 4201
        private const val REQUEST_OPEN_DOCUMENT = 4202
        private const val REQUEST_OPEN_DOCUMENTS = 4203
        private const val STAGED_DIR_PREFIX = "staged-"
        private const val STAGED_RETENTION_MS = 7L * 24L * 60L * 60L * 1000L
        private const val MAX_CLEANUP_ENTRIES = 512
        private const val MAX_CLEANUP_DELETIONS = 64
        private val STAGED_DIR_REGEX = Regex(
            "^${STAGED_DIR_PREFIX}[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
        )
        private val openedStagedPaths: MutableSet<String> = ConcurrentHashMap.newKeySet()

        private val EXTENSION_MIME_TYPES = mapOf(
            "pdf" to "application/pdf",
            "epub" to "application/epub+zip",
            "md" to "text/markdown",
            "markdown" to "text/markdown",
            "txt" to "text/plain",
            "png" to "image/png",
            "jpg" to "image/jpeg",
            "jpeg" to "image/jpeg",
            "webp" to "image/webp",
            "docx" to "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            "xlsx" to "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            "pptx" to "application/vnd.openxmlformats-officedocument.presentationml.presentation",
            "zip" to "application/zip",
            "csv" to "text/csv",
            "html" to "text/html",
        )

        private val MIME_EXTENSIONS = mapOf(
            "application/pdf" to "pdf",
            "application/epub+zip" to "epub",
            "text/markdown" to "md",
            "text/plain" to "txt",
            "image/png" to "png",
            "image/jpeg" to "jpg",
            "image/webp" to "webp",
        )
    }
}
