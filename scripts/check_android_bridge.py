#!/usr/bin/env python3
"""Static consistency checks for the Android file bridge and build config.

These checks run without Android SDK/NDK or a device and guard the invariants
that are easy to regress in source edits:
- FileProvider exposes only cacheDir/meowo-open and matches MainActivity's authority
- The arm64-only jniLibs exclusions stay in place
- MethodChannel method names match between MainActivity and export_target.dart
- Public Dart bridge signatures remain stable for UI callers
- A single process-wide FlutterEngine owns the native workspace lock
- SAF create/copy return the provider's actual DISPLAY_NAME
- Scripts do not reintroduce audit-only paths/arguments or skip validation
"""
from __future__ import annotations

import pathlib
import sys
import xml.etree.ElementTree as ET
import re

ROOT = pathlib.Path(__file__).resolve().parents[1]
ANDROID_NS = "{http://schemas.android.com/apk/res/android}"


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def extract_kotlin_function(source: str, signature: str) -> str:
    """Return the braced body of the Kotlin function starting at signature."""
    start = source.find(signature)
    require(start >= 0, f"MainActivity missing function: {signature}")
    brace = source.find("{", start)
    require(brace >= 0, f"MainActivity function has no body: {signature}")
    depth = 0
    for index in range(brace, len(source)):
        char = source[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return source[brace + 1:index]
    raise AssertionError(f"MainActivity function body is unterminated: {signature}")


def check_file_provider() -> None:
    manifest = ET.parse(ROOT / "apps/meowo/android/app/src/main/AndroidManifest.xml").getroot()
    providers = manifest.findall(".//provider")
    provider = next(
        (p for p in providers if p.attrib.get(ANDROID_NS + "name") == "androidx.core.content.FileProvider"),
        None,
    )
    require(provider is not None, "FileProvider declaration missing from AndroidManifest.xml")
    require(
        provider.attrib.get(ANDROID_NS + "authorities") == "${applicationId}.fileprovider",
        "FileProvider authority must remain ${applicationId}.fileprovider",
    )
    require(provider.attrib.get(ANDROID_NS + "exported") == "false", "FileProvider must not be exported")
    require(
        provider.attrib.get(ANDROID_NS + "grantUriPermissions") == "true",
        "FileProvider must allow temporary URI grants",
    )

    paths = ET.parse(ROOT / "apps/meowo/android/app/src/main/res/xml/file_paths.xml").getroot()
    children = list(paths)
    require(len(children) == 1, "file_paths.xml must expose only the meowo-open cache directory")
    only = children[0]
    require(only.tag == "cache-path", "file_paths.xml must use cache-path")
    require(only.attrib.get("name") == "open", "file_paths.xml cache-path name must be 'open'")
    require(only.attrib.get("path") == "meowo-open/", "file_paths.xml cache-path must be 'meowo-open/'")

    gradle = read("apps/meowo/android/app/build.gradle.kts")
    require('applicationId = "app.meowo"' in gradle, "applicationId changed; update FILE_PROVIDER_AUTHORITY check")
    kotlin = read("apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt")
    require(
        'private const val FILE_PROVIDER_AUTHORITY = "app.meowo.fileprovider"' in kotlin,
        "MainActivity FILE_PROVIDER_AUTHORITY must match ${applicationId}.fileprovider",
    )
    require(
        'private const val OPEN_DIR_NAME = "meowo-open"' in kotlin,
        "MainActivity OPEN_DIR_NAME must match file_paths.xml (meowo-open/)",
    )
    require("FileProvider.getUriForFile(this, FILE_PROVIDER_AUTHORITY, file)" in kotlin,
            "MainActivity must resolve FileProvider URIs with FILE_PROVIDER_AUTHORITY")


def check_android_packaging() -> None:
    gradle = read("apps/meowo/android/app/build.gradle.kts")
    require("packaging {" in gradle and "jniLibs {" in gradle, "jniLibs packaging block missing")
    for abi in ("armeabi-v7a", "x86", "x86_64"):
        require(f'"lib/{abi}/**"' in gradle, f"jniLibs exclusion for {abi} missing")
    apk_script = read("scripts/build_android_apk.sh")
    require("verify_apk()" in apk_script, "build_android_apk.sh must verify the packaged APK")
    require("native-code: 'arm64-v8a'" in apk_script, "APK verification must require arm64-v8a only")
    require("libdartjni.so" in apk_script and "libmeowo_core.so" in apk_script,
            "APK verification must assert the expected arm64 .so set")


def check_method_channel_contract() -> None:
    kotlin = read("apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt")
    dart = read("apps/meowo/lib/platform/export_target.dart")
    dart_channel_methods = {
        "createDocument": dart,
        "openDocument": dart,
        "openDocuments": dart,
        "copyFileToUri": dart,
        "deleteDocument": dart,
        "cancelCopy": dart,
        "openFile": dart,
        "openUrl": dart,
        "copyImageToClipboard": dart,
        "getDynamicPalette": read("apps/meowo/lib/platform/dynamic_color.dart"),
    }
    for method, dart_source in dart_channel_methods.items():
        require(f'"{method}"' in kotlin, f"MainActivity missing MethodChannel method {method}")
        require(f"'{method}'" in dart_source, f"Dart bridge missing MethodChannel method {method}")
    require('CHANNEL_NAME = "app.meowo/files"' in kotlin, "MainActivity channel name changed")
    require("MethodChannel('app.meowo/files')" in dart, "Dart channel name changed")
    require("Executors.newFixedThreadPool(" in kotlin, "MainActivity must copy/stream off the main thread on a bounded pool")
    require("ByteArray(1024 * 1024)" in kotlin, "stream buffer must be 1 MiB")
    require("cancelCopy" in kotlin and "deleteDocumentBlocking" in kotlin,
            "MainActivity must implement copy cancellation and SAF deletion")
    require("cancelledCopyUris.add(uriText)" in kotlin and
            "activeCopyFutures[uriText]?.cancel(true)" not in kotlin,
            "cancelCopy must let the copy task complete its pending result")
    require("pendingOpenMultipleResult != null" in
            extract_kotlin_function(kotlin, "private fun createDocument("),
            "createDocument must respect the openDocuments picker busy guard")
    for signature in (
        "const MethodChannel _filesChannel = MethodChannel('app.meowo/files');",
        "class ExportDestination {",
        "class PickedFile {",
        "Future<PickedFile?> pickFileForImport({",
        "Future<List<PickedFile>> pickFilesForImport({",
        "Future<void> discardPickedFile(PickedFile file) async",
        "Future<ExportDestination?> chooseExportDestination({",
        "Future<void> commitExportDestination(ExportDestination destination) async",
        "Future<void> discardExportDestination(ExportDestination destination) async",
        "Future<void> cancelSafCopy(String contentUri) async",
        "Future<void> deleteSafDocument(String contentUri)",
        "Future<void> openFileWithSystem({required String path, required String mime}) async",
        "Future<void> openExternalUrl(String raw) async",
        "Future<void> copyPngImageToClipboard(Uint8List pngBytes) async",
    ):
        require(signature in dart, f"export_target.dart public contract missing: {signature}")
    require("isInside(canonicalSource, cacheOpenRoot)" in kotlin,
            "MainActivity must recognize cacheDir/meowo-open paths directly")
    require("isAppPrivate(canonicalSource)" in kotlin,
            "MainActivity must stage legacy code_cache temp files into cacheDir/meowo-open")
    # SAF display-name reporting (DocumentsUI disambiguation, e.g. name (1).pdf).
    require("queryDocumentDisplayName(uri)" in kotlin,
            "MainActivity must query OpenableColumns.DISPLAY_NAME for SAF destinations")
    require('"displayName" to displayName' in kotlin and '"uri" to uri.toString()' in kotlin,
            "createDocument must return uri + displayName")
    require("destination.displayName = actualName;" in dart,
            "copyFileToUri success must update ExportDestination.displayName")
    require("String displayName;" in dart,
            "ExportDestination.displayName must be mutable for actual-name updates")
    require("raw['displayName']" in dart,
            "export_target.dart must parse actual displayName from channel responses")


def check_engine_lifecycle() -> None:
    manifest = ET.parse(ROOT / "apps/meowo/android/app/src/main/AndroidManifest.xml").getroot()
    application = manifest.find(".//application")
    require(application is not None, "application declaration missing")
    require(
        application.attrib.get(ANDROID_NS + "name") == ".MeowoApplication",
        "AndroidManifest must use .MeowoApplication for the process-wide engine",
    )
    application_kt = ROOT / "apps/meowo/android/app/src/main/kotlin/app/meowo/MeowoApplication.kt"
    require(application_kt.is_file(), "MeowoApplication.kt is missing")
    application_source = application_kt.read_text(encoding="utf-8")
    require("class MeowoApplication : Application()" in application_source,
            "MeowoApplication must extend Application")
    require("getOrCreateFlutterEngine()" in application_source and "FlutterEngine(this)" in application_source,
            "MeowoApplication must cache one FlutterEngine for the process")
    kotlin = read("apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt")
    require("override fun provideFlutterEngine(context: Context): FlutterEngine" in kotlin,
            "MainActivity must provide the Application-owned FlutterEngine")
    require("override fun shouldDestroyEngineWithHost(): Boolean = false" in kotlin,
            "MainActivity must not destroy the shared FlutterEngine with the Activity")
    require("override fun shouldRestoreAndSaveState(): Boolean = false" in kotlin,
            "host-provided engine must disable Activity state restoration")
    require("pendingAsyncResults" in kotlin and "activity_destroyed" in kotlin,
            "MainActivity must fail in-flight async results when the Activity is destroyed")


def check_open_temp_cleanup_invariants() -> None:
    kotlin = read("apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt")
    require('STAGED_DIR_PREFIX = "staged-"' in kotlin,
            "MainActivity staged cleanup must use the staged- prefix")
    require('STAGED_DIR_REGEX = Regex(' in kotlin and
            '^${STAGED_DIR_PREFIX}[0-9a-fA-F]{8}-' in kotlin,
            "MainActivity staged cleanup must match full staged-<uuid> directory names")
    require('STAGED_RETENTION_MS = 7L * 24L * 60L * 60L * 1000L' in kotlin,
            "staged cleanup retention must be 7 days")
    require('if (modified > now) continue' in kotlin and
            'if (age < 0 || age < STAGED_RETENTION_MS) continue' in kotlin,
            "staged cleanup must skip future and too-new entries")
    require('Files.isSymbolicLink(rawRoot.toPath())' in kotlin and
            'Files.isSymbolicLink(entry)' in kotlin and
            'Files.isDirectory(entry, LinkOption.NOFOLLOW_LINKS)' in kotlin and
            'Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)' in kotlin,
            "staged cleanup must reject symlinks and special entries")
    require('File(cacheDir, OPEN_DIR_NAME)' in kotlin and
            'val root = rawRoot.canonicalFile' in kotlin and
            'if (root == cacheRoot || !isInside(root, cacheRoot)) return' in kotlin and
            'val child = entry.toFile().canonicalFile' in kotlin and
            'if (!isInside(child, root) || child == root) continue' in kotlin and
            'child.parentFile?.canonicalPath != root.path' in kotlin,
            "staged cleanup must canonicalize and contain root/children inside cacheDir")
    require('cacheOpenRoot.delete' not in kotlin and
            'cacheRoot.delete' not in kotlin and
            'root.delete' not in kotlin,
            "staged cleanup must not delete the meowo-open root or cacheDir")
    banned_delete = re.compile(
        r"\b(?:root|rawRoot|cacheRoot|cacheDir|cacheOpenRoot|rawOpenRoot)\b"
        r"\s*(?:\?\.)?\s*\.\s*(?:delete|deleteRecursively)\s*\("
        r"|Files\.delete\s*\([^)\n]*(?:\broot\b|\brawRoot\b|\bcacheRoot\b"
        r"|\bcacheDir\b|\bcacheOpenRoot\b|\brawOpenRoot\b)"
        r"|File\s*\(\s*cacheDir\s*,\s*OPEN_DIR_NAME\s*\)\s*(?:\?\.)?\s*\.\s*delete"
    )
    banned_match = banned_delete.search(kotlin)
    require(banned_match is None,
            "MainActivity must not delete meowo-open root/cache variants: "
            f"{banned_match.group(0) if banned_match else ''}")
    files_delete_args = re.findall(r"Files\.delete\s*\(([^)]*)\)", kotlin)
    require(all(arg.strip() in ("file", "directory") for arg in files_delete_args),
            "Files.delete may only target verified leaf file/directory entries")
    require('Files.walkFileTree(dir, object : SimpleFileVisitor<Path>()' in kotlin and
            'FileVisitOption' not in kotlin and
            'FOLLOW_LINKS' not in kotlin.replace('NOFOLLOW_LINKS', ''),
            "staged deletion must use NIO walkFileTree without following links")
    require('openedStagedPaths: MutableSet<String> = ConcurrentHashMap.newKeySet()' in kotlin and
            'if (openedStagedPaths.contains(child.path)) continue' in kotlin and
            'openedStagedPaths.add(dir.path)' in kotlin and
            'openedStagedPaths.remove(key)' in kotlin,
            "staged cleanup must protect openedStagedPaths for the process lifetime")
    add_index = kotlin.find('openedStagedPaths.add(dir.path)')
    copy_index = kotlin.find('copyFileStream(canonicalSource, dest)')
    require(add_index >= 0 and copy_index >= 0 and add_index < copy_index,
            "staged path must be registered before copying")
    require('MAX_CLEANUP_ENTRIES = 512' in kotlin and
            'MAX_CLEANUP_DELETIONS = 64' in kotlin and
            'scanned >= MAX_CLEANUP_ENTRIES || deleted >= MAX_CLEANUP_DELETIONS' in kotlin,
            "staged cleanup must bound scanned entries and deletions per pass")
    on_create = extract_kotlin_function(
        kotlin, "override fun onCreate(savedInstanceState: Bundle?)"
    )
    require('scheduleStagedCleanup()' in on_create,
            "onCreate must schedule the staged cleanup pass")
    require('Thread.currentThread().isInterrupted' not in on_create,
            "onCreate must not run cleanup inline")
    scheduler = extract_kotlin_function(kotlin, "private fun scheduleStagedCleanup()")
    require('ioExecutor.execute' in scheduler and
            'cleanupStaleStagedDirs()' in scheduler,
            "scheduleStagedCleanup must run staged cleanup on ioExecutor")
    require('catch (_: RejectedExecutionException)' in scheduler,
            "scheduleStagedCleanup must catch RejectedExecutionException")
    require('Thread.currentThread().interrupt()' in scheduler,
            "scheduleStagedCleanup must restore interruption")
    cleanup_scan = extract_kotlin_function(kotlin, "private fun cleanupStaleStagedDirs()")
    cleanup_delete = extract_kotlin_function(kotlin, "private fun deleteStagedDirSafely(dir: Path)")
    cleanup_failure = extract_kotlin_function(kotlin, "private fun cleanupStagedDirOnFailure(dir: File?)")
    for name, body in (
        ("cleanupStaleStagedDirs", cleanup_scan),
        ("deleteStagedDirSafely", cleanup_delete),
        ("cleanupStagedDirOnFailure", cleanup_failure),
    ):
        require("deleteRecursively" not in body,
                f"{name} must use bounded non-following deletion, not deleteRecursively")
    require('deleteStagedDirSafely(path)' in cleanup_failure and
            'if (removed)' in cleanup_failure and
            cleanup_failure.find('deleteStagedDirSafely(path)') <
            cleanup_failure.find('openedStagedPaths.remove(key)'),
            "failure cleanup must reuse bounded delete and unregister only after success")
    require('Thread.currentThread().isInterrupted' in kotlin,
            "staged cleanup must handle interruption")


def check_audio_bridge_invariants() -> None:
    manifest = read("apps/meowo/android/app/src/main/AndroidManifest.xml")
    require("android.permission.RECORD_AUDIO" in manifest,
            "AndroidManifest.xml must declare RECORD_AUDIO for Audio Notes")
    bridge = read("apps/meowo/android/app/src/main/kotlin/app/meowo/AudioNoteBridge.kt")
    main_kt = read("apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt")
    dart = read("apps/meowo/lib/features/editor/audio_notes.dart")
    require('AUDIO_CHANNEL = "app.meowo/audio"' in bridge,
            "AudioNoteBridge channel name must be app.meowo/audio")
    require("MethodChannel('app.meowo/audio')" in dart,
            "audio_notes.dart channel name must match AudioNoteBridge")
    for method in (
        "isSupported",
        "startRecording",
        "getRecordingStatus",
        "stopRecording",
        "loadAudio",
        "play",
        "pause",
        "seekTo",
        "setSpeed",
        "getPlaybackStatus",
        "stopPlayback",
    ):
        require(f'"{method}"' in bridge, f"AudioNoteBridge missing method {method}")
        require(f"'{method}'" in dart, f"audio_notes.dart missing method {method}")
    require("prepareAsync()" in bridge,
            "AudioNoteBridge must use prepareAsync() instead of blocking UI thread")
    require("setOnErrorListener" in bridge,
            "AudioNoteBridge must attach OnErrorListener to MediaPlayer")
    require("requestAudioFocus" in bridge and "abandonAudioFocus" in bridge,
            "AudioNoteBridge must manage Android AudioFocus")
    require("p.isPlaying" in bridge and "applyPlaybackSpeed" in bridge,
            "AudioNoteBridge must guard setSpeed when paused to avoid auto-start")
    require("audioBridge.attach(flutterEngine)" in main_kt,
            "MainActivity must attach AudioNoteBridge")
    require("audioBridge.onRequestPermissionsResult(" in main_kt,
            "MainActivity must forward permission callbacks to AudioNoteBridge")
    require("audioBridge.dispose()" in main_kt,
            "MainActivity must dispose AudioNoteBridge onDestroy")


def check_scripts_invariants() -> None:
    build_mupdf = read("scripts/build_mupdf.sh")
    require("/tmp/opencode" not in build_mupdf, "build_mupdf.sh must not use /tmp/opencode")
    require("--skip-android" in build_mupdf, "build_mupdf.sh must expose explicit --skip-android")
    require("exit 1" in build_mupdf, "build_mupdf.sh must fail on missing NDK by default")
    for script in (
        "scripts/build_core_linux.sh",
        "scripts/build_linux_app.sh",
        "scripts/bench.sh",
        "scripts/stress_large_pdf.sh",
    ):
        require("MEOWO_MUPDF_ROOT" in read(script), f"{script} must honour MEOWO_MUPDF_ROOT")
    verify = read("scripts/verify.sh")
    require("Unknown argument" in verify, "verify.sh must reject unknown arguments")
    require("check_android_bridge.py" in verify, "verify.sh must run Android static checks")


def main() -> int:
    checks = (
        check_file_provider,
        check_android_packaging,
        check_method_channel_contract,
        check_engine_lifecycle,
        check_open_temp_cleanup_invariants,
        check_audio_bridge_invariants,
        check_scripts_invariants,
    )
    try:
        for check in checks:
            check()
    except AssertionError as error:
        print(f"Android bridge static check failed: {error}", file=sys.stderr)
        return 1
    print("Android bridge static checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
