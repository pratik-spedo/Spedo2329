package com.spedo.ai

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class GeminiLiveAudioBridge {
    private val running = AtomicBoolean(false)
    private var audioRecord: AudioRecord? = null
    private var aec: AcousticEchoCanceler? = null
    private var ns: NoiseSuppressor? = null
    private var audioTrack: AudioTrack? = null
    private var captureThread: Thread? = null
    private var audioManager: AudioManager? = null
    private var focusRequest: AudioFocusRequest? = null
    private var previousAudioMode: Int = AudioManager.MODE_NORMAL
    private var previousSpeakerphone: Boolean = false
    private val playExecutor = Executors.newSingleThreadScheduledExecutor()

    // Jitter pre-buffer (~220ms at 24kHz 16-bit mono) + 1-byte sample alignment carry
    // Eliminates choppy/stuttering ("katke katke") voice over mobile 4G networks!
    private val preBuffer = ByteArrayOutputStream()
    private var buffering = true
    private var lastFeedMs = 0L
    private var carryByte: Byte? = null
    private var flushTask: ScheduledFuture<*>? = null
    private val preBufferThreshold = 7200 // 150ms @ 24kHz, 16-bit, mono (snappy + smooth!)

    @Suppress("DEPRECATION")
    private fun configureVoiceAudioRouting(context: Context) {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        audioManager = am
        try {
            previousAudioMode = am.mode
            previousSpeakerphone = am.isSpeakerphoneOn
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .build()
                focusRequest = req
                am.requestAudioFocus(req)
            }
            // MODE_IN_COMMUNICATION + USAGE_VOICE_COMMUNICATION lets Samsung hardware AEC
            // cancel 23/29's own speaker voice cleanly so it never cuts itself off!
            am.mode = AudioManager.MODE_IN_COMMUNICATION
            val hasExternalOutput = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { dev ->
                    dev.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                        dev.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                        dev.type == AudioDeviceInfo.TYPE_USB_HEADSET
                }
            } else {
                am.isWiredHeadsetOn || am.isBluetoothScoOn || am.isBluetoothA2dpOn
            }
            if (!hasExternalOutput) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val speaker = am.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    }
                    if (speaker != null) {
                        am.setCommunicationDevice(speaker)
                    } else {
                        am.isSpeakerphoneOn = true
                    }
                } else {
                    am.isSpeakerphoneOn = true
                }
            }
        } catch (_: Exception) {}
    }

    @Suppress("DEPRECATION")
    private fun restoreVoiceAudioRouting() {
        val am = audioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                am.clearCommunicationDevice()
            }
            am.isSpeakerphoneOn = previousSpeakerphone
            am.mode = previousAudioMode
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                focusRequest?.let { am.abandonAudioFocusRequest(it) }
                focusRequest = null
            }
        } catch (_: Exception) {}
        audioManager = null
    }

    @SuppressLint("MissingPermission")
    fun start(context: Context, onMicChunk: (ByteArray) -> Unit): Boolean {
        stop()
        val inRate = 16000
        val inBuf = maxOf(
            AudioRecord.getMinBufferSize(
                inRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ),
            6400
        )
        val outRate = 24000
        val outBuf = maxOf(
            AudioTrack.getMinBufferSize(
                outRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ),
            9600
        )

        return try {
            configureVoiceAudioRouting(context)
            var rec: AudioRecord? = null
            val sources = intArrayOf(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                MediaRecorder.AudioSource.MIC,
            )
            for (src in sources) {
                try {
                    val candidate = AudioRecord(
                        src,
                        inRate,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        inBuf
                    )
                    if (candidate.state == AudioRecord.STATE_INITIALIZED) {
                        rec = candidate
                        break
                    } else {
                        candidate.release()
                    }
                } catch (_: Exception) {}
            }
            if (rec == null) {
                restoreVoiceAudioRouting()
                return false
            }
            try {
                if (AcousticEchoCanceler.isAvailable()) {
                    aec = AcousticEchoCanceler.create(rec.audioSessionId)?.apply {
                        enabled = true
                    }
                }
            } catch (_: Exception) {}
            try {
                if (NoiseSuppressor.isAvailable()) {
                    ns = NoiseSuppressor.create(rec.audioSessionId)?.apply {
                        enabled = true
                    }
                }
            } catch (_: Exception) {}

            val track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(outRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(maxOf(outBuf * 4, 48000)) // ~1.0s buffer absorbs 4G jitter cleanly
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()

            audioRecord = rec
            audioTrack = track
            running.set(true)
            track.play()
            rec.startRecording()

            captureThread = Thread({
                val frame = ByteArray(3200)
                while (running.get()) {
                    val read = try {
                        rec.read(frame, 0, frame.size)
                    } catch (_: Exception) {
                        -1
                    }
                    if (read > 0) {
                        onMicChunk(frame.copyOf(read))
                    } else if (read < 0) {
                        break
                    }
                }
            }, "SpedoGeminiLiveMic").apply { start() }
            true
        } catch (_: Exception) {
            stop()
            false
        }
    }

    private fun writeAlignedLocked(track: AudioTrack, data: ByteArray) {
        if (data.isEmpty()) return
        val combined = carryByte?.let { prev ->
            carryByte = null
            ByteArray(data.size + 1).also {
                it[0] = prev
                System.arraycopy(data, 0, it, 1, data.size)
            }
        } ?: data
        val evenLen = combined.size - (combined.size % 2)
        if (evenLen < combined.size) {
            carryByte = combined[evenLen]
        }
        if (evenLen <= 0) return
        if (track.playState != AudioTrack.PLAYSTATE_PLAYING) {
            track.play()
        }
        track.write(combined, 0, evenLen)
    }

    private fun flushPreBufferLocked() {
        flushTask?.cancel(false)
        flushTask = null
        val track = audioTrack ?: return
        if (!running.get()) return
        if (preBuffer.size() > 0) {
            val bytes = preBuffer.toByteArray()
            preBuffer.reset()
            buffering = false
            try {
                writeAlignedLocked(track, bytes)
            } catch (_: Exception) {}
        }
    }

    fun feedAudio(pcm: ByteArray) {
        if (!running.get() || pcm.isEmpty()) return
        playExecutor.execute {
            val track = audioTrack ?: return@execute
            if (!running.get()) return@execute
            try {
                val now = System.currentTimeMillis()
                // Reset jitter pre-buffer after >600ms silence between turns
                if (now - lastFeedMs > 600L) {
                    buffering = true
                }
                lastFeedMs = now
                if (buffering) {
                    preBuffer.write(pcm)
                    if (preBuffer.size() >= preBufferThreshold) {
                        flushPreBufferLocked()
                    } else if (flushTask == null || flushTask?.isDone == true) {
                        // Flush very short utterances ("હા!", "ઓકે!") within 140ms
                        flushTask = playExecutor.schedule({
                            flushPreBufferLocked()
                        }, 140L, TimeUnit.MILLISECONDS)
                    }
                } else {
                    writeAlignedLocked(track, pcm)
                }
            } catch (_: Exception) {}
        }
    }

    fun interruptPlayback() {
        playExecutor.execute {
            flushTask?.cancel(false)
            flushTask = null
            preBuffer.reset()
            carryByte = null
            buffering = true
            val track = audioTrack ?: return@execute
            try {
                track.pause()
                track.flush()
                if (running.get()) {
                    track.play()
                }
            } catch (_: Exception) {}
        }
    }

    fun stop() {
        running.set(false)
        flushTask?.cancel(false)
        flushTask = null
        try {
            preBuffer.reset()
        } catch (_: Exception) {}
        carryByte = null
        buffering = true
        try {
            audioRecord?.stop()
        } catch (_: Exception) {}
        try {
            captureThread?.join(250)
        } catch (_: Exception) {}
        captureThread = null
        try {
            aec?.release()
        } catch (_: Exception) {}
        aec = null
        try {
            ns?.release()
        } catch (_: Exception) {}
        ns = null
        try {
            audioRecord?.release()
        } catch (_: Exception) {}
        audioRecord = null
        try {
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.stop()
            audioTrack?.release()
        } catch (_: Exception) {}
        audioTrack = null
        restoreVoiceAudioRouting()
    }
}
