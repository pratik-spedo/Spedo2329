package com.spedo.ai

import android.annotation.SuppressLint
import android.animation.ValueAnimator
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Shader
import android.view.View
import kotlin.math.sin
import android.graphics.drawable.GradientDrawable
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.view.animation.OvershootInterpolator
import android.webkit.WebSettings
import android.webkit.WebView
import android.widget.TextView
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.text.InputType
import androidx.core.app.NotificationCompat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.sqrt

class SpedoOverlayService : Service(), SensorEventListener {

    companion object {
        @Volatile
        var isOverlayActive: Boolean = false
        @Volatile
        var isAppInForeground: Boolean = false
        const val PREFS_NAME = "spedo_living_prefs"
        const val KEY_OVERLAY_ACTIVE = "overlay_was_active"
        const val KEY_COMPANION = "active_companion"
        const val KEY_LIVING_ENABLED = "living_enabled"
        const val KEY_PROACTIVE_VOICE = "proactive_voice_enabled"
        const val KEY_LANGUAGE = "language_code"

        const val ACTION_UPDATE_EMOTION = "com.spedo.ai.OVERLAY_EMOTION"
        const val ACTION_SWITCH_COMPANION = "com.spedo.ai.OVERLAY_SWITCH"
        const val ACTION_SET_LOOK = "com.spedo.ai.OVERLAY_LOOK"
        const val ACTION_SET_LIVING_CONFIG = "com.spedo.ai.OVERLAY_LIVING_CONFIG"
        const val ACTION_SET_DUO_OVERLAY = "com.spedo.ai.OVERLAY_DUO_MODE"
        const val ACTION_SET_DUO_SPEAKER = "com.spedo.ai.OVERLAY_DUO_SPEAKER"
        const val ACTION_SET_STUDIO_DOCKED = "com.spedo.ai.OVERLAY_STUDIO_DOCKED"
        const val ACTION_STOP = "com.spedo.ai.OVERLAY_STOP"
        const val ACTION_UNDOCK_FROM_BOX = "com.spedo.ai.OVERLAY_UNDOCK_FROM_BOX"

        @Volatile
        var instance: SpedoOverlayService? = null

        @Volatile
        var onOverlayTapToggleMic: ((String) -> Unit)? = null

        @Volatile
        var onOverlayQuickAction: ((String, String) -> Unit)? = null

        @Volatile
        var onOverlaySendText: ((String) -> Unit)? = null

        @Volatile
        var onPhoneUnlocked: ((String, String) -> Unit)? = null

        @Volatile
        var onProactiveEvent: ((String, String, String, Boolean, String) -> Unit)? = null

        fun setVoiceWaveActive(active: Boolean) {
            instance?.updateVoiceWaveActive(active)
        }

        fun updateVoiceWaveLevel(level: Float) {
            instance?.setVoiceWaveAmplitude(level)
        }
    }

    private lateinit var windowManager: WindowManager
    private var webView: WebView? = null
    private var secondWebView: WebView? = null
    private var bubbleView: TextView? = null
    private lateinit var params: WindowManager.LayoutParams
    private var secondParams: WindowManager.LayoutParams? = null
    private var duoMode: Boolean = false
    private var bubbleParams: WindowManager.LayoutParams? = null
    private var voiceWaveView: TopVoiceWaveView? = null

    private var activeCompanion: String = "23"
    private var currentEmotion: String = "normal"
    private var livingEnabled: Boolean = true
    private var proactiveVoiceEnabled: Boolean = true
    private var languageCode: String = "gu"
    private var isDocked: Boolean = false
    private var studioDocked: Boolean = false
    private var studioOriginalGeometry: IntArray? = null
    private var batteryInitialized: Boolean = false
    private var isChargingNow: Boolean = false
    private var fullBatterySpoken: Boolean = false
    private var lowBatteryWarned: Boolean = false
    private var lastChargeSpokenAt: Long = 0L
    private var lastHotWarnTime: Long = 0L
    private var lastShakeTime: Long = 0L
    private var lastTiltDispatch: Long = 0L
    private var lastTiltRx: Float = 999f
    private var lastTiltRy: Float = 999f
    private var lastVoiceEvalMs: Long = 0L
    private var lastTapTime: Long = 0L
    private var boxTransition: ValueAnimator? = null
    private var quickControlView: LinearLayout? = null
    private var quickReplyView: TextView? = null
    private var quickLiveButton: TextView? = null
    private var quickBoxParams: WindowManager.LayoutParams? = null
    private var quickLiveActive: Boolean = false
    private var mascotSizeDp: Int = 78
    private var lastUnlockChatAt: Long = 0L
    private var overlayTts: TextToSpeech? = null
    private var overlayTtsReady: Boolean = false
    private var pendingOverlayTtsText: String? = null
    private var overlayFocusRequest: AudioFocusRequest? = null
    private var isMusicVibing: Boolean = false
    private var isDraggingNow: Boolean = false
    private var velX: Float = 0f
    private var velY: Float = 0f
    private var lastPhysicsMs: Long = 0L

    private val handler = Handler(Looper.getMainLooper())
    private var sensorManager: SensorManager? = null
    private var accelerometer: Sensor? = null

