import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'trade_slot_manager.dart';

/// Bridges live trading session MTM, active position details, and emergency
/// square-off actions to the native Android Home Screen Mini-Widget.
class WidgetSyncService {
  static const MethodChannel _platform = MethodChannel('com.arthorb.trader/channel');
  static bool _initialized = false;

  /// Initializes the MethodChannel listener for widget actions (e.g. 1-Tap Emergency Square-Off)
  static void initialize() {
    if (_initialized) return;
    _initialized = true;

    _platform.setMethodCallHandler((call) async {
      if (call.method == 'onWidgetSquareOff') {
        if (TradeSlotManager.activeTrades.isNotEmpty) {
          final toClose = List.from(TradeSlotManager.activeTrades.where((t) => t.isActive));
          for (final trade in toClose) {
            await TradeSlotManager.emergencySquareOff(trade);
          }
        }
      }
    });
  }

  /// Pushes the latest Net P&L, position status, and autopilot mode to the Android widget
  static Future<void> syncWidgetData() async {
    try {
      final active = TradeSlotManager.activeTrades.where((t) => t.isActive).toList();
      double activeNet = 0.0;
      for (final t in active) {
        activeNet += t.floatingNetPnl;
      }
      final totalNet = TradeSlotManager.dailyRealizedPnl + activeNet;
      final isProfit = totalNet >= 0;
      final sign = isProfit ? '+' : '';
      final netStr = '$sign₹${totalNet.toStringAsFixed(2)}';

      String statusStr = 'Slots Free (${TradeSlotManager.activeTrades.length}/${TradeSlotManager.config.maxConcurrentTrades})';
      if (active.isNotEmpty) {
        final t = active.first;
        final unitLabel = t.isOptionTrade ? 'NFO' : 'SHS';
        statusStr = '${t.tradingSymbol} (${t.quantity} $unitLabel)';
      }

      final mode = TradeSlotManager.config.executionModeLabel;
      final now = DateTime.now();
      final timeStr = DateFormat('HH:mm:ss').format(now);

      await _platform.invokeMethod('updateWidgetData', {
        'netPnl': netStr,
        'isProfit': isProfit,
        'status': statusStr,
        'mode': mode,
        'lastUpdate': timeStr,
      });
    } catch (_) {}
  }
}
