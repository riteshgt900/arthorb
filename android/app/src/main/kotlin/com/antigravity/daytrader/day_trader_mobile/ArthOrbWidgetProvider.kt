package com.antigravity.daytrader.day_trader_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.widget.RemoteViews

class ArthOrbWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_SQUARE_OFF) {
            val mainIntent = Intent(context, MainActivity::class.java).apply {
                action = ACTION_SQUARE_OFF
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            context.startActivity(mainIntent)
        }
    }

    companion object {
        const val PREFS_NAME = "arthorb_widget_prefs"
        const val ACTION_SQUARE_OFF = "com.arthorb.trader.ACTION_SQUARE_OFF"

        fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val netPnl = prefs.getString("netPnl", "₹0.00") ?: "₹0.00"
            val isProfit = prefs.getBoolean("isProfit", true)
            val status = prefs.getString("status", "Slots Free (0/1)") ?: "Slots Free (0/1)"
            val mode = prefs.getString("mode", "PAPER AUTOPILOT") ?: "PAPER AUTOPILOT"
            val time = prefs.getString("lastUpdate", "--:--") ?: "--:--"

            val views = RemoteViews(context.packageName, R.layout.arthorb_widget)

            views.setTextViewText(R.id.tv_net_pnl, netPnl)
            views.setTextColor(
                R.id.tv_net_pnl,
                if (isProfit) Color.parseColor("#10B981") else Color.parseColor("#EF4444")
            )
            views.setTextViewText(R.id.tv_status, status)
            views.setTextViewText(R.id.tv_mode, mode)
            views.setTextViewText(R.id.tv_time, "Synced $time")

            // Intent to open app
            val openAppIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val openAppPendingIntent = PendingIntent.getActivity(
                context,
                0,
                openAppIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            views.setOnClickPendingIntent(R.id.widget_root, openAppPendingIntent)

            // Intent for Emergency Square-Off
            val squareOffIntent = Intent(context, ArthOrbWidgetProvider::class.java).apply {
                action = ACTION_SQUARE_OFF
            }
            val squareOffPendingIntent = PendingIntent.getBroadcast(
                context,
                1002,
                squareOffIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
            )
            views.setOnClickPendingIntent(R.id.btn_square_off, squareOffPendingIntent)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        fun updateAllWidgets(context: Context) {
            val appWidgetManager = AppWidgetManager.getInstance(context)
            val componentName = ComponentName(context, ArthOrbWidgetProvider::class.java)
            val appWidgetIds = appWidgetManager.getAppWidgetIds(componentName)
            for (id in appWidgetIds) {
                updateAppWidget(context, appWidgetManager, id)
            }
        }
    }
}