    private val contextReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val emotion = intent?.getStringExtra("emotion") ?: return
            if (!isSilentOrDnd()) {
                updateEmotion(emotion)
            }
        }
    }

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            if (intent.action == Intent.ACTION_POWER_CONNECTED) {
                val now = System.currentTimeMillis()
                isChargingNow = true
                lowBatteryWarned = false
                fullBatterySpoken = false
                if (!isSilentOrDnd() && (now - lastChargeSpokenAt) > 6_000L) {
                    lastChargeSpokenAt = now
                    emitProactiveReaction(
                        message = pickLine("charging_start"),
                        emotion = "charging",
                        shouldListen = false,
                        eventType = "charging_start",
                        revertMs = 4800L,
                    )
                }
                return
            }
            val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
            val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
                status == BatteryManager.BATTERY_STATUS_FULL
            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100).coerceAtLeast(1)
            val pct = (level * 100) / scale
            val tempC = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0f
            val now = System.currentTimeMillis()

            // First sticky broadcast only seeds current state — never falsely announce on start
            if (!batteryInitialized) {
                batteryInitialized = true
                isChargingNow = charging
                fullBatterySpoken = (charging && pct >= 100)
                return
            }

            if (charging && !isChargingNow) {
                isChargingNow = true
                lowBatteryWarned = false
                fullBatterySpoken = false
                if (!isSilentOrDnd() && (now - lastChargeSpokenAt) > 6_000L) {
                    lastChargeSpokenAt = now
                    emitProactiveReaction(
                        message = pickLine("charging_start"),
                        emotion = "charging",
                        shouldListen = false,
                        eventType = "charging_start",
                        revertMs = 4800L,
                    )
                }
            } else if (!charging && isChargingNow) {
                isChargingNow = false
                val wasHigh = pct >= 80
                if (currentEmotion == "charging") updateEmotion("normal")
                if (wasHigh && !isSilentOrDnd() && (now - lastChargeSpokenAt) > 6_000L) {
                    lastChargeSpokenAt = now
                    emitProactiveReaction(
                        message = pickLine("charging_unplugged"),
                        emotion = "proud",
                        shouldListen = false,
                        eventType = "charging_unplugged",
                        revertMs = 3800L,
                    )
                }
            }

            if (charging && pct >= 100 && !fullBatterySpoken) {
                fullBatterySpoken = true
                if (!isSilentOrDnd()) {
                    emitProactiveReaction(
                        message = pickLine("battery_full"),
                        emotion = "celebrating",
                        shouldListen = false,
                        eventType = "battery_full",
                        revertMs = 5200L,
                    )
                }
            }

            if (!charging && pct in 1..15 && !lowBatteryWarned) {
                lowBatteryWarned = true
                if (!isSilentOrDnd()) {
                    emitProactiveReaction(
                        message = pickLine("low_battery"),
                        emotion = "care",
                        shouldListen = false,
                        eventType = "low_battery",
                        revertMs = 4800L,
                    )
                }
            } else if (pct > 20) {
                lowBatteryWarned = false
            }

            if (tempC >= 41.0f && (now - lastHotWarnTime) > 15 * 60 * 1000L) {
                lastHotWarnTime = now
                if (!isSilentOrDnd()) {
                    emitProactiveReaction(
                        message = pickLine("hot"),
                        emotion = "hot",
                        shouldListen = false,
                        eventType = "overheat",
                        revertMs = 4800L,
                    )
                }
            }
        }
    }

    private val unlockReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (!livingEnabled || isSilentOrDnd()) return
            if (intent?.action == Intent.ACTION_USER_PRESENT) {
                maybeShowTimeGreeting()
            }
        }
    }

    private val idleDockRunnable = Runnable {
        // Keep 23 & 29 visible inside the screen — never auto-hide/sleep offscreen
    }

    private val hideBubbleRunnable = Runnable {
        removeGlassBubble()
    }

    private val vibeCheckRunnable = object : Runnable {
        override fun run() {
            if (isOverlayActive && livingEnabled) {
                val silent = isSilentOrDnd()
                if (silent) {
                    if (isMusicVibing) {
                        isMusicVibing = false
                        updateEmotion("normal")
                    }
                } else {
                    val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                    val playing = am?.isMusicActive == true
                    if (playing && currentEmotion != "listening" && currentEmotion != "dizzy") {
                        isMusicVibing = true
                        if (isDocked) undockFromEdge()
                        if (currentEmotion != "music") updateEmotion("music")
                    } else if (!playing && isMusicVibing) {
                        isMusicVibing = false
                        updateEmotion("normal")
                        scheduleIdleDock()
                    }
                }
            }
            handler.postDelayed(this, 4000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun dispatchOverlayQuickAction(action: String) {
        val companion = activeCompanion
        val callback = onOverlayQuickAction
        if (callback != null) {
            callback(action, companion)
            return
        }

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_OVERLAY_QUICK_ACTION, action)
            putExtra(MainActivity.EXTRA_OVERLAY_QUICK_COMPANION, companion)
        }
        try {
            startActivity(launchIntent)
        } catch (_: Exception) {
            updateQuickControlReply("Open Spedo AI to use Live Voice Chat.")
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
    override fun onCreate() {
        super.onCreate()
        val prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
        activeCompanion = prefs.getString(KEY_COMPANION, "23") ?: "23"
        // Emotion Engine & Spoken Living Reactions are compulsory ON
        livingEnabled = true
        proactiveVoiceEnabled = true
        languageCode = prefs.getString(KEY_LANGUAGE, "gu") ?: "gu"
        initOverlayTtsIfNeeded()

        if (!startForegroundNotification()) {
            stopSelf()
            return
        }
        if (!Settings.canDrawOverlays(this)) {
            stopSelf()
            return
        }
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        mascotSizeDp = prefs.getInt("mascot_size_dp", 78).coerceIn(48, 128)
        val sizePx = (mascotSizeDp * resources.displayMetrics.density).toInt()
        params = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (resources.displayMetrics.widthPixels - sizePx - 24).coerceAtLeast(24)
            y = 300
        }

        webView = WebView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = true
            @Suppress("DEPRECATION")
            settings.allowFileAccessFromFileURLs = true
            @Suppress("DEPRECATION")
            settings.allowUniversalAccessFromFileURLs = true
            settings.cacheMode = WebSettings.LOAD_DEFAULT
            setLayerType(View.LAYER_TYPE_HARDWARE, null)
            loadCompanionAsset(this, activeCompanion)

            var initialX = 0
            var initialY = 0
            var touchX = 0f
            var touchY = 0f
            var moved = false

            setOnTouchListener { _, event ->
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        handler.removeCallbacks(idleDockRunnable)
                        if (isDocked) undockFromEdge()
                        initialX = params.x
                        initialY = params.y
                        touchX = event.rawX
                        touchY = event.rawY
                        moved = false
                        isDraggingNow = true
                        velX = 0f
                        velY = 0f
                        triggerHaptic(16)
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (event.rawX - touchX).toInt()
                        val dy = (event.rawY - touchY).toInt()
                        if (abs(dx) > 8 || abs(dy) > 8) moved = true
                        params.x = initialX + dx
                        params.y = initialY + dy
                        try {
                            windowManager.updateViewLayout(this, params)
                        } catch (_: Exception) {}
                        if (moved) {
                            setDragPhysics(dx / 8.0, dy / 8.0)
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        isDraggingNow = false
                        setDragPhysics(0.0, 0.0)
                        if (!moved) handleMascotTap()
                        else scheduleIdleDock()
                        true
                    }
                    else -> false
                }
            }
        }

        try {
            windowManager.addView(webView, params)
        } catch (_: Exception) {
            stopSelf()
            return
        }
        val boxPrefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
        val boxDocked = boxPrefs.getBoolean(SpedoBoxWidgetProvider.KEY_MASCOT_DOCKED, false)
        val boxLaunchPending = boxPrefs.getBoolean(SpedoBoxWidgetProvider.KEY_BOX_LAUNCH_PENDING, false)
        if (boxDocked || boxLaunchPending) webView?.visibility = View.GONE
        isOverlayActive = true
        instance = this
        savePrefs()
        SpedoBoxWidgetProvider.updateAll(this)

        registerSafeReceiver(contextReceiver, IntentFilter("com.spedo.ai.CONTEXT_UPDATE"), exported = false)
        val batteryFilter = IntentFilter().apply {
            addAction(Intent.ACTION_BATTERY_CHANGED)
            addAction(Intent.ACTION_POWER_CONNECTED)
        }
        registerSafeReceiver(batteryReceiver, batteryFilter, exported = true)
        registerSafeReceiver(unlockReceiver, IntentFilter(Intent.ACTION_USER_PRESENT), exported = true)

        sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        accelerometer = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        if (livingEnabled && accelerometer != null) {
            sensorManager?.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_UI)
        }

        scheduleIdleDock()
        handler.postDelayed(vibeCheckRunnable, 4000)
        // First spontaneous friendly check-in after 4 min, then every 10 min when screen is active
        handler.postDelayed(spontaneousCheckInRunnable, 4 * 60 * 1000L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!::params.isInitialized) {
            stopSelf()
            return START_NOT_STICKY
        }
        when (intent?.action) {
            ACTION_SET_DUO_OVERLAY -> {
                val enable = intent.getBooleanExtra("enabled", false)
                setDuoOverlayInternal(enable)
            }
            ACTION_SET_DUO_SPEAKER -> {
                val speaker = intent.getStringExtra("speaker") ?: ""
                val emotion = intent.getStringExtra("emotion") ?: "speaking"
                applyDuoSpeakerInternal(speaker, emotion)
            }
            ACTION_SET_STUDIO_DOCKED -> {
                setStudioDocked(intent.getBooleanExtra("enabled", false))
            }
            ACTION_STOP -> {
                getSharedPreferences(PREFS_NAME, MODE_PRIVATE).edit()
                    .putBoolean(KEY_OVERLAY_ACTIVE, false).apply()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UNDOCK_FROM_BOX -> {
                val mascot = intent.getStringExtra(SpedoBoxWidgetProvider.EXTRA_MASCOT)
                    ?.takeIf { it == "29" } ?: activeCompanion
                activeCompanion = mascot
                webView?.let { loadCompanionAsset(it, activeCompanion) }
                val anchorX = intent.getIntExtra(SpedoBoxWidgetProvider.EXTRA_ANCHOR_X, -1)
                val anchorY = intent.getIntExtra(SpedoBoxWidgetProvider.EXTRA_ANCHOR_Y, -1)
                animateMascotOutOfBox(anchorX, anchorY)
            }
            ACTION_SWITCH_COMPANION -> {
                val comp = intent.getStringExtra("companion") ?: "23"
                if (!duoMode && comp != activeCompanion) {
                    activeCompanion = comp
                    savePrefs()
                    webView?.let { loadCompanionAsset(it, activeCompanion) }
                    voiceWaveView?.setCompanion(activeCompanion)
                    SpedoBoxWidgetProvider.updateAll(this)
                }
            }
            ACTION_UPDATE_EMOTION -> {
                val emotion = intent.getStringExtra("emotion") ?: "normal"
                if (isDocked && emotion != "docked" && emotion != "sleepy" && emotion != "tired_resting") {
                    undockFromEdge()
                }
                updateEmotion(emotion)
                if (emotion == "normal") scheduleIdleDock()
            }
            ACTION_SET_LOOK -> {
                val lx = intent.getDoubleExtra("x", 0.0)
                val ly = intent.getDoubleExtra("y", 0.0)
                setLook(lx, ly)
            }
            ACTION_SET_LIVING_CONFIG -> {
                if (intent.hasExtra("livingEnabled")) {
                    livingEnabled = intent.getBooleanExtra("livingEnabled", true)
                    if (livingEnabled && accelerometer != null) {
                        sensorManager?.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_UI)
                    } else {
                        sensorManager?.unregisterListener(this)
                        if (isDocked) undockFromEdge()
                        updateEmotion("normal")
                    }
                }
                if (intent.hasExtra("proactiveVoiceEnabled")) {
                    proactiveVoiceEnabled = intent.getBooleanExtra("proactiveVoiceEnabled", true)
                }
                val lang = intent.getStringExtra("language")
                if (!lang.isNullOrEmpty()) {
                    languageCode = lang
                }
                savePrefs()
            }
            else -> {
                val comp = intent?.getStringExtra("companion")
                if (!duoMode && !comp.isNullOrEmpty() && comp != activeCompanion) {
                    activeCompanion = comp
                    savePrefs()
                    webView?.let { loadCompanionAsset(it, activeCompanion) }
                }
            }
        }
        return START_STICKY
    }

    fun setStudioDocked(enabled: Boolean) {
        if (!::params.isInitialized || studioDocked == enabled) return
        val metrics = resources.displayMetrics
        val density = metrics.density
        val companionSize = (52 * density).toInt()
        if (enabled) {
            studioOriginalGeometry = intArrayOf(
                params.x, params.y, params.width, params.height,
                secondParams?.x ?: 0, secondParams?.y ?: 0,
                secondParams?.width ?: 0, secondParams?.height ?: 0,
            )
            val margin = (8 * density).toInt()
            params.width = companionSize
            params.height = companionSize
            params.x = (metrics.widthPixels - companionSize - margin).coerceAtLeast(margin)
            params.y = (44 * density).toInt()
            webView?.alpha = 0.68f
            try {
                webView?.let { windowManager.updateViewLayout(it, params) }
            } catch (_: Exception) {}
            secondParams?.let { second ->
                second.width = companionSize
                second.height = companionSize
                second.x = (params.x - companionSize - (6 * density).toInt()).coerceAtLeast(margin)
                second.y = params.y
                secondWebView?.alpha = 0.68f
                try {
                    secondWebView?.let { windowManager.updateViewLayout(it, second) }
                } catch (_: Exception) {}
            }
        } else {
            val geometry = studioOriginalGeometry
            if (geometry != null) {
                params.x = geometry[0]
                params.y = geometry[1]
                params.width = geometry[2]
                params.height = geometry[3]
                webView?.alpha = 1f
                try {
                    webView?.let { windowManager.updateViewLayout(it, params) }
                } catch (_: Exception) {}
                secondParams?.let { second ->
                    second.x = geometry[4]
                    second.y = geometry[5]
                    second.width = geometry[6]
                    second.height = geometry[7]
                    secondWebView?.alpha = 1f
                    try {
                        secondWebView?.let { windowManager.updateViewLayout(it, second) }
                    } catch (_: Exception) {}
                }
            }
            studioOriginalGeometry = null
        }
        studioDocked = enabled
    }

    fun animateMascotIntoBox() {
        handler.post {
            val mascotView = webView ?: return@post
            if (!isOverlayActive || mascotView.visibility != View.VISIBLE || boxTransition?.isRunning == true) return@post
            closeQuickControlBox()
            val prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
            val metrics = resources.displayMetrics
            val width = params.width
            val height = params.height
            val startCenterX = params.x + width / 2
            val startCenterY = params.y + height / 2
            val savedX = prefs.getInt(SpedoBoxWidgetProvider.KEY_WIDGET_CENTER_X, -1)
            val savedY = prefs.getInt(SpedoBoxWidgetProvider.KEY_WIDGET_CENTER_Y, -1)
            val targetCenterX = if (savedX >= 0) savedX else metrics.widthPixels / 2
            val targetCenterY = if (savedY >= 0) savedY else metrics.heightPixels - (72 * metrics.density).toInt()
            prefs.edit()
                .putInt(SpedoBoxWidgetProvider.KEY_RETURN_X, params.x)
                .putInt(SpedoBoxWidgetProvider.KEY_RETURN_Y, params.y)
                .putString(SpedoBoxWidgetProvider.KEY_ACTIVE_MASCOT, activeCompanion)
                .putString(KEY_COMPANION, activeCompanion)
                .apply()

            boxTransition?.cancel()
            boxTransition = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 350L
                addUpdateListener { animator ->
                    val progress = animator.animatedValue as Float
                    params.x = (startCenterX + (targetCenterX - startCenterX) * progress).toInt() - width / 2
                    params.y = (startCenterY + (targetCenterY - startCenterY) * progress).toInt() - height / 2
                    mascotView.scaleX = 1f - 0.8f * progress
                    mascotView.scaleY = 1f - 0.8f * progress
                    mascotView.alpha = 1f - progress
                    try { windowManager.updateViewLayout(mascotView, params) } catch (_: Exception) {}
                }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    private var cancelled = false

                    override fun onAnimationCancel(animation: android.animation.Animator) {
                        cancelled = true
                    }

                    override fun onAnimationEnd(animation: android.animation.Animator) {
                        if (cancelled || boxTransition !== animation) return
                        mascotView.visibility = View.GONE
                        mascotView.scaleX = 1f
                        mascotView.scaleY = 1f
                        mascotView.alpha = 1f
                        prefs.edit()
                            .putBoolean(SpedoBoxWidgetProvider.KEY_MASCOT_DOCKED, true)
                            .putBoolean(SpedoBoxWidgetProvider.KEY_BOX_LAUNCH_PENDING, false)
                            .putString(SpedoBoxWidgetProvider.KEY_ACTIVE_MASCOT, activeCompanion)
                            .apply()
                        boxTransition = null
                        SpedoBoxWidgetProvider.updateAll(this@SpedoOverlayService)
                    }
                })
                start()
            }
        }
    }

    private fun animateMascotOutOfBox(anchorX: Int, anchorY: Int) {
        handler.post {
            val mascotView = webView ?: return@post
            val prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
            val metrics = resources.displayMetrics
            val width = params.width
            val height = params.height
            val fallbackX = metrics.widthPixels / 2
            val fallbackY = metrics.heightPixels - (72 * metrics.density).toInt()
            val startCenterX = if (anchorX >= 0) anchorX else prefs.getInt(SpedoBoxWidgetProvider.KEY_WIDGET_CENTER_X, fallbackX)
            val startCenterY = if (anchorY >= 0) anchorY else prefs.getInt(SpedoBoxWidgetProvider.KEY_WIDGET_CENTER_Y, fallbackY)
            val targetX = prefs.getInt(SpedoBoxWidgetProvider.KEY_RETURN_X, (metrics.widthPixels - width - (24 * metrics.density).toInt()).coerceAtLeast(0))
                .coerceIn(0, (metrics.widthPixels - width).coerceAtLeast(0))
            val targetY = prefs.getInt(SpedoBoxWidgetProvider.KEY_RETURN_Y, (metrics.heightPixels / 3).coerceAtLeast(0))
                .coerceIn(0, (metrics.heightPixels - height).coerceAtLeast(0))

            activeCompanion = prefs.getString(SpedoBoxWidgetProvider.KEY_ACTIVE_MASCOT, activeCompanion)
                ?.takeIf { it == "29" } ?: "23"
            params.x = startCenterX - width / 2
            params.y = startCenterY - height / 2
            mascotView.scaleX = 0.2f
            mascotView.scaleY = 0.2f
            mascotView.alpha = 0.38f
            mascotView.visibility = View.VISIBLE
            try { windowManager.updateViewLayout(mascotView, params) } catch (_: Exception) {}
            prefs.edit()
                .putBoolean(SpedoBoxWidgetProvider.KEY_BOX_LAUNCH_PENDING, false)
                .putString(KEY_COMPANION, activeCompanion)
                .putString(SpedoBoxWidgetProvider.KEY_ACTIVE_MASCOT, activeCompanion)
                .apply()
            savePrefs()
            SpedoBoxWidgetProvider.updateAll(this@SpedoOverlayService)

            boxTransition?.cancel()
            boxTransition = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 400L
                interpolator = OvershootInterpolator(1.25f)
                addUpdateListener { animator ->
                    val progress = animator.animatedValue as Float
                    params.x = (startCenterX + (targetX + width / 2 - startCenterX) * progress).toInt() - width / 2
                    params.y = (startCenterY + (targetY + height / 2 - startCenterY) * progress).toInt() - height / 2
                    val scale = 0.2f + 0.8f * progress
                    mascotView.scaleX = scale
                    mascotView.scaleY = scale
                    mascotView.alpha = (0.38f + 0.62f * progress).coerceIn(0f, 1f)
                    try { windowManager.updateViewLayout(mascotView, params) } catch (_: Exception) {}
                }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    private var cancelled = false

                    override fun onAnimationCancel(animation: android.animation.Animator) {
                        cancelled = true
                    }

                    override fun onAnimationEnd(animation: android.animation.Animator) {
                        if (cancelled || boxTransition !== animation) return
                        params.x = targetX
                        params.y = targetY
                        mascotView.scaleX = 1f
                        mascotView.scaleY = 1f
                        mascotView.alpha = 1f
                        try { windowManager.updateViewLayout(mascotView, params) } catch (_: Exception) {}
                        boxTransition = null
                    }
                })
                start()
            }
        }
    }

    private fun handleMascotTap() {
        val now = System.currentTimeMillis()
        if (now - lastTapTime in 1L..340L) {
            lastTapTime = 0L
            toggleQuickControlBox()
            triggerHaptic(24)
        } else {
            lastTapTime = now
            handler.postDelayed({
                if (lastTapTime == now) {
                    lastTapTime = 0L
                    openSpedoApp()
                }
            }, 360L)
        }
    }

    private fun openSpedoApp() {
        try {
            val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
                ?.apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP
                    )
                }
            if (launchIntent != null) startActivity(launchIntent)
        } catch (_: Exception) {}
    }

    private fun toggleQuickControlBox() {
        if (quickControlView != null) {
            closeQuickControlBox()
            return
        }
        val density = resources.displayMetrics.density
        fun dp(value: Int) = (value * density).toInt()
        val border = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(2), dp(2), dp(2), dp(2))
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(
                    Color.parseColor("#FF4081"),
                    Color.parseColor("#784BA0"),
                    Color.parseColor("#00E5FF"),
                ),
            ).apply { cornerRadius = dp(24).toFloat() }
        }
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(13), dp(16), dp(14))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#F2050508"))
                cornerRadius = dp(22).toFloat()
            }
        }
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = false
            clipToPadding = false
        }
        scroll.addView(card, android.view.ViewGroup.LayoutParams(-1, -2))
        border.addView(scroll, LinearLayout.LayoutParams(-1, -1))
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        header.addView(TextView(this).apply {
            text = "S  QUICK CONTROLS"
            setTextColor(Color.WHITE)
            textSize = 15f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }, LinearLayout.LayoutParams(0, dp(34), 1f))
        header.addView(TextView(this).apply {
            text = "×"
            textSize = 26f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            background = roundedQuickButton(dp(17), Color.parseColor("#1AFFFFFF")).apply {
                setStroke(dp(1), Color.parseColor("#33FFFFFF"))
            }
            setOnClickListener { closeQuickControlBox() }
        }, LinearLayout.LayoutParams(dp(34), dp(34)))
        card.addView(header)
        val liveButton = TextView(this).apply {
            text = "◉  Live Voice Chat"
            textSize = 14f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), 0, dp(12), 0)
            background = quickLiveButtonBackground(quickLiveActive)
            setTypeface(
                android.graphics.Typeface.DEFAULT,
                if (quickLiveActive) android.graphics.Typeface.BOLD else android.graphics.Typeface.NORMAL,
            )
            setOnClickListener { dispatchOverlayQuickAction("overlay_toggle_live") }
        }
        quickLiveButton = liveButton
        liveButton.text = if (quickLiveActive) "◉  Stop Live Voice Chat" else "◉  Live Voice Chat"
        card.addView(liveButton, LinearLayout.LayoutParams(-1, dp(46)).apply { topMargin = dp(9) })
        val micButton = TextView(this).apply {
            text = "🎙  Start Normal Mic"
            textSize = 14f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), 0, dp(12), 0)
            background = roundedQuickButton(dp(13), Color.parseColor("#0D101A")).apply {
                setStroke(dp(1), Color.parseColor("#00E5FF"))
            }
            setOnClickListener { dispatchOverlayQuickAction("overlay_toggle_normal_mic") }
        }
        card.addView(micButton, LinearLayout.LayoutParams(-1, dp(46)).apply { topMargin = dp(8) })
        val goToBoxButton = TextView(this).apply {
            text = "▣  Go to Box"
            textSize = 14f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), 0, dp(12), 0)
            background = roundedQuickButton(dp(13), Color.parseColor("#140D16")).apply {
                setStroke(dp(1), Color.parseColor("#FF4081"))
            }
            setOnClickListener {
                closeQuickControlBox()
                animateMascotIntoBox()
            }
        }
        card.addView(goToBoxButton, LinearLayout.LayoutParams(-1, dp(44)).apply { topMargin = dp(8) })
        val input = EditText(this).apply {
            hint = "Ask Spedo anything…"
            setHintTextColor(Color.parseColor("#80FFFFFF"))
            setTextColor(Color.WHITE)
            textSize = 14f
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            maxLines = 3
            setPadding(dp(12), dp(9), dp(12), dp(9))
            background = roundedQuickButton(dp(14), Color.parseColor("#0A0C14")).apply {
                setStroke(dp(1), Color.parseColor("#33FFFFFF"))
            }
            setOnFocusChangeListener { view, hasFocus ->
                view.background = roundedQuickButton(dp(14), Color.parseColor("#0A0C14")).apply {
                    setStroke(
                        dp(1),
                        if (hasFocus) Color.parseColor("#00E5FF") else Color.parseColor("#33FFFFFF"),
                    )
                }
            }
        }
        card.addView(input, LinearLayout.LayoutParams(-1, dp(76)).apply { topMargin = dp(10) })
        val sendButton = TextView(this).apply {
            text = "Send to Spedo AI  ➜"
            textSize = 14f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(Color.parseColor("#FF4081"), Color.parseColor("#00E5FF")),
            ).apply { cornerRadius = dp(13).toFloat() }
            setOnClickListener {
                val text = input.text.toString().trim()
                if (text.isNotEmpty()) {
                    onOverlaySendText?.invoke(text)
                    input.text?.clear()
                    updateQuickControlReply("Spedo is thinking…")
                }
            }
        }
        card.addView(sendButton, LinearLayout.LayoutParams(-1, dp(42)).apply { topMargin = dp(8) })
        val reply = TextView(this).apply {
            text = "Replies appear here"
            setTextColor(Color.parseColor("#D6E2F0"))
            textSize = 12f
            maxLines = 3
            setPadding(dp(10), dp(9), dp(10), dp(9))
            background = roundedQuickButton(dp(14), Color.parseColor("#0A0C14")).apply {
                setStroke(dp(1), Color.parseColor("#22FFFFFF"))
            }
        }
        quickReplyView = reply
        card.addView(reply)
        val sizeRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        sizeRow.addView(TextView(this).apply {
            text = "Mascot size"
            setTextColor(Color.rgb(205, 207, 220))
            textSize = 12f
        }, LinearLayout.LayoutParams(0, dp(38), 1f))
        for ((label, delta) in listOf("−" to -8, "+" to 8)) {
            sizeRow.addView(TextView(this).apply {
                text = label
                textSize = 20f
                gravity = Gravity.CENTER
                setTextColor(Color.WHITE)
                background = roundedQuickButton(dp(10), Color.parseColor("#0D101A")).apply {
                    setStroke(dp(1), Color.parseColor("#4D00E5FF"))
                }
                setOnClickListener { changeMascotSize(delta) }
            }, LinearLayout.LayoutParams(dp(42), dp(36)).apply { leftMargin = dp(7) })
        }
        card.addView(sizeRow, LinearLayout.LayoutParams(-1, dp(38)).apply { topMargin = dp(5) })
        val width = dp(300)
        val metrics = resources.displayMetrics
        val height = dp(400).coerceAtMost((metrics.heightPixels - dp(16)).coerceAtLeast(dp(220)))
        val lp = WindowManager.LayoutParams(
            width,
            height,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (params.x - width - dp(8)).coerceIn(dp(8), (metrics.widthPixels - width - dp(8)).coerceAtLeast(dp(8)))
            y = params.y.coerceIn(dp(8), (metrics.heightPixels - height - dp(24)).coerceAtLeast(dp(8)))
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        }
        quickControlView = border
        quickBoxParams = lp
        try {
            windowManager.addView(border, lp)
        } catch (_: Exception) {
            quickControlView = null
            quickBoxParams = null
        }
    }

    private fun roundedQuickButton(radius: Int, color: Int): GradientDrawable =
        GradientDrawable().apply { setColor(color); cornerRadius = radius.toFloat() }

    private fun quickLiveButtonBackground(active: Boolean): android.graphics.drawable.Drawable {
        val density = resources.displayMetrics.density
        val radius = (13 * density).toInt()
        if (active) {
            return GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(Color.parseColor("#FF4081"), Color.parseColor("#2979FF"), Color.parseColor("#00E5FF")),
            ).apply { cornerRadius = radius.toFloat() }
        }

        val borderWidth = (2 * density).toInt().coerceAtLeast(1)
        val outer = GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            intArrayOf(Color.parseColor("#FF4081"), Color.parseColor("#00E5FF")),
        ).apply { cornerRadius = radius.toFloat() }
        val inner = GradientDrawable().apply {
            setColor(Color.parseColor("#14101C"))
            cornerRadius = (radius - borderWidth).coerceAtLeast(0).toFloat()
        }
        return android.graphics.drawable.LayerDrawable(arrayOf(outer, inner)).apply {
            setLayerInset(1, borderWidth, borderWidth, borderWidth, borderWidth)
        }
    }

    private fun changeMascotSize(delta: Int) {
        if (studioDocked) return
        val density = resources.displayMetrics.density
        mascotSizeDp = (mascotSizeDp + delta).coerceIn(48, 128)
        val size = (mascotSizeDp * density).toInt()
        params.width = size
        params.height = size
        secondParams?.let { it.width = size; it.height = size }
        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit().putInt("mascot_size_dp", mascotSizeDp).apply()
        try { webView?.let { windowManager.updateViewLayout(it, params) } } catch (_: Exception) {}
        try { secondParams?.let { second -> secondWebView?.let { windowManager.updateViewLayout(it, second) } } } catch (_: Exception) {}
    }

    fun updateQuickControlState(liveActive: Boolean, reply: String? = null) {
        handler.post {
            quickLiveActive = liveActive
            quickLiveButton?.apply {
                text = if (liveActive) "◉  Stop Live Voice Chat" else "◉  Live Voice Chat"
                background = quickLiveButtonBackground(liveActive)
                setTypeface(
                    android.graphics.Typeface.DEFAULT,
                    if (liveActive) android.graphics.Typeface.BOLD else android.graphics.Typeface.NORMAL,
                )
            }
            if (!reply.isNullOrBlank()) updateQuickControlReply(reply)
        }
    }

    fun updateQuickControlReply(reply: String) {
        handler.post { quickReplyView?.text = reply.take(180) }
    }

    private fun closeQuickControlBox() {
        val view = quickControlView ?: return
        try { windowManager.removeView(view) } catch (_: Exception) {}
        quickControlView = null
        quickReplyView = null
        quickLiveButton = null
        quickBoxParams = null
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (!isOverlayActive || !livingEnabled || event?.sensor?.type != Sensor.TYPE_ACCELEROMETER) return
        val ax = event.values[0]
        val ay = event.values[1]
        val az = event.values[2]
        val now = System.currentTimeMillis()

        val gForce = sqrt((ax * ax + ay * ay + az * az).toDouble()) / SensorManager.GRAVITY_EARTH
        if (gForce > 2.35 && (now - lastShakeTime) > 4000L) {
            lastShakeTime = now
            if (!isSilentOrDnd()) {
                if (isDocked) undockFromEdge()
                triggerDizzyVibration()
                updateEmotion("dizzy")
                showGlassBubble(localized("shake"))
                handler.postDelayed({
                    if (currentEmotion == "dizzy") updateEmotion("normal")
                    scheduleIdleDock()
                }, 2600)
            }
            return
        }

        if (!studioDocked && !isDraggingNow && (now - lastPhysicsMs) >= 32L) {
            lastPhysicsMs = now
            val metrics = resources.displayMetrics
            val margin = (8 * metrics.density).toInt()
            val topBottomMargin = (34 * metrics.density).toInt()
            val gap = (10 * metrics.density).toInt()
            val minX = if (duoMode && secondWebView != null && activeCompanion == "29") {
                margin + params.width + gap
            } else {
                margin
            }
            val maxX = if (duoMode && secondWebView != null && activeCompanion == "23") {
                (metrics.widthPixels - (params.width * 2 + gap) - margin).coerceAtLeast(minX)
            } else {
                (metrics.widthPixels - params.width - margin).coerceAtLeast(minX)
            }
            val maxY = (metrics.heightPixels - params.height - topBottomMargin).coerceAtLeast(topBottomMargin)

            // Left / Right tilt
            if (abs(ax) > 1.05f) {
                velX = (velX * 0.72f) + (-ax * 3.4f)
            } else {
                velX *= 0.78f
            }
            velX = velX.coerceIn(-48f, 48f)

            // Up / Down tilt (calibrated around natural portrait holding angle ~6.2, slower & smoother)
            val tiltY = ay - 6.2f
            if (abs(tiltY) > 1.35f) {
                velY = (velY * 0.80f) + (tiltY * 0.95f)
            } else {
                velY *= 0.78f
            }
            velY = velY.coerceIn(-13f, 13f)

            var moved = false
            if (abs(velX) > 0.6f) {
                val nextX = (params.x + velX.toInt()).coerceIn(minX, maxX)
                if (abs(nextX - params.x) >= 2) {
                    params.x = nextX
                    moved = true
                } else if (nextX == minX || nextX == maxX) {
                    velX = 0f
                }
            }
            if (abs(velY) > 0.45f) {
                val nextY = (params.y + velY.toInt()).coerceIn(topBottomMargin, maxY)
                if (abs(nextY - params.y) >= 2) {
                    params.y = nextY
                    moved = true
                } else if (nextY == topBottomMargin || nextY == maxY) {
                    velY = 0f
                }
            }
            if (moved) {
                isDocked = false
                try {
                    webView?.let { windowManager.updateViewLayout(it, params) }
                } catch (_: Exception) {}
                if (duoMode) {
                    val lp2 = secondParams
                    val wv2 = secondWebView
                    if (lp2 != null && wv2 != null) {
                        val otherComp = if (activeCompanion == "29") "23" else "29"
                        lp2.x = if (otherComp == "23") {
                            (params.x - params.width - gap).coerceAtLeast(margin)
                        } else {
                            (params.x + params.width + gap).coerceAtMost(metrics.widthPixels - params.width - margin)
                        }
                        lp2.y = params.y
                        try {
                            windowManager.updateViewLayout(wv2, lp2)
                        } catch (_: Exception) {}
                    }
                }
            }
        }

        if ((now - lastTiltDispatch) > 110L) {
            val rx = ((ay - 5.5f) * 2.2f).coerceIn(-16f, 16f)
            val ry = (-ax * 2.4f).coerceIn(-16f, 16f)
            if (abs(rx - lastTiltRx) > 0.6f || abs(ry - lastTiltRy) > 0.6f) {
                lastTiltDispatch = now
                lastTiltRx = rx
                lastTiltRy = ry
                handler.post {
                    webView?.evaluateJavascript("window.setTilt && window.setTilt($rx, $ry);", null)
                    if (duoMode) {
                        secondWebView?.evaluateJavascript("window.setTilt && window.setTilt($rx, $ry);", null)
                    }
                }
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun dockToNearestEdge() {
        val metrics = resources.displayMetrics
        val margin = (10 * metrics.density).toInt()
        val maxX = (metrics.widthPixels - params.width - margin).coerceAtLeast(margin)
        params.x = params.x.coerceIn(margin, maxX)
        isDocked = false
        try {
            webView?.let { windowManager.updateViewLayout(it, params) }
        } catch (_: Exception) {}
    }

    private fun undockFromEdge() {
        val metrics = resources.displayMetrics
        val margin = (14 * metrics.density).toInt()
        params.x = params.x.coerceIn(margin, (metrics.widthPixels - params.width - margin).coerceAtLeast(margin))
        isDocked = false
        try {
            webView?.let { windowManager.updateViewLayout(it, params) }
        } catch (_: Exception) {}
        if (currentEmotion == "docked") updateEmotion("normal")
    }

    private fun scheduleIdleDock() {
        handler.removeCallbacks(idleDockRunnable)
        if (livingEnabled) {
            handler.postDelayed(idleDockRunnable, 45000)
        }
    }

    private fun maybeShowTimeGreeting() {
        val now = System.currentTimeMillis()
        val cal = Calendar.getInstance()
        val hour = cal.get(Calendar.HOUR_OF_DAY)
        val minute = cal.get(Calendar.MINUTE)
        val mins = hour * 60 + minute
        val todayKey = SimpleDateFormat("yyyyMMdd", Locale.US).format(Date(now))
        val prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)

        // Check special once-per-day proactive check-in slots first!
        val slot: Triple<String, String, Boolean>? = when {
            mins in (5 * 60)..(10 * 60 + 59) -> Triple("morning", "greeting", true)
            mins in (12 * 60 + 30)..(15 * 60) -> Triple("lunch", "care", true)
            mins in (17 * 60)..(19 * 60) -> Triple("evening", "happy", true)
            mins in (19 * 60 + 30)..(22 * 60) -> Triple("dinner", "care", true)
            hour >= 23 || mins <= (4 * 60 + 30) -> Triple("night", "tired", false)
            else -> null
        }

        if (slot != null) {
            val (slotName, emotion, askAndListen) = slot
            val slotPrefKey = "slot_done_$slotName"
            if (prefs.getString(slotPrefKey, "") != todayKey) {
                prefs.edit().putString(slotPrefKey, todayKey).apply()
                lastUnlockChatAt = now
                val msg = pickLine("unlock_$slotName")
                emitProactiveReaction(
                    message = msg,
                    emotion = emotion,
                    shouldListen = askAndListen,
                    eventType = "unlock_$slotName",
                    revertMs = 5200L,
                )
                return
            }
        }

        // Between special daily slots, still greet & speak reliably after a 3-min pause!
        if (now - lastUnlockChatAt < 3 * 60 * 1000L) return
        lastUnlockChatAt = now
        val visualKey = when {
            mins in (5 * 60)..(11 * 60 + 59) -> "unlock_morning"
            mins in (12 * 60)..(15 * 60 + 30) -> "unlock_lunch"
            mins in (15 * 60 + 31)..(19 * 60 + 15) -> "unlock_evening"
            mins in (19 * 60 + 16)..(22 * 60 + 59) -> "unlock_dinner"
            else -> "unlock_night"
        }
        val msg = pickLine(visualKey)
        val shouldAskListen = !(hour >= 23 || mins <= (4 * 60 + 30))
        emitProactiveReaction(
            message = msg,
            emotion = if (visualKey == "unlock_lunch" || visualKey == "unlock_dinner") "care" else if (visualKey == "unlock_night") "tired" else "greeting",
            shouldListen = shouldAskListen,
            eventType = visualKey,
            revertMs = 4800L,
        )
    }

    private fun emitProactiveReaction(
        message: String,
        emotion: String,
        shouldListen: Boolean,
        eventType: String,
        revertMs: Long,
    ) {
        if (message.isBlank()) return
        if (isDocked) undockFromEdge()
        triggerHaptic(18)
        updateEmotion(emotion)
        showGlassBubble(message)
        if (!isSilentOrDnd()) {
            val listener = onProactiveEvent
            // Only delegate to Flutter when Activity is genuinely visible in foreground.
            // On home/lock screen or other apps, speak DIRECTLY so Android never drops it!
            if (isAppInForeground && listener != null) {
                listener.invoke(activeCompanion, message, emotion, shouldListen, eventType)
            } else {
                speakWithOverlayTts(message)
            }
        }
        handler.postDelayed({
            if (currentEmotion == emotion) updateEmotion("normal")
        }, revertMs)
    }

    private val spontaneousCheckInRunnable = object : Runnable {
        override fun run() {
            try {
                if (isOverlayActive && !duoMode && !isSilentOrDnd() && currentEmotion == "normal") {
                    val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
                    val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                    val interactive = pm?.isInteractive == true
                    val playingMusic = am?.isMusicActive == true
                    val fgPkg = SpedoAccessibilityService.currentForegroundPackage
                    val inSensitive = fgPkg.isNotEmpty() &&
                        SpedoNotificationListenerService.isSensitivePackage(fgPkg)
                    if (interactive && !playingMusic && !inSensitive) {
                        val cal = Calendar.getInstance()
                        val mins = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
                        val msg = when {
                            mins in (12 * 60 + 30)..(14 * 60 + 30) -> pickLine("unlock_lunch")
                            mins in (19 * 60 + 30)..(21 * 60 + 30) -> pickLine("unlock_dinner")
                            else -> pickLine("spontaneous_chat")
                        }
                        emitProactiveReaction(
                            message = msg,
                            emotion = if (mins in (12 * 60 + 30)..(14 * 60 + 30) ||
                                mins in (19 * 60 + 30)..(21 * 60 + 30)
                            ) "care" else "greeting",
                            shouldListen = true,
                            eventType = "spontaneous_chat",
                            revertMs = 5200L,
                        )
                    }
                }
            } catch (_: Exception) {}
            handler.postDelayed(this, 10 * 60 * 1000L)
        }
    }

    private fun initOverlayTtsIfNeeded() {
        handler.post {
            if (overlayTts != null) return@post
            try {
                // Explicitly prefer Google TTS so Gujarati speaks reliably on Samsung OneUI Core
                overlayTts = TextToSpeech(applicationContext, { status ->
                    if (status == TextToSpeech.SUCCESS) {
                        overlayTtsReady = true
                        val queued = pendingOverlayTtsText
                        pendingOverlayTtsText = null
                        if (!queued.isNullOrBlank()) {
                            configureAndSpeakOverlayTts(queued)
                        }
                    } else {
                        try {
                            overlayTts?.shutdown()
                        } catch (_: Exception) {}
                        overlayTts = TextToSpeech(applicationContext) { fallbackStatus ->
                            overlayTtsReady = (fallbackStatus == TextToSpeech.SUCCESS)
                            if (overlayTtsReady) {
                                val queued = pendingOverlayTtsText
                                pendingOverlayTtsText = null
                                if (!queued.isNullOrBlank()) {
                                    configureAndSpeakOverlayTts(queued)
                                }
                            }
                        }
                    }
                }, "com.google.android.tts")
            } catch (_: Exception) {
                try {
                    overlayTts = TextToSpeech(applicationContext) { status ->
                        overlayTtsReady = (status == TextToSpeech.SUCCESS)
                        if (overlayTtsReady) {
                            val queued = pendingOverlayTtsText
                            pendingOverlayTtsText = null
                            if (!queued.isNullOrBlank()) {
                                configureAndSpeakOverlayTts(queued)
                            }
                        }
                    }
                } catch (_: Exception) {}
            }
        }
    }

    private fun requestOverlaySpeechFocus() {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .build()
                overlayFocusRequest = req
                am.requestAudioFocus(req)
            } else {
                @Suppress("DEPRECATION")
                am.requestAudioFocus(null, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            }
        } catch (_: Exception) {}
    }

    private fun abandonOverlaySpeechFocus() {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                overlayFocusRequest?.let { am.abandonAudioFocusRequest(it) }
                overlayFocusRequest = null
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(null)
            }
        } catch (_: Exception) {}
    }

    private fun speakWithOverlayTts(text: String) {
        handler.post {
            try {
                if (overlayTts == null) {
                    pendingOverlayTtsText = text
                    initOverlayTtsIfNeeded()
                } else if (!overlayTtsReady) {
                    pendingOverlayTtsText = text
                } else {
                    configureAndSpeakOverlayTts(text)
                }
            } catch (_: Exception) {}
        }
    }

    private fun configureAndSpeakOverlayTts(text: String) {
        val tts = overlayTts ?: return
        try {
            requestOverlaySpeechFocus()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                tts.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
            }
            val preferred = when (languageCode) {
                "gu" -> Locale("gu", "IN")
                "hi" -> Locale("hi", "IN")
                else -> Locale("en", "IN")
            }
            var res = tts.setLanguage(preferred)
            if (res == TextToSpeech.LANG_MISSING_DATA || res == TextToSpeech.LANG_NOT_SUPPORTED) {
                res = tts.setLanguage(Locale("hi", "IN"))
            }
            if (res == TextToSpeech.LANG_MISSING_DATA || res == TextToSpeech.LANG_NOT_SUPPORTED) {
                tts.setLanguage(Locale("en", "IN"))
            }
            if (activeCompanion == "23") {
                tts.setPitch(0.58f)
                tts.setSpeechRate(0.98f)
            } else {
                tts.setPitch(1.26f)
                tts.setSpeechRate(0.95f)
            }
            tts.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) {
                    abandonOverlaySpeechFocus()
                }
                @Deprecated("Deprecated in Java")
                override fun onError(utteranceId: String?) {
                    abandonOverlaySpeechFocus()
                }
            })
            tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "spedo_proactive_${System.currentTimeMillis()}")
        } catch (_: Exception) {
            abandonOverlaySpeechFocus()
        }
    }

    private fun pickLine(key: String): String {
        val options: List<String> = when (languageCode) {
            "gu" -> when (key) {
                "charging_start" -> listOf(
                    "વાહ! ચાર્જિંગ શરૂ થઈ ગયું! હવે ફૂલ એનર્જી!",
                    "ઓહ! પાવર મળી ગયો — ચાર્જિંગ સ્ટાર્ટ!",
                    "ચાર્જિંગ ચાલુ! મારી બેટરી ખુશ થઈ ગઈ!"
                )
                "charging_unplugged" -> listOf(
                    "ચાર્જિંગ પૂરું! હવે હું ફૂલ એનર્જી સાથે રેડી છું!",
                    "પાવર પેક રેડી — ચાલો ધમાલ કરીએ!"
                )
                "battery_full" -> listOf(
                    "બેટરી ૧૦૦% ફુલ થઈ ગઈ! હવે ચાર્જર કાઢી શકો છો.",
                    "ફુલ ચાર્જ! એનર્જી લેવલ મેક્સિમમ!"
                )
                "low_battery" -> listOf(
                    "બેટરી ઓછી થઈ ગઈ છે, મને ચાર્જિંગમાં મૂકો ને!",
                    "અરે, એનર્જી ઓછી છે — થોડીવાર ચાર્જર લગાવી દો!"
                )
                "hot" -> listOf(
                    "ફોન બહુ ગરમ થઈ ગયો છે, થોડીવાર આરામ આપીએ!",
                    "ઓહ, ફોન ગરમ લાગે છે — થોડો બ્રેક લો!"
                )
                "unlock_morning" -> listOf(
                    "ગુડ મોર્નિંગ! કેમ છો? આજે શું પ્લાન છે?",
                    "સુપ્રભાત! સારી ઊંઘ આવી? બોલો આજે શું કરીએ?",
                    "હેય ગુડ મોર્નિંગ! હું તૈયાર છું — તમારો દિવસ કેવો શરૂ થયો?"
                )
                "unlock_lunch" -> listOf(
                    "બપોર થઈ ગઈ, જમી લીધું?",
                    "હેય! લંચ ટાઈમ છે — જમી લીધું કે બાકી છે?",
                    "બપોરે કેમ ચાલે છે? જમી લીધું ને?"
                )
                "unlock_evening" -> listOf(
                    "ગુડ ઇવનિંગ! આજનો દિવસ કેવો ગયો?",
                    "સાંજ પડી ગઈ — કંઈ ખાસ થયું આજે?",
                    "હેય! થાક લાગ્યો કે હજી ફૂલ એનર્જી છે?"
                )
                "unlock_dinner" -> listOf(
                    "રાત પડી ગઈ — જમી લીધું કે બાકી છે?",
                    "હેય, ડિનર થઈ ગયું? આજે શું બનાવ્યું?",
                    "સાંજનું જમવાનું થઈ ગયું?"
                )
                "unlock_night" -> listOf(
                    "બહુ મોડું થઈ ગયું છે, હવે થોડો આરામ કરો!",
                    "મોડી રાત થઈ — ઊંઘો હવે, કાલે ફરી મળીશું!"
                )
                "spontaneous_chat" -> listOf(
                    "હાય! શું ચાલે છે? થોડી વાર વાતો કરીએ?",
                    "અરે, પાણી પીવાનું ભૂલતા નહીં! મજામાં છો ને?",
                    "હું અહીં જ છું — કોઈ કામ હોય કે કંટાળો આવે તો મને બોલાવજો!",
                    "કેમ ચાલે છે તમારું કામ? થોડો બ્રેક લેવો હોય તો બોલો!"
                )
                else -> listOf(localized(key))
            }
            "hi" -> when (key) {
                "charging_start" -> listOf(
                    "वाह! चार्जिंग शुरू हो गई! अब फुल एनर्जी!",
                    "ओह! पावर मिल गई — चार्जिंग स्टार्ट!",
                    "चार्जिंग चालू! मेरी बैटरी खुश हो गई!"
                )
                "charging_unplugged" -> listOf(
                    "चार्जिंग पूरी! अब मैं फुल एनर्जी के साथ तैयार हूँ!",
                    "पावर पैक रेडी — चलिए काम शुरू करें!"
                )
                "battery_full" -> listOf(
                    "बैटरी 100% फुल हो गई! अब चार्जर निकाल सकते हैं।",
                    "फुल चार्ज! एनर्जी लेवल मैक्सिमम!"
                )
                "low_battery" -> listOf(
                    "बैटरी कम हो गई है, मुझे चार्जिंग में लगा दीजिए!",
                    "अरे एनर्जी कम है — थोड़ा चार्ज कर दीजिए!"
                )
                "hot" -> listOf(
                    "फोन काफी गर्म हो गया है, थोड़ा आराम दीजिए!",
                    "ओह, फोन गर्म लग रहा है — छोटा ब्रेक लीजिए!"
                )
                "unlock_morning" -> listOf(
                    "गुड मॉर्निंग! कैसे हो? आज क्या प्लान है?",
                    "सुप्रभात! अच्छी नींद आई? बोलो आज क्या करें?",
                    "हे गुड मॉर्निंग! मैं तैयार हूँ — दिन कैसा शुरू हुआ?"
                )
                "unlock_lunch" -> listOf(
                    "दोपहर हो गई, खाना खा लिया?",
                    "हे! लंच टाइम है — खाना खा लिया या बाकी है?",
                    "दोपहर कैसी चल रही है? लंच हो गया?"
                )
                "unlock_evening" -> listOf(
                    "गुड इवनिंग! आज का दिन कैसा रहा?",
                    "शाम हो गई — आज कुछ खास हुआ?",
                    "हे! थकान लगी या अभी भी फुल एनर्जी है?"
                )
                "unlock_dinner" -> listOf(
                    "रात हो गई — डिनर कर लिया या बाकी है?",
                    "हे, खाना हो गया? आज क्या बना?"
                )
                "unlock_night" -> listOf(
                    "काफी देर हो गई है, अब थोड़ा आराम कीजिए!",
                    "देर रात हो गई — अब सो जाइए, कल मिलते हैं!"
                )
                "spontaneous_chat" -> listOf(
                    "हे! क्या चल रहा है? थोड़ी देर बात करें?",
                    "पानी पीना मत भूलना! सब ठीक चल रहा है?",
                    "मैं यहीं हूँ — कोई काम हो या बोर हो रहे हो तो बताओ!"
                )
                else -> listOf(localized(key))
            }
            else -> when (key) {
                "charging_start" -> listOf(
                    "Awesome! Charging started — powering up!",
                    "Yay! Juice is flowing — full energy incoming!",
                    "Charger connected! Feeling supercharged!"
                )
                "charging_unplugged" -> listOf(
                    "All charged up and ready to roll!",
                    "Full energy — let us get things done!"
                )
                "battery_full" -> listOf(
                    "Battery is at 100 percent! You can unplug now.",
                    "Fully charged! Energy at maximum!"
                )
                "low_battery" -> listOf(
                    "Battery is getting low — plug me in soon!",
                    "Running low on energy — time for a quick charge!"
                )
                "hot" -> listOf(
                    "Phone is getting warm — let us give it a quick breather.",
                    "Whoa, feeling warm here! Short break recommended."
                )
                "unlock_morning" -> listOf(
                    "Good morning! How are you feeling today?",
                    "Morning! Slept well? What is our plan today?",
                    "Hey, good morning! Ready when you are!"
                )
                "unlock_lunch" -> listOf(
                    "It is afternoon — did you have lunch yet?",
                    "Hey! Lunch check — have you eaten?",
                    "Hope your afternoon is going great! Did you grab lunch?"
                )
                "unlock_evening" -> listOf(
                    "Good evening! How was your day?",
                    "Evening! Anything fun happen today?",
                    "Hey! Still got energy or winding down?"
                )
                "unlock_dinner" -> listOf(
                    "Evening check-in — did you have dinner yet?",
                    "Hey, dinner done or still deciding?"
                )
                "unlock_night" -> listOf(
                    "It is pretty late — time to get some rest!",
                    "Late night! Rest well, we can pick up tomorrow."
                )
                "spontaneous_chat" -> listOf(
                    "Hey! What are you up to? Want to chat for a minute?",
                    "Quick reminder — drink some water! Doing good?",
                    "I am right here whenever you want to talk or get something done!"
                )
                else -> listOf(localized(key))
            }
        }
        val clean = options.filter { it.isNotBlank() }
        if (clean.isEmpty()) return ""
        val idx = (System.currentTimeMillis() / 1000L).toInt().let { abs(it) % clean.size }
        return clean[idx]
    }

    private fun showGlassBubble(message: String) {
        if (!isOverlayActive || message.isBlank()) return
        handler.post {
            removeGlassBubble()
            val density = resources.displayMetrics.density
            val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }

            val accent = if (activeCompanion == "29") Color.parseColor("#F472B6") else Color.parseColor("#38BDF8")
            val bg = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = 18 * density
                setColor(Color.argb(225, 10, 16, 32))
                setStroke((1.3f * density).toInt().coerceAtLeast(1), accent)
            }

            val tv = TextView(this).apply {
                text = message
                setTextColor(Color.parseColor("#F8FAFC"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
                setPadding((14 * density).toInt(), (8 * density).toInt(), (14 * density).toInt(), (8 * density).toInt())
                background = bg
                maxWidth = (240 * density).toInt()
            }

            val bp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                overlayType,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = params.x.coerceIn(16, (resources.displayMetrics.widthPixels - (220 * density).toInt()).coerceAtLeast(16))
                y = (params.y - (50 * density).toInt()).coerceAtLeast((48 * density).toInt())
            }

            try {
                windowManager.addView(tv, bp)
                bubbleView = tv
                bubbleParams = bp
                handler.removeCallbacks(hideBubbleRunnable)
                handler.postDelayed(hideBubbleRunnable, 2900)
            } catch (_: Exception) {}
        }
    }

    private fun removeGlassBubble() {
        bubbleView?.let {
            try {
                windowManager.removeView(it)
            } catch (_: Exception) {}
        }
        bubbleView = null
        bubbleParams = null
    }

    private fun isSilentOrDnd(): Boolean {
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (am != null && am.ringerMode != AudioManager.RINGER_MODE_NORMAL) return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val filter = nm?.currentInterruptionFilter ?: NotificationManager.INTERRUPTION_FILTER_ALL
            if (filter != NotificationManager.INTERRUPTION_FILTER_ALL &&
                filter != NotificationManager.INTERRUPTION_FILTER_UNKNOWN
            ) {
                return true
            }
        }
        return false
    }

    private fun triggerHaptic(ms: Long) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator?.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE))
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                v?.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE))
            }
        } catch (_: Exception) {}
    }

    private fun triggerDizzyVibration() {
        try {
            val timings = longArrayOf(0L, 45L, 70L, 55L, 85L, 40L, 95L, 28L)
            val amps = intArrayOf(0, 110, 0, 145, 0, 95, 0, 55)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator?.vibrate(VibrationEffect.createWaveform(timings, amps, -1))
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                v?.vibrate(VibrationEffect.createWaveform(timings, amps, -1))
            } else {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                @Suppress("DEPRECATION")
                v?.vibrate(timings, -1)
            }
        } catch (_: Exception) {}
    }

    private fun localized(key: String): String {
        return when (languageCode) {
            "gu" -> when (key) {
                "morning" -> "સુપ્રભાત! $activeCompanion તૈયાર છે"
                "night" -> "મોડું થઈ ગયું છે, હવે આરામ કરો"
                "charging" -> "ચાર્જિંગ શરૂ! એનર્જી ફુલ થઈ રહી છે"
                "low_battery" -> "બેટરી ઓછી છે, ચાર્જિંગમાં મૂકો ને"
                "hot" -> "ફોન બહુ ગરમ થઈ ગયો છે, થોડીવાર આરામ આપો"
                "shake" -> "અરે ધીમે હલાવો, ચક્કર આવે છે!"
                "switched" -> "હવે સાથી $activeCompanion એક્ટિવ છે"
                "mic_on" -> "🎤 માઈક ચાલુ — બોલો શું કામ છે?"
                "mic_off" -> "🔇 માઈક બંધ કર્યું"
                "unlock_morning" -> "સુપ્રભાત! આજે શું પ્લાન છે? કોઈ કામ હોય તો મને ટેપ કરજો"
                "unlock_afternoon" -> "હેય! બપોરે કેમ ચાલે છે? કંઈ મદદ જોઈએ તો બોલજો"
                "unlock_evening" -> "ગુડ ઇવનિંગ! આજનો દિવસ કેવો ગયો? વાત કરવી હોય તો ટેપ કરો"
                "unlock_night" -> "હાય! મોડી રાતે જાગો છો? કંઈ કામ હોય તો હું અહીં જ છું"
                else -> ""
            }
            "hi" -> when (key) {
                "morning" -> "सुप्रभात! $activeCompanion तैयार है"
                "night" -> "काफी देर हो गई है, अब आराम करें"
                "charging" -> "चार्जिंग शुरू! एनर्जी बढ़ रही है"
                "low_battery" -> "बैटरी कम है, कृपया चार्ज करें"
                "hot" -> "फोन काफी गर्म है, थोड़ा आराम दें"
                "shake" -> "अरे धीरे हिलाओ, चक्कर आ रहे हैं!"
                "switched" -> "अब साथी $activeCompanion सक्रिय है"
                "mic_on" -> "🎤 माइक चालू — बोलिए क्या काम है?"
                "mic_off" -> "🔇 माइक बंद कर दिया"
                "unlock_morning" -> "सुप्रभात! आज क्या प्लान है? कोई काम हो तो मुझे टैप करें"
                "unlock_afternoon" -> "हे! दोपहर कैसी चल रही है? कुछ मदद चाहिए तो बताइए"
                "unlock_evening" -> "गुड इवनिंग! आज का दिन कैसा रहा? बात करनी हो तो टैप करें"
                "unlock_night" -> "हाय! देर रात तक जाग रहे हैं? कोई काम हो तो मैं यहीं हूँ"
                else -> ""
            }
            else -> when (key) {
                "morning" -> "Good morning! $activeCompanion is ready"
                "night" -> "It is late, get some rest"
                "charging" -> "Charging started! Powering up"
                "low_battery" -> "Battery is low, plug in soon"
                "hot" -> "Phone is getting warm, take a short break"
                "shake" -> "Whoa, easy! Getting dizzy!"
                "switched" -> "Companion $activeCompanion is now active"
                "mic_on" -> "🎤 Mic ON — what can I do for you?"
                "mic_off" -> "🔇 Mic turned OFF"
                "unlock_morning" -> "Good morning! Ready to start the day? Tap me anytime."
                "unlock_afternoon" -> "Hey! How is your afternoon going? Let me know if you need anything."
                "unlock_evening" -> "Good evening! How was your day? Tap me if you want to chat."
                "unlock_night" -> "Hey, still up? I am right here if you need anything."
                else -> ""
            }
        }
    }

    private fun savePrefs() {
        getSharedPreferences(PREFS_NAME, MODE_PRIVATE).edit()
            .putBoolean(KEY_OVERLAY_ACTIVE, isOverlayActive)
            .putString(KEY_COMPANION, activeCompanion)
            .putString(SpedoBoxWidgetProvider.KEY_ACTIVE_MASCOT, activeCompanion)
            .putBoolean(KEY_LIVING_ENABLED, livingEnabled)
            .putBoolean(KEY_PROACTIVE_VOICE, proactiveVoiceEnabled)
            .putString(KEY_LANGUAGE, languageCode)
            .apply()
    }

    private fun registerSafeReceiver(receiver: BroadcastReceiver, filter: IntentFilter, exported: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val flag = if (exported) Context.RECEIVER_EXPORTED else Context.RECEIVER_NOT_EXPORTED
            registerReceiver(receiver, filter, flag)
        } else {
            registerReceiver(receiver, filter)
        }
    }

    private fun loadCompanionAsset(wv: WebView, companion: String) {
        val fileName = if (companion == "29") "companion_29.html" else "companion_23.html"
        wv.loadUrl("file:///android_asset/flutter_assets/assets/companions/$fileName")
    }

    private fun ensureVoiceWaveView() {
        if (voiceWaveView != null) return
        try {
            val v = TopVoiceWaveView(this)
            val heightPx = TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP,
                42f,
                resources.displayMetrics
            ).toInt()
            val wType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else
                @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                heightPx,
                wType,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                x = 0
                y = 0
            }
            windowManager.addView(v, lp)
            voiceWaveView = v
        } catch (_: Exception) {}
    }

    private fun removeVoiceWaveViewSync() {
        voiceWaveView?.let {
            try { windowManager.removeView(it) } catch (_: Exception) {}
        }
        voiceWaveView = null
    }

    fun updateVoiceWaveActive(active: Boolean) {
        handler.post {
            if (active) {
                ensureVoiceWaveView()
                voiceWaveView?.setCompanion(activeCompanion)
                voiceWaveView?.setActive(true)
            } else {
                voiceWaveView?.setActive(false)
                webView?.evaluateJavascript("window.setVoiceLevel && window.setVoiceLevel(0);", null)
            }
        }
    }

    fun setVoiceWaveAmplitude(level: Float) {
        val now = System.currentTimeMillis()
        val shouldEvalWeb = (now - lastVoiceEvalMs) >= 85L
        if (shouldEvalWeb) {
            lastVoiceEvalMs = now
        }
        handler.post {
            voiceWaveView?.setLevel(level)
            if (shouldEvalWeb) {
                val safe = level.coerceIn(0f, 1f)
                webView?.evaluateJavascript("window.setVoiceLevel && window.setVoiceLevel($safe);", null)
            }
        }
    }

    private fun updateEmotion(emotion: String) {
        val cleanEmotion = when (emotion.lowercase().trim()) {
            "docked" -> "normal"
            "advance_search" -> "searching"
            "reading_screen", "reading_book" -> "reading"
            "movie_mode" -> "movie"
            "tired_resting" -> "tired"
            else -> emotion.lowercase().trim()
        }
        currentEmotion = cleanEmotion
        handler.post {
            webView?.evaluateJavascript("window.setEmotion && window.setEmotion('$cleanEmotion');", null)
        }
    }

    private fun setLook(x: Double, y: Double) {
        handler.post {
            webView?.evaluateJavascript("window.setLook && window.setLook($x, $y);", null)
        }
    }

    private fun setDragPhysics(dx: Double, dy: Double) {
        handler.post {
            webView?.evaluateJavascript("window.setDrag && window.setDrag($dx, $dy);", null)
        }
    }

    private fun setDuoOverlayInternal(enable: Boolean) {
        if (enable == duoMode) {
            if (enable && secondWebView == null) {
                createSecondCompanionOverlay()
            }
            return
        }
        duoMode = enable
        if (enable) {
            val metrics = resources.displayMetrics
            val sizePx = params.width
            val gap = (10 * metrics.density).toInt()
            val totalW = sizePx * 2 + gap
            val baseX = ((metrics.widthPixels - totalW) / 2).coerceAtLeast(16)
            val baseY = (metrics.heightPixels * 0.14f).toInt().coerceAtLeast(90)
            params.x = if (activeCompanion == "23") baseX else baseX + sizePx + gap
            params.y = baseY
            isDocked = false
            try {
                webView?.let { windowManager.updateViewLayout(it, params) }
            } catch (_: Exception) {}
            createSecondCompanionOverlay(baseX, baseY, sizePx, gap)
        } else {
            removeSecondCompanionOverlay()
            updateEmotion("normal")
            scheduleIdleDock()
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
    private fun createSecondCompanionOverlay(
        baseX: Int? = null,
        baseY: Int? = null,
        sizePxArg: Int? = null,
        gapArg: Int? = null,
    ) {
        if (secondWebView != null) return
        val metrics = resources.displayMetrics
        val sizePx = sizePxArg ?: params.width
        val gap = gapArg ?: (10 * metrics.density).toInt()
        val otherComp = if (activeCompanion == "29") "23" else "29"
        val startX = (if (baseX != null) {
            if (otherComp == "23") baseX else baseX + sizePx + gap
        } else {
            if (otherComp == "23") params.x - sizePx - gap
            else params.x + sizePx + gap
        }).coerceIn(12, (metrics.widthPixels - sizePx - 12).coerceAtLeast(12))
        val startY = baseY ?: params.y

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val lp = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = startX
            y = startY
        }

        val wv2 = WebView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = true
            @Suppress("DEPRECATION")
            settings.allowFileAccessFromFileURLs = true
            @Suppress("DEPRECATION")
            settings.allowUniversalAccessFromFileURLs = true
            settings.cacheMode = WebSettings.LOAD_DEFAULT
            setLayerType(View.LAYER_TYPE_HARDWARE, null)
            loadCompanionAsset(this, otherComp)

            var ix = 0
            var iy = 0
            var tx = 0f
            var ty = 0f
            var moved = false
            setOnTouchListener { _, event ->
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        ix = lp.x
                        iy = lp.y
                        tx = event.rawX
                        ty = event.rawY
                        moved = false
                        triggerHaptic(14)
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (event.rawX - tx).toInt()
                        val dy = (event.rawY - ty).toInt()
                        if (abs(dx) > 8 || abs(dy) > 8) moved = true
                        lp.x = ix + dx
                        lp.y = iy + dy
                        try {
                            windowManager.updateViewLayout(this, lp)
                        } catch (_: Exception) {}
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (!moved) handleMascotTap()
                        true
                    }
                    else -> false
                }
            }
        }

        try {
            windowManager.addView(wv2, lp)
            secondWebView = wv2
            secondParams = lp
        } catch (_: Exception) {}
    }

    private fun removeSecondCompanionOverlay() {
        secondWebView?.let {
            try {
                windowManager.removeView(it)
            } catch (_: Exception) {}
            it.destroy()
        }
        secondWebView = null
        secondParams = null
    }

    private fun applyDuoSpeakerInternal(speaker: String, emotion: String = "speaking") {
        val safeEmo = when (emotion.lowercase().trim()) {
            "advance_search" -> "searching"
            "reading_screen", "reading_book" -> "reading"
            "movie_mode" -> "movie"
            "tired_resting" -> "tired"
            "normal", "" -> "speaking"
            else -> emotion.lowercase().trim()
        }
        if (!duoMode) {
            updateEmotion(if (speaker.isEmpty()) "normal" else safeEmo)
            return
        }
        val otherComp = if (activeCompanion == "29") "23" else "29"
        handler.post {
            if (speaker.isEmpty()) {
                webView?.evaluateJavascript("window.setEmotion && window.setEmotion('normal');", null)
                secondWebView?.evaluateJavascript("window.setEmotion && window.setEmotion('normal');", null)
                voiceWaveView?.setActive(false)
                return@post
            }
            val primarySpeaking = speaker == activeCompanion
            webView?.evaluateJavascript(
                if (primarySpeaking) {
                    "window.setEmotion && window.setEmotion('$safeEmo'); window.setLook && window.setLook(0, 0);"
                } else {
                    val lookDir = if (activeCompanion == "23") 0.85 else -0.85
                    "window.setEmotion && window.setEmotion('normal'); window.setLook && window.setLook($lookDir, 0);"
                },
                null,
            )
            secondWebView?.evaluateJavascript(
                if (!primarySpeaking) {
                    "window.setEmotion && window.setEmotion('$safeEmo'); window.setLook && window.setLook(0, 0);"
                } else {
                    val lookDir = if (otherComp == "23") 0.85 else -0.85
                    "window.setEmotion && window.setEmotion('normal'); window.setLook && window.setLook($lookDir, 0);"
                },
                null,
            )
            ensureVoiceWaveView()
            voiceWaveView?.setCompanion(speaker)
            voiceWaveView?.setActive(true)
        }
    }

    private fun startForegroundNotification(): Boolean {
        val channelId = "spedo_overlay_channel"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Spedo Companion Overlay",
                NotificationManager.IMPORTANCE_LOW
            )
            val nm = getSystemService(NotificationManager::class.java)
            nm?.createNotificationChannel(channel)
        }
        val notification: Notification = NotificationCompat.Builder(this, channelId)
            .setContentTitle("Spedo AI Companion Active")
            .setContentText("Companion $activeCompanion is living on your device")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .build()
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(2329, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(2329, notification)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        closeQuickControlBox()
        isOverlayActive = false
        instance = null
        removeVoiceWaveViewSync()
        handler.removeCallbacksAndMessages(null)
        sensorManager?.unregisterListener(this)
        removeGlassBubble()
        for (r in listOf(contextReceiver, batteryReceiver, unlockReceiver)) {
            try {
                unregisterReceiver(r)
            } catch (_: Exception) {}
        }
        removeSecondCompanionOverlay()
        abandonOverlaySpeechFocus()
        pendingOverlayTtsText = null
        try {
            overlayTts?.stop()
            overlayTts?.shutdown()
        } catch (_: Exception) {}
        overlayTts = null
        overlayTtsReady = false
        webView?.let {
            try {
                windowManager.removeView(it)
            } catch (_: Exception) {}
            it.destroy()
        }
        webView = null
        super.onDestroy()
    }
}

