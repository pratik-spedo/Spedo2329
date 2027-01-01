package com.spedo.ai

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.RecognitionListener
import org.vosk.android.SpeechService
import java.io.BufferedInputStream
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.ZipInputStream
import kotlin.math.PI
import kotlin.math.sin
import kotlin.math.sqrt

class VoskWakeWordService : Service(), RecognitionListener {

    companion object {
        const val ACTION_START = "START"
        const val ACTION_STOP = "STOP"
        const val ACTION_LISTEN_COMMAND = "LISTEN_COMMAND"
        const val ACTION_PAUSE_TTS = "PAUSE_TTS"
        const val ACTION_RESUME_WAKE = "RESUME_WAKE"

        private const val MODEL_URL =
            "https://alphacephei.com/vosk/models/vosk-model-small-en-in-0.4.zip"
        private const val SAMPLE_RATE = 16000.0f

        @Volatile
        var isListening: Boolean = false

        @Volatile
        var isPausedForTts: Boolean = false

        @Volatile
        var statusText: String = "idle"

        var onWakeCallback: ((String) -> Unit)? = null
        var onCommandCallback: ((String, Boolean) -> Unit)? = null
        var onStatusCallback: ((String) -> Unit)? = null
    }

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val restartThread = HandlerThread("SpedoVoskRestart").apply { start() }
    private val restartHandler = Handler(restartThread.looper)
    private val restartQueued = AtomicBoolean(false)
    @Volatile
    private var restartBackoffMs = 1000L
    private var model: Model? = null
    private var speechService: SpeechService? = null
    private var wakeAudioRecord: AudioRecord? = null
    private var wakeThread: Thread? = null
    private var wakeAec: AcousticEchoCanceler? = null
    private var wakeNs: NoiseSuppressor? = null
    @Volatile
    private var wakeLoopRunning: Boolean = false
    private var inCommandMode: Boolean = false
    private val recLock = Any()
    private var pausedForTts: Boolean = false
    private var activeRecognizer: Recognizer? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private fun hasMicPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun isWakeWordExplicitlyEnabled(): Boolean {
        return getSharedPreferences("spedo_voice_session", MODE_PRIVATE)
            .getBoolean("wake_word_enabled", false)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopRecognition()
                isListening = false
                emitStatus("stopped")
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_PAUSE_TTS -> {
                if (!pausedForTts) {
                    pausedForTts = true
                    isPausedForTts = true
                    stopRecognition()
                }
                emitStatus("paused_tts")
                return START_STICKY
            }
            ACTION_RESUME_WAKE -> {
                pausedForTts = false
                isPausedForTts = false
                if (isWakeWordExplicitlyEnabled() && model != null && hasMicPermission()) {
                    startWakeMode()
                }
                return if (isWakeWordExplicitlyEnabled()) START_STICKY else START_NOT_STICKY
            }
            ACTION_START -> {
                if (!isWakeWordExplicitlyEnabled() || !hasMicPermission()) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                if (!startWakeNotification("24/7 Offline Alexa Voice Ready (23 & 29)")) {
                    return START_NOT_STICKY
                }
                isListening = true
                ensureModelAndStart(openCommandImmediately = false)
                return START_STICKY
            }
            ACTION_LISTEN_COMMAND -> {
                if (!hasMicPermission()) {
                    emitStatus("mic_permission_needed")
                    stopSelf()
                    return START_NOT_STICKY
                }
                if (!startWakeNotification("Listening for your command...")) {
                    return START_NOT_STICKY
                }
                pausedForTts = false
                if (model != null) {
                    val comp = intent.getStringExtra("companion") ?: "23"
                    playAlexaChime(comp == "29")
                    startCommandMode()
                } else {
                    ensureModelAndStart(openCommandImmediately = true)
                }
                return START_NOT_STICKY
            }
            null -> {
                if (!isWakeWordExplicitlyEnabled() || !hasMicPermission()) {
                    isListening = false
                    stopRecognition()
                    stopSelf()
                    return START_NOT_STICKY
                }
                if (!startWakeNotification("24/7 Offline Alexa Voice Ready (23 & 29)")) {
                    return START_NOT_STICKY
                }
                isListening = true
                ensureModelAndStart(openCommandImmediately = false)
                return START_STICKY
            }
            else -> {
                stopRecognition()
                stopSelf()
                return START_NOT_STICKY
            }
        }
    }

    private fun ensureModelAndStart(openCommandImmediately: Boolean) {
        if (model != null) {
            if (openCommandImmediately) startCommandMode() else startWakeMode()
            return
        }
        serviceScope.launch {
            try {
                val modelDir = resolveOrDownloadModel()
                if (modelDir == null) {
                    emitStatus("model_download_failed")
                    return@launch
                }
                emitStatus("loading_model")
                model = Model(modelDir.absolutePath)
                if (openCommandImmediately) {
                    startCommandMode()
                } else {
                    startWakeMode()
                }
            } catch (e: Exception) {
                emitStatus("error:${e.message}")
            }
        }
    }

    private fun resolveOrDownloadModel(): File? {
        val baseDir = File(filesDir, "vosk-model")
        val existing = findModelRoot(baseDir)
        if (existing != null) return existing

        emitStatus("downloading_model")
        baseDir.mkdirs()
        val zipFile = File(cacheDir, "vosk_en_in.zip")
        return try {
            val conn = (URL(MODEL_URL).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15000
                readTimeout = 30000
                instanceFollowRedirects = true
            }
            conn.inputStream.use { input ->
                FileOutputStream(zipFile).use { output ->
                    val buffer = ByteArray(16384)
                    var read: Int
                    while (input.read(buffer).also { read = it } != -1) {
                        output.write(buffer, 0, read)
                    }
                }
            }
            emitStatus("extracting_model")
            ZipInputStream(BufferedInputStream(zipFile.inputStream())).use { zis ->
                var entry = zis.nextEntry
                while (entry != null) {
                    val outFile = File(baseDir, entry.name)
                    if (!outFile.canonicalPath.startsWith(baseDir.canonicalPath)) {
                        entry = zis.nextEntry
                        continue
                    }
                    if (entry.isDirectory) {
                        outFile.mkdirs()
                    } else {
                        outFile.parentFile?.mkdirs()
                        FileOutputStream(outFile).use { fos -> zis.copyTo(fos) }
                    }
                    zis.closeEntry()
                    entry = zis.nextEntry
                }
            }
            zipFile.delete()
            findModelRoot(baseDir)
        } catch (e: Exception) {
            emitStatus("download_error:${e.message}")
            null
        }
    }

    private fun findModelRoot(dir: File): File? {
        if (!dir.exists()) return null
        if (File(dir, "am").exists() || File(dir, "conf").exists()) return dir
        dir.listFiles()?.forEach { child ->
            if (child.isDirectory) {
                val found = findModelRoot(child)
                if (found != null) return found
            }
        }
        return null
    }

    private fun startWakeMode() {
        if (!isWakeWordExplicitlyEnabled() || !hasMicPermission()) {
            isListening = false
            stopRecognition()
            return
        }
        val m = model ?: return
        stopRecognition()
        inCommandMode = false
        try {
            val grammar = JSONArray(
                listOf(
                    "twenty three", "twenty tree", "twenty free", "two three",
                    "hey twenty three", "ok twenty three", "hello twenty three",
                    "twenty nine", "twenty line", "two nine",
                    "hey twenty nine", "ok twenty nine", "hello twenty nine",
                    "spedo", "speedo", "hey spedo", "ok spedo", "[unk]"
                )
            ).toString()
            val rec = Recognizer(m, SAMPLE_RATE, grammar)
            activeRecognizer = rec
            val startedCustom = startEchoCancelledWakeLoop(rec)
            if (!startedCustom) {
                speechService = SpeechService(rec, SAMPLE_RATE)
                speechService?.startListening(this)
            }
            isListening = true
            restartBackoffMs = 1000L
            emitStatus("wake_ready")
        } catch (e: Exception) {
            emitStatus("wake_error:${e.message}")
        }
    }

    private fun startCommandMode() {
        val m = model ?: return
        stopRecognition()
        inCommandMode = true
        try {
            val rec = Recognizer(m, SAMPLE_RATE)
            activeRecognizer = rec
            speechService = SpeechService(rec, SAMPLE_RATE)
            speechService?.startListening(this, 10000)
            isListening = true
            emitStatus("listening_command")
        } catch (e: Exception) {
            emitStatus("cmd_error:${e.message}")
        }
    }

    private fun startEchoCancelledWakeLoop(rec: Recognizer): Boolean {
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE.toInt(),
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuf <= 0) return false
        val bufferSize = maxOf(minBuf * 2, 4096)
        var ar: AudioRecord? = null
        val sources = intArrayOf(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            MediaRecorder.AudioSource.MIC
        )
        for (src in sources) {
            try {
                val candidate = AudioRecord(
                    src,
                    SAMPLE_RATE.toInt(),
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufferSize
                )
                if (candidate.state == AudioRecord.STATE_INITIALIZED) {
                    ar = candidate
                    break
                } else {
                    candidate.release()
                }
            } catch (_: Exception) {
            }
        }
        val record = ar ?: return false
        wakeAudioRecord = record
        try {
            if (AcousticEchoCanceler.isAvailable()) {
                wakeAec = AcousticEchoCanceler.create(record.audioSessionId)?.apply {
                    enabled = true
                }
            }
        } catch (_: Exception) {
        }
        try {
            if (NoiseSuppressor.isAvailable()) {
                wakeNs = NoiseSuppressor.create(record.audioSessionId)?.apply {
                    enabled = true
                }
            }
        } catch (_: Exception) {
        }
        wakeLoopRunning = true
        wakeThread = Thread {
            val chunk = ShortArray(1600)
            var lastWavePost = 0L
            SpedoOverlayService.setVoiceWaveActive(true)
            try {
                record.startRecording()
                while (wakeLoopRunning && !pausedForTts) {
                    val read = record.read(chunk, 0, chunk.size)
                    if (read > 0 && wakeLoopRunning && !pausedForTts) {
                        val nowMs = System.currentTimeMillis()
                        if (nowMs - lastWavePost >= 65L) {
                            lastWavePost = nowMs
                            var sum = 0.0
                            for (i in 0 until read) {
                                val sample = chunk[i].toDouble()
                                sum += sample * sample
                            }
                            val rms = sqrt(sum / read)
                            val level = (rms / 3500.0).toFloat().coerceIn(0.10f, 1.0f)
                            SpedoOverlayService.updateVoiceWaveLevel(level)
                        }
                        val isFinal = try {
                            rec.acceptWaveForm(chunk, read)
                        } catch (_: Exception) {
                            false
                        }
                        if (isFinal) {
                            val res = try { rec.result } catch (_: Exception) { null }
                            if (res != null) onResult(res)
                        } else {
                            val part = try { rec.partialResult } catch (_: Exception) { null }
                            if (part != null) onPartialResult(part)
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }.apply {
            name = "SpedoWakeAecThread"
            isDaemon = true
            start()
        }
        return true
    }

    private fun scheduleWakeRestart(delayMs: Long = 0L) {
        if (!restartQueued.compareAndSet(false, true)) return
        restartHandler.postDelayed({
            restartQueued.set(false)
            if (!pausedForTts && isWakeWordExplicitlyEnabled() && hasMicPermission()) {
                startWakeMode()
            }
        }, delayMs)
    }

    private fun stopRecognition() {
        restartHandler.removeCallbacksAndMessages(null)
        restartQueued.set(false)
        synchronized(recLock) {
            SpedoOverlayService.setVoiceWaveActive(false)
            wakeLoopRunning = false
            val wt = wakeThread
            wakeThread = null
            if (wt != null && wt !== Thread.currentThread()) {
                try { wt.join(250) } catch (_: Exception) {}
            }
            try { wakeAec?.release() } catch (_: Exception) {}
            wakeAec = null
            try { wakeNs?.release() } catch (_: Exception) {}
            wakeNs = null
            try {
                wakeAudioRecord?.stop()
                wakeAudioRecord?.release()
            } catch (_: Exception) {}
            wakeAudioRecord = null
            try {
                speechService?.stop()
                speechService?.shutdown()
            } catch (_: Exception) {}
            speechService = null
            try {
                activeRecognizer?.close()
            } catch (_: Exception) {}
            activeRecognizer = null
            try {
                val am = getSystemService(AUDIO_SERVICE) as? AudioManager
                if (am != null && am.mode != AudioManager.MODE_NORMAL) {
                    am.mode = AudioManager.MODE_NORMAL
                }
            } catch (_: Exception) {}
        }
    }

    override fun onPartialResult(hypothesis: String?) {
        if (pausedForTts || hypothesis.isNullOrBlank()) return
        val text = extractField(hypothesis, "partial").lowercase()
        if (text.isBlank()) return
        if (!inCommandMode) {
            checkWakeTrigger(text)
        } else {
            onCommandCallback?.invoke(text, false)
        }
    }

    override fun onResult(hypothesis: String?) {
        if (pausedForTts || hypothesis.isNullOrBlank()) return
        val text = extractField(hypothesis, "text").lowercase().trim()
        if (!inCommandMode) {
            if (text.isNotBlank() && text != "[unk]") {
                checkWakeTrigger(text)
            }
            // Flush Kaldi lattice buffer after non-wake noise so 23/29 detection stays instant 24/7
            if (!pausedForTts) {
                try {
                    activeRecognizer?.reset()
                } catch (_: Exception) {
                }
            }
        } else if (text.isNotBlank() && text != "[unk]") {
            onCommandCallback?.invoke(text, true)
            scheduleWakeRestart()
        }
    }

    override fun onFinalResult(hypothesis: String?) {
        if (pausedForTts) return
        val text = extractField(hypothesis ?: "", "text").lowercase().trim()
        if (inCommandMode && text.isNotBlank() && text != "[unk]") {
            onCommandCallback?.invoke(text, true)
        }
        if (inCommandMode) {
            scheduleWakeRestart()
        }
    }

    override fun onError(e: Exception?) {
        emitStatus("rec_error:${e?.message ?: "unknown"}")
        if (!pausedForTts && model != null) {
            val delay = restartBackoffMs
            restartBackoffMs = (restartBackoffMs * 2).coerceAtMost(30_000L)
            scheduleWakeRestart(delay)
        }
    }

    override fun onTimeout() {
        if (inCommandMode) {
            emitStatus("command_timeout")
            scheduleWakeRestart()
        }
    }

    private fun checkWakeTrigger(text: String) {
        if (pausedForTts) return
        val is29 = text.contains("twenty nine") || text.contains("twenty line") || text.contains("two nine")
        val is23 = text.contains("twenty three") || text.contains("twenty tree") ||
            text.contains("twenty free") || text.contains("two three") ||
            text.contains("spedo") || text.contains("speedo")
        when {
            is29 -> {
                pausedForTts = true
                isPausedForTts = true
                wakeLoopRunning = false
                playAlexaChime(isWarmBell = true)
                emitStatus("wake_triggered_29")
                Thread {
                    stopRecognition()
                    onWakeCallback?.invoke("29")
                }.start()
            }
            is23 -> {
                pausedForTts = true
                isPausedForTts = true
                wakeLoopRunning = false
                playAlexaChime(isWarmBell = false)
                emitStatus("wake_triggered_23")
                Thread {
                    stopRecognition()
                    onWakeCallback?.invoke("23")
                }.start()
            }
        }
    }

    private fun extractField(jsonStr: String, key: String): String {
        return try {
            JSONObject(jsonStr).optString(key, "")
        } catch (_: Exception) {
            ""
        }
    }

    private fun playAlexaChime(isWarmBell: Boolean) {
        serviceScope.launch {
            try {
                val sr = 22050
                val durationMs = 120
                val numSamples = sr * durationMs / 1000
                val samples = ShortArray(numSamples)
                val f1 = if (isWarmBell) 587.33 else 523.25
                val f2 = if (isWarmBell) 880.0 else 1046.5
                for (i in 0 until numSamples) {
                    val t = i.toDouble() / sr
                    val env = if (i < numSamples * 0.15) {
                        i.toDouble() / (numSamples * 0.15)
                    } else {
                        1.0 - ((i - numSamples * 0.15) / (numSamples * 0.85))
                    }
                    val freq = if (i < numSamples / 2) f1 else f2
                    val wave = 0.65 * sin(2.0 * PI * freq * t) + 0.35 * sin(2.0 * PI * (freq * 1.5) * t)
                    samples[i] = (wave * env * 12000).toInt().toShort()
                }
                val track = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(sr)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(samples.size * 2)
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .build()
                track.write(samples, 0, samples.size)
                track.play()
                Thread.sleep(140)
                track.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun emitStatus(st: String) {
        statusText = st
        onStatusCallback?.invoke(st)
    }

    private fun startWakeNotification(subtitle: String): Boolean {
        val channelId = "spedo_wake_channel"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Spedo Alexa Offline Voice",
                NotificationManager.IMPORTANCE_LOW
            )
            val nm = getSystemService(NotificationManager::class.java)
            nm?.createNotificationChannel(channel)
        }
        val notification = NotificationCompat.Builder(this, channelId)
            .setContentTitle("Spedo AI Voice Active")
            .setContentText(subtitle)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .build()
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(2330, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(2330, notification)
            }
            true
        } catch (e: SecurityException) {
            emitStatus("mic_permission_needed")
            stopSelf()
            false
        } catch (e: Exception) {
            emitStatus("fg_error:${e.message}")
            stopSelf()
            false
        }
    }

    override fun onDestroy() {
        stopRecognition()
        try {
            model?.close()
        } catch (_: Exception) {
        }
        serviceScope.cancel()
        restartThread.quitSafely()
        isListening = false
        super.onDestroy()
    }
}
