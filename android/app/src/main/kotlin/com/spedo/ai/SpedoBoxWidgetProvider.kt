package com.spedo.ai

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.view.View
import android.widget.RemoteViews

class SpedoBoxWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateAll(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action != ACTION_WIDGET_TAP) return

        val prefs = context.getSharedPreferences(SpedoOverlayService.PREFS_NAME, Context.MODE_PRIVATE)
        val mascot = prefs.getString(KEY_ACTIVE_MASCOT, "23")
            ?.takeIf { it == "29" } ?: "23"
        val bounds: Rect? = intent.sourceBounds
        val editor = prefs.edit()
        if (bounds != null) {
            editor.putInt(KEY_WIDGET_CENTER_X, bounds.centerX())
                .putInt(KEY_WIDGET_CENTER_Y, bounds.centerY())
        }

        if (prefs.getBoolean(KEY_MASCOT_DOCKED, false)) {
            editor.putBoolean(KEY_MASCOT_DOCKED, false)
                .putBoolean(KEY_BOX_LAUNCH_PENDING, true)
                .apply()
            updateAll(context)
            val anchorX = bounds?.centerX()
                ?: prefs.getInt(KEY_WIDGET_CENTER_X, -1)
            val anchorY = bounds?.centerY()
                ?: prefs.getInt(KEY_WIDGET_CENTER_Y, -1)
            val serviceIntent = Intent(context, SpedoOverlayService::class.java).apply {
                action = SpedoOverlayService.ACTION_UNDOCK_FROM_BOX
                putExtra(EXTRA_MASCOT, mascot)
                putExtra(EXTRA_ANCHOR_X, anchorX)
                putExtra(EXTRA_ANCHOR_Y, anchorY)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
        } else {
            editor.apply()
            updateAll(context)
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            context.startActivity(launchIntent)
        }
    }

    companion object {
        const val ACTION_WIDGET_TAP = "com.spedo.ai.SPedo_BOX_WIDGET_TAP"
        const val KEY_MASCOT_DOCKED = "is_mascot_docked"
        const val KEY_ACTIVE_MASCOT = "active_mascot"
        const val KEY_WIDGET_CENTER_X = "spedo_box_widget_center_x"
        const val KEY_WIDGET_CENTER_Y = "spedo_box_widget_center_y"
        const val KEY_RETURN_X = "spedo_box_return_x"
        const val KEY_RETURN_Y = "spedo_box_return_y"
        const val KEY_BOX_LAUNCH_PENDING = "spedo_box_launch_pending"
        const val KEY_PIN_PROMPT_ATTEMPTED = "spedo_box_pin_prompt_attempted"
        const val EXTRA_MASCOT = "mascot"
        const val EXTRA_ANCHOR_X = "anchor_x"
        const val EXTRA_ANCHOR_Y = "anchor_y"

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, SpedoBoxWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            val prefs = context.getSharedPreferences(SpedoOverlayService.PREFS_NAME, Context.MODE_PRIVATE)
            val docked = prefs.getBoolean(KEY_MASCOT_DOCKED, false)
            val mascot = prefs.getString(KEY_ACTIVE_MASCOT, "23")
                ?.takeIf { it == "29" } ?: "23"
            ids.forEach { id ->
                val views = RemoteViews(context.packageName, R.layout.spedo_box_widget)
                views.setTextViewText(
                    R.id.spedo_box_status,
                    if (docked) "$mascot is docked • Tap to release" else "$mascot is outside",
                )
                views.setImageViewResource(
                    R.id.spedo_box_mascot,
                    if (mascot == "29") R.drawable.spedo_box_mascot_29
                    else R.drawable.spedo_box_mascot_23,
                )
                views.setViewVisibility(
                    R.id.spedo_box_mascot,
                    if (docked) View.VISIBLE else View.GONE,
                )
                views.setViewVisibility(
                    R.id.spedo_box_empty,
                    if (docked) View.GONE else View.VISIBLE,
                )
                val tapIntent = Intent(context, SpedoBoxWidgetProvider::class.java).apply {
                    action = ACTION_WIDGET_TAP
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                }
                val pendingIntent = PendingIntent.getBroadcast(
                    context,
                    id,
                    tapIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                views.setOnClickPendingIntent(R.id.spedo_box_root, pendingIntent)
                manager.updateAppWidget(id, views)
            }
        }
    }
}