class TopVoiceWaveView(context: Context) : View(context) {
    private var isActive = false
    private var targetLevel = 0.12f
    private var currentLevel = 0.0f
    private var alphaFactor = 0.0f
    private var phase = 0.0f

    private val wavePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeWidth = 8f
    }
    private val glowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeWidth = 18f
    }
    private val path = Path()
    private var cachedGrad: LinearGradient? = null
    private var companionId: String = "23"

    private fun rebuildGradient(w: Int) {
        if (w <= 0) return
        val colors = if (companionId == "29") {
            intArrayOf(
                Color.parseColor("#BE185D"),
                Color.parseColor("#F472B6"),
                Color.parseColor("#FBCFE8"),
                Color.parseColor("#FDE68A"),
            )
        } else {
            intArrayOf(
                Color.parseColor("#0284C7"),
                Color.parseColor("#38BDF8"),
                Color.parseColor("#7DD3FC"),
                Color.parseColor("#0EA5E9"),
            )
        }
        cachedGrad = LinearGradient(
            0f, 0f, w.toFloat(), 0f,
            colors,
            floatArrayOf(0f, 0.34f, 0.68f, 1f),
            Shader.TileMode.CLAMP,
        )
    }

    fun setCompanion(id: String) {
        val norm = if (id == "29") "29" else "23"
        if (norm != companionId) {
            companionId = norm
            rebuildGradient(width)
            postInvalidateOnAnimation()
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        rebuildGradient(w)
    }

    fun setActive(active: Boolean) {
        isActive = active
        if (active) {
            visibility = VISIBLE
            postInvalidateOnAnimation()
        } else {
            targetLevel = 0f
            postInvalidateOnAnimation()
        }
    }

    fun setLevel(level: Float) {
        targetLevel = level.coerceIn(0.08f, 1.0f)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return

        val goalAlpha = if (isActive) 1f else 0f
        alphaFactor += (goalAlpha - alphaFactor) * 0.22f
        currentLevel += (targetLevel - currentLevel) * 0.28f
        phase += 0.24f + currentLevel * 0.16f

        if (!isActive && alphaFactor < 0.02f) {
            visibility = GONE
            return
        }

        val grad = cachedGrad ?: return
        val centerY = h * 0.56f
        val amp = (h * 0.12f) + (h * 0.36f * currentLevel)

        path.reset()
        val step = 12f
        var x = 0f
        while (x <= w) {
            val norm = x / w
            val envelope = sin(norm * Math.PI).toFloat()
            val y = centerY +
                sin((norm * 10f + phase).toDouble()).toFloat() * amp * envelope +
                sin((norm * 18f - phase * 1.4f).toDouble()).toFloat() * (amp * 0.35f) * envelope
            if (x == 0f) path.moveTo(x, y) else path.lineTo(x, y)
            x += step
        }

        glowPaint.shader = grad
        glowPaint.alpha = (95 * alphaFactor).toInt()
        canvas.drawPath(path, glowPaint)

        wavePaint.shader = grad
        wavePaint.alpha = (255 * alphaFactor).toInt()
        canvas.drawPath(path, wavePaint)

        postInvalidateOnAnimation()
    }
}
