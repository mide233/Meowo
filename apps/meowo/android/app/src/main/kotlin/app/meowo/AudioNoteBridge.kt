package app.meowo

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.min

/// Zero-dependency native Android audio recording & variable-speed playback
/// bridge for Meowo Audio Notes (AAC-LC `.m4a` @ 64 kbps + live amplitude
/// metering + async `MediaPlayer` + AudioFocus + `PlaybackParams` 0.75x..2.0x).
class AudioNoteBridge(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var recorder: MediaRecorder? = null
    private var recordingPath: String? = null
    private var recordingStartUptimeMs: Long = 0L

    private var player: MediaPlayer? = null
    private var playerPrepared: Boolean = false
    private var playerCompleted: Boolean = false
    private var playbackSpeed: Float = 1.0f
    private var loadGeneration: Long = 0L
    private var pendingLoadResult: MethodChannel.Result? = null

    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus: Boolean = false

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingRecordPath: String? = null

    fun attach(flutterEngine: FlutterEngine) {
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result -> handleCall(call, result) }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQ_RECORD_AUDIO) return false
        val pending = pendingPermResult
        val path = pendingRecordPath
        pendingPermResult = null
        pendingRecordPath = null
        if (pending == null) return true
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted || path == null) {
            safeError(pending, "permission_denied", "Microphone permission was denied.")
            return true
        }
        startRecorderInternal(path, pending)
        return true
    }

    fun dispose() {
        dispose(clearChannel = true)
    }

    fun dispose(clearChannel: Boolean) {
        if (clearChannel) {
            channel?.setMethodCallHandler(null)
        }
        channel = null
        pendingPermResult?.let {
            safeError(it, "activity_destroyed", "Activity was destroyed.")
        }
        pendingPermResult = null
        pendingRecordPath = null
        failPendingLoad("activity_destroyed", "Activity was destroyed.")
        releaseRecorder(deletePartialFile = true)
        releasePlayer()
    }

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(true)
            "startRecording" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("bad_request", "Recording path is required.", null)
                    return
                }
                if (activity.isDestroyed || activity.isFinishing) {
                    result.error("activity_destroyed", "Activity is finishing.", null)
                    return
                }
                val hasPerm = ContextCompat.checkSelfPermission(
                    activity,
                    Manifest.permission.RECORD_AUDIO,
                ) == PackageManager.PERMISSION_GRANTED
                if (!hasPerm) {
                    if (pendingPermResult != null) {
                        result.error("busy", "Permission request already in progress.", null)
                        return
                    }
                    pendingPermResult = result
                    pendingRecordPath = path
                    try {
                        ActivityCompat.requestPermissions(
                            activity,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            REQ_RECORD_AUDIO,
                        )
                    } catch (e: Exception) {
                        pendingPermResult = null
                        pendingRecordPath = null
                        result.error("record_failed", e.message ?: "Unable to request permission.", null)
                    }
                    return
                }
                startRecorderInternal(path, result)
            }
            "getRecordingStatus" -> {
                val rec = recorder
                if (rec == null) {
                    result.success(
                        hashMapOf(
                            "recording" to false,
                            "elapsedMs" to 0,
                            "amplitude" to 0.0,
                        ),
                    )
                    return
                }
                val elapsed = (SystemClock.elapsedRealtime() - recordingStartUptimeMs)
                    .coerceAtLeast(0L)
                    .toInt()
                val amp = try {
                    min(1.0, rec.maxAmplitude.toDouble() / 32767.0)
                } catch (_: Exception) {
                    0.0
                }
                result.success(
                    hashMapOf(
                        "recording" to true,
                        "elapsedMs" to elapsed,
                        "amplitude" to amp,
                    ),
                )
            }
            "stopRecording" -> stopRecorderInternal(result)
            "loadAudio" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("bad_request", "Audio path is required.", null)
                    return
                }
                loadPlayerInternal(path, result)
            }
            "play" -> {
                val p = player
                if (p == null || !playerPrepared) {
                    result.error("not_loaded", "No audio loaded.", null)
                    return
                }
                try {
                    requestAudioFocus()
                    if (playerCompleted) {
                        p.seekTo(0)
                        playerCompleted = false
                    }
                    applyPlaybackSpeed(p, playbackSpeed)
                    if (!p.isPlaying) {
                        p.start()
                    }
                    result.success(true)
                } catch (e: Exception) {
                    if (!p.isPlaying) {
                        abandonAudioFocus()
                    }
                    result.error("play_failed", e.message, null)
                }
            }
            "pause" -> {
                try {
                    val p = player
                    if (p != null && playerPrepared && p.isPlaying) {
                        p.pause()
                    }
                    abandonAudioFocus()
                    result.success(true)
                } catch (e: Exception) {
                    result.error("pause_failed", e.message, null)
                }
            }
            "seekTo" -> {
                val ms = call.argument<Int>("positionMs") ?: 0
                val p = player
                if (p == null || !playerPrepared) {
                    result.success(false)
                    return
                }
                try {
                    val clamped = ms.coerceIn(0, p.duration.coerceAtLeast(0))
                    p.seekTo(clamped)
                    playerCompleted = false
                    result.success(true)
                } catch (e: Exception) {
                    result.error("seek_failed", e.message, null)
                }
            }
            "setSpeed" -> {
                val speed = (call.argument<Double>("speed") ?: 1.0)
                    .toFloat()
                    .coerceIn(0.5f, 2.5f)
                playbackSpeed = speed
                val p = player
                // IMPORTANT: On Android, calling setPlaybackParams() with speed > 0
                // while MediaPlayer is paused or prepared auto-starts playback!
                // Only apply live when already playing; otherwise "play" applies it.
                if (p != null && playerPrepared && p.isPlaying) {
                    try {
                        applyPlaybackSpeed(p, speed)
                    } catch (_: Exception) {
                    }
                }
                result.success(true)
            }
            "getPlaybackStatus" -> {
                val p = player
                if (p == null || !playerPrepared) {
                    result.success(
                        hashMapOf(
                            "playing" to false,
                            "positionMs" to 0,
                            "durationMs" to 0,
                            "completed" to false,
                        ),
                    )
                    return
                }
                try {
                    val dur = p.duration.coerceAtLeast(0)
                    val pos = if (playerCompleted) dur else p.currentPosition.coerceIn(0, dur)
                    result.success(
                        hashMapOf(
                            "playing" to p.isPlaying,
                            "positionMs" to pos,
                            "durationMs" to dur,
                            "completed" to playerCompleted,
                        ),
                    )
                } catch (_: Exception) {
                    result.success(
                        hashMapOf(
                            "playing" to false,
                            "positionMs" to 0,
                            "durationMs" to 0,
                            "completed" to false,
                        ),
                    )
                }
            }
            "stopPlayback" -> {
                releasePlayer()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun startRecorderInternal(path: String, result: MethodChannel.Result) {
        releasePlayer()
        releaseRecorder(deletePartialFile = true)
        val outFile = File(path)
        var createdRecorder: MediaRecorder? = null
        try {
            outFile.parentFile?.mkdirs()
            val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(activity)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            createdRecorder = rec
            rec.setAudioSource(MediaRecorder.AudioSource.MIC)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioSamplingRate(44100)
            rec.setAudioEncodingBitRate(64000)
            rec.setOutputFile(outFile.absolutePath)
            rec.prepare()
            rec.start()
            recorder = rec
            recordingPath = outFile.absolutePath
            recordingStartUptimeMs = SystemClock.elapsedRealtime()
            safeSuccess(result, true)
        } catch (e: Exception) {
            try {
                createdRecorder?.reset()
            } catch (_: Exception) {
            }
            try {
                createdRecorder?.release()
            } catch (_: Exception) {
            }
            try {
                if (outFile.exists()) outFile.delete()
            } catch (_: Exception) {
            }
            releaseRecorder(deletePartialFile = true)
            safeError(result, "record_failed", e.message ?: "Unable to start recording.")
        }
    }

    private fun stopRecorderInternal(result: MethodChannel.Result) {
        val rec = recorder
        val path = recordingPath
        val elapsed = (SystemClock.elapsedRealtime() - recordingStartUptimeMs)
            .coerceAtLeast(0L)
            .toInt()
        recorder = null
        recordingPath = null
        if (rec == null || path == null) {
            result.success(null)
            return
        }
        var stoppedOk = false
        try {
            rec.stop()
            stoppedOk = true
        } catch (_: Exception) {
            // Very short (< 200ms) recordings can throw RuntimeException on stop.
        } finally {
            try {
                rec.reset()
            } catch (_: Exception) {
            }
            try {
                rec.release()
            } catch (_: Exception) {
            }
        }
        val f = File(path)
        if (!stoppedOk || !f.exists() || f.length() == 0L) {
            try {
                f.delete()
            } catch (_: Exception) {
            }
            result.success(null)
            return
        }
        result.success(
            hashMapOf(
                "path" to path,
                "durationMs" to elapsed,
            ),
        )
    }

    private fun loadPlayerInternal(path: String, result: MethodChannel.Result) {
        releaseRecorder(deletePartialFile = true)
        releasePlayer()
        val f = File(path)
        if (!f.exists() || !f.isFile) {
            result.error("file_missing", "Audio file not found.", null)
            return
        }
        val gen = ++loadGeneration
        pendingLoadResult = result
        var createdPlayer: MediaPlayer? = null
        try {
            val mp = MediaPlayer()
            createdPlayer = mp
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            mp.setDataSource(f.absolutePath)
            mp.setOnCompletionListener {
                playerCompleted = true
                abandonAudioFocus()
            }
            mp.setOnErrorListener { _, what, extra ->
                if (gen == loadGeneration) {
                    val pending = pendingLoadResult
                    pendingLoadResult = null
                    releasePlayer()
                    if (pending != null) {
                        safeError(pending, "load_failed", "MediaPlayer error ($what/$extra).")
                    }
                }
                true
            }
            mp.setOnPreparedListener { preparedMp ->
                if (gen != loadGeneration || player !== preparedMp) {
                    try {
                        preparedMp.release()
                    } catch (_: Exception) {
                    }
                    return@setOnPreparedListener
                }
                playerPrepared = true
                playerCompleted = false
                val pending = pendingLoadResult
                pendingLoadResult = null
                if (pending != null) {
                    safeSuccess(pending, preparedMp.duration.coerceAtLeast(0))
                }
            }
            player = mp
            mp.prepareAsync()
        } catch (e: Exception) {
            if (createdPlayer != null && player !== createdPlayer) {
                try {
                    createdPlayer.release()
                } catch (_: Exception) {
                }
            }
            val pending = pendingLoadResult
            pendingLoadResult = null
            releasePlayer()
            if (pending != null) {
                safeError(pending, "load_failed", e.message ?: "Unable to load audio.")
            }
        }
    }

    private fun applyPlaybackSpeed(mp: MediaPlayer, speed: Float) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val params = mp.playbackParams
            params.speed = speed
            mp.playbackParams = params
        }
    }

    private fun requestAudioFocus() {
        val am = activity.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (hasAudioFocus) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(attrs)
                .setOnAudioFocusChangeListener { change ->
                    if (change == AudioManager.AUDIOFOCUS_LOSS ||
                        change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
                    ) {
                        val p = player
                        if (p != null && playerPrepared && p.isPlaying) {
                            try {
                                p.pause()
                            } catch (_: Exception) {
                            }
                        }
                        abandonAudioFocus()
                    }
                }
                .build()
            val granted = am.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            hasAudioFocus = granted
            audioFocusRequest = if (granted) req else null
        } else {
            @Suppress("DEPRECATION")
            val granted = am.requestAudioFocus(
                null,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN,
            ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            hasAudioFocus = granted
        }
    }

    private fun abandonAudioFocus() {
        val pendingReq = audioFocusRequest
        audioFocusRequest = null
        val hadFocus = hasAudioFocus
        hasAudioFocus = false
        if (!hadFocus && pendingReq == null) return
        val am = activity.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            pendingReq?.let { am.abandonAudioFocusRequest(it) }
        } else if (hadFocus) {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(null)
        }
    }

    private fun failPendingLoad(code: String, message: String) {
        loadGeneration++
        val pending = pendingLoadResult
        pendingLoadResult = null
        if (pending != null) {
            safeError(pending, code, message)
        }
    }

    private fun releaseRecorder(deletePartialFile: Boolean) {
        val rec = recorder
        val path = recordingPath
        recorder = null
        recordingPath = null
        if (rec != null) {
            try {
                rec.stop()
            } catch (_: Exception) {
            }
            try {
                rec.reset()
            } catch (_: Exception) {
            }
            try {
                rec.release()
            } catch (_: Exception) {
            }
        }
        if (deletePartialFile && path != null) {
            try {
                val f = File(path)
                if (f.exists()) f.delete()
            } catch (_: Exception) {
            }
        }
    }

    private fun releasePlayer() {
        failPendingLoad("cancelled", "Playback stopped.")
        abandonAudioFocus()
        val mp = player ?: return
        player = null
        playerPrepared = false
        playerCompleted = false
        try {
            if (mp.isPlaying) mp.stop()
        } catch (_: Exception) {
        }
        try {
            mp.release()
        } catch (_: Exception) {
        }
    }

    private fun safeSuccess(result: MethodChannel.Result, value: Any?) {
        try {
            result.success(value)
        } catch (_: Exception) {
        }
    }

    private fun safeError(result: MethodChannel.Result, code: String, message: String) {
        try {
            result.error(code, message, null)
        } catch (_: Exception) {
        }
    }

    companion object {
        private const val AUDIO_CHANNEL = "app.meowo/audio"
        private const val REQ_RECORD_AUDIO = 4108
    }
}
