package com.spedo.ai

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.Executors

class SpedoLiveAudioService : Service() {

    companion object {
        private const val CHANNEL_ID = "spedo_live_voice_channel"
        private const val NOTIF_ID = 23291
        const val ACTION_START = "com.spedo.ai.LIVE_START"
        const val ACTION_KEEP_ALIVE = "com.spedo.ai.LIVE_KEEP_ALIVE"
        const val ACTION_STOP = "com.spedo.ai.LIVE_STOP"

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var isForegroundActive: Boolean = false

        @Volatile
        var onMicChunkCallback: ((ByteArray) -> Unit)? = null

        @Volatile
        private var instance: SpedoLiveAudioService? = null

        private val pendingLock = Any()
        private val pendingPcmQueue = ArrayDeque<ByteArray>()
        private var pendingPcmBytes = 0
        private const val MAX_PENDING_PCM_BYTES = 144000 // ~3s at 24kHz 16-bit mono
        private val stopExecutor = Executors.newSingleThreadExecutor { task ->
            Thread(task, "SpedoLiveAudioStop").apply { isDaemon = true }
        }
        private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

        fun start(context: Context): Boolean {
            if (ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.RECORD_AUDIO
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
            synchronized(pendingLock) {
                pendingPcmQueue.clear()
                pendingPcmBytes = 0
            }
            val intent = Intent(context, SpedoLiveAudioService::class.java).apply {
                action = ACTION_START
            }
            return try {
                ContextCompat.startForegroundService(context, intent)
                isForegroundActive = true
                true
            } catch (_: Exception) {
                false
            }
        }

        fun startKeepAlive(context: Context): Boolean {
            if (ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.RECORD_AUDIO
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
            onMicChunkCallback = null
            synchronized(pendingLock) {
                pendingPcmQueue.clear()
                pendingPcmBytes = 0
            }
            val intent = Intent(context, SpedoLiveAudioService::class.java).apply {
                action = ACTION_KEEP_ALIVE
            }
            return try {
                ContextCompat.startForegroundService(context, intent)
                isForegroundActive = true
                true
            } catch (_: Exception) {
                false
            }
        }

        fun stop(context: Context, onStopped: (() -> Unit)? = null) {
            onMicChunkCallback = null
            synchronized(pendingLock) {
                pendingPcmQueue.clear()
                pendingPcmBytes = 0
            }
            isForegroundActive = false
            val service = instance
            if (service != null) {
                service.requestStopAudio(onStopped = onStopped)
            } else {
                try {
                    context.stopService(Intent(context, SpedoLiveAudioService::class.java))
                } catch (_: Exception) {}
                onStopped?.invoke()
            }
        }

        private fun computePcmLevel(pcm: ByteArray): Float {
            if (pcm.size < 2) return 0.1f
            var sum = 0.0
            var samples = 0
            var i = 0
            while (i + 1 < pcm.size) {
                val lo = pcm[i].toInt() and 0xFF
                val hi = pcm[i + 1].toInt()
                val s = (hi shl 8) or lo
                sum += kotlin.math.abs(s)
                samples++
                i += 8
            }
            if (samples == 0) return 0.1f
            val norm = (sum / samples) / 6500.0
            return norm.toFloat().coerceIn(0.12f, 1.0f)
        }

        fun feedAudio(pcm: ByteArray) {
            if (pcm.isEmpty()) return
            SpedoOverlayService.updateVoiceWaveLevel(computePcmLevel(pcm))
            val svc = instance
            if (svc != null && isRunning) {
                svc.audioBridge.feedAudio(pcm)
            } else {
                // Buffer early greeting chunks until onStartCommand finishes AudioTrack init
                synchronized(pendingLock) {
                    if (pendingPcmBytes + pcm.size <= MAX_PENDING_PCM_BYTES) {
                        pendingPcmQueue.addLast(pcm)
                        pendingPcmBytes += pcm.size
                    }
                }
            }
        }

        fun interruptPlayback() {
            synchronized(pendingLock) {
                pendingPcmQueue.clear()
                pendingPcmBytes = 0
            }
            instance?.audioBridge?.interruptPlayback()
        }
    }

    private val audioBridge = GeminiLiveAudioBridge()
    private var wakeLock: PowerManager.WakeLock? = null

    private fun requestStopAudio(
        startId: Int? = null,
        onStopped: (() -> Unit)? = null
    ) {
        stopExecutor.execute {
            stopAudioInternal()
            mainHandler.post {
                stopForeground(STOP_FOREGROUND_REMOVE)
                if (startId == null) stopSelf() else stopSelfResult(startId)
                onStopped?.invoke()
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            requestStopAudio(startId)
            return START_NOT_STICKY
        }
        if (intent?.action == null) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        if (!promoteToForegroundMic()) {
            isForegroundActive = false
            stopSelf()
            return START_NOT_STICKY
        }

        isForegroundActive = true
        acquireWakeLock()
        if (intent.action == ACTION_KEEP_ALIVE) {
            isRunning = false
            audioBridge.stop()
            SpedoOverlayService.setVoiceWaveActive(true)
            return START_NOT_STICKY
        }

        val ok = audioBridge.start(this) { chunk ->
            SpedoOverlayService.updateVoiceWaveLevel(computePcmLevel(chunk))
            onMicChunkCallback?.invoke(chunk)
        }
        isRunning = ok
        SpedoOverlayService.setVoiceWaveActive(ok)
        if (ok) {
            val buffered = ArrayList<ByteArray>()
            synchronized(pendingLock) {
                while (pendingPcmQueue.isNotEmpty()) {
                    buffered.add(pendingPcmQueue.removeFirst())
                }
                pendingPcmBytes = 0
            }
            for (chunk in buffered) {
                audioBridge.feedAudio(chunk)
            }
        } else {
            stopAudioInternal()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    private fun promoteToForegroundMic(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = getSystemService(NotificationManager::class.java)
                val ch = NotificationChannel(
                    CHANNEL_ID,
                    "Spedo Live Voice",
                    NotificationManager.IMPORTANCE_LOW
                )
                nm.createNotificationChannel(ch)
            }
            val openApp = PendingIntent.getActivity(
                this,
                NOTIF_ID,
                Intent(this, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notif = NotificationCompat.Builder(this, CHANNEL_ID)
                .setContentTitle("23 & 29 Live Active")
                .setContentText("Live Voice Chat is active. Tap to return to Spedo AI.")
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setOngoing(true)
                .setContentIntent(openApp)
                .build()

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIF_ID,
                    notif,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                )
            } else {
                startForeground(NOTIF_ID, notif)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock?.isHeld == true) return
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "SpedoAI::LiveVoiceWakeLock"
            ).apply {
                acquire()
            }
        } catch (_: Exception) {}
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
        wakeLock = null
    }

    private fun stopAudioInternal() {
        isRunning = false
        isForegroundActive = false
        SpedoOverlayService.setVoiceWaveActive(false)
        audioBridge.stop()
        releaseWakeLock()
    }

    override fun onDestroy() {
        onMicChunkCallback = null
        stopAudioInternal()
        if (instance === this) {
            instance = null
        }
        super.onDestroy()
    }
}
