package com.spedo.ai

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

class SpedoNotificationListenerService : NotificationListenerService() {

    data class CachedNotification(
        val id: String,
        val pkg: String,
        val appName: String,
        val title: String,
        val text: String,
        val timestamp: Long,
        val canReply: Boolean,
    )

    private data class ReplyActionHandle(
        val intent: PendingIntent,
        val remoteInput: RemoteInput,
    )

    companion object {
        private const val MAX_CACHED = 20

        @Volatile
        var isRunning: Boolean = false

        private val cachedNotifications = CopyOnWriteArrayList<CachedNotification>()
        private val replyHandles = ConcurrentHashMap<String, ReplyActionHandle>()

        private val SENSITIVE_PACKAGE_TOKENS = listOf(
            "phonepe",
            "paisa", // Google Pay
            "paytm",
            "npci",
            "bhim",
            "cred",
            "mobikwik",
            "freecharge",
            "razorpay",
            "bank",
            "sbi",
            "icici",
            "hdfc",
            "axis",
            "kotak",
            "pnb",
            "bob",
            "canara",
            "authenticator",
            "bitwarden",
            "keepass",
            "lastpass",
            "1password",
            "dashlane",
        )

        fun isSensitivePackage(pkg: String): Boolean {
            val lower = pkg.lowercase()
            return SENSITIVE_PACKAGE_TOKENS.any { lower.contains(it) }
        }

        fun isEnabled(context: Context): Boolean {
            return try {
                val flat = Settings.Secure.getString(
                    context.contentResolver,
                    "enabled_notification_listeners",
                ) ?: return false
                val target = ComponentName(
                    context,
                    SpedoNotificationListenerService::class.java,
                ).flattenToString()
                flat.split(":").any {
                    it.equals(target, ignoreCase = true) ||
                        it.contains(context.packageName, ignoreCase = true) &&
                        it.contains("SpedoNotificationListenerService", ignoreCase = true)
                }
            } catch (_: Exception) {
                false
            }
        }

        fun getRecentList(limit: Int = 8): List<Map<String, Any>> {
            val safeLimit = limit.coerceIn(1, MAX_CACHED)
            return cachedNotifications
                .take(safeLimit)
                .map {
                    mapOf(
                        "id" to it.id,
                        "package" to it.pkg,
                        "appName" to it.appName,
                        "title" to it.title,
                        "text" to it.text,
                        "timestamp" to it.timestamp,
                        "canReply" to it.canReply,
                    )
                }
        }

        fun replyTo(context: Context, id: String, replyText: String): Boolean {
            val cleanReply = replyText.trim()
            if (id.isEmpty() || cleanReply.isEmpty()) return false
            val handle = replyHandles[id] ?: return false
            return try {
                val intent = Intent()
                val bundle = Bundle().apply {
                    putCharSequence(handle.remoteInput.resultKey, cleanReply)
                }
                RemoteInput.addResultsToIntent(arrayOf(handle.remoteInput), intent, bundle)
                handle.intent.send(context, 0, intent)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun clearCache() {
            cachedNotifications.clear()
            replyHandles.clear()
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        isRunning = true
    }

    override fun onListenerDisconnected() {
        isRunning = false
        super.onListenerDisconnected()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val pkg = sbn.packageName ?: return
        if (pkg == packageName) return
        if (sbn.isOngoing) return
        if (isSensitivePackage(pkg)) return

        val notification = sbn.notification ?: return
        if ((notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val extras = notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim().orEmpty()
        val plainText = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val body = if (bigText.isNotEmpty()) bigText else plainText
        if (title.isEmpty() && body.isEmpty()) return

        // Avoid caching likely OTP/verification messages
        val combinedLower = "$title $body".lowercase()
        if (combinedLower.contains("otp") ||
            combinedLower.contains("one time password") ||
            combinedLower.contains("verification code") ||
            combinedLower.contains("cvv")
        ) {
            return
        }

        val appName = try {
            val ai = packageManager.getApplicationInfo(pkg, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: Exception) {
            pkg.substringAfterLast(".")
        }

        val notifId = "${sbn.key}"
        replyHandles.remove(notifId)
        var canReply = false
        val actions = notification.actions
        if (actions != null) {
            for (action in actions) {
                val remoteInputs = action.remoteInputs ?: continue
                val ri = remoteInputs.firstOrNull { it.allowFreeFormInput }
                val pi = action.actionIntent
                if (ri != null && pi != null) {
                    replyHandles[notifId] = ReplyActionHandle(pi, ri)
                    canReply = true
                    break
                }
            }
        }

        val entry = CachedNotification(
            id = notifId,
            pkg = pkg,
            appName = appName,
            title = title.take(120),
            text = body.take(300),
            timestamp = sbn.postTime,
            canReply = canReply,
        )

        cachedNotifications.removeAll { it.id == notifId }
        cachedNotifications.add(0, entry)
        while (cachedNotifications.size > MAX_CACHED) {
            val removed = cachedNotifications.removeAt(cachedNotifications.size - 1)
            replyHandles.remove(removed.id)
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val key = "${sbn.key}"
        cachedNotifications.removeAll { it.id == key }
        replyHandles.remove(key)
    }
}
