import 'package:flutter/services.dart';
import 'storage_service.dart';

class AlertService {
  static const MethodChannel _platform =
      MethodChannel('com.arthorb.trader/channel');

  static const String _prefsAlertKey = 'arthorb_alert_prefs';

  // Master Alert On/Off State
  static bool alertsEnabled = true;

  // Individual Alert Channels
  static bool breakoutAlerts = true;    // Push notification on 5m candle close breakout
  static bool proximityAlerts = true;   // When stock is within 0.25% of breakout level
  static bool squareOffReminder = true; // Warning at 15:00 IST (15 mins before auto square-off)
  static bool vibrationEnabled = true;  // Tactile haptic pulse on notification
  static bool voiceCopilotEnabled = true; // Voice Audio announcements on trade events

  // Pro Soundboard Channels & Personalities
  static bool enableSoundboard = true;
  static bool enableOpeningBell = true;
  static bool enableCashRegister = true;
  static bool enableRiskAlarm = true;
  static String voicePersonality = 'strict'; // 'strict' | 'pit' | 'zen'

  // Reactive Risk Alarm Sounding State (for UI Silence button)
  static bool isAlarmSounding = false;
  static final List<void Function()> _listeners = [];

  static void addListener(void Function() listener) => _listeners.add(listener);
  static void removeListener(void Function() listener) => _listeners.remove(listener);

  static void _notify() {
    for (final l in List<void Function()>.from(_listeners)) {
      try {
        l();
      } catch (_) {}
    }
  }

  // Track sent alerts so we never spam the user
  static final Set<String> _sentAlerts = {};
  static bool openingBellPlayedToday = false;

  /// Load persisted notification preferences
  static Future<void> initialize() async {
    final json = await StorageService.getJson(_prefsAlertKey);
    if (json is Map) {
      alertsEnabled = json['alertsEnabled'] ?? true;
      breakoutAlerts = json['breakoutAlerts'] ?? true;
      proximityAlerts = json['proximityAlerts'] ?? true;
      squareOffReminder = json['squareOffReminder'] ?? true;
      vibrationEnabled = json['vibrationEnabled'] ?? true;
      voiceCopilotEnabled = json['voiceCopilotEnabled'] ?? true;
      enableSoundboard = json['enableSoundboard'] ?? true;
      enableOpeningBell = json['enableOpeningBell'] ?? true;
      enableCashRegister = json['enableCashRegister'] ?? true;
      enableRiskAlarm = json['enableRiskAlarm'] ?? true;
      voicePersonality = json['voicePersonality'] ?? 'strict';
    }
  }

  /// Persist notification preferences
  static Future<void> savePreferences() async {
    await StorageService.setJson(_prefsAlertKey, {
      'alertsEnabled': alertsEnabled,
      'breakoutAlerts': breakoutAlerts,
      'proximityAlerts': proximityAlerts,
      'squareOffReminder': squareOffReminder,
      'vibrationEnabled': vibrationEnabled,
      'voiceCopilotEnabled': voiceCopilotEnabled,
      'enableSoundboard': enableSoundboard,
      'enableOpeningBell': enableOpeningBell,
      'enableCashRegister': enableCashRegister,
      'enableRiskAlarm': enableRiskAlarm,
      'voicePersonality': voicePersonality,
    });
  }

  /// Request Android 13+ notification runtime permission cleanly
  static Future<void> requestPermission() async {
    try {
      await _platform.invokeMethod('requestNotificationPermission');
    } catch (_) {}
  }

  /// Send native Android status bar push notification
  static Future<void> sendNotification({
    required String title,
    required String message,
    String? alertKey,
    bool force = false,
  }) async {
    if (!alertsEnabled && !force) return;

    if (alertKey != null) {
      if (_sentAlerts.contains(alertKey)) return;
      _sentAlerts.add(alertKey);
    }

    try {
      await _platform.invokeMethod('sendNotification', {
        'title': title,
        'message': message,
        'playSound': true,
      });
    } catch (_) {}

    if (vibrationEnabled) {
      try {
        HapticFeedback.heavyImpact();
      } catch (_) {}
    }
  }

  /// Trigger Breakout Confirmed push notification
  static Future<void> triggerBreakoutAlert({
    required String symbol,
    required double breakoutPrice,
    required double stopLoss,
    required double targetPrice,
  }) async {
    if (!alertsEnabled || !breakoutAlerts) return;

    final key = 'breakout_$symbol';
    await sendNotification(
      title: '🚨 BREAKOUT: $symbol',
      message:
          'Candle closed at ₹${breakoutPrice.toStringAsFixed(2)}. SL: ₹${stopLoss.toStringAsFixed(2)} | Target: ₹${targetPrice.toStringAsFixed(2)}',
      alertKey: key,
    );
  }

  /// Trigger Proximity Alert (Within 0.25% of Breakout)
  static Future<void> triggerProximityAlert({
    required String symbol,
    required double currentPrice,
    required double breakoutLevel,
    required double remainingPoints,
  }) async {
    if (!alertsEnabled || !proximityAlerts) return;

    final key = 'proximity_$symbol';
    await sendNotification(
      title: '👀 NEAR BREAKOUT: $symbol',
      message:
          '₹${currentPrice.toStringAsFixed(2)} -- only ₹${remainingPoints.toStringAsFixed(2)} from breakout level ₹${breakoutLevel.toStringAsFixed(2)}.',
      alertKey: key,
    );
  }

