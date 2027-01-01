package com.spedo.ai

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

class SpedoAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var currentForegroundPackage: String = ""
        @Volatile
        var latestScreenSnippet: String = ""
        @Volatile
        var isRunning: Boolean = false
        @Volatile
        var instance: SpedoAccessibilityService? = null

        fun performActionCommand(action: String): Boolean {
            return instance?.executeScreenAction(action) ?: false
        }

        fun readScreenTree(): Map<String, Any> {
            val svc = instance
                ?: return mapOf(
                    "ok" to false,
                    "blocked" to false,
                    "package" to "",
                    "reason" to "accessibility_disabled",
                    "elements" to emptyList<Map<String, Any>>(),
                )
            return svc.collectInteractiveTree()
        }

        fun clickTextOnScreen(targetText: String): Boolean {
            return instance?.performClickByText(targetText) ?: false
        }

        fun typeTextOnScreen(text: String, targetHint: String = ""): Boolean {
            return instance?.performTypeText(text, targetHint) ?: false
        }

        private fun isSensitivePackage(pkg: String): Boolean {
            return SpedoNotificationListenerService.isSensitivePackage(pkg)
        }
        @Volatile
        var pendingWhatsAppAutoSend: Boolean = false
        @Volatile
        var pendingWhatsAppAutoSendAt: Long = 0L

        fun armWhatsAppAutoSend() {
            pendingWhatsAppAutoSend = true
            pendingWhatsAppAutoSendAt = System.currentTimeMillis()
        }
        @Volatile
        var pendingYouTubeAutoPlay: Boolean = false
        @Volatile
        var pendingYouTubeAutoPlayAt: Long = 0L
        @Volatile
        var pendingMediaAutoPlayPackage: String = ""
        @Volatile
        var pendingMediaAutoPlayAt: Long = 0L

        fun armYouTubeAutoPlay() {
            pendingYouTubeAutoPlay = true
            pendingYouTubeAutoPlayAt = System.currentTimeMillis()
        }

        fun armMediaAutoPlay(pkg: String) {
            pendingMediaAutoPlayPackage = pkg
            pendingMediaAutoPlayAt = System.currentTimeMillis()
        }

        @Volatile
        var pendingSearchPackage: String = ""
        @Volatile
        var pendingSearchQuery: String = ""
        @Volatile
        var pendingSearchAt: Long = 0L
        @Volatile
        var pendingSearchClickedBarAt: Long = 0L

        fun armInAppSearch(pkg: String, query: String) {
            pendingSearchPackage = pkg
            pendingSearchQuery = query.trim()
            pendingSearchAt = System.currentTimeMillis()
            pendingSearchClickedBarAt = 0L
        }
    }

    private val videoPackages = setOf(
        "com.google.android.youtube",
        "com.netflix.mediaclient",
        "com.amazon.avod.thirdpartyclient",
        "in.startv.hotstar",
        "com.mxtech.videoplayer.ad",
        "org.videolan.vlc"
    )

    private val musicPackages = setOf(
        "com.spotify.music",
        "com.google.android.apps.youtube.music",
        "com.gaana",
        "com.jio.media.jiobeats",
        "com.bsbportal.music"
    )

    private val readingPackages = setOf(
        "com.amazon.kindle",
        "com.adobe.reader",
        "com.google.android.apps.docs",
        "com.android.chrome",
        "com.whatsapp"
    )

    override fun onServiceConnected() {
        super.onServiceConnected()
        isRunning = true
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        val pkg = event.packageName?.toString() ?: return
        val now = System.currentTimeMillis()

        if (pkg != currentForegroundPackage && pkg != "com.spedo.ai") {
            currentForegroundPackage = pkg
            val suggestedEmotion = when {
                videoPackages.contains(pkg) -> "movie_mode"
                musicPackages.contains(pkg) -> "music"
                readingPackages.contains(pkg) -> "reading_screen"
                else -> "normal"
            }
            val broadcast = Intent("com.spedo.ai.CONTEXT_UPDATE").apply {
                setPackage(packageName)
                putExtra("package", pkg)
                putExtra("emotion", suggestedEmotion)
            }
            sendBroadcast(broadcast)
        }

        if (isSensitivePackage(pkg)) {
            latestScreenSnippet = ""
            return
        }

        val root = rootInActiveWindow ?: return

        if (pendingWhatsAppAutoSend) {
            if (now - pendingWhatsAppAutoSendAt > 15000L) {
                pendingWhatsAppAutoSend = false
            } else if (pkg == "com.whatsapp") {
                val sendNodes = root.findAccessibilityNodeInfosByViewId("com.whatsapp:id/send")
                if (!sendNodes.isNullOrEmpty()) {
                    sendNodes[0].performAction(AccessibilityNodeInfo.ACTION_CLICK)
                    pendingWhatsAppAutoSend = false
                }
            }
        }

        if (pendingYouTubeAutoPlay) {
            if (now - pendingYouTubeAutoPlayAt > 12000L) {
                pendingYouTubeAutoPlay = false
            } else if (pkg == "com.google.android.youtube") {
                if (now - pendingYouTubeAutoPlayAt >= 900L && tryClickFirstMediaResult(root)) {
                    pendingYouTubeAutoPlay = false
                }
            }
        }

        if (pendingMediaAutoPlayPackage.isNotEmpty()) {
            if (now - pendingMediaAutoPlayAt > 12000L) {
                pendingMediaAutoPlayPackage = ""
            } else if (pkg == pendingMediaAutoPlayPackage) {
                if (now - pendingMediaAutoPlayAt >= 900L && tryClickFirstMediaResult(root)) {
                    pendingMediaAutoPlayPackage = ""
                }
            }
        }

        // Universal in-app search when armed (open <app> and search <query>)
        if (pendingSearchPackage.isNotEmpty() && pendingSearchQuery.isNotEmpty()) {
            if (now - pendingSearchAt > 12000L) {
                pendingSearchPackage = ""
                pendingSearchQuery = ""
            } else if (pkg == pendingSearchPackage && now - pendingSearchAt >= 650L) {
                if (tryPerformInAppSearch(root, pendingSearchQuery, now)) {
                    pendingSearchPackage = ""
                    pendingSearchQuery = ""
                }
            }
        }

        val sb = StringBuilder()
        collectText(root, sb, 0)
        if (sb.isNotEmpty()) {
            latestScreenSnippet = sb.toString().take(600)
        }
    }

    private fun tryClickFirstMediaResult(root: AccessibilityNodeInfo): Boolean {
        val screenH = resources.displayMetrics.heightPixels
        val minTop = (screenH * 0.14f).toInt()
        val maxBottom = (screenH * 0.86f).toInt()
        val candidate = findPlayableNode(root, minTop, maxBottom, 0)
        if (candidate != null) {
            return candidate.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        }
        return false
    }

    private fun findPlayableNode(
        node: AccessibilityNodeInfo?,
        minTop: Int,
        maxBottom: Int,
        depth: Int
    ): AccessibilityNodeInfo? {
        if (node == null || depth > 9) return null
        val rect = Rect()
        node.getBoundsInScreen(rect)
        val desc = node.contentDescription?.toString()?.trim() ?: ""
        val txt = node.text?.toString()?.trim() ?: ""
        val label = if (desc.isNotEmpty()) desc else txt
        val lower = label.lowercase()

        val isNavOrControl = lower == "home" || lower == "shorts" || lower == "subscriptions" ||
            lower == "library" || lower == "you" || lower == "search" || lower == "back" ||
            lower == "filter" || lower == "more options" || lower.contains("navigate up") ||
            lower.contains("voice search") || lower.contains("cast") || lower.contains("notifications")

        if (node.isClickable &&
            rect.top >= minTop &&
            rect.bottom <= maxBottom &&
            rect.height() >= 110 &&
            rect.width() >= 260 &&
            label.length >= 6 &&
            !isNavOrControl
        ) {
            return node
        }

        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findPlayableNode(child, minTop, maxBottom, depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun tryPerformInAppSearch(root: AccessibilityNodeInfo, query: String, now: Long): Boolean {
        val editable = findEditableSearchNode(root, 0)
        if (editable != null) {
            editable.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
            editable.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            val args = Bundle()
            args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, query)
            val setOk = editable.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            if (setOk) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    editable.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
                }
                return true
            }
        }
        if (now - pendingSearchClickedBarAt > 1500L) {
            val searchBtn = findSearchTriggerNode(root, 0)
            if (searchBtn != null) {
                pendingSearchClickedBarAt = now
                searchBtn.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            }
        }
        return false
    }

    private fun findEditableSearchNode(node: AccessibilityNodeInfo?, depth: Int): AccessibilityNodeInfo? {
        if (node == null || depth > 10) return null
        val cls = node.className?.toString() ?: ""
        if (node.isEditable || cls.contains("EditText", ignoreCase = true)) {
            return node
        }
        for (i in 0 until node.childCount) {
            val found = findEditableSearchNode(node.getChild(i), depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun findSearchTriggerNode(node: AccessibilityNodeInfo?, depth: Int): AccessibilityNodeInfo? {
        if (node == null || depth > 10) return null
        val desc = node.contentDescription?.toString()?.lowercase() ?: ""
        val txt = node.text?.toString()?.lowercase() ?: ""
        val vid = node.viewIdResourceName?.lowercase() ?: ""
        val looksLikeSearch = desc.contains("search") || txt.contains("search") ||
            vid.contains("search") || desc.contains("શોધો") || desc.contains("खोज")
        if (looksLikeSearch && !desc.contains("voice")) {
            if (node.isClickable) return node
            val p = node.parent
            if (p != null && p.isClickable) return p
        }
        for (i in 0 until node.childCount) {
            val found = findSearchTriggerNode(node.getChild(i), depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun collectText(node: AccessibilityNodeInfo?, sb: StringBuilder, depth: Int) {
        if (node == null || depth > 5 || sb.length > 600) return
        val txt = node.text?.toString()?.trim()
        if (!txt.isNullOrEmpty()) {
            sb.append(txt).append(" ")
        }
        for (i in 0 until node.childCount) {
            collectText(node.getChild(i), sb, depth + 1)
        }
    }

    fun executeScreenAction(action: String): Boolean {
        val act = action.lowercase().trim()
        return when (act) {
            "scroll_down" -> performVerticalSwipe(0.76f, 0.24f, 340L)
            "next_short" -> performVerticalSwipe(0.80f, 0.18f, 220L)
            "scroll_up" -> performVerticalSwipe(0.26f, 0.78f, 340L)
            "prev_short" -> performVerticalSwipe(0.22f, 0.82f, 220L)
            "open_shorts" -> {
                val root = rootInActiveWindow ?: return false
                val node = findNodeByKeywords(root, listOf("shorts", "reels"), 0)
                if (node != null) node.performAction(AccessibilityNodeInfo.ACTION_CLICK) else false
            }
            "open_video" -> {
                val root = rootInActiveWindow ?: return false
                tryClickFirstMediaResult(root)
            }
            "play_pause" -> {
                val root = rootInActiveWindow
                val btn = if (root != null) {
                    findNodeByKeywords(root, listOf("pause video", "play video", "pause", "play"), 0)
                } else null
                if (btn != null) {
                    btn.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                } else {
                    false
                }
            }
            "go_back" -> {
                val ok = performGlobalAction(GLOBAL_ACTION_BACK)
                if (ok) {
                    true
                } else {
                    val root = rootInActiveWindow
                    val btn = if (root != null) {
                        findClickableMatch(root, "navigate up", exact = false, depth = 0)
                            ?: findClickableMatch(root, "back", exact = true, depth = 0)
                            ?: findClickableMatch(root, "go back", exact = false, depth = 0)
                    } else null
                    btn?.performAction(AccessibilityNodeInfo.ACTION_CLICK) ?: false
                }
            }
            "go_home" -> performGlobalAction(GLOBAL_ACTION_HOME)
            "open_notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
            "open_quick_settings" -> performGlobalAction(GLOBAL_ACTION_QUICK_SETTINGS)
            "open_recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
            "take_screenshot" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    performGlobalAction(GLOBAL_ACTION_TAKE_SCREENSHOT)
                } else {
                    false
                }
            }
            "lock_screen" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
                } else {
                    false
                }
            }
            else -> false
        }
    }

    private fun collectInteractiveTree(): Map<String, Any> {
        val root = rootInActiveWindow ?: return mapOf(
            "ok" to false,
            "blocked" to false,
            "package" to currentForegroundPackage,
            "reason" to "no_active_window",
            "elements" to emptyList<Map<String, Any>>(),
        )
        val pkg = root.packageName?.toString().orEmpty().ifEmpty { currentForegroundPackage }
        if (isSensitivePackage(pkg)) {
            return mapOf(
                "ok" to false,
                "blocked" to true,
                "package" to pkg,
                "reason" to "sensitive_app_blocked",
                "elements" to emptyList<Map<String, Any>>(),
            )
        }
        val elements = mutableListOf<Map<String, Any>>()
        collectUiNodes(root, elements, 0)
        return mapOf(
            "ok" to true,
            "blocked" to false,
            "package" to pkg,
            "elements" to elements,
        )
    }

    private fun collectUiNodes(
        node: AccessibilityNodeInfo?,
        out: MutableList<Map<String, Any>>,
        depth: Int,
    ) {
        if (node == null || depth > 14 || out.size >= 80) return
        if (!node.isVisibleToUser || node.isPassword) return

        val text = node.text?.toString()?.trim().orEmpty()
        val desc = node.contentDescription?.toString()?.trim().orEmpty()
        val isInteresting = node.isClickable || node.isEditable || node.isScrollable ||
            text.isNotEmpty() || desc.isNotEmpty()

        if (isInteresting && (text.isNotEmpty() || desc.isNotEmpty() || node.isEditable)) {
            val rect = Rect()
            node.getBoundsInScreen(rect)
            out.add(
                mapOf(
                    "text" to text.take(100),
                    "desc" to desc.take(100),
                    "clickable" to node.isClickable,
                    "editable" to node.isEditable,
                    "scrollable" to node.isScrollable,
                    "bounds" to "${rect.left},${rect.top},${rect.right},${rect.bottom}",
                ),
            )
        }

        for (i in 0 until node.childCount) {
            if (out.size >= 80) break
            collectUiNodes(node.getChild(i), out, depth + 1)
        }
    }

    private fun performClickByText(targetText: String): Boolean {
        val needle = targetText.lowercase().trim()
        if (needle.isEmpty()) return false
        val root = rootInActiveWindow ?: return false
        val pkg = root.packageName?.toString().orEmpty()
        if (isSensitivePackage(pkg)) return false

        val exact = findClickableMatch(root, needle, exact = true, depth = 0)
        val match = exact ?: findClickableMatch(root, needle, exact = false, depth = 0)
        if (match != null) {
            return match.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        }
        return false
    }

    private fun findClickableMatch(
        node: AccessibilityNodeInfo?,
        needle: String,
        exact: Boolean,
        depth: Int,
    ): AccessibilityNodeInfo? {
        if (node == null || depth > 14 || !node.isVisibleToUser || node.isPassword) return null
        val txt = node.text?.toString()?.lowercase()?.trim().orEmpty()
        val desc = node.contentDescription?.toString()?.lowercase()?.trim().orEmpty()
        val isMatch = if (exact) {
            txt == needle || desc == needle
        } else {
            txt.contains(needle) || desc.contains(needle)
        }
        if (isMatch) {
            var cur: AccessibilityNodeInfo? = node
            var hops = 0
            while (cur != null && hops < 4) {
                if (cur.isClickable) return cur
                cur = cur.parent
                hops++
            }
        }
        for (i in 0 until node.childCount) {
            val found = findClickableMatch(node.getChild(i), needle, exact, depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun performTypeText(text: String, targetHint: String): Boolean {
        if (text.isEmpty()) return false
        val root = rootInActiveWindow ?: return false
        val pkg = root.packageName?.toString().orEmpty()
        if (isSensitivePackage(pkg)) return false

        val hintNeedle = targetHint.lowercase().trim()
        val editNode = findEditableNode(root, hintNeedle, focusedOnly = true, depth = 0)
            ?: (if (hintNeedle.isNotEmpty()) findEditableNode(root, hintNeedle, focusedOnly = false, depth = 0) else null)
            ?: findEditableNode(root, "", focusedOnly = false, depth = 0)
            ?: return false

        if (editNode.isPassword) return false
        editNode.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        return editNode.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun findEditableNode(
        node: AccessibilityNodeInfo?,
        hintNeedle: String,
        focusedOnly: Boolean,
        depth: Int,
    ): AccessibilityNodeInfo? {
        if (node == null || depth > 14 || !node.isVisibleToUser || node.isPassword) return null
        if (node.isEditable) {
            val okFocus = !focusedOnly || node.isFocused
            if (okFocus) {
                if (hintNeedle.isEmpty()) return node
                val txt = node.text?.toString()?.lowercase().orEmpty()
                val desc = node.contentDescription?.toString()?.lowercase().orEmpty()
                val hint = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    node.hintText?.toString()?.lowercase().orEmpty()
                } else ""
                if (txt.contains(hintNeedle) || desc.contains(hintNeedle) || hint.contains(hintNeedle)) {
                    return node
                }
            }
        }
        for (i in 0 until node.childCount) {
            val found = findEditableNode(node.getChild(i), hintNeedle, focusedOnly, depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun performVerticalSwipe(startYFrac: Float, endYFrac: Float, durationMs: Long): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val metrics = resources.displayMetrics
        val x = metrics.widthPixels * 0.5f
        val path = Path().apply {
            moveTo(x, metrics.heightPixels * startYFrac)
            lineTo(x, metrics.heightPixels * endYFrac)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs)
        return dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
    }

    private fun findNodeByKeywords(
        node: AccessibilityNodeInfo?,
        keywords: List<String>,
        depth: Int
    ): AccessibilityNodeInfo? {
        if (node == null || depth > 10) return null
        val desc = node.contentDescription?.toString()?.lowercase()?.trim() ?: ""
        val txt = node.text?.toString()?.lowercase()?.trim() ?: ""
        val matched = keywords.any { kw ->
            desc == kw || txt == kw || desc.contains(kw) || txt.contains(kw)
        }
        if (matched) {
            if (node.isClickable) return node
            val parent = node.parent
            if (parent != null && parent.isClickable) return parent
        }
        for (i in 0 until node.childCount) {
            val found = findNodeByKeywords(node.getChild(i), keywords, depth + 1)
            if (found != null) return found
        }
        return null
    }

    override fun onInterrupt() {
        isRunning = instance != null
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        isRunning = false
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        instance = null
        isRunning = false
        super.onDestroy()
    }
}
