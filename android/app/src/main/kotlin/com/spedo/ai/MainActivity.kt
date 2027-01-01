package com.spedo.ai

import android.Manifest
import android.app.ActivityManager
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.view.KeyEvent
import android.media.MediaPlayer
import android.media.MediaScannerConnection
import java.net.HttpURLConnection
import java.net.URL
import java.util.regex.Pattern
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Bundle
import android.os.StatFs
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.provider.AlarmClock
import android.provider.ContactsContract
import android.provider.MediaStore
import android.provider.Settings
import android.telecom.TelecomManager
import android.util.Base64
import java.nio.ByteBuffer
import java.nio.ByteOrder
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import androidx.media3.common.OverlaySettings
import androidx.media3.common.MediaItem
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.Contrast
import androidx.media3.effect.HslAdjustment
import androidx.media3.effect.OverlayEffect
import androidx.media3.transformer.Effects
import androidx.media3.effect.Presentation
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    companion object {
        private const val FLUTTER_ENGINE_CACHE_ID = "spedo_main_engine"
        const val EXTRA_OVERLAY_QUICK_ACTION = "com.spedo.ai.extra.OVERLAY_QUICK_ACTION"
        const val EXTRA_OVERLAY_QUICK_COMPANION = "com.spedo.ai.extra.OVERLAY_QUICK_COMPANION"
        private const val PENDING_OVERLAY_PREFS = "spedo_pending_overlay_action"
        private const val PENDING_OVERLAY_ACTION = "action"
        private const val PENDING_OVERLAY_COMPANION = "companion"
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(FLUTTER_ENGINE_CACHE_ID)

    override fun shouldDestroyEngineWithHost(): Boolean =
        !SpedoLiveAudioService.isForegroundActive

    private val CHANNEL = "com.spedo.ai/native"
    private var currentFlutterEngine: FlutterEngine? = null
    private var torchEnabled = false
    private var methodChannel: MethodChannel? = null
    private var videoEditorChannel: MethodChannel? = null
    private var tvRemote: SpedoTvHidRemote? = null
    private var localWavPlayer: MediaPlayer? = null
    private var pendingWavResult: MethodChannel.Result? = null
    private var duoWavSlot = false
    @Volatile
    private var suppressWakeResume = false
    private val liveAudioBridge = GeminiLiveAudioBridge()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val mediaIoExecutor = Executors.newFixedThreadPool(2) { task ->
        Thread(task, "SpedoMediaIo").apply { isDaemon = true }
    }
    private val liveAudioCallbackPending = AtomicBoolean(false)
    private var fastSpeechRecognizer: SpeechRecognizer? = null
    private var speechFocusRequest: AudioFocusRequest? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        storePendingOverlayQuickAction(intent)
        dispatchOpenRouterCallback(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        tvRemote?.onRequestPermissionsResult(requestCode)
    }

    override fun onDestroy() {
        val keepLiveEngine = SpedoLiveAudioService.isForegroundActive
        tvRemote?.dispose()
        tvRemote = null
        SpedoOverlayService.isAppInForeground = false
        VoskWakeWordService.onWakeCallback = null
        VoskWakeWordService.onCommandCallback = null
        VoskWakeWordService.onStatusCallback = null
        SpedoOverlayService.onOverlayTapToggleMic = null
        SpedoOverlayService.onOverlaySendText = null
        SpedoOverlayService.onPhoneUnlocked = null
        SpedoOverlayService.onProactiveEvent = null
        suppressWakeResume = false
        stopFastSpeechCommand()
        if (!keepLiveEngine) {
            SpedoOverlayService.onOverlayQuickAction = null
            methodChannel = null
            FlutterEngineCache.getInstance().remove(FLUTTER_ENGINE_CACHE_ID)
        }
        if (!keepLiveEngine) {
            currentFlutterEngine = null
        }
        videoEditorChannel = null
        mediaIoExecutor.shutdown()
        super.onDestroy()
    }

    private fun dispatchOpenRouterCallback(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme != "com.spedo.ai" || uri.host != "openrouter-callback") return
        mainHandler.post {
            methodChannel?.invokeMethod("onOpenRouterCallback", mapOf("uri" to uri.toString()))
        }
    }

    private fun storePendingOverlayQuickAction(source: Intent?) {
        val request = source ?: return
        val action = request.getStringExtra(EXTRA_OVERLAY_QUICK_ACTION) ?: return
        if (action != "overlay_toggle_live" && action != "overlay_toggle_normal_mic") return

        val companion = request.getStringExtra(EXTRA_OVERLAY_QUICK_COMPANION)
            ?.takeIf { it == "29" } ?: "23"
        getSharedPreferences(PENDING_OVERLAY_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(PENDING_OVERLAY_ACTION, action)
            .putString(PENDING_OVERLAY_COMPANION, companion)
            .apply()
        request.removeExtra(EXTRA_OVERLAY_QUICK_ACTION)
        request.removeExtra(EXTRA_OVERLAY_QUICK_COMPANION)
    }

    private fun takePendingOverlayQuickAction(): Map<String, String>? {
        val prefs = getSharedPreferences(PENDING_OVERLAY_PREFS, Context.MODE_PRIVATE)
        val action = prefs.getString(PENDING_OVERLAY_ACTION, null) ?: return null
        if (action != "overlay_toggle_live" && action != "overlay_toggle_normal_mic") {
            prefs.edit().remove(PENDING_OVERLAY_ACTION).remove(PENDING_OVERLAY_COMPANION).apply()
            return null
        }
        val companion = prefs.getString(PENDING_OVERLAY_COMPANION, "23") ?: "23"
        prefs.edit().remove(PENDING_OVERLAY_ACTION).remove(PENDING_OVERLAY_COMPANION).apply()
        return mapOf("action" to action, "companion" to companion)
    }

    private fun attachLiveAudioCallback() {
        val channel = methodChannel ?: return
        SpedoLiveAudioService.onMicChunkCallback = { chunk ->
            // Keep capture callbacks bounded if Flutter is busy. The newest chunk
            // can be dropped; stale queued audio would only increase latency.
            if (liveAudioCallbackPending.compareAndSet(false, true)) {
                mainHandler.post {
                    try {
                        methodChannel?.invokeMethod("onLiveMicChunk", mapOf("pcm" to chunk))
                    } finally {
                        liveAudioCallbackPending.set(false)
                    }
                }
            }
        }
    }

    private fun cacheFlutterEngineForLiveSession() {
        currentFlutterEngine?.let {
            FlutterEngineCache.getInstance().put(FLUTTER_ENGINE_CACHE_ID, it)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        currentFlutterEngine = flutterEngine
        storePendingOverlayQuickAction(intent)
        if (SpedoLiveAudioService.isForegroundActive) cacheFlutterEngineForLiveSession()

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        if (SpedoLiveAudioService.isRunning) attachLiveAudioCallback()
        dispatchOpenRouterCallback(intent)
        val tvChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.spedo.ai/tv_remote"
        )
        val tvHidRemote = SpedoTvHidRemote(this, tvChannel)
        tvRemote = tvHidRemote
        tvChannel.setMethodCallHandler { call, result -> tvHidRemote.handle(call, result) }
        val videoChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.spedo.ai/video_editor")
        videoEditorChannel = videoChannel
        videoChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "export" -> exportVideo(
                        call.argument<Map<String, Any>>("project"),
                        call.argument<String>("quality"),
                        result
                    )
                    "extractAudio" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.success(null)
                        } else {
                            mediaIoExecutor.execute {
                                val extractedPath = extractAudioTrack(path)
                                mainHandler.post { result.success(extractedPath) }
                            }
                        }
                    }
                    "saveVideoToGallery" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.success(false)
                        } else {
                            mediaIoExecutor.execute {
                                val saved = saveVideoToGallery(path)
                                mainHandler.post { result.success(saved) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Wire Vosk offline voice callbacks safely on main thread to Flutter
        VoskWakeWordService.onWakeCallback = { companion ->
            mainHandler.post {
                methodChannel?.invokeMethod(
                    "onVoiceWake",
                    mapOf("companion" to companion)
                )
            }
        }
        VoskWakeWordService.onCommandCallback = { text, isFinal ->
            mainHandler.post {
                methodChannel?.invokeMethod(
                    "onVoiceCommand",
                    mapOf("text" to text, "isFinal" to isFinal)
                )
            }
        }
        VoskWakeWordService.onStatusCallback = { status ->
            mainHandler.post {
                methodChannel?.invokeMethod(
                    "onVoiceStatus",
                    mapOf("status" to status)
                )
            }
        }
        SpedoOverlayService.onOverlayTapToggleMic = null
        SpedoOverlayService.onOverlayQuickAction = { action, companion ->
            mainHandler.post {
                methodChannel?.invokeMethod(action, mapOf("companion" to companion))
            }
        }
        SpedoOverlayService.onOverlaySendText = { text ->
            mainHandler.post {
                methodChannel?.invokeMethod("overlay_send_text", mapOf("text" to text))
            }
        }
        SpedoOverlayService.onPhoneUnlocked = { companion, greeting ->
            mainHandler.post {
                methodChannel?.invokeMethod(
                    "onPhoneUnlocked",
                    mapOf("companion" to companion, "greeting" to greeting)
                )
            }
        }
        SpedoOverlayService.onProactiveEvent = { companion, message, emotion, shouldListen, eventType ->
            mainHandler.post {
                methodChannel?.invokeMethod(
                    "onProactiveEvent",
                    mapOf(
                        "companion" to companion,
                        "message" to message,
                        "emotion" to emotion,
                        "shouldListen" to shouldListen,
                        "eventType" to eventType,
                    )
                )
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPinSpedoBox" -> {
                    result.success(requestPinSpedoBox())
                }
                "updateSpedoBoxMascot" -> {
                    val mascot = call.argument<String>("mascot")?.takeIf { it == "29" } ?: "23"
                    getSharedPreferences(SpedoOverlayService.PREFS_NAME, Context.MODE_PRIVATE)
                        .edit()
                        .putString(SpedoBoxWidgetProvider.KEY_ACTIVE_MASCOT, mascot)
                        .putString(SpedoOverlayService.KEY_COMPANION, mascot)
                        .apply()
                    SpedoBoxWidgetProvider.updateAll(this)
                    result.success(true)
                }
                "consumePendingOverlayQuickAction" -> {
                    result.success(takePendingOverlayQuickAction())
                }
                "updateOverlayQuickState" -> {
                    val live = call.argument<Boolean>("liveActive") ?: false
                    val reply = call.argument<String>("reply")
                    SpedoOverlayService.instance?.updateQuickControlState(live, reply)
                    result.success(true)
                }
                "updateOverlayQuickReply" -> {
                    val reply = call.argument<String>("reply") ?: ""
                    SpedoOverlayService.instance?.updateQuickControlReply(reply)
                    result.success(true)
                }
                "canDrawOverlays" -> {
                    result.success(Settings.canDrawOverlays(this))
                }
                "requestOverlayPermission" -> {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:$packageName")
                    )
                    startActivity(intent)
                    result.success(true)
                }
                "startOverlay" -> {
                    val companion = call.argument<String>("companion") ?: "23"
                    if (!Settings.canDrawOverlays(this)) {
                        result.success(false)
                    } else {
                        val intent = Intent(this, SpedoOverlayService::class.java).apply {
                            putExtra("companion", companion)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    }
                }
                "stopOverlay" -> {
                    val intent = Intent(this, SpedoOverlayService::class.java).apply {
                        action = SpedoOverlayService.ACTION_STOP
                    }
                    startService(intent)
                    result.success(true)
                }
                "updateOverlayEmotion" -> {
                    val emotion = call.argument<String>("emotion") ?: "normal"
                    if (SpedoOverlayService.isOverlayActive) {
                        val intent = Intent(this, SpedoOverlayService::class.java).apply {
                            action = SpedoOverlayService.ACTION_UPDATE_EMOTION
                            putExtra("emotion", emotion)
                        }
                        startService(intent)
                    }
                    result.success(true)
                }
                "switchOverlayCompanion" -> {
                    val companion = call.argument<String>("companion") ?: "23"
                    if (SpedoOverlayService.isOverlayActive) {
                        val intent = Intent(this, SpedoOverlayService::class.java).apply {
                            action = SpedoOverlayService.ACTION_SWITCH_COMPANION
                            putExtra("companion", companion)
                        }
                        startService(intent)
                    }
                    result.success(true)
                }
                "setDuoOverlayMode" -> {
                    val enable = call.argument<Boolean>("enabled") ?: false
                    if (enable && !Settings.canDrawOverlays(this)) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    if (enable && !SpedoOverlayService.isOverlayActive) {
                        val startIntent = Intent(this, SpedoOverlayService::class.java).apply {
                            putExtra("companion", "23")
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(startIntent)
                        } else {
                            startService(startIntent)
                        }
                    }
                    if (SpedoOverlayService.isOverlayActive || enable) {
                        val duoIntent = Intent(this, SpedoOverlayService::class.java).apply {
                            action = SpedoOverlayService.ACTION_SET_DUO_OVERLAY
                            putExtra("enabled", enable)
                        }
                        startService(duoIntent)
                    }
                    result.success(true)
                }
                "setStudioDocked" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    SpedoOverlayService.instance?.setStudioDocked(enabled)
                    result.success(true)
                }
                "setDuoActiveSpeaker" -> {
                    val speaker = call.argument<String>("speaker") ?: ""
                    val emotion = call.argument<String>("emotion") ?: "speaking"
                    if (SpedoOverlayService.isOverlayActive) {
                        val spIntent = Intent(this, SpedoOverlayService::class.java).apply {
                            action = SpedoOverlayService.ACTION_SET_DUO_SPEAKER
                            putExtra("speaker", speaker)
                            putExtra("emotion", emotion)
                        }
                        startService(spIntent)
                    }
                    result.success(true)
                }
                "playBase64PcmWav" -> {
                    val b64 = call.argument<String>("audioBase64") ?: ""
                    val sampleRate = call.argument<Int>("sampleRate") ?: 24000
                    val wavPath = writeBase64PcmToWav(b64, sampleRate)
                    if (wavPath != null) {
                        playLocalWavFile(wavPath, result)
                    } else {
                        result.success(false)
                    }
                }
                "stopStudioAudio" -> {
                    stopLocalWavFile()
                    abandonSpeechAudioFocus()
                    SpedoOverlayService.setVoiceWaveActive(false)
                    result.success(true)
                }
                "setWakeResumeSuppressed" -> {
                    suppressWakeResume = call.argument<Boolean>("suppressed") ?: false
                    result.success(true)
                }
                "setOverlayLivingConfig" -> {
                    val livingEnabled = call.argument<Boolean>("livingEnabled")
                    val proactiveVoiceEnabled = call.argument<Boolean>("proactiveVoiceEnabled")
                    val language = call.argument<String>("language")
                    val prefs = getSharedPreferences(SpedoOverlayService.PREFS_NAME, Context.MODE_PRIVATE).edit()
                    if (livingEnabled != null) prefs.putBoolean(SpedoOverlayService.KEY_LIVING_ENABLED, livingEnabled)
                    if (proactiveVoiceEnabled != null) prefs.putBoolean(SpedoOverlayService.KEY_PROACTIVE_VOICE, proactiveVoiceEnabled)
                    if (!language.isNullOrEmpty()) prefs.putString(SpedoOverlayService.KEY_LANGUAGE, language)
                    prefs.apply()
                    if (SpedoOverlayService.isOverlayActive) {
                        val intent = Intent(this, SpedoOverlayService::class.java).apply {
                            action = SpedoOverlayService.ACTION_SET_LIVING_CONFIG
                            if (livingEnabled != null) putExtra("livingEnabled", livingEnabled)
                            if (proactiveVoiceEnabled != null) putExtra("proactiveVoiceEnabled", proactiveVoiceEnabled)
                            if (!language.isNullOrEmpty()) putExtra("language", language)
                        }
                        startService(intent)
                    }
                    result.success(true)
                }
                "setOverlayLook" -> {
                    val x = call.argument<Double>("x") ?: 0.0
                    val y = call.argument<Double>("y") ?: 0.0
                    if (SpedoOverlayService.isOverlayActive) {
                        val intent = Intent(this, SpedoOverlayService::class.java).apply {
                            action = SpedoOverlayService.ACTION_SET_LOOK
                            putExtra("x", x)
                            putExtra("y", y)
                        }
                        startService(intent)
                    }
                    result.success(true)
                }
                "isOverlayActive" -> {
                    result.success(SpedoOverlayService.isOverlayActive)
                }
                "isAccessibilityEnabled" -> {
                    result.success(SpedoAccessibilityService.isRunning)
                }
                "openAccessibilitySettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    result.success(true)
                }
                "getForegroundContext" -> {
                    result.success(mapOf(
                        "package" to SpedoAccessibilityService.currentForegroundPackage,
                        "snippet" to SpedoAccessibilityService.latestScreenSnippet
                    ))
                }
                "openAppByName" -> {
                    val query = (call.argument<String>("appName") ?: "").lowercase().trim()
                    val opened = launchInstalledApp(query)
                    result.success(opened)
                }
                "openAppAndSearch" -> {
                    val appName = (call.argument<String>("appName") ?: "").trim()
                    val q = (call.argument<String>("query") ?: "").trim()
                    result.success(openAppAndSearch(appName, q))
                }
                "performScreenAction" -> {
                    val act = (call.argument<String>("action") ?: "").lowercase().trim()
                    var ok = SpedoAccessibilityService.performActionCommand(act)
                    if (!ok && act == "open_shorts") {
                        try {
                            val shortsUrl = "https:" + "//" + "www." + "youtube." + "com/shorts"
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(shortsUrl)).apply {
                                setPackage("com.google.android.youtube")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            ok = true
                        } catch (_: Exception) {}
                    } else if (!ok && act == "play_pause") {
                        try {
                            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                            am?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                            am?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                            ok = true
                        } catch (_: Exception) {}
                    } else if (!ok && act == "go_home") {
                        try {
                            val homeIntent = Intent(Intent.ACTION_MAIN).apply {
                                addCategory(Intent.CATEGORY_HOME)
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            }
                            startActivity(homeIntent)
                            ok = true
                        } catch (_: Exception) {}
                    }
                    result.success(ok)
                }
                "openYouTubeSearch" -> {
                    val q = (call.argument<String>("query") ?: "").trim()
                    result.success(openYouTubeQuery(q))
                }
                "makePhoneCall" -> {
                    val number = (call.argument<String>("number") ?: "").trim()
                    val canDirectCall = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                        checkSelfPermission(Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
                    val intentAction = if (canDirectCall) Intent.ACTION_CALL else Intent.ACTION_DIAL
                    try {
                        val intent = Intent(intentAction, Uri.parse("tel:$number")).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "answerPhoneCall" -> {
                    result.success(handleAnswerPhoneCall())
                }
                "endPhoneCall" -> {
                    result.success(handleEndPhoneCall())
                }
                "requestPhoneCallPermissions" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val perms = mutableListOf(
                            Manifest.permission.CALL_PHONE,
                            Manifest.permission.READ_PHONE_STATE,
                            Manifest.permission.READ_CONTACTS,
                        )
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            perms.add(Manifest.permission.ANSWER_PHONE_CALLS)
                        }
                        requestPermissions(perms.toTypedArray(), 903)
                    }
                    result.success(true)
                }
                "callContactByName" -> {
                    val name = (call.argument<String>("name") ?: "").trim()
                    result.success(callContactByQuery(name))
                }
                "adjustVolume" -> {
                    val action = (call.argument<String>("action") ?: "up").lowercase()
                    result.success(handleAdjustVolume(action))
                }
                "setBrightness" -> {
                    val level = call.argument<Double>("level") ?: 0.7
                    result.success(handleSetBrightness(level.toFloat()))
                }
                "sendWhatsAppMessage" -> {
                    val phone = (call.argument<String>("phone") ?: "").replace(" ", "")
                    val message = call.argument<String>("message") ?: ""
                    val autoSend = call.argument<Boolean>("autoSend") ?: false
                    val encoded = Uri.encode(message)
                    val url = if (phone.isNotEmpty()) {
                        "https://api.whatsapp.com/send?phone=$phone&text=$encoded"
                    } else {
                        "https://api.whatsapp.com/send?text=$encoded"
                    }
                    if (autoSend) {
                        SpedoAccessibilityService.armWhatsAppAutoSend()
                    } else {
                        SpedoAccessibilityService.pendingWhatsAppAutoSend = false
                    }
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    startActivity(intent)
                    result.success(true)
                }
                "getScreenTree" -> {
                    result.success(SpedoAccessibilityService.readScreenTree())
                }
                "clickScreenText" -> {
                    val target = (call.argument<String>("text") ?: "").trim()
                    result.success(SpedoAccessibilityService.clickTextOnScreen(target))
                }
                "typeScreenText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val targetHint = (call.argument<String>("targetHint") ?: "").trim()
                    result.success(SpedoAccessibilityService.typeTextOnScreen(text, targetHint))
                }
                "openSystemPanel" -> {
                    val panel = (call.argument<String>("panel") ?: "").lowercase().trim()
                    result.success(openSystemSettingsPanel(panel))
                }
                "isNotificationAccessEnabled" -> {
                    result.success(SpedoNotificationListenerService.isEnabled(this))
                }
                "openNotificationAccessSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "getRecentNotifications" -> {
                    val limit = call.argument<Int>("limit") ?: 8
                    result.success(SpedoNotificationListenerService.getRecentList(limit))
                }
                "replyToNotification" -> {
                    val id = (call.argument<String>("id") ?: "").trim()
                    val text = (call.argument<String>("text") ?: "").trim()
                    result.success(SpedoNotificationListenerService.replyTo(this, id, text))
                }
                "clearNotificationCache" -> {
                    SpedoNotificationListenerService.clearCache()
                    result.success(true)
                }
                "toggleTorch" -> {
                    val enable = call.argument<Boolean>("enable") ?: !torchEnabled
                    try {
                        val cm = getSystemService(Context.CAMERA_SERVICE) as CameraManager
                        val cameraId = cm.cameraIdList.firstOrNull()
                        if (cameraId != null) {
                            cm.setTorchMode(cameraId, enable)
                            torchEnabled = enable
                            result.success(torchEnabled)
                        } else {
                            result.success(false)
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "openBluetoothSettings" -> {
                    startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                    result.success(true)
                }
                "openMobileDataSettings" -> {
                    startActivity(Intent(Settings.ACTION_DATA_ROAMING_SETTINGS))
                    result.success(true)
                }
                "getMobileDoctorStats" -> {
                    result.success(collectMobileDoctorStats())
                }
                "cleanAppCache" -> {
                    val freedKb = clearCacheDir(cacheDir) / 1024
                    result.success(freedKb)
                }
                "startWakeWordService" -> {
                    getSharedPreferences("spedo_voice_session", MODE_PRIVATE)
                        .edit().putBoolean("wake_word_enabled", true).apply()
                    val intent = Intent(this, VoskWakeWordService::class.java).apply {
                        action = VoskWakeWordService.ACTION_START
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "stopWakeWordService" -> {
                    getSharedPreferences("spedo_voice_session", MODE_PRIVATE)
                        .edit().putBoolean("wake_word_enabled", false).apply()
                    val intent = Intent(this, VoskWakeWordService::class.java).apply {
                        action = VoskWakeWordService.ACTION_STOP
                    }
                    startService(intent)
                    result.success(true)
                }
                "startVoiceCommand" -> {
                    val comp = call.argument<String>("companion") ?: "23"
                    val lang = call.argument<String>("language") ?: "gu"
                    startFastSpeechCommand(comp, lang)
                    result.success(true)
                }
                "startLocalVoiceCommand" -> {
                    val comp = call.argument<String>("companion") ?: "23"
                    startLocalVoskCommand(comp)
                    result.success(true)
                }
                "stopVoiceCommand" -> {
                    stopFastSpeechCommand()
                    result.success(true)
                }
                "stopLocalVoiceCommand" -> {
                    stopLocalVoskCommand()
                    result.success(true)
                }
                "pauseVoiceForTts" -> {
                    val intent = Intent(this, VoskWakeWordService::class.java).apply {
                        action = VoskWakeWordService.ACTION_PAUSE_TTS
                    }
                    startService(intent)
                    result.success(true)
                }
                "resumeWakeWord" -> {
                    val intent = Intent(this, VoskWakeWordService::class.java).apply {
                        action = VoskWakeWordService.ACTION_RESUME_WAKE
                    }
                    startService(intent)
                    result.success(true)
                }
                "playLocalWav" -> {
                    val wavPath = call.argument<String>("path") ?: ""
                    playLocalWavFile(wavPath, result)
                }
                "stopLocalWav" -> {
                    stopLocalWavFile()
                    result.success(true)
                }
                "startLiveAudio" -> {
                    attachLiveAudioCallback()
                    val started = SpedoLiveAudioService.start(this)
                    if (!started) {
                        SpedoLiveAudioService.onMicChunkCallback = null
                    } else {
                        cacheFlutterEngineForLiveSession()
                    }
                    result.success(started)
                }
                "startLiveVoiceKeepAlive" -> {
                    val started = SpedoLiveAudioService.startKeepAlive(this)
                    if (started) cacheFlutterEngineForLiveSession()
                    result.success(started)
                }
                "feedLiveAudio" -> {
                    val pcm = call.argument<ByteArray>("pcm") ?: ByteArray(0)
                    SpedoLiveAudioService.feedAudio(pcm)
                    result.success(true)
                }
                "interruptLiveAudio" -> {
                    SpedoLiveAudioService.interruptPlayback()
                    result.success(true)
                }
                "stopLiveAudio" -> {
                    SpedoLiveAudioService.stop(this) {
                        FlutterEngineCache.getInstance().remove(FLUTTER_ENGINE_CACHE_ID)
                        result.success(true)
                    }
                }
                "requestBatteryUnrestricted" -> {
                    try {
                        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                            data = Uri.parse("package:$packageName")
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "setAlarm" -> {
                    val hour = call.argument<Int>("hour") ?: 7
                    val minute = call.argument<Int>("minute") ?: 0
                    val message = call.argument<String>("message") ?: "Spedo AI Alarm"
                    result.success(setSystemAlarm(hour, minute, message))
                }
                "scheduleReminder" -> {
                    val delaySeconds = call.argument<Int>("delaySeconds") ?: 60
                    val title = call.argument<String>("title") ?: "Spedo AI Reminder"
                    val message = call.argument<String>("message") ?: "Reminder"
                    result.success(scheduleLocalReminder(delaySeconds, title, message))
                }
                "requestNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 901)
                    }
                    result.success(true)
                }
                "requestExactAlarmPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        try {
                            val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                                data = Uri.parse("package:$packageName")
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(true)
                    }
                }
                "getSystemDiagnostics" -> {
                    result.success(collectSystemDiagnostics())
                }
                "saveImageToGallery" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val fileName = call.argument<String>("fileName") ?: "spedo_${System.currentTimeMillis()}.jpg"
                    val mimeType = call.argument<String>("mimeType") ?: "image/jpeg"
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(false)
                    } else {
                        result.success(saveBytesToGallery(bytes, fileName, mimeType))
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        SpedoOverlayService.isAppInForeground = true
        maybePromptToPinSpedoBox()
    }

    private fun maybePromptToPinSpedoBox() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        mainHandler.postDelayed({
            if (isFinishing || isDestroyed) return@postDelayed
            val manager = android.appwidget.AppWidgetManager.getInstance(this)
            val component = android.content.ComponentName(this, SpedoBoxWidgetProvider::class.java)
            val prefs = getSharedPreferences(SpedoOverlayService.PREFS_NAME, Context.MODE_PRIVATE)
            if (manager.getAppWidgetIds(component).isNotEmpty()) {
                prefs.edit().putBoolean(SpedoBoxWidgetProvider.KEY_PIN_PROMPT_ATTEMPTED, true).apply()
                return@postDelayed
            }
            if (prefs.getBoolean(SpedoBoxWidgetProvider.KEY_PIN_PROMPT_ATTEMPTED, false)) {
                return@postDelayed
            }
            prefs.edit().putBoolean(SpedoBoxWidgetProvider.KEY_PIN_PROMPT_ATTEMPTED, true).apply()
            requestPinSpedoBox()
        }, 900L)
    }

    private fun requestPinSpedoBox(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = android.appwidget.AppWidgetManager.getInstance(this)
        val provider = android.content.ComponentName(this, SpedoBoxWidgetProvider::class.java)
        if (manager.getAppWidgetIds(provider).isNotEmpty()) return true
        if (!manager.isRequestPinAppWidgetSupported) return false
        return manager.requestPinAppWidget(provider, null, null)
    }

    override fun onPause() {
        SpedoOverlayService.isAppInForeground = false
        super.onPause()
    }



    @OptIn(UnstableApi::class)
    private fun exportVideo(
        project: Map<String, Any>?,
        quality: String?,
        result: MethodChannel.Result
    ) {
        var output: File? = null
        try {
            val projectData = project
                ?: throw IllegalArgumentException("The project payload is missing.")
            val clipMaps = projectData["clips"] as? List<*>
                ?: throw IllegalArgumentException("The project has no video timeline.")
            val editedItems = clipMaps.mapNotNull { rawClip ->
                val clip = rawClip as? Map<*, *> ?: return@mapNotNull null
                val path = clip["path"] as? String ?: return@mapNotNull null
                val input = File(path)
                require(input.isFile) { "A video clip could not be found: ${input.name}" }

                val startMs = ((clip["trimStartMs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
                val requestedEndMs = (clip["trimEndMs"] as? Number)?.toLong() ?: -1L
                require(requestedEndMs <= 0L || requestedEndMs > startMs) {
                    "A clip trim end must be after its trim start."
                }
                val speed = ((clip["speed"] as? Number)?.toFloat() ?: 1f).coerceIn(0.25f, 4f)
                val contrast = ((clip["contrast"] as? Number)?.toFloat() ?: 1f)
                val saturation = ((clip["saturation"] as? Number)?.toFloat() ?: 1f)
                val brightness = ((clip["brightness"] as? Number)?.toFloat() ?: 0f)
                val exposure = ((clip["exposure"] as? Number)?.toFloat() ?: 0f)
                val quarterTurns = (clip["quarterTurns"] as? Number)?.toInt() ?: 0
                val flipH = clip["flipH"] == true
                val flipV = clip["flipV"] == true
                val preset = when ((clip["preset"] as? String).orEmpty().lowercase()) {
                    "warm" -> floatArrayOf(8f, 8f, 2f, 0f)
                    "cool" -> floatArrayOf(-8f, 5f, 0f, 0f)
                    "vivid" -> floatArrayOf(0f, 22f, 0f, 0.12f)
                    "mono", "monochrome" -> floatArrayOf(0f, -100f, 0f, 0f)
                    "cinematic" -> floatArrayOf(-6f, 12f, -4f, 0.1f)
                    else -> floatArrayOf(0f, 0f, 0f, 0f)
                }

                val videoEffects = mutableListOf<androidx.media3.common.Effect>()
                videoEffects += ScaleAndRotateTransformation.Builder()
                    .setRotationDegrees(quarterTurns * 90f)
                    .setScale(if (flipH) -1f else 1f, if (flipV) -1f else 1f)
                    .build()
                videoEffects += Presentation.createForAspectRatio(
                    ((projectData["aspectRatio"] as? Number)?.toFloat() ?: (9f / 16f))
                        .coerceIn(0.2f, 5f),
                    Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
                )
                val targetHeight = when (quality) {
                    "720p" -> 720
                    "4K" -> 2160
                    else -> 1080
                }
                videoEffects += Presentation.createForHeight(targetHeight)
                videoEffects += Contrast((contrast - 1f + preset[3]).coerceIn(-1f, 1f))
                videoEffects += HslAdjustment.Builder()
                    .adjustHue(preset[0])
                    .adjustSaturation(((saturation - 1f) * 100f + preset[1]).coerceIn(-100f, 100f))
                    .adjustLightness(((brightness + exposure) * 50f + preset[2]).coerceIn(-100f, 100f))
                    .build()
                if (speed != 1f) videoEffects += SpeedChangeEffect(speed)

                val audioProcessors: List<AudioProcessor> = if (speed == 1f) {
                    emptyList()
                } else {
                    listOf(SonicAudioProcessor().apply { setSpeed(speed) })
                }
                val effects: Effects = Effects(audioProcessors, videoEffects)
                val mediaItemBuilder = MediaItem.Builder().setUri(Uri.fromFile(input))
                if (requestedEndMs > startMs) {
                    mediaItemBuilder.setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder()
                            .setStartPositionMs(startMs)
                            .setEndPositionMs(requestedEndMs)
                            .build()
                    )
                } else if (startMs > 0L) {
                    mediaItemBuilder.setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder()
                            .setStartPositionMs(startMs)
                            .build()
                    )
                }
                EditedMediaItem.Builder(mediaItemBuilder.build())
                    .setRemoveAudio(clip["muted"] == true)
                    .setEffects(effects)
                    .build()
            }
            require(editedItems.isNotEmpty()) { "Add at least one valid video clip before exporting." }

            val videoSequence = EditedMediaItemSequence.Builder(editedItems).build()
            val sequences = mutableListOf(videoSequence)
            val musicPath = projectData["musicPath"] as? String
            if (!musicPath.isNullOrBlank()) {
                val musicFile = File(musicPath)
                if (musicFile.isFile) {
                    val musicItem = EditedMediaItem.Builder(
                        MediaItem.Builder().setUri(Uri.fromFile(musicFile)).build()
                    ).setRemoveVideo(true).build()
                    sequences += EditedMediaItemSequence.Builder(musicItem).build()
                }
            }

            val timelineTexts = (projectData["texts"] as? List<*>)
                ?.mapNotNull { (it as? Map<*, *>)?.entries?.associate { entry -> entry.key.toString() to entry.value } }
                ?: emptyList()
            val compositionEffects: Effects = if (timelineTexts.isEmpty()) {
                Effects(emptyList(), emptyList())
            } else {
                Effects(emptyList(), listOf(OverlayEffect(listOf(TimelineTextOverlay(timelineTexts)))))
            }
            val composition = Composition.Builder(sequences).setEffects(compositionEffects).build()

            val outputDirectory = File(getExternalFilesDir(Environment.DIRECTORY_MOVIES), "Spedo Video Studio")
            require(outputDirectory.exists() || outputDirectory.mkdirs()) { "Could not create the export folder." }
            val outputFile = File(outputDirectory, "spedo_${System.currentTimeMillis()}.mp4")
            output = outputFile
            val transformer = Transformer.Builder(this).build()
            val progressHolder = ProgressHolder()
            var finished = false
            var progressRunnable: Runnable? = null
            val progressHandler = Handler(Looper.getMainLooper())
            progressRunnable = object : Runnable {
                override fun run() {
                    if (finished) return
                    if (transformer.getProgress(progressHolder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                        videoEditorChannel?.invokeMethod("onExportProgress", progressHolder.progress)
                    }
                    progressHandler.postDelayed(this, 250L)
                }
            }
            transformer.addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    finished = true
                    progressRunnable?.let(progressHandler::removeCallbacks)
                    videoEditorChannel?.invokeMethod("onExportProgress", 100)
                    result.success(mapOf("path" to outputFile.absolutePath))
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException
                ) {
                    finished = true
                    progressRunnable?.let(progressHandler::removeCallbacks)
                    output?.delete()
                    result.error("EXPORT_FAILED", exportException.message ?: "Media3 export failed", null)
                }
            })
            transformer.start(composition, outputFile.absolutePath)
            progressHandler.post(progressRunnable!!)
        } catch (error: Exception) {
            output?.delete()
            result.error("EXPORT_FAILED", error.message ?: "Could not export video", null)
        }
    }

    private fun extractAudioTrack(inputPath: String): String? {
        val input = File(inputPath)
        if (!input.exists()) return null
        val output = File(cacheDir, "spedo_audio_${System.currentTimeMillis()}.m4a")
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        return try {
            extractor.setDataSource(input.absolutePath)
            val audioIndex = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            extractor.selectTrack(audioIndex)
            muxer = MediaMuxer(output.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val outputTrack = muxer.addTrack(extractor.getTrackFormat(audioIndex))
            muxer.start()
            val buffer = ByteBuffer.allocate(1024 * 1024)
            val info = android.media.MediaCodec.BufferInfo()
            while (true) {
                buffer.clear()
                val size = extractor.readSampleData(buffer, 0)
                if (size < 0) break
                info.set(0, size, extractor.sampleTime, extractor.sampleFlags)
                muxer.writeSampleData(outputTrack, buffer, info)
                extractor.advance()
            }
            output.absolutePath
        } catch (_: Exception) {
            output.delete()
            null
        } finally {
            try { muxer?.stop() } catch (_: Exception) {}
            muxer?.release()
            extractor.release()
        }
    }

    private fun saveVideoToGallery(inputPath: String): Boolean {
        val input = File(inputPath)
        if (!input.exists()) return false
        return try {
            val name = "spedo_${System.currentTimeMillis()}.mp4"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, name)
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/Spedo AI")
                    put(MediaStore.Video.Media.IS_PENDING, 1)
                }
                val uri = contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) ?: return false
                contentResolver.openOutputStream(uri)?.use { out -> input.inputStream().use { it.copyTo(out) } } ?: return false
                values.clear()
                values.put(MediaStore.Video.Media.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                true
            } else {
                val directory = File(getExternalFilesDir(Environment.DIRECTORY_MOVIES), "Spedo AI")
                if (!directory.exists()) directory.mkdirs()
                val output = File(directory, name)
                input.copyTo(output, overwrite = true)
                MediaScannerConnection.scanFile(this, arrayOf(output.absolutePath), arrayOf("video/mp4"), null)
                true
            }
        } catch (_: Exception) { false }
    }

    private fun saveBytesToGallery(bytes: ByteArray, fileName: String, mimeType: String): Boolean {
        return try {
            val safeName = fileName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, safeName)
                    put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                    put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Spedo AI")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
                val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
                contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes)
                } ?: return false
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                true
            } else {
                val dir = File(getExternalFilesDir(Environment.DIRECTORY_PICTURES), "Spedo AI")
                if (!dir.exists()) dir.mkdirs()
                val outFile = File(dir, safeName)
                outFile.writeBytes(bytes)
                MediaScannerConnection.scanFile(
                    this,
                    arrayOf(outFile.absolutePath),
                    arrayOf(mimeType),
                    null
                )
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun resumeWakeIfActive() {
        if (suppressWakeResume) return
        if (VoskWakeWordService.isListening) {
            try {
                val rIntent = Intent(this, VoskWakeWordService::class.java).apply {
                    action = VoskWakeWordService.ACTION_RESUME_WAKE
                }
                startService(rIntent)
            } catch (_: Exception) {}
        }
    }

    private fun writeBase64PcmToWav(b64: String, sampleRate: Int): String? {
        if (b64.isBlank()) return null
        return try {
            val pcm = Base64.decode(b64, Base64.DEFAULT)
            if (pcm.isEmpty()) return null
            // If payload already contains a RIFF/WAVE header, write as-is
            val isWav = pcm.size >= 12 &&
                pcm[0] == 'R'.code.toByte() &&
                pcm[1] == 'I'.code.toByte() &&
                pcm[2] == 'F'.code.toByte() &&
                pcm[3] == 'F'.code.toByte()
            duoWavSlot = !duoWavSlot
            val outFile = File(cacheDir, if (duoWavSlot) "spedo_duo_tts_a.wav" else "spedo_duo_tts_b.wav")
            if (isWav) {
                outFile.writeBytes(pcm)
            } else {
                val channels = 1
                val bitsPerSample = 16
                val byteRate = sampleRate * channels * bitsPerSample / 8
                val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
                    put("RIFF".toByteArray())
                    putInt(36 + pcm.size)
                    put("WAVE".toByteArray())
                    put("fmt ".toByteArray())
                    putInt(16)
                    putShort(1.toShort()) // PCM
                    putShort(channels.toShort())
                    putInt(sampleRate)
                    putInt(byteRate)
                    putShort((channels * bitsPerSample / 8).toShort())
                    putShort(bitsPerSample.toShort())
                    put("data".toByteArray())
                    putInt(pcm.size)
                }.array()
                outFile.outputStream().use { fos ->
                    fos.write(header)
                    fos.write(pcm)
                }
            }
            outFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun stopLocalWavFile(notifyCancel: Boolean = true) {
        if (notifyCancel) {
            val pending = pendingWavResult
            pendingWavResult = null
            try {
                pending?.success(false)
            } catch (_: Exception) {}
        }
        try {
            localWavPlayer?.stop()
        } catch (_: Exception) {}
        try {
            localWavPlayer?.release()
        } catch (_: Exception) {}
        localWavPlayer = null
    }

    private fun playLocalWavFile(path: String, result: MethodChannel.Result) {
        if (path.isBlank() || !File(path).exists()) {
            result.success(false)
            return
        }
        stopLocalWavFile()
        requestSpeechAudioFocus()
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (am != null && am.mode != AudioManager.MODE_NORMAL) {
                am.mode = AudioManager.MODE_NORMAL
            }
        } catch (_: Exception) {}
        pendingWavResult = result
        fun replyOnce(ok: Boolean) {
            val r = pendingWavResult
            if (r === result) {
                pendingWavResult = null
                try {
                    r.success(ok)
                } catch (_: Exception) {}
            }
        }
        try {
            val mp = MediaPlayer()
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            mp.setDataSource(path)
            mp.setOnCompletionListener {
                stopLocalWavFile(notifyCancel = false)
                abandonSpeechAudioFocus()
                replyOnce(true)
            }
            mp.setOnErrorListener { _, _, _ ->
                stopLocalWavFile(notifyCancel = false)
                abandonSpeechAudioFocus()
                replyOnce(false)
                true
            }
            mp.prepare()
            localWavPlayer = mp
            mp.start()
        } catch (_: Exception) {
            stopLocalWavFile(notifyCancel = false)
            abandonSpeechAudioFocus()
            replyOnce(false)
        }
    }

    private fun stopFastSpeechCommandSync() {
        SpedoOverlayService.setVoiceWaveActive(false)
        abandonSpeechAudioFocus()
        try {
            fastSpeechRecognizer?.stopListening()
            fastSpeechRecognizer?.cancel()
            fastSpeechRecognizer?.destroy()
        } catch (_: Exception) {}
        fastSpeechRecognizer = null
    }

    private fun startFastSpeechCommand(companion: String, langCode: String) {
        mainHandler.post {
            stopFastSpeechCommandSync()
            val needsPause = VoskWakeWordService.isListening && !VoskWakeWordService.isPausedForTts
            if (needsPause) {
                try {
                    val pIntent = Intent(this, VoskWakeWordService::class.java).apply {
                        action = VoskWakeWordService.ACTION_PAUSE_TTS
                    }
                    startService(pIntent)
                } catch (_: Exception) {}
            }
            val delayMs = if (needsPause) 180L else 60L
            requestSpeechAudioFocus()
            mainHandler.postDelayed({
                val localeTag = when (langCode) {
                    "gu" -> "gu-IN"
                    "hi", "sa" -> "hi-IN"
                    else -> "en-IN"
                }
                if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                    fallbackToVoskCommand(companion)
                    return@postDelayed
                }
                try {
                    val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
                    fastSpeechRecognizer = recognizer
                    recognizer.setRecognitionListener(object : RecognitionListener {
                        override fun onReadyForSpeech(params: Bundle?) {
                            SpedoOverlayService.setVoiceWaveActive(true)
                            methodChannel?.invokeMethod("onVoiceStatus", mapOf("status" to "listening_command"))
                        }
                        override fun onBeginningOfSpeech() {}
                        override fun onRmsChanged(rmsdB: Float) {
                            val level = ((rmsdB + 2f) / 10f).coerceIn(0.08f, 1.0f)
                            SpedoOverlayService.updateVoiceWaveLevel(level)
                        }
                        override fun onBufferReceived(buffer: ByteArray?) {}
                        override fun onEndOfSpeech() {
                            SpedoOverlayService.setVoiceWaveActive(false)
                        }
                        override fun onError(error: Int) {
                            stopFastSpeechCommandSync()
                            if (error == SpeechRecognizer.ERROR_NETWORK ||
                                error == SpeechRecognizer.ERROR_NETWORK_TIMEOUT ||
                                error == SpeechRecognizer.ERROR_SERVER
                            ) {
                                fallbackToVoskCommand(companion)
                            } else {
                                resumeWakeIfActive()
                                methodChannel?.invokeMethod("onVoiceStatus", mapOf("status" to "command_timeout"))
                            }
                        }
                        override fun onResults(results: Bundle?) {
                            val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            val best = matches?.firstOrNull()?.trim() ?: ""
                            stopFastSpeechCommandSync()
                            if (best.isNotEmpty()) {
                                methodChannel?.invokeMethod(
                                    "onVoiceCommand",
                                    mapOf("text" to best, "isFinal" to true)
                                )
                            } else {
                                resumeWakeIfActive()
                                methodChannel?.invokeMethod("onVoiceStatus", mapOf("status" to "command_timeout"))
                            }
                        }
                        override fun onPartialResults(partialResults: Bundle?) {
                            val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            val partial = matches?.firstOrNull()?.trim() ?: ""
                            if (partial.isNotEmpty()) {
                                methodChannel?.invokeMethod(
                                    "onVoiceCommand",
                                    mapOf("text" to partial, "isFinal" to false)
                                )
                            }
                        }
                        override fun onEvent(eventType: Int, params: Bundle?) {}
                    })
                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, localeTag)
                        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                        putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 900L)
                        putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 750L)
                        putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 500L)
                    }
                    recognizer.startListening(intent)
                } catch (_: Exception) {
                    fallbackToVoskCommand(companion)
                }
            }, delayMs)
        }
    }

    private fun requestSpeechAudioFocus() {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANT)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .build()
                speechFocusRequest = req
                am.requestAudioFocus(req)
            }
        } catch (_: Exception) {}
    }

    private fun abandonSpeechAudioFocus() {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                speechFocusRequest?.let { am.abandonAudioFocusRequest(it) }
                speechFocusRequest = null
            }
        } catch (_: Exception) {}
    }

    private fun stopFastSpeechCommand() {
        mainHandler.post {
            SpedoOverlayService.setVoiceWaveActive(false)
            abandonSpeechAudioFocus()
            try {
                fastSpeechRecognizer?.stopListening()
                fastSpeechRecognizer?.cancel()
                fastSpeechRecognizer?.destroy()
            } catch (_: Exception) {}
            fastSpeechRecognizer = null
        }
    }

    private fun fallbackToVoskCommand(companion: String) {
        val intent = Intent(this, VoskWakeWordService::class.java).apply {
            action = VoskWakeWordService.ACTION_LISTEN_COMMAND
            putExtra("companion", companion)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent)
            } else {
                startService(intent)
            }
        } catch (_: Exception) {}
    }

    private fun startLocalVoskCommand(companion: String) {
        mainHandler.post {
            stopFastSpeechCommandSync()
            fallbackToVoskCommand(companion)
        }
    }

    private fun stopLocalVoskCommand() {
        mainHandler.post {
            stopFastSpeechCommandSync()
            val intent = Intent(this, VoskWakeWordService::class.java).apply {
                action = VoskWakeWordService.ACTION_STOP
            }
            try {
                startService(intent)
            } catch (_: Exception) {}
        }
    }


    private fun openYouTubeQuery(query: String): Boolean {
        val ytHost = "https:" + "//" + "www." + "youtube." + "com"
        val searchUrl = ytHost + "/results?search_query=" + Uri.encode(query)
        Thread {
            var videoId: String? = null
            try {
                val conn = (URL(searchUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 2500
                    readTimeout = 2500
                    setRequestProperty("User-Agent", "Mozilla/5.0 (Android 13; Mobile)")
                }
                if (conn.responseCode in 200..299) {
                    val body = conn.inputStream.bufferedReader().use { it.readText() }
                    val m = Pattern.compile("\"videoId\":\"([A-Za-z0-9_-]{11})\"").matcher(body)
                    if (m.find()) videoId = m.group(1)
                }
                conn.disconnect()
            } catch (_: Exception) {}
            val targetUrl = if (!videoId.isNullOrBlank()) {
                ytHost + "/watch?v=" + videoId
            } else {
                SpedoAccessibilityService.armYouTubeAutoPlay()
                searchUrl
            }
            mainHandler.post {
                try {
                    val ytIntent = Intent(Intent.ACTION_VIEW, Uri.parse(targetUrl)).apply {
                        setPackage("com.google.android.youtube")
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    try {
                        startActivity(ytIntent)
                    } catch (_: Exception) {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(targetUrl)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                    }
                } catch (_: Exception) {}
            }
        }.start()
        return true
    }

    private fun callContactByQuery(nameQuery: String): String {
        if (nameQuery.isEmpty()) return ""
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            checkSelfPermission(Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.READ_CONTACTS), 902)
            return "PERMISSION_REQUIRED"
        }

        return try {
            val queryLower = nameQuery.lowercase()
            var matchedName = ""
            var matchedNumber = ""
            val cursor = contentResolver.query(
                ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                arrayOf(
                    ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    ContactsContract.CommonDataKinds.Phone.NUMBER
                ),
                null,
                null,
                null
            )
            cursor?.use { c ->
                val nameIdx = c.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
                val numIdx = c.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
                while (c.moveToNext()) {
                    val dName = if (nameIdx >= 0) c.getString(nameIdx) ?: "" else ""
                    val num = if (numIdx >= 0) c.getString(numIdx) ?: "" else ""
                    if (dName.lowercase().contains(queryLower) && num.isNotBlank()) {
                        matchedName = dName
                        matchedNumber = num
                        break
                    }
                }
            }

            if (matchedNumber.isNotEmpty()) {
                val canDirectCall = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                    checkSelfPermission(Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
                val dialIntent = Intent(
                    if (canDirectCall) Intent.ACTION_CALL else Intent.ACTION_DIAL,
                    Uri.parse("tel:$matchedNumber")
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(dialIntent)
                matchedName
            } else {
                ""
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun handleAdjustVolume(action: String): Boolean {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val maxVol = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
            val curVol = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            val step = (maxVol * 0.2).toInt().coerceAtLeast(2)
            when (action) {
                "up" -> am.setStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    (curVol + step).coerceAtMost(maxVol),
                    AudioManager.FLAG_SHOW_UI
                )
                "down" -> am.setStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    (curVol - step).coerceAtLeast(0),
                    AudioManager.FLAG_SHOW_UI
                )
                "max" -> am.setStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    maxVol,
                    AudioManager.FLAG_SHOW_UI
                )
                "mute" -> am.setStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    0,
                    AudioManager.FLAG_SHOW_UI
                )
                "unmute" -> am.setStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    (maxVol * 0.6).toInt().coerceAtLeast(1),
                    AudioManager.FLAG_SHOW_UI
                )
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun handleSetBrightness(level: Float): Boolean {
        return try {
            val clamped = level.coerceIn(0.08f, 1.0f)
            mainHandler.post {
                val lp = window.attributes
                lp.screenBrightness = clamped
                window.attributes = lp
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.System.canWrite(this)) {
                val value255 = (clamped * 255).toInt().coerceIn(15, 255)
                Settings.System.putInt(
                    contentResolver,
                    Settings.System.SCREEN_BRIGHTNESS_MODE,
                    Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL
                )
                Settings.System.putInt(
                    contentResolver,
                    Settings.System.SCREEN_BRIGHTNESS,
                    value255
                )
                true
            } else {
                val intent = Intent(
                    Settings.ACTION_MANAGE_WRITE_SETTINGS,
                    Uri.parse("package:$packageName")
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun setSystemAlarm(hour: Int, minute: Int, message: String): Boolean {
        return try {
            val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                putExtra(AlarmClock.EXTRA_HOUR, hour.coerceIn(0, 23))
                putExtra(AlarmClock.EXTRA_MINUTES, minute.coerceIn(0, 59))
                putExtra(AlarmClock.EXTRA_MESSAGE, message)
                putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (intent.resolveActivity(packageManager) != null) {
                startActivity(intent)
                true
            } else {
                val fallback = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                    putExtra(AlarmClock.EXTRA_HOUR, hour.coerceIn(0, 23))
                    putExtra(AlarmClock.EXTRA_MINUTES, minute.coerceIn(0, 59))
                    putExtra(AlarmClock.EXTRA_MESSAGE, message)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(fallback)
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun scheduleLocalReminder(delaySeconds: Int, title: String, message: String): Boolean {
        return try {
            val safeDelayMs = delaySeconds.coerceAtLeast(5).toLong() * 1000L
            val triggerAtMillis = System.currentTimeMillis() + safeDelayMs
            val reqCode = (System.currentTimeMillis() % 100000).toInt()

            val intent = Intent(this, SpedoReminderReceiver::class.java).apply {
                putExtra(SpedoReminderReceiver.EXTRA_TITLE, title)
                putExtra(SpedoReminderReceiver.EXTRA_MESSAGE, message)
                putExtra(SpedoReminderReceiver.EXTRA_NOTIFICATION_ID, reqCode)
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pendingIntent = PendingIntent.getBroadcast(this, reqCode, intent, flags)
            val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager

            val canExact = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                alarmManager.canScheduleExactAlarms()
            } else {
                true
            }

            if (canExact && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            } else {
                alarmManager.set(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun isAccessibilityEnabledInSettings(): Boolean {
        return try {
            val enabled = Settings.Secure.getString(
                contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
            ) ?: return false
            enabled.split(":").any {
                it.contains(packageName, ignoreCase = true) &&
                    it.contains("SpedoAccessibilityService", ignoreCase = true)
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun collectSystemDiagnostics(): Map<String, Any> {
        val overlayGranted = Settings.canDrawOverlays(this)
        val micGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val notificationGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val batteryUnrestricted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm.isIgnoringBatteryOptimizations(packageName)
        } else {
            true
        }
        val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val exactAlarmGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            am.canScheduleExactAlarms()
        } else {
            true
        }

        return mapOf(
            "androidRelease" to Build.VERSION.RELEASE,
            "sdkInt" to Build.VERSION.SDK_INT,
            "deviceModel" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "overlayGranted" to overlayGranted,
            "micGranted" to micGranted,
            "notificationGranted" to notificationGranted,
            "batteryUnrestricted" to batteryUnrestricted,
            "exactAlarmGranted" to exactAlarmGranted,
            "accessibilityEnabled" to (SpedoAccessibilityService.isRunning || isAccessibilityEnabledInSettings()),
            "notificationAccessEnabled" to SpedoNotificationListenerService.isEnabled(this),
            "phoneCallGranted" to hasPhoneCallPermissions()
        )
    }

    private fun hasPhoneCallPermissions(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val callOk = checkSelfPermission(Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
        val stateOk = checkSelfPermission(Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED
        val answerOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED
        } else true
        return callOk && stateOk && answerOk
    }

    @Suppress("DEPRECATION")
    private fun handleAnswerPhoneCall(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) {
            return false
        }
        return try {
            val tm = getSystemService(Context.TELECOM_SERVICE) as? TelecomManager ?: return false
            tm.acceptRingingCall()
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun handleEndPhoneCall(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        if (checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) {
            return false
        }
        return try {
            val tm = getSystemService(Context.TELECOM_SERVICE) as? TelecomManager ?: return false
            tm.endCall()
        } catch (_: Exception) {
            false
        }
    }

    private fun openSystemSettingsPanel(panel: String): Boolean {
        return try {
            val intent = when (panel) {
                "wifi" -> Intent(Settings.ACTION_WIFI_SETTINGS)
                "bluetooth" -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                "hotspot" -> Intent().apply {
                    setClassName("com.android.settings", "com.android.settings.TetherSettings")
                }
                "dnd" -> Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)
                "sound" -> Intent(Settings.ACTION_SOUND_SETTINGS)
                "display" -> Intent(Settings.ACTION_DISPLAY_SETTINGS)
                "battery" -> Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)
                "location" -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
                "data" -> Intent(Settings.ACTION_DATA_ROAMING_SETTINGS)
                "camera" -> Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)
                else -> Intent(Settings.ACTION_SETTINGS)
            }.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun resolveInstalledPackage(appQuery: String): String? {
        val norm = appQuery.lowercase().replace(Regex("[^a-z0-9]"), "")
        if (norm.isEmpty()) return null
        val aliasPackages = mapOf(
            "youtube" to "com.google.android.youtube",
            "yt" to "com.google.android.youtube",
            "whatsapp" to "com.whatsapp",
            "wa" to "com.whatsapp",
            "chrome" to "com.android.chrome",
            "google" to "com.google.android.googlequicksearchbox",
            "instagram" to "com.instagram.android",
            "insta" to "com.instagram.android",
            "facebook" to "com.facebook.katana",
            "fb" to "com.facebook.katana",
            "gmail" to "com.google.android.gm",
            "maps" to "com.google.android.apps.maps",
            "googlemaps" to "com.google.android.apps.maps",
            "playstore" to "com.android.vending",
            "spotify" to "com.spotify.music",
            "youtubemusic" to "com.google.android.apps.youtube.music",
            "amazon" to "in.amazon.mShop.android.shopping",
            "flipkart" to "com.flipkart.android",
            "meesho" to "com.meesho.supply",
            "telegram" to "org.telegram.messenger"
        )
        aliasPackages[norm]?.let { pkg ->
            if (packageManager.getLaunchIntentForPackage(pkg) != null) return pkg
        }
        val pm = packageManager
        val apps = pm.getInstalledApplications(0)
        for (app in apps) {
            val labelNorm = pm.getApplicationLabel(app).toString().lowercase().replace(Regex("[^a-z0-9]"), "")
            val pkgNorm = app.packageName.lowercase().replace(Regex("[^a-z0-9]"), "")
            if (labelNorm.contains(norm) || norm.contains(labelNorm) || pkgNorm.contains(norm)) {
                if (pm.getLaunchIntentForPackage(app.packageName) != null) return app.packageName
            }
        }
        return null
    }

    private fun openAppAndSearch(appName: String, searchQuery: String): Boolean {
        val norm = appName.lowercase().replace(Regex("[^a-z0-9]"), "")
        val q = searchQuery.trim()
        if (q.isEmpty()) return launchInstalledApp(appName)
        val encoded = Uri.encode(q)

        try {
            when {
                norm == "youtube" || norm == "yt" -> return openYouTubeQuery(q)
                norm == "chrome" || norm == "google" || norm == "browser" -> {
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com/search?q=$encoded")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
                norm == "maps" || norm == "googlemaps" || norm == "map" -> {
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=$encoded")).apply {
                        setPackage("com.google.android.apps.maps")
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
                norm == "playstore" || norm == "play" -> {
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("market://search?q=$encoded&c=apps")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
                norm == "spotify" -> {
                    SpedoAccessibilityService.armMediaAutoPlay("com.spotify.music")
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("spotify:search:$encoded")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
                norm == "youtubemusic" || norm == "ytmusic" -> {
                    SpedoAccessibilityService.armMediaAutoPlay("com.google.android.apps.youtube.music")
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("https://music.youtube.com/search?q=$encoded")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
                norm == "amazon" -> {
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("https://www.amazon.in/s?k=$encoded")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
                norm == "flipkart" -> {
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("https://www.flipkart.com/search?q=$encoded")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(i)
                    return true
                }
            }
        } catch (_: Exception) {}

        val pkg = resolveInstalledPackage(appName)
        if (pkg != null) {
            SpedoAccessibilityService.armInAppSearch(pkg, q)
            val launchIntent = packageManager.getLaunchIntentForPackage(pkg)
            if (launchIntent != null) {
                launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(launchIntent)
                return true
            }
        }
        return false
    }

    private fun launchInstalledApp(query: String): Boolean {
        val norm = query.lowercase().replace(Regex("[^a-z0-9]"), "")
        if (norm.isEmpty()) return false

        val aliasPackages = mapOf(
            "youtube" to "com.google.android.youtube",
            "yt" to "com.google.android.youtube",
            "whatsapp" to "com.whatsapp",
            "wa" to "com.whatsapp",
            "chrome" to "com.android.chrome",
            "instagram" to "com.instagram.android",
            "insta" to "com.instagram.android",
            "facebook" to "com.facebook.katana",
            "fb" to "com.facebook.katana",
            "gmail" to "com.google.android.gm",
            "maps" to "com.google.android.apps.maps",
            "googlemaps" to "com.google.android.apps.maps",
            "playstore" to "com.android.vending",
            "spotify" to "com.spotify.music",
            "telegram" to "org.telegram.messenger"
        )
        aliasPackages[norm]?.let { pkg ->
            val intent = packageManager.getLaunchIntentForPackage(pkg)
            if (intent != null) {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                return true
            }
        }

        val pm = packageManager
        val apps = pm.getInstalledApplications(0)
        for (app in apps) {
            val labelNorm = pm.getApplicationLabel(app).toString().lowercase().replace(Regex("[^a-z0-9]"), "")
            val pkgNorm = app.packageName.lowercase().replace(Regex("[^a-z0-9]"), "")
            if (labelNorm.contains(norm) || norm.contains(labelNorm) || pkgNorm.contains(norm)) {
                val launchIntent = pm.getLaunchIntentForPackage(app.packageName)
                if (launchIntent != null) {
                    launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(launchIntent)
                    return true
                }
            }
        }
        return false
    }

    private fun collectMobileDoctorStats(): Map<String, Any> {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        am.getMemoryInfo(memInfo)
        val totalRamMb = memInfo.totalMem / (1024 * 1024)
        val availRamMb = memInfo.availMem / (1024 * 1024)
        val usedRamMb = (totalRamMb - availRamMb).coerceAtLeast(0)

        val stat = StatFs(Environment.getDataDirectory().path)
        val totalStorageGb = (stat.blockCountLong * stat.blockSizeLong) / (1024.0 * 1024.0 * 1024.0)
        val freeStorageGb = (stat.availableBlocksLong * stat.blockSizeLong) / (1024.0 * 1024.0 * 1024.0)

        val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 300) ?: 300
        val batteryPct = if (level >= 0 && scale > 0) (level * 100) / scale else 0
        val batteryTempC = tempTenths / 10.0

        return mapOf(
            "totalRamMb" to totalRamMb,
            "usedRamMb" to usedRamMb,
            "availRamMb" to availRamMb,
            "totalStorageGb" to String.format("%.1f", totalStorageGb),
            "freeStorageGb" to String.format("%.1f", freeStorageGb),
            "batteryPct" to batteryPct,
            "batteryTempC" to batteryTempC,
            "deviceModel" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "androidVersion" to Build.VERSION.RELEASE,
            "cpuCores" to Runtime.getRuntime().availableProcessors(),
            "cacheKb" to (dirSize(cacheDir) / 1024)
        )
    }

    private fun dirSize(dir: File?): Long {
        if (dir == null || !dir.exists()) return 0L
        var size = 0L
        dir.listFiles()?.forEach { file ->
            size += if (file.isDirectory) dirSize(file) else file.length()
        }
        return size
    }

    private fun clearCacheDir(dir: File?): Long {
        if (dir == null || !dir.exists()) return 0L
        var freed = 0L
        dir.listFiles()?.forEach { file ->
            if (file.isDirectory) {
                freed += clearCacheDir(file)
                file.delete()
            } else {
                val len = file.length()
                if (file.delete()) freed += len
            }
        }
        return freed
    }
}


@OptIn(UnstableApi::class)
private class TimelineTextOverlay(
    private val timelineTexts: List<Map<String, Any?>>
) : BitmapOverlay() {
    private val bitmap = Bitmap.createBitmap(1080, 320, Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(bitmap)
    private val backgroundPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(208, 5, 8, 18)
    }
    private val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 58f
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
    }
    private fun activeTextAt(presentationTimeUs: Long): Map<String, Any?>? {
        val timeMs = presentationTimeUs / 1000L
        return timelineTexts.firstOrNull { item ->
            val startMs = (item["startMs"] as? Number)?.toLong() ?: 0L
            val endMs = (item["endMs"] as? Number)?.toLong() ?: 0L
            timeMs >= startMs && timeMs <= endMs &&
                (item["text"] as? String)?.isNotBlank() == true
        }
    }

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        bitmap.eraseColor(Color.TRANSPARENT)
        val item = activeTextAt(presentationTimeUs) ?: return bitmap
        val text = (item["text"] as? String)?.trim().orEmpty()
        val textLayout = StaticLayout.Builder
            .obtain(text, 0, text.length, textPaint, 960)
            .setAlignment(Layout.Alignment.ALIGN_CENTER)
            .setMaxLines(3)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()
        val pillTop = ((bitmap.height - textLayout.height) / 2f) - 20f
        canvas.drawRoundRect(
            RectF(24f, pillTop, bitmap.width - 24f, pillTop + textLayout.height + 40f),
            28f,
            28f,
            backgroundPaint
        )
        canvas.save()
        canvas.translate(60f, (bitmap.height - textLayout.height) / 2f)
        textLayout.draw(canvas)
        canvas.restore()
        return bitmap
    }

    override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings {
        val active = activeTextAt(presentationTimeUs)
        val isTitle = active?.get("style") == "title"
        return StaticOverlaySettings.Builder()
            .setBackgroundFrameAnchor(0f, if (isTitle) 0.72f else -0.72f)
            .setOverlayFrameAnchor(0f, 0f)
            .setAlphaScale(if (active == null) 0f else 1f)
            .build()
    }
}