  /// Trigger 15:00 IST Square-off Warning push notification
  static Future<void> triggerSquareOffAlert() async {
    if (!alertsEnabled || !squareOffReminder) return;

    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final key = 'square_off_${now.year}_${now.month}_${now.day}';

    await sendNotification(
      title: '⏰ SQUARE-OFF REMINDER -- 15:00 IST',
      message:
          '15 minutes before 15:15 cutoff! Close all open MIS & NFO intraday positions now.',
      alertKey: key,
    );
  }

  /// Start native Android foreground service to keep trading engine alive in background
  static Future<void> startForegroundService([String? status]) async {
    try {
      await _platform.invokeMethod('startForegroundService', {
        'status': status ?? 'Monitoring NSE & NFO Breakouts & Exits',
      });
    } catch (_) {}
  }

  /// Stop native Android foreground service
  static Future<void> stopForegroundService() async {
    try {
      await _platform.invokeMethod('stopForegroundService');
    } catch (_) {}
  }

  /// Check whether battery optimization is ignored
  static Future<bool> isBatteryOptimizationIgnored() async {
    try {
      final res = await _platform.invokeMethod<bool>('isBatteryOptimizationIgnored');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Request battery optimization exemption (Doze mode bypass)
  static Future<void> requestBatteryOptimizationExemption() async {
    try {
      await _platform.invokeMethod('requestBatteryOptimization');
    } catch (_) {}
  }

  /// Speak audio alert via native Android TextToSpeech engine
  static Future<void> speak(String text) async {
    if (!voiceCopilotEnabled || text.trim().isEmpty) return;
    try {
      await _platform.invokeMethod('speak', {'text': text});
    } catch (_) {}
  }

  /// Trigger targeted haptic pulse (target, stoploss, breakeven, or medium)
  static Future<void> hapticPulse(String type) async {
    if (!vibrationEnabled) return;
    try {
      await _platform.invokeMethod('hapticPulse', {'type': type});
    } catch (_) {}
  }

  /// Pro Soundboard: Play 09:15 Indian Market Opening Bell
  static Future<void> playOpeningBell() async {
    if (!enableSoundboard || !enableOpeningBell) return;
    try {
      await _platform.invokeMethod('playSoundEffect', {'effect': 'bell', 'durationMs': 1200});
      await speakPersonality('opening_bell');
    } catch (_) {}
  }

  /// Pro Soundboard: Play celebratory Cash Register Chime on target or profit lock
  static Future<void> playCashRegister() async {
    if (!enableSoundboard || !enableCashRegister) return;
    try {
      await _platform.invokeMethod('playSoundEffect', {'effect': 'cash_register', 'durationMs': 1000});
    } catch (_) {}
  }

  /// Pro Soundboard: Play Risk Warning Alarm with safe auto-stop timeout
  static Future<void> playRiskAlarm({int durationMs = 2500}) async {
    if (!enableSoundboard || !enableRiskAlarm) return;
    isAlarmSounding = true;
    _notify();
    try {
      await _platform.invokeMethod('playSoundEffect', {
        'effect': 'risk_alarm',
        'durationMs': durationMs,
      });
      await speakPersonality('risk_alarm');
    } catch (_) {}

    // Auto-silence alarm state after duration + buffer so banner auto-resets
    Future.delayed(Duration(milliseconds: durationMs + 200), () {
      if (isAlarmSounding) {
        isAlarmSounding = false;
        _notify();
      }
    });
  }

  /// Manually silence / stop active alarm sound and dismiss UI banner immediately
  static Future<void> stopAlarm() async {
    isAlarmSounding = false;
    _notify();
    try {
      await _platform.invokeMethod('stopSoundEffect');
    } catch (_) {}
  }

  /// Voice Copilot with selectable personalities: Strict, Pit, or Zen
  static Future<void> speakPersonality(String event, {Map<String, String>? params}) async {
    if (!voiceCopilotEnabled) return;
    final p = params ?? {};
    final symbol = p['symbol'] ?? '';
    final r = p['r'] ?? '';

    String msg = '';
    switch (event) {
      case 'opening_bell':
        if (voicePersonality == 'pit') {
          msg = 'Bell is ringing! 9:15 open! Pit is live!';
        } else if (voicePersonality == 'zen') {
          msg = 'Market is open. Stay patient and wait for your setup.';
        } else {
          msg = '09:15 IST opening bell. Discipline protocol engaged. Follow your rules.';
        }
        break;

      case 'target_hit':
        if (voicePersonality == 'pit') {
          msg = 'Boom! Target reached for $symbol! Cash banked!';
        } else if (voicePersonality == 'zen') {
          msg = 'Target achieved for $symbol. Profit secured peacefully.';
        } else {
          msg = 'Target hit for $symbol. Net profit locked. Slot freed.';
        }
        break;

      case 'stage_locked':
        if (voicePersonality == 'pit') {
          msg = 'Scale-out filled! $r booked on $symbol! Stop at breakeven!';
        } else if (voicePersonality == 'zen') {
          msg = 'Partial profit taken. Trade is now risk-free at breakeven.';
        } else {
          msg = 'Stage locked: $r profit banked on $symbol. Stop-loss moved to entry.';
        }
        break;

      case 'risk_alarm':
        if (voicePersonality == 'pit') {
          msg = 'Attention! Risk cap hit! Step back from the terminal!';
        } else if (voicePersonality == 'zen') {
          msg = 'Risk threshold reached. Protect your mind and capital. Trading paused.';
        } else {
          msg = 'Warning: Maximum loss or tilt threshold hit. Capital lock activated.';
        }
        break;

      default:
        msg = params?['custom'] ?? '';
    }

    if (msg.isNotEmpty) {
      await speak(msg);
    }
  }

  /// Reset sent alerts for a new session or symbol change
  static void resetSession() {
    _sentAlerts.clear();
  }
}
