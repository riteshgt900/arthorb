package com.antigravity.daytrader.day_trader_mobile

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import java.util.Locale
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.arthorb.trader/channel"
    private val NOTIF_CHANNEL_ID = "arthorb_trading_alerts"
    private val REQ_NOTIF_PERM = 1001

    private var tts: TextToSpeech? = null
    private var isTtsReady = false
    private var methodChannel: MethodChannel? = null
    private var toneGenerator: ToneGenerator? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestNotificationPermissionIfNeeded()
        initTextToSpeech()
        initToneGenerator()
        handleWidgetIntent(intent)
    }

    private fun initToneGenerator() {
        try {
            toneGenerator = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
        } catch (_: Exception) {}
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleWidgetIntent(intent)
    }

    private fun handleWidgetIntent(intent: Intent?) {
        if (intent?.action == ArthOrbWidgetProvider.ACTION_SQUARE_OFF) {
            methodChannel?.invokeMethod("onWidgetSquareOff", null)
        }
    }

    private fun initTextToSpeech() {
        try {
            tts = TextToSpeech(this) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    tts?.language = Locale.ENGLISH
                    isTtsReady = true
                }
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        try {
            tts?.stop()
            tts?.shutdown()
            toneGenerator?.release()
            toneGenerator = null
        } catch (_: Exception) {}
        super.onDestroy()
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED
            ) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_NOTIF_PERM
                )
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        createNotificationChannel()

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateWidgetData" -> {
                    val netPnl = call.argument<String>("netPnl") ?: "₹0.00"
                    val isProfit = call.argument<Boolean>("isProfit") ?: true
                    val status = call.argument<String>("status") ?: "Slots Free (0/1)"
                    val mode = call.argument<String>("mode") ?: "PAPER AUTOPILOT"
                    val lastUpdate = call.argument<String>("lastUpdate") ?: "--:--"

                    val prefs = getSharedPreferences(ArthOrbWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE)
                    prefs.edit()
                        .putString("netPnl", netPnl)
                        .putBoolean("isProfit", isProfit)
                        .putString("status", status)
                        .putString("mode", mode)
                        .putString("lastUpdate", lastUpdate)
                        .apply()

                    ArthOrbWidgetProvider.updateAllWidgets(this)
                    result.success(true)
                }
                "requestNotificationPermission" -> {
                    requestNotificationPermissionIfNeeded()
                    result.success(true)
                }
                "launchAngelOne" -> {
                    val launchIntent = packageManager.getLaunchIntentForPackage("com.msf.angelmobile")
                    if (launchIntent != null) {
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(launchIntent)
                        result.success(true)
                    } else {
                        try {
                            val playStoreIntent = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=com.msf.angelmobile"))
                            playStoreIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(playStoreIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=com.msf.angelmobile"))
                            webIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(webIntent)
                            result.success(true)
                        }
                    }
                }
                "sendNotification" -> {
                    val title = call.argument<String>("title") ?: "ArthOrb Alert"
                    val message = call.argument<String>("message") ?: "Trading signal triggered"
                    val playSound = call.argument<Boolean>("playSound") ?: true
                    showNativeNotification(title, message, playSound)
                    result.success(true)
                }
                "savePref" -> {
                    val key = call.argument<String>("key")
                    val value = call.argument<String>("value")
                    if (key != null) {
                        val prefs = getSharedPreferences("deltapulse_prefs", Context.MODE_PRIVATE)
                        val committed = prefs.edit().putString(key, value).commit()
                        result.success(committed)
                    } else {
                        result.error("INVALID_KEY", "Key cannot be null", null)
                    }
                }
                "getPref" -> {
                    val key = call.argument<String>("key")
                    val defaultValue = call.argument<String>("defaultValue")
                    if (key != null) {
                        val prefs = getSharedPreferences("deltapulse_prefs", Context.MODE_PRIVATE)
                        val value = prefs.getString(key, defaultValue)
                        result.success(value)
                    } else {
                        result.error("INVALID_KEY", "Key cannot be null", null)
                    }
                }
                "removePref" -> {
                    val key = call.argument<String>("key")
                    if (key != null) {
                        val prefs = getSharedPreferences("deltapulse_prefs", Context.MODE_PRIVATE)
                        val committed = prefs.edit().remove(key).commit()
                        result.success(committed)
                    } else {
                        result.error("INVALID_KEY", "Key cannot be null", null)
                    }
                }
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                "startForegroundService" -> {
                    val status = call.argument<String>("status") ?: "Monitoring NSE & NFO Breakouts & Exits"
                    TradingForegroundService.start(this, status)
                    result.success(true)
                }
                "stopForegroundService" -> {
                    TradingForegroundService.stop(this)
                    result.success(true)
                }
                "isBatteryOptimizationIgnored" -> {
                    val powerManager = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                    val isIgnored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        powerManager.isIgnoringBatteryOptimizations(packageName)
                    } else {
                        true
                    }
                    result.success(isIgnored)
                }
                "requestBatteryOptimization" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val powerManager = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                            if (!powerManager.isIgnoringBatteryOptimizations(packageName)) {
                                val intent = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                                }
                                startActivity(intent)
                            }
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        try {
                            val fallbackIntent = Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            }
                            startActivity(fallbackIntent)
                            result.success(true)
                        } catch (ex: Exception) {
                            result.error("BATTERY_OPT_ERROR", ex.message, null)
                        }
                    }
                }
                "speak" -> {
                    val text = call.argument<String>("text") ?: ""
                    if (isTtsReady && text.isNotEmpty()) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                            tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "arthorb_tts")
                        } else {
                            @Suppress("DEPRECATION")
                            tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null)
                        }
                    }
                    result.success(true)
                }
                "hapticPulse" -> {
                    val type = call.argument<String>("type") ?: "medium"
                    triggerHaptic(type)
                    result.success(true)
                }
                "playSoundEffect" -> {
                    val effect = call.argument<String>("effect") ?: "bell"
                    val durationMs = call.argument<Int>("durationMs") ?: 1500
                    playCustomSoundEffect(effect, durationMs)
                    result.success(true)
                }
                "stopSoundEffect" -> {
                    stopCustomSoundEffect()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val name = "ArthOrb Trade & Breakout Alerts"
            val descriptionText = "Real-time NSE/NFO breakout, proximity, and 15:15 square-off notifications"
            val importance = NotificationManager.IMPORTANCE_HIGH
            val channel = NotificationChannel(NOTIF_CHANNEL_ID, name, importance).apply {
                description = descriptionText
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 300, 150, 300)
            }
            val notificationManager: NotificationManager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun showNativeNotification(title: String, message: String, playSound: Boolean) {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        )

        val builder = NotificationCompat.Builder(this, NOTIF_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(message)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .setVibrate(longArrayOf(0, 300, 150, 300))

        if (playSound) {
            val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            builder.setSound(soundUri)
        }

        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        notificationManager.notify((System.currentTimeMillis() and 0x7FFFFFFF).toInt(), builder.build())

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vibratorManager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vibratorManager.defaultVibrator.vibrate(
                    VibrationEffect.createWaveform(longArrayOf(0, 300, 150, 300), -1)
                )
            } else {
                @Suppress("DEPRECATION")
                val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrator.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 300, 150, 300), -1))
                } else {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(longArrayOf(0, 300, 150, 300), -1)
                }
            }
        } catch (_: Exception) {}
    }

    private fun triggerHaptic(type: String) {
        val pattern = when (type) {
            "target" -> longArrayOf(0, 80, 50, 160)
            "stoploss" -> longArrayOf(0, 220)
            "breakeven" -> longArrayOf(0, 60, 40, 60)
            else -> longArrayOf(0, 100)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vibratorManager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vibratorManager.defaultVibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
                } else {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(pattern, -1)
                }
            }
        } catch (_: Exception) {}
    }

    private fun playCustomSoundEffect(effect: String, durationMs: Int) {
        try {
            if (toneGenerator == null) {
                toneGenerator = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
            }
            toneGenerator?.stopTone()
            when (effect) {
                "bell" -> {
                    // Two-tone harmonic opening bell chime
                    toneGenerator?.startTone(ToneGenerator.TONE_PROP_PROMPT, 500)
                    mainHandler.postDelayed({
                        try {
                            toneGenerator?.startTone(ToneGenerator.TONE_PROP_ACK, 600)
                        } catch (_: Exception) {}
                    }, 450)
                }
                "cash_register" -> {
                    // Ascending celebratory double chime on target hit
                    toneGenerator?.startTone(ToneGenerator.TONE_PROP_BEEP, 220)
                    mainHandler.postDelayed({
                        try {
                            toneGenerator?.startTone(ToneGenerator.TONE_PROP_BEEP2, 450)
                        } catch (_: Exception) {}
                    }, 200)
                }
                "risk_alarm" -> {
                    // Low-frequency warning pulse strictly bounded in time
                    val safeDuration = durationMs.coerceIn(1000, 3500)
                    toneGenerator?.startTone(ToneGenerator.TONE_CDMA_ALERT_NETWORK_LITE, safeDuration)
                }
                else -> {
                    toneGenerator?.startTone(ToneGenerator.TONE_PROP_BEEP, 300)
                }
            }
        } catch (_: Exception) {}
    }

    private fun stopCustomSoundEffect() {
        try {
            toneGenerator?.stopTone()
        } catch (_: Exception) {}
    }
}
