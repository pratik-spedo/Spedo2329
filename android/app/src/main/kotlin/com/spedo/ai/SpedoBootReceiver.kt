package com.spedo.ai

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings

class SpedoBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED && action != Intent.ACTION_MY_PACKAGE_REPLACED) {
            return
        }
        val prefs = context.getSharedPreferences(SpedoOverlayService.PREFS_NAME, Context.MODE_PRIVATE)
        val wasActive = prefs.getBoolean(SpedoOverlayService.KEY_OVERLAY_ACTIVE, false)
        if (!wasActive || !Settings.canDrawOverlays(context)) return

        val companion = prefs.getString(SpedoOverlayService.KEY_COMPANION, "23") ?: "23"
        val serviceIntent = Intent(context, SpedoOverlayService::class.java).apply {
            putExtra("companion", companion)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
        } catch (_: Exception) {}
    }
}