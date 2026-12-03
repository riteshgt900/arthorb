import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/active_trade.dart';
import '../models/market.dart';
import '../models/trading_config.dart';
import 'alert_service.dart';
import 'analytics_service.dart';
import 'angel_api_service.dart';
import 'brokerage_calculator.dart';
import 'option_chain_service.dart';
import 'order_reconciliation_service.dart';
import 'scrip_master_service.dart';
import 'smart_stream_service.dart';
import 'storage_service.dart';
import 'trade_eligibility.dart';
import 'trading_engine.dart';
import 'widget_sync_service.dart';

class ExecutionResult {
  final bool success;
  final String message;
  final ActiveTrade? trade;

  ExecutionResult({
    required this.success,
    required this.message,
    this.trade,
  });
}

class TradeSlotManager {
  static const String _prefsConfigKey = 'arthorb_trading_config';
  static const String _legacyConfigKey = 'deltapulse_trading_config';
  static const String _prefsTradesKey = 'arthorb_active_trades';
  static const String _prefsHistoryKey = 'arthorb_trade_history';
  static const String _prefsAllLedgerKey = 'arthorb_all_trade_ledger';
  static const String _prefsSessionDateKey = 'arthorb_session_date';
  static const String _prefsBracketlessKey = 'arthorb_bracketless_entry_ids';

  static TradingConfig config = TradingConfig();
  static final List<ActiveTrade> activeTrades = [];
  static final List<ActiveTrade> tradeHistory = [];
  static final List<ActiveTrade> allTradeLedger = [];

  static double dailyRealizedPnl = 0.0;
  static double peakDailyRealizedPnl = 0.0;
  static double dailyGrossPnl = 0.0;
  static double dailyTotalCharges = 0.0;
  static int dailyTradesCount = 0;
  static final Set<String> tradedSymbolsToday = {};

  // Behavioral Discipline & Anti-Tilt Circuit State
  static int consecutiveLossesToday = 0;
  static DateTime? antiTiltCooldownUntil;

  // Phase 0–4 enhancement runtime state (forward-test gate cache, self square-off
  // latch, stale-feed alert throttle). Reset daily / on config changes only.
  static bool _forwardTestGateBlockedCache = false;
  static DateTime? _forwardTestGateCacheAt;
  static const Duration _forwardTestGateCacheTtl = Duration(seconds: 60);
  static bool _selfSquareOffTriggered = false;
  static String? _selfSquareOffSessionDate;
  static DateTime? _selfSquareOffNoticeAt;
  static DateTime? _lastStaleFeedAlertAt;

  /// Order ids that were entered NORMAL/LIMIT (no broker bracket). These need an
  /// app-triggered broker exit at target/SL; ROBO bracket exits stay broker-side.
  static final Set<String> _bracketlessEntryOrderIds = {};

  // Live-money safety latches (B1/B3/M2/M6):
  //  * _entryInFlight   – held synchronously around the slow live placement path.
  //  * _squareOffInFlight – prevents overlapping 15:05/15:15 sweep loops.
  //  * _pendingExitUniqueOrderIds – exit order already placed, awaiting terminal
  //    confirmation; never place a second exit while one is working.
  //  * _exitRetryAt / _exitFailureAlertAt – per-trade retry + alert throttles.
  static bool _entryInFlight = false;
  static bool _squareOffInFlight = false;
  static final Map<String, String> _pendingExitUniqueOrderIds = {};
  static final Map<String, DateTime> _exitRetryAt = {};
  static final Map<String, DateTime> _exitFailureAlertAt = {};
  static DateTime? _protectiveStopAlertAt;
  static const Duration _exitRetryDelay = Duration(seconds: 12);
  static const Duration _exitAlertThrottle = Duration(seconds: 60);

  static final List<VoidCallback> _listeners = [];
  static Timer? _activeMonitorTimer;

  static void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  static void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  static void _notify() {
    for (final l in List<VoidCallback>.from(_listeners)) {
      try {
        l();
      } catch (_) {}
    }
    // Sync Android Home Screen Mini-Widget immediately on every state update
    WidgetSyncService.syncWidgetData();
  }

  static bool get isDailyProfitCapReached =>
      config.enableDailyProfitCap && dailyRealizedPnl >= config.dailyProfitCap;

  static bool get isAntiTiltCooldownActive =>
      config.enableAntiTiltCooldown &&
      antiTiltCooldownUntil != null &&
      DateTime.now().isBefore(antiTiltCooldownUntil!);

  static int get antiTiltMinutesRemaining {
    if (antiTiltCooldownUntil == null) return 0;
    final diff = antiTiltCooldownUntil!.difference(DateTime.now()).inMinutes;
    return diff >= 0 ? diff + 1 : 0;
  }

  static bool isWithinLunchDeadZone([DateTime? time]) {
    if (!config.enableLunchDeadZoneFilter) return false;
    final ist = (time ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
    final timeStr = DateFormat('HH:mm').format(ist);
    return timeStr.compareTo(config.lunchDeadZoneStart) >= 0 &&
        timeStr.compareTo(config.lunchDeadZoneEnd) < 0;
  }

  static String _todayIstDate() {
    final ist = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    return DateFormat('yyyy-MM-dd').format(ist);
  }

  // ─────────────── Phase 0–4 enhancement helpers (all additive) ───────────────

  /// Phase-4 forward-test gate for LIVE auto entries only.
  ///
  /// Live auto-trading stays locked until the permanent ledger shows statistically
  /// meaningful PAPER results (min paper trades / expectancy / profit factor).
  /// Cached for 60 s because it scans the whole ledger; [updateConfig] clears it.
  static bool _forwardTestGateBlocked() {
    if (!config.isLiveArmed || !config.enhancements.enableExpectancyGate) return false;
    final now = DateTime.now();
    final cachedAt = _forwardTestGateCacheAt;
    if (cachedAt != null && now.difference(cachedAt) < _forwardTestGateCacheTtl) {
      return _forwardTestGateBlockedCache;
    }
    var blocked = false;
    try {
      final stats = AnalyticsService.compute(allTradeLedger);
      final paperTradeCount = allTradeLedger.where((t) => t.isSimulation).length;
      blocked = !AnalyticsService.passesForwardTestGate(
        stats,
        config.enhancements,
        paperTradeCount: paperTradeCount,
      );
    } catch (e) {
      // Analytics must never brick the terminal: fail open, hard risk caps still apply.
      debugPrint('[TradeSlotManager] Forward-test gate error: $e');
      blocked = false;
    }
    _forwardTestGateBlockedCache = blocked;
    _forwardTestGateCacheAt = now;
    return blocked;
  }

  static String get _forwardTestGateMessage =>
      'Forward-test gate: live auto-entry locked until ≥${config.enhancements.minPaperTradesForLive} paper trades '
      'show expectancy ≥ +${config.enhancements.minExpectancyR.toStringAsFixed(2)}R and '
      'profit factor ≥ ${config.enhancements.minProfitFactor.toStringAsFixed(2)}.';

  /// Clears once-per-session latches when the IST trading date rolls over.
  static void _resetEnhancementDailyStateIfNeeded(String todayIstDate) {
    if (_selfSquareOffSessionDate == todayIstDate) return;
    _selfSquareOffSessionDate = todayIstDate;
    _selfSquareOffTriggered = false;
    _selfSquareOffNoticeAt = null;
    _lastStaleFeedAlertAt = null;
    _forwardTestGateCacheAt = null;
  }

  /// Phase-2 pre-trade margin check (entries only — exits bypass every precheck).
  ///
  /// Returns a human-readable failure, or null when the order may proceed.
  /// Network/API exceptions and an unpriced basket fail OPEN (a broker hiccup must
  /// never deadlock entries); only a known numeric margin above available RMS cash
  /// fails CLOSED.
  static Future<String?> _marginPrecheckFailure({
    required String tradingSymbol,
    required String exchange,
    required String symbolToken,
    required int quantity,
    required double price,
  }) async {
    if (!config.enhancements.enableMarginPrecheck) return null;
    try {
      final cash = await AngelApiService.getAvailableCash(config);
      if (cash == null || cash <= 0) return null; // RMS unavailable -> do not block
      final requiredMargin = await AngelApiService.getMarginRequired(
        config: config,
        legs: [
          <String, dynamic>{
            'exchange': exchange,
            'qty': quantity,
            'price': price,
            'productType': 'INTRADAY',
            'token': symbolToken,
            'tradeType': 'BUY',
          },
        ],
      );
      if (requiredMargin == null) {
        // Basket-margin API returned no number (transport failure, auth hiccup or
        // unsupported leg shape). Fail OPEN: the legacy premium-vs-RMS check above
        // already ran, and a margin-API outage must never deadlock live entries.
        debugPrint(
          '[TradeSlotManager] Margin precheck skipped for $tradingSymbol: required margin unavailable.',
        );
        return null;
      }
      if (requiredMargin > cash) {
        return 'Margin precheck: $tradingSymbol needs ₹${requiredMargin.toStringAsFixed(0)} margin but only ₹${cash.toStringAsFixed(0)} is available.';
      }
    } catch (_) {
      return null; // hiccup -> fail open
    }
    return null;
  }

  /// Phase-2 verify-before-trust: waits for a terminal broker status and returns a
  /// failure message when the entry was REJECTED/CANCELLED by the broker, else null.
  static Future<String?> _reconciliationFailure(AngelOrderResult orderResult) async {
    if (!config.enhancements.enableOrderReconciliation) return null;
    final uniqueOrderId = (orderResult.uniqueOrderId ?? '').trim();
    if (uniqueOrderId.isEmpty) return null;
    try {
      final details = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: uniqueOrderId,
        fetchOrderDetails: (id) =>
            AngelApiService.getOrderDetails(config: config, uniqueOrderId: id),
      );
      if (details == null) return null;
      final status = '${details['status'] ?? details['orderstatus'] ?? ''}'.trim().toUpperCase();
      if (status.isEmpty) return null;
      if (!OrderReconciliationService.isTerminalStatus(status)) return null;
      if (status == 'REJECTED' || status == 'CANCELLED' || status.startsWith('AB')) {
        final brokerText = '${details['text'] ?? details['message'] ?? status}';
        return 'Broker rejected order $uniqueOrderId: $brokerText';
      }
    } catch (_) {}
    return null;
  }

  /// True when a live entry order is confirmed FILLED (terminal COMPLETE).
  ///
  /// Protects the broker-side SL-M placement below: a resting protective SELL on
  /// an unfilled entry could open a naked short. Returns true when the broker
  /// gives no unique order id to verify (legacy ack-only response).
  static Future<bool> _entryFillConfirmed(AngelOrderResult entryOrder) async {
    final uniqueOrderId = (entryOrder.uniqueOrderId ?? '').trim();
    if (uniqueOrderId.isEmpty) return true;
    try {
      final details = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: uniqueOrderId,
        timeout: const Duration(seconds: 8),
        fetchOrderDetails: (id) =>
            AngelApiService.getOrderDetails(config: config, uniqueOrderId: id),
      );
      final status = '${details?['status'] ?? details?['orderstatus'] ?? ''}'
          .trim()
          .toUpperCase();
      return status == 'COMPLETE' ||
          status == 'COMPLETED' ||
          status == 'FULLY EXECUTED';
    } catch (_) {
      return false;
    }
  }

  /// True when the broker has already executed the protective stop order.
  static Future<bool> _protectiveStopExecuted(String orderRef) async {
    if (orderRef.isEmpty) return false;
    try {
      final details = await AngelApiService.getOrderDetails(
        config: config,
        uniqueOrderId: orderRef,
      );
      final status = '${details?['status'] ?? details?['orderstatus'] ?? ''}'
          .trim()
          .toUpperCase();
      return status == 'COMPLETE' ||
          status == 'COMPLETED' ||
          status == 'FULLY EXECUTED';
    } catch (_) {
      return false;
    }
  }

  /// Encodes both broker ids plus the SmartAPI order tag of a protective stop as
  /// `orderId|uniqueOrderId|orderTag` (cancel needs the order id, status polling
  /// needs the unique order id, modify must echo the original tag back).
  static String _encodeProtectiveStopRef(AngelOrderResult res, String orderTag) {
    final orderId = (res.orderId ?? '').trim();
    final uniqueOrderId = (res.uniqueOrderId ?? '').trim();
    if (orderId.isEmpty && uniqueOrderId.isEmpty) return '';
    return '$orderId|$uniqueOrderId|${orderTag.trim()}';
  }

  static String _protectiveStopOrderIdPart(String ref) {
    final sep = ref.indexOf('|');
    return sep < 0 ? ref : ref.substring(0, sep);
  }

  static String _protectiveStopUniqueIdPart(String ref) {
    final first = ref.indexOf('|');
    if (first < 0) return ref;
    final second = ref.indexOf('|', first + 1);
    return second < 0 ? ref.substring(first + 1) : ref.substring(first + 1, second);
  }

  /// Original SmartAPI `ordertag` of the protective stop ('' for legacy refs).
  static String _protectiveStopTagPart(String ref) {
    final first = ref.indexOf('|');
    if (first < 0) return '';
    final second = ref.indexOf('|', first + 1);
    return second < 0 ? '' : ref.substring(second + 1).trim();
  }

  /// Phase-2 broker-side safety net: place an SL-M protective stop after a
  /// CONFIRMED live fill and return its encoded id reference. The in-app OCO is
  /// intentionally NOT touched or cancelled. Never throws; failures leave
  /// monitoring to the app.
  static Future<String?> _protectiveStopOrderId({
    required bool fillConfirmed,
    required String tradingSymbol,
    required String symbolToken,
    required int quantity,
    required double triggerPrice,
    required String orderTag,
  }) async {
    if (!config.enhancements.enableProtectiveStop || !fillConfirmed) return null;
    try {
      final res = await AngelApiService.placeProtectiveStopOrder(
        config: config,
        tradingSymbol: tradingSymbol,
        symbolToken: symbolToken,
        action: 'SELL',
        quantity: quantity,
        triggerPrice: ScripMasterService.roundToTick(triggerPrice),
        orderTag: orderTag,
      );
      if (res.success) {
        final ref = _encodeProtectiveStopRef(res, orderTag);
        return ref.isEmpty ? null : ref;
      }
    } catch (_) {}
    return null;
  }

  /// B1: keep the resting broker SL-M in sync with every local stop-loss move.
  ///
  /// Auto-breakeven / profit-lock / technical trail / manual BE all mutate
  /// [ActiveTrade.stopLossPrice] in the app; without this the broker stop stays
  /// at the ORIGINAL price while the app books the trade out locally, leaving an
  /// orphaned live position. On modify failure the resting stop is CANCELLED and
  /// cleared (a wrong-price stop must never fire) and a throttled alert is sent.
  /// Never throws.
  static Future<void> _syncProtectiveStop(ActiveTrade trade, double newStop) async {
    if (trade.isSimulation) return;
    final ref = (trade.stopLossOrderId ?? '').trim();
    if (ref.isEmpty) return;
    final orderId = _protectiveStopOrderIdPart(ref);
    if (orderId.isEmpty) return;
    final storedTag = _protectiveStopTagPart(ref);
    final orderTag = storedTag.isNotEmpty
        ? storedTag
        : AngelApiService.buildOrderTag(trade.tradingSymbol);
    var modified = false;
    try {
      modified = await AngelApiService.modifyOrder(
        config: config,
        orderId: orderId,
        variety: 'STOPLOSS',
        tradingSymbol: trade.tradingSymbol,
        symbolToken: trade.symbolToken,
        action: trade.action == 'BUY' ? 'SELL' : 'BUY',
        quantity: trade.quantity,
        orderType: 'SL-M',
        price: 0.0,
        triggerPrice: ScripMasterService.roundToTick(newStop),
        orderTag: orderTag,
      );
    } catch (_) {
      modified = false;
    }
    if (modified) return;
    // Modify failed: remove the stale stop entirely so it can never fire at the
    // old (now invalid) trigger; the app OCO remains the exit authority.
    try {
      await AngelApiService.cancelOrder(
        config: config,
        orderId: orderId,
        variety: 'STOPLOSS',
      );
    } catch (_) {}
    for (var i = 0; i < activeTrades.length; i++) {
      if (activeTrades[i].orderId == trade.orderId) {
        activeTrades[i] = activeTrades[i].copyWith(stopLossOrderId: '');
        break;
      }
    }
    await _persistActiveTrades();
    final now = DateTime.now();
    final lastAlert = _protectiveStopAlertAt;
    if (lastAlert == null || now.difference(lastAlert) >= _exitAlertThrottle) {
      _protectiveStopAlertAt = now;
      await AlertService.sendNotification(
        title: '⚠️ PROTECTIVE STOP SYNC FAILED',
        message: 'Could not move the broker SL-M for ${trade.tradingSymbol} to ₹${newStop.toStringAsFixed(2)}. The stale broker stop was cancelled; the app monitor is now the exit authority — verify the position on Angel One.',
        force: true,
      );
    }
  }

  /// B3 helpers: reconcile an already-placed exit / read terminal status.
  static bool _isFilledOrderStatus(String? status) {
    final s = (status ?? '').trim().toUpperCase();
    return s == 'COMPLETE' || s == 'COMPLETED' || s == 'FULLY EXECUTED';
  }

  static bool _isRejectedOrderStatus(String? status) {
    final s = (status ?? '').trim().toUpperCase();
    return s == 'REJECTED' ||
        s == 'CANCELLED' ||
        s == 'CANCELED' ||
        s.startsWith('AB');
  }

  static Future<String?> _awaitOrderTerminalStatus(String uniqueOrderId) async {
    final id = uniqueOrderId.trim();
    if (id.isEmpty) return null;
    try {
      final details = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: id,
        timeout: const Duration(seconds: 12),
        fetchOrderDetails: (orderId) =>
            AngelApiService.getOrderDetails(config: config, uniqueOrderId: orderId),
      );
      if (details == null) return null;
      return '${details['status'] ?? details['orderstatus'] ?? ''}'
          .trim()
          .toUpperCase();
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _cancelProtectiveStop(ActiveTrade trade) async {
    final ref = (trade.stopLossOrderId ?? '').trim();
    if (ref.isEmpty) return true; // nothing resting
    try {
      return await AngelApiService.cancelOrder(
        config: config,
        orderId: _protectiveStopOrderIdPart(ref),
        variety: 'STOPLOSS',
      );
    } catch (_) {
      return false;
    }
  }

  /// Warn (throttled) when an exit is confirmed but the resting broker SL-M could
  /// not be cancelled — a later trigger could otherwise open a naked short.
  static Future<void> _alertProtectiveStopCancelUnconfirmed(ActiveTrade trade) async {
    final now = DateTime.now();
    final last = _exitFailureAlertAt['stop:${trade.orderId}'];
    if (last != null && now.difference(last) < _exitAlertThrottle) return;
    _exitFailureAlertAt['stop:${trade.orderId}'] = now;
    await AlertService.sendNotification(
      title: '⚠️ PROTECTIVE STOP STILL LIVE',
      message: 'Exit was confirmed for ${trade.tradingSymbol} but the broker SL-M could not be cancelled. Verify the order book on Angel One to avoid a double execution.',
      force: true,
    );
  }

  /// Per-trade 12 s exit retry throttle so the 4 s monitor cannot hot-loop.
  static bool _canAttemptExit(ActiveTrade trade) {
    final at = _exitRetryAt[trade.orderId];
    return at == null || DateTime.now().isAfter(at);
  }

  static void _markExitRetry(ActiveTrade trade) {
    _exitRetryAt[trade.orderId] = DateTime.now().add(_exitRetryDelay);
  }

  static void _clearExitRetry(String orderId) {
    _exitRetryAt.remove(orderId);
    _exitFailureAlertAt.remove(orderId);
    _exitFailureAlertAt.remove('stop:$orderId');
  }

  /// Throttled (1/min/trade) failure alert: position is still open and protected.
  static Future<void> _alertExitFailed(ActiveTrade trade) async {
    final now = DateTime.now();
    final last = _exitFailureAlertAt[trade.orderId];
    if (last != null && now.difference(last) < _exitAlertThrottle) return;
    _exitFailureAlertAt[trade.orderId] = now;
    await AlertService.sendNotification(
      title: '⚠️ EXIT FAILED — position still protected by broker stop',
      message: 'Could not confirm the market exit for ${trade.tradingSymbol}. The trade is still monitored, the broker protective stop is left in place, and the app will retry automatically.',
      force: true,
    );
  }

  /// Phase-2 hardened equity entry: NORMAL/LIMIT (never MARKET/MPP) plus
  /// verify-before-trust reconciliation. B2: callers must NOT fall back to the
  /// legacy ROBO path when this fails — a timed-out LIMIT order may already be
  /// live at the broker, so a retry could open a double position.
  static Future<AngelOrderResult> _placeLimitEquityEntry({
    required String tradingSymbol,
    required String symbolToken,
    required int quantity,
    required double price,
    required String orderTag,
  }) async {
    try {
      final limitPrice = AngelApiService.limitPriceWithOffset(
        price: price,
        isBuy: true,
        offsetPct: config.enhancements.limitOffsetPct,
      );
      final result = await AngelApiService.placeEquityEntryOrder(
        config: config,
        tradingSymbol: tradingSymbol,
        symbolToken: symbolToken,
        action: 'BUY',
        quantity: quantity,
        limitPrice: limitPrice > 0 ? limitPrice : price,
        orderTag: orderTag,
      );
      if (!result.success) return result;
      final rejection = await _reconciliationFailure(result);
      if (rejection != null) {
        return AngelOrderResult(success: false, message: rejection);
      }
      return result;
    } catch (e) {
      return AngelOrderResult(success: false, message: 'Limit equity entry error: $e');
    }
  }

  /// Phase-2 hardened option entry: NORMAL/LIMIT plus verify-before-trust
  /// reconciliation. B2: no legacy fallback on failure (possible live timeout).
  static Future<AngelOrderResult> _placeLimitOptionEntry({
    required String tradingSymbol,
    required String symbolToken,
    required int quantity,
    required double price,
    required String orderTag,
  }) async {
    try {
      final limitPrice = AngelApiService.limitPriceWithOffset(
        price: price,
        isBuy: true,
        offsetPct: config.enhancements.limitOffsetPct,
      );
      final result = await AngelApiService.placeOptionEntryOrder(
        config: config,
        tradingSymbol: tradingSymbol,
        symbolToken: symbolToken,
        action: 'BUY',
        quantity: quantity,
        limitPrice: limitPrice > 0 ? limitPrice : price,
        orderTag: orderTag,
      );
      if (!result.success) return result;
      final rejection = await _reconciliationFailure(result);
      if (rejection != null) {
        return AngelOrderResult(success: false, message: rejection);
      }
      return result;
    } catch (e) {
      return AngelOrderResult(success: false, message: 'Limit option entry error: $e');
    }
  }

  /// Initialize config, alerts, and today's trading state from persistent storage
  static Future<void> initialize() async {
    try {
      await AlertService.initialize();

      var configJson = await StorageService.getJson(_prefsConfigKey);
      configJson ??= await StorageService.getJson(_legacyConfigKey);
      if (configJson != null) {
        config = TradingConfig.fromJson(configJson as Map<String, dynamic>);
      }

      final today = _todayIstDate();
      final savedDate = await StorageService.getString(_prefsSessionDateKey);

      // 1. Load permanent all-time trade ledger first
      final allLedgerJson = await StorageService.getJson(_prefsAllLedgerKey);
      if (allLedgerJson is List) {
        allTradeLedger.clear();
        for (final item in allLedgerJson) {
          allTradeLedger.add(ActiveTrade.fromJson(item as Map<String, dynamic>));
        }
      }

      // Restore bracketless (NORMAL/LIMIT) entry ids so app-side broker exits
      // still fire for positions that survive an app restart.
      final bracketlessJson = await StorageService.getJson(_prefsBracketlessKey);
      if (bracketlessJson is List) {
        _bracketlessEntryOrderIds
          ..clear()
          ..addAll(bracketlessJson.map((e) => e.toString()));
      }

      if (savedDate != null && savedDate != today) {
        // New trading day: auto-reset today's counters and daily cap, but PRESERVE all-time ledger
        await StorageService.setString(_prefsSessionDateKey, today);
        activeTrades.clear();
        tradeHistory.clear();
        tradedSymbolsToday.clear();
        _bracketlessEntryOrderIds.clear();
        dailyRealizedPnl = 0.0;
        dailyGrossPnl = 0.0;
        dailyTotalCharges = 0.0;
        dailyTradesCount = 0;
        await _persistActiveTrades();
        await _persistTradeHistory();
        await _persistBracketlessEntryIds();
      } else {
        await StorageService.setString(_prefsSessionDateKey, today);

        final tradesJson = await StorageService.getJson(_prefsTradesKey);
        if (tradesJson is List) {
          activeTrades.clear();
          for (final item in tradesJson) {
            activeTrades.add(ActiveTrade.fromJson(item as Map<String, dynamic>));
          }
        }

        final historyJson = await StorageService.getJson(_prefsHistoryKey);
        if (historyJson is List) {
          tradeHistory.clear();
          dailyRealizedPnl = 0.0;
          dailyGrossPnl = 0.0;
          dailyTotalCharges = 0.0;
          tradedSymbolsToday.clear();
          for (final item in historyJson) {
            final t = ActiveTrade.fromJson(item as Map<String, dynamic>);
            tradeHistory.add(t);
            dailyRealizedPnl += t.realizedPnl;
            dailyGrossPnl += t.grossPnl;
            dailyTotalCharges += t.estimatedCharges;
            tradedSymbolsToday.add(t.ticker);
          }
          dailyTradesCount = tradeHistory.length;
        }
      }

      // If allTradeLedger was empty but tradeHistory has trades, backfill allTradeLedger
      if (allTradeLedger.isEmpty && tradeHistory.isNotEmpty) {
        allTradeLedger.addAll(tradeHistory);
        await _persistAllLedger();
      }
    } catch (e) {
      debugPrint('[TradeSlotManager] Init error: $e');
    }

    _startActiveMonitor();
    _notify();
  }

  /// Manually reset today's paper trading ledger & history
  static Future<void> resetDailySession() async {
    // 1. Remove active positions: if not live-armed on real broker, clear completely
    if (!config.isLiveArmed) {
      activeTrades.clear();
    } else {
      activeTrades.removeWhere((t) => t.isSimulation);
    }

    // 2. Clear today's trade history
    tradeHistory.clear();
    tradedSymbolsToday.clear();

    // 3. Clear today's entries from permanent ledger so today's journal and stats start fresh
    final today = _todayIstDate();
    allTradeLedger.removeWhere((t) {
      if (t.timestamp.isEmpty) return true;
      final clean = t.timestamp.replaceAll('T', ' ');
      final dateKey = clean.split(' ').first;
      if (dateKey == today) return true;
      try {
        final dt = DateTime.parse(clean);
        final now = DateTime.now();
        if (dt.year == now.year && dt.month == now.month && dt.day == now.day) return true;
      } catch (_) {}
      return false;
    });

    // 4. Reset all daily P&L and trade counters
    dailyRealizedPnl = 0.0;
    peakDailyRealizedPnl = 0.0;
    dailyGrossPnl = 0.0;
    dailyTotalCharges = 0.0;
    dailyTradesCount = 0;
    consecutiveLossesToday = 0;
    antiTiltCooldownUntil = null;
    // Keep ids for live bracketless positions that survive the manual reset.
    _bracketlessEntryOrderIds.retainWhere(
      (id) => activeTrades.any((t) => t.orderId == id),
    );
    _selfSquareOffTriggered = false;
    _selfSquareOffSessionDate = null;
    _selfSquareOffNoticeAt = null;
    _lastStaleFeedAlertAt = null;
    _forwardTestGateCacheAt = null;
    AlertService.openingBellPlayedToday = false;

    // 5. Persist the reset state immediately
    await StorageService.setString(_prefsSessionDateKey, today);
    await _persistActiveTrades();
    await _persistTradeHistory();
    await _persistAllLedger();
    await _persistBracketlessEntryIds();

    // 6. Notify all UI listeners
    _notify();
  }

  static Future<void> _persistAllLedger() async {
    await StorageService.setJson(_prefsAllLedgerKey, allTradeLedger.map((t) => t.toJson()).toList());
  }

  static Future<void> _persistBracketlessEntryIds() async {
    await StorageService.setJson(_prefsBracketlessKey, _bracketlessEntryOrderIds.toList());
  }

  static Future<void> syncBackgroundService() async {
    final shouldRun = config.keepAppRunningInBackground &&
        (config.isAutoTradeArmed || config.isAutoPaperTrading || activeTrades.isNotEmpty);
    if (shouldRun) {
      final mode = config.isLiveArmed
          ? 'Live Angel One'
          : (config.isPaperAutopilotActive ? 'Paper Autopilot' : 'Positions Active');
      await AlertService.startForegroundService(
        'ArthOrb $mode • Real-time 09:15-15:15 IST execution guard',
      );
    } else {
      await AlertService.stopForegroundService();
    }
  }

  static Future<void> updateConfig(TradingConfig newConfig) async {
    config = newConfig;
    _forwardTestGateCacheAt = null; // config flags changed -> re-evaluate gate
    await StorageService.setJson(_prefsConfigKey, config.toJson());
    await syncScreenAwake(
      config.keepScreenAwake && (config.isAutoTradeArmed || config.isAutoPaperTrading),
    );
    await syncBackgroundService();
    _notify();
  }

  static Future<void> syncScreenAwake(bool enable) async {
    try {
      const platform = MethodChannel('com.arthorb.trader/channel');
      await platform.invokeMethod('setKeepScreenOn', {'enabled': enable});
    } catch (_) {}
  }

  /// Concurrency Guard Check: Is a slot free to place an automated trade?
  static bool get canTakeNewTrade {
    if (!config.isAutoTradeArmed && !config.isAutoPaperTrading) return false;

    // M2: an entry placement is already running (up to ~28 s with reconciliation).
    if (_entryInFlight) return false;

    // Daily Profit Target Circuit Breaker
    if (isDailyProfitCapReached) {
      return false;
    }

    // Anti-Tilt Loss Cooldown
    if (isAntiTiltCooldownActive) {
      return false;
    }

    // Midday Lunch Dead-Zone Filter
    if (isWithinLunchDeadZone()) {
      return false;
    }

    final activeCount = activeTrades.where((t) => t.isActive).length;
    if (activeCount >= config.maxConcurrentTrades) {
      return false;
    }

    if (dailyTradesCount >= config.maxTradesPerDay) {
      return false;
    }

    if (dailyRealizedPnl <= -config.maxDailyLoss) {
      return false;
    }

    // Profit Retention Circuit: Lock in morning gains & prevent afternoon drawdowns
    if (config.profitRetentionEnabled && peakDailyRealizedPnl >= config.profitRetentionThreshold) {
      final minAllowedProfit = peakDailyRealizedPnl * (config.profitRetentionPct / 100.0);
      if (dailyRealizedPnl < minAllowedProfit) {
        return false;
      }
    }

    return true;
  }

  /// Core NSE Equity Auto/Manual Order Placement Engine
  static Future<ExecutionResult> attemptAutoExecute({
    required StockCandidate candidate,
    required int quantity,
    required double entryPrice,
    required double stopLoss,
    required double targetPrice,
    required double trailingJump,
    bool forceManual = false,
    /// Account capital budget for risk/eligibility math; falls back to the India
    /// market default when callers do not pass the user-configured budget.
    double? capitalBudget,
  }) async {
    // Guard 0: Instrument Gating (NSE Equity Stocks)
    if (!forceManual && !config.enableEquitiesRadar) {
      return ExecutionResult(
        success: false,
        message: 'Equity Trading is disabled in Engine settings. Order rejected.',
      );
    }

    // Guard 1: Master Armed or Auto Paper Trading check
    if (!forceManual && !config.isAutoTradeArmed && !config.isAutoPaperTrading) {
      return ExecutionResult(
        success: false,
        message: 'Autopilot is DISARMED. Signal alerted without placing order.',
      );
    }

    // Guard 2: Concurrency Slot Mutex check
    if (_entryInFlight) {
      return ExecutionResult(
        success: false,
        message: 'Slot Busy: an entry placement is already in flight.',
      );
    }
    final activeCount = activeTrades.where((t) => t.isActive).length;
    if (activeCount >= config.maxConcurrentTrades) {
      return ExecutionResult(
        success: false,
        message: 'Slot Busy: Max concurrent trades (${config.maxConcurrentTrades}) reached. Waiting for active trade to exit.',
      );
    }

    // Account context for the Phase-0/1 risk + eligibility math.
    final effectiveCapitalBudget =
        (capitalBudget != null && capitalBudget.isFinite && capitalBudget > 0)
            ? capitalBudget
            : MarketConfig.india.defaultBudget;

    // Guard 3: Daily loss circuit breaker
    if (dailyRealizedPnl <= -config.maxDailyLoss) {
      return ExecutionResult(
        success: false,
        message: 'Circuit Breaker: Daily max loss (-₹${config.maxDailyLoss.toStringAsFixed(0)}) reached. Trading halted today.',
      );
    }

    // Guard 3b: Daily Profit Target Circuit Breaker
    if (!forceManual && isDailyProfitCapReached) {
      return ExecutionResult(
        success: false,
        message: 'Daily Profit Target Reached (+₹${dailyRealizedPnl.toStringAsFixed(0)} >= ₹${config.dailyProfitCap.toStringAsFixed(0)}). Terminal locked.',
      );
    }

    // Guard 3c: Anti-Tilt Loss Cooldown
    if (!forceManual && isAntiTiltCooldownActive) {
      return ExecutionResult(
        success: false,
        message: 'Anti-Tilt Cooldown Active (${antiTiltMinutesRemaining}m remaining after ${config.consecutiveLossLimit} losses).',
      );
    }

    // Guard 4: Daily trade cap
    if (!forceManual && dailyTradesCount >= config.maxTradesPerDay) {
      return ExecutionResult(
        success: false,
        message: 'Daily Trade Cap (${config.maxTradesPerDay}) reached for today.',
      );
    }

    // Guard 4b: Phase-0 forward risk guard (equity parity with the option path).
    // Reject when this entry's estimated risk could breach the daily loss cap.
    if (!forceManual && config.enhancements.enableForwardRiskGuard) {
      final budgetRisk = effectiveCapitalBudget * (config.enhancements.riskPerTradePct / 100.0);
      final maxRisk = config.maxDailyLoss;
      var estimatedRisk = math.min(budgetRisk.isFinite && budgetRisk > 0 ? budgetRisk : maxRisk, maxRisk);
      if (!estimatedRisk.isFinite || estimatedRisk <= 0) {
        estimatedRisk = (entryPrice - stopLoss).abs() * quantity;
      }
      if (estimatedRisk > 0 && (dailyRealizedPnl - estimatedRisk) < -config.maxDailyLoss) {
        return ExecutionResult(
          success: false,
          message: 'Pre-Trade Risk Guard: estimated risk ₹${estimatedRisk.toStringAsFixed(0)} would breach -₹${config.maxDailyLoss.toStringAsFixed(0)} daily loss limit (current P&L ₹${dailyRealizedPnl.toStringAsFixed(2)}).',
        );
      }
    }

    // Guard 4c: Phase-4 forward-test gate — blocks LIVE auto entries only.
    if (!forceManual && _forwardTestGateBlocked()) {
      return ExecutionResult(success: false, message: _forwardTestGateMessage);
    }

    // Guard 5: Time window check (09:30 - 15:00 IST)
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final timeStr = DateFormat('HH:mm').format(now);
    if (!forceManual && (timeStr.compareTo('09:30') < 0 || timeStr.compareTo('15:00') > 0)) {
      return ExecutionResult(
        success: false,
        message: 'Time Filter: Auto-execution only permitted between 09:30 and 15:00 IST.',
      );
    }

    // Guard 5b: Midday Lunch Dead-Zone Filter (11:30 - 13:15 IST)
    if (!forceManual && isWithinLunchDeadZone(now)) {
      return ExecutionResult(
        success: false,
        message: 'Midday Lunch Dead-Zone Active (${config.lunchDeadZoneStart} - ${config.lunchDeadZoneEnd} IST). Auto-entries paused.',
      );
    }

    // Guard 6: Prevent duplicate trades on same stock today
    if (tradedSymbolsToday.contains(candidate.symbol)) {
      return ExecutionResult(
        success: false,
        message: '${candidate.symbol} was already traded today. Duplicate prevented.',
      );
    }

    // Guard 7: Slippage & Price Drift Filter
    if (!forceManual && config.slippageFilterEnabled && candidate.currentPrice > 0 && entryPrice > 0) {
      final driftPct = ((candidate.currentPrice - entryPrice).abs() / entryPrice) * 100.0;
      if (driftPct > config.maxDriftPct) {
        return ExecutionResult(
          success: false,
          message: 'Slippage Guard: Price drifted ${driftPct.toStringAsFixed(2)}% past entry (Max: ${config.maxDriftPct}%).',
        );
      }
    }

    // Guard 8: Relative Volume (RVOL) Filter
    if (!forceManual && config.minRvol > 0 && candidate.volumeRatio < config.minRvol) {
      return ExecutionResult(
        success: false,
        message: 'RVOL Filter: ${candidate.volumeRatio.toStringAsFixed(1)}x below required ${config.minRvol}x.',
      );
    }

    // Guard 8b: Phase-1 eligibility gate (6-gate selectivity engine).
    // Runs only once the scanner has real regime data (ATR available); manually
    // built / legacy Yahoo candidates (atr14d == 0) keep today's exact behavior:
    // no fabricated gate inputs, no silent equity outage. Manual overrides bypass
    // it by design, and a gate-engine crash must never brick the terminal (fail
    // open — the hard risk caps above still apply).
    // Unknown volume/RVOL values (neutral defaults == 1.0) are mapped to the
    // configured thresholds so missing data can never fabricate a hard block.
    final hasRegimeData = candidate.atr14d > 0;
    if (!forceManual && config.enhancements.useSmartapiMarketData && hasRegimeData) {
      try {
        // The scanner's own gate verdict is authoritative and fresher than the
        // neutral defaults: never re-trade a setup it already blocked.
        if (candidate.blockedGateReasons.isNotEmpty) {
          return ExecutionResult(
            success: false,
            message: 'Gates: ${candidate.blockedGateReasons.join(' | ')}',
          );
        }
        // GateInput distances/costs are PER-SHARE units: `roundTripCost` is
        // consumed against the per-share stop/target distances, so the total
        // round-trip charges must be divided by the order quantity.
        final roundTripCost = BrokerageCalculator.calculate(
          buyPrice: entryPrice,
          sellPrice: targetPrice,
          quantity: quantity,
        ).totalCharges /
            math.max(1, quantity);
        final gateResult = TradeEligibility.evaluate(
          GateInput(
            symbol: candidate.symbol,
            isLong: true,
            istNow: now,
            price: entryPrice,
            stopDistance: (entryPrice - stopLoss).abs(),
            targetDistance: (targetPrice - entryPrice).abs(),
            atr14d: candidate.atr14d,
            gapPct: candidate.gapPct,
            orAtrRatio: candidate.orAtrRatio,
            // 1.0 == unknown (model default): substitute the configured floor so
            // the volume gate cannot block on absent data.
            breakoutVolumeRatio: candidate.breakoutVolumeRatio > 1.0
                ? candidate.breakoutVolumeRatio
                : config.enhancements.breakoutVolumeMult,
            // 1.0 == unknown (model default): substitute the configured floor so
            // the RVOL gate cannot block on absent data.
            rvolProjected: candidate.rvolProjected > 1.0
                ? candidate.rvolProjected
                : config.enhancements.minProjectedRvol,
            vwapSigma: candidate.vwapSigma,
            cprWidthPct: candidate.cprWidthPct,
            indiaVix: candidate.indiaVix,
            turnoverLakhs: (candidate.volume * candidate.currentPrice) / 100000.0,
            spreadPct: 0.0, // no per-tick spread available yet; 0 = unknown/pass
            closeConfirmed: candidate.isTriggered,
            indexAligned: candidate.indexAligned,
            breadthPositive: candidate.breadthPositive,
            capitalBudget: effectiveCapitalBudget,
            roundTripCost: roundTripCost,
            dailyRealizedPnl: dailyRealizedPnl,
            maxDailyLoss: config.maxDailyLoss,
          ),
          config.enhancements,
        );
        if (!gateResult.passed) {
          return ExecutionResult(
            success: false,
            message: 'Gates: ${gateResult.blockers.join(' | ')}',
          );
        }
      } catch (e) {
        debugPrint('[TradeSlotManager] Eligibility gate error: $e');
      }
    }

    // M2: hold the entry mutex synchronously across the slow live placement path
    // (reconciliation waits can take ~28 s) so two entries can never interleave.
    _entryInFlight = true;
    try {
    final isSim = forceManual ? (!config.isLiveTrading) : (!config.isLiveTrading || config.isAutoPaperTrading);
    final angelSymbol = ScripMasterService.formatAngelSymbol(candidate.symbol);
    final timestamp = DateFormat('yyyy-MM-dd HH:mm:ss').format(now);

    if (isSim) {
      final symbolToken = await ScripMasterService.getSymbolToken(candidate.symbol);
      final cleanEntry = ScripMasterService.roundToTick(entryPrice);
      final cleanSl = ScripMasterService.roundToTick(stopLoss);
      final cleanTp = ScripMasterService.roundToTick(targetPrice);

      final simOrderId = 'SIM_${DateTime.now().millisecondsSinceEpoch}';
      final trade = ActiveTrade(
        orderId: simOrderId,
        uniqueOrderId: simOrderId,
        ticker: candidate.symbol,
        tradingSymbol: angelSymbol,
        symbolToken: symbolToken,
        action: 'BUY',
        quantity: quantity,
        entryPrice: cleanEntry,
        stopLossPrice: cleanSl,
        targetPrice: cleanTp,
        trailingJump: trailingJump,
        status: 'OPEN',
        timestamp: timestamp,
        isSimulation: true,
        currentPrice: cleanEntry,
        segment: 'NSE',
      );

      activeTrades.add(trade);
      dailyTradesCount++;
      tradedSymbolsToday.add(candidate.symbol);
      await _persistActiveTrades();

      AlertService.sendNotification(
        title: '🤖 PAPER TRADE FILLED: ${candidate.cleanSymbol}',
        message: 'Bought $quantity shs @ ₹${cleanEntry.toStringAsFixed(2)}. SL: ₹${cleanSl.toStringAsFixed(2)} | TP: ₹${cleanTp.toStringAsFixed(2)}',
      );
      AlertService.speak('Paper order executed: ${candidate.cleanSymbol} at ${cleanEntry.toStringAsFixed(1)}.');
      AlertService.hapticPulse('medium');

      _notify();
      return ExecutionResult(
        success: true,
        message: 'Simulated ROBO Order filled for ${candidate.cleanSymbol} ($quantity shares)',
        trade: trade,
      );
    } else {
      // Live Angel One SmartAPI Execution: verify session, token, and live broker LTP first!
      final auth = await AngelApiService.ensureSession(config);
      if (!auth.success) {
        return ExecutionResult(success: false, message: 'Angel One Login Failed: ${auth.message}');
      }

      final symbolToken = await ScripMasterService.getSymbolToken(
        candidate.symbol,
        config: config,
        jwtToken: AngelApiService.jwtToken,
      );
      if (symbolToken == '0' || symbolToken.isEmpty) {
        return ExecutionResult(
          success: false,
          message: 'Live Safety Block: Could not verify NSE token for $angelSymbol.',
        );
      }

      // Cross-check live broker LTP vs planned entry
      final brokerLtp = await AngelApiService.getLtpData(
        config: config,
        exchange: 'NSE',
        tradingSymbol: angelSymbol,
        symbolToken: symbolToken,
      );

      double liveEntry = ScripMasterService.roundToTick(entryPrice);
      double liveSl = ScripMasterService.roundToTick(stopLoss);
      double liveTp = ScripMasterService.roundToTick(targetPrice);

      if (brokerLtp != null && brokerLtp > 0) {
        final driftPct = ((brokerLtp - entryPrice).abs() / entryPrice) * 100.0;
        if (!forceManual && config.slippageFilterEnabled && driftPct > config.maxDriftPct) {
          return ExecutionResult(
            success: false,
            message: 'Broker Slippage Guard: Angel LTP ₹${brokerLtp.toStringAsFixed(2)} drifted ${driftPct.toStringAsFixed(2)}% from ₹${entryPrice.toStringAsFixed(2)}.',
          );
        }
        // If broker LTP is above planned entry within drift, enter at current Angel LTP keeping R:R intact
        if (brokerLtp > entryPrice) {
          final origRisk = (entryPrice - stopLoss).abs();
          final origReward = (targetPrice - entryPrice).abs();
          liveEntry = ScripMasterService.roundToTick(brokerLtp);
          liveSl = ScripMasterService.roundToTick(liveEntry - origRisk);
          liveTp = ScripMasterService.roundToTick(liveEntry + origReward);
        }
      }

      // Phase-2 pre-trade margin check (entries only; exits bypass every precheck)
      final marginPrecheck = await _marginPrecheckFailure(
        tradingSymbol: angelSymbol,
        exchange: 'NSE',
        symbolToken: symbolToken,
        quantity: quantity,
        price: liveEntry,
      );
      if (marginPrecheck != null) {
        return ExecutionResult(success: false, message: marginPrecheck);
      }

      // Phase-2/B2: entry routing. Limit-only mode NEVER falls back to the legacy
      // ROBO order on failure — a timed-out LIMIT order may already be live at the
      // broker, so retrying would open a double position. ROBO brackets are only
      // used when the operator explicitly disables useLimitOrdersOnly.
      final useLimitEntry = config.enhancements.useLimitOrdersOnly;
      final AngelOrderResult orderResult;
      if (useLimitEntry) {
        orderResult = await _placeLimitEquityEntry(
          tradingSymbol: angelSymbol,
          symbolToken: symbolToken,
          quantity: quantity,
          price: liveEntry,
          orderTag: AngelApiService.buildOrderTag(candidate.symbol),
        );
        if (!orderResult.success) {
          AlertService.sendNotification(
            title: '❌ SMARTAPI ENTRY NOT CONFIRMED: $angelSymbol',
            message: '${orderResult.message} (limit-only mode: no legacy retry was placed)',
          );
          return ExecutionResult(
            success: false,
            message: '${orderResult.message} (limit-only mode: no legacy retry was placed)',
          );
        }
        // M1: never record an unfilled/OPEN LIMIT entry as a filled trade.
        if (!await _entryFillConfirmed(orderResult)) {
          try {
            await AngelApiService.cancelOrder(
              config: config,
              orderId: (orderResult.orderId ?? '').trim(),
              variety: 'NORMAL',
            );
          } catch (_) {}
          return ExecutionResult(
            success: false,
            message: 'Entry not filled/confirmed — order cancelled',
          );
        }
      } else {
        orderResult = await AngelApiService.placeRoboOrder(
          config: config,
          tradingSymbol: angelSymbol,
          symbolToken: symbolToken,
          quantity: quantity,
          entryPrice: liveEntry,
          stopLossPrice: liveSl,
          targetPrice: liveTp,
          trailingJump: trailingJump,
        );
        if (!orderResult.success) {
          AlertService.sendNotification(
            title: '❌ SMARTAPI ORDER REJECTED: $angelSymbol',
            message: orderResult.message,
          );
          return ExecutionResult(success: false, message: orderResult.message);
        }
      }

      if (orderResult.success) {
        var trade = ActiveTrade(
          orderId: orderResult.orderId ?? 'ORD_${DateTime.now().millisecondsSinceEpoch}',
          uniqueOrderId: orderResult.uniqueOrderId ?? '',
          ticker: candidate.symbol,
          tradingSymbol: angelSymbol,
          symbolToken: symbolToken,
          action: 'BUY',
          quantity: quantity,
          entryPrice: liveEntry,
          stopLossPrice: liveSl,
          targetPrice: liveTp,
          trailingJump: trailingJump,
          status: 'OPEN',
          timestamp: timestamp,
          isSimulation: false,
          currentPrice: liveEntry,
          segment: 'NSE',
        );

        // Phase-2 broker-side safety net after a CONFIRMED fill (app OCO untouched).
        // Only bracketless NORMAL/LIMIT entries need it — the legacy ROBO path
        // already carries a broker-side stop leg, so an extra SL-M would double-sell.
        if (useLimitEntry) {
          final protectiveStopId = await _protectiveStopOrderId(
            fillConfirmed: true, // M1 verified the fill above
            tradingSymbol: angelSymbol,
            symbolToken: symbolToken,
            quantity: quantity,
            triggerPrice: liveSl,
            orderTag: AngelApiService.buildOrderTag('${candidate.cleanSymbol}SL'),
          );
          if (protectiveStopId != null) {
            trade = trade.copyWith(stopLossOrderId: protectiveStopId);
          }
          // Remember bracketless (NORMAL) entries: only these need app-side broker
          // exits at target/SL — ROBO bracket exits are handled by the broker.
          _bracketlessEntryOrderIds.add(trade.orderId);
          await _persistBracketlessEntryIds();
        }

        activeTrades.add(trade);
        dailyTradesCount++;
        tradedSymbolsToday.add(candidate.symbol);
        await _persistActiveTrades();

        // Connect & subscribe SmartStream if feedToken present
        if (AngelApiService.feedToken != null) {
          await SmartStreamService.connect(
            clientCode: config.clientCode,
            feedToken: AngelApiService.feedToken!,
            apiKey: config.apiKey,
          );
          SmartStreamService.subscribeTokens([symbolToken], exchangeType: 1);
        }

        AlertService.sendNotification(
          title: useLimitEntry
              ? '⚡ LIVE LIMIT ORDER PLACED: $angelSymbol'
              : '⚡ LIVE ROBO ORDER PLACED: $angelSymbol',
          message: 'Order ID: ${trade.orderId}. Qty: $quantity @ ₹${liveEntry.toStringAsFixed(2)}',
        );
        AlertService.speak('Live order executed: $angelSymbol at ${liveEntry.toStringAsFixed(1)}.');
        AlertService.hapticPulse('medium');

        _notify();
        return ExecutionResult(
          success: true,
          message: useLimitEntry
              ? 'Live LIMIT Order placed on Angel One! ID: ${trade.orderId}'
              : 'Live ROBO Order placed on Angel One! ID: ${trade.orderId}',
          trade: trade,
        );
      } else {
        AlertService.sendNotification(
          title: '❌ SMARTAPI ORDER REJECTED: $angelSymbol',
          message: orderResult.message,
        );
        return ExecutionResult(
          success: false,
          message: orderResult.message,
        );
      }
    }
    } finally {
      _entryInFlight = false;
    }
  }

  /// Core Option Order Execution Engine (NFO Segment: NIFTY / BANKNIFTY CE or PE)
  static Future<ExecutionResult> attemptOptionExecute({
    required OptionContract contract,
    int? quantity,
    double? entrySpot,
    bool forceManual = false,
  }) async {
    var qty = quantity ?? contract.lotSize;
    final spotAtEntry = entrySpot ?? (contract.spotPrice > 0 ? contract.spotPrice : 0.0);

    // Guard 0: Instrument Gating (NIFTY / BANKNIFTY Options)
    final isBankNifty = contract.tradingSymbol.startsWith('BANKNIFTY');
    final isOptionEnabled = isBankNifty ? config.enableBankNiftyOptions : config.enableNiftyOptions;
    if (!forceManual && !isOptionEnabled) {
      return ExecutionResult(
        success: false,
        message: '${isBankNifty ? "BANKNIFTY" : "NIFTY"} Options Trading is disabled in Engine settings. Order rejected.',
      );
    }

    // Guard 1: Master Armed or Auto Paper Trading check
    if (!forceManual && !config.isAutoTradeArmed && !config.isAutoPaperTrading) {
      return ExecutionResult(
        success: false,
        message: 'Autopilot is DISARMED. Option signal alerted without placing order.',
      );
    }

    // Guard 2: Concurrency Slot Mutex check
    if (_entryInFlight) {
      return ExecutionResult(
        success: false,
        message: 'Slot Busy: an entry placement is already in flight.',
      );
    }
    final activeCount = activeTrades.where((t) => t.isActive).length;
    if (activeCount >= config.maxConcurrentTrades) {
      return ExecutionResult(
        success: false,
        message: 'Slot Busy: Max concurrent trades (${config.maxConcurrentTrades}) reached.',
      );
    }

    // Guard 3: Daily loss circuit breaker
    if (dailyRealizedPnl <= -config.maxDailyLoss) {
      return ExecutionResult(
        success: false,
        message: 'Circuit Breaker: Daily max loss (-₹${config.maxDailyLoss.toStringAsFixed(0)}) reached.',
      );
    }

    // Guard 3b: Daily Profit Target Circuit Breaker
    if (!forceManual && isDailyProfitCapReached) {
      return ExecutionResult(
        success: false,
        message: 'Daily Profit Target Reached (+₹${dailyRealizedPnl.toStringAsFixed(0)} >= ₹${config.dailyProfitCap.toStringAsFixed(0)}). Terminal locked.',
      );
    }

    // Guard 3c: Anti-Tilt Loss Cooldown
    if (!forceManual && isAntiTiltCooldownActive) {
      return ExecutionResult(
        success: false,
        message: 'Anti-Tilt Cooldown Active (${antiTiltMinutesRemaining}m remaining after ${config.consecutiveLossLimit} losses).',
      );
    }

    // Guard 4: Daily trade cap & Pre-Trade Max Loss Guard
    if (!forceManual && dailyTradesCount >= config.maxTradesPerDay) {
      return ExecutionResult(
        success: false,
        message: 'Daily Trade Cap (${config.maxTradesPerDay}) reached for today.',
      );
    }
    if (!forceManual && (dailyRealizedPnl - contract.maxRisk) < -config.maxDailyLoss) {
      return ExecutionResult(
        success: false,
        message: 'Pre-Trade Risk Guard: Max risk (₹${contract.maxRisk.toStringAsFixed(0)}) would breach -₹${config.maxDailyLoss.toStringAsFixed(0)} daily loss limit.',
      );
    }

    // Guard 4c: Phase-4 forward-test gate — blocks LIVE auto entries only.
    if (!forceManual && _forwardTestGateBlocked()) {
      return ExecutionResult(success: false, message: _forwardTestGateMessage);
    }

    // Guard 5: Time window check (09:32 - 15:00 IST with Opening Spike Buffer)
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final timeStr = DateFormat('HH:mm').format(now);
    if (!forceManual && (timeStr.compareTo('09:32') < 0 || timeStr.compareTo('15:00') > 0)) {
      return ExecutionResult(
        success: false,
        message: timeStr.compareTo('09:30') >= 0 && timeStr.compareTo('09:32') < 0
            ? 'Opening Spike Buffer (09:30 - 09:32 IST): Waiting for opening stop-hunt wick to settle.'
            : 'Time Filter: Option auto-execution permitted only 09:32 - 15:00 IST.',
      );
    }

    // Guard 5a: Expiry-Day Afternoon Gamma & Theta Cut-Off (config-driven; default 13:30 IST)
    final isExpiryToday = contract.expiryDate.year == now.year &&
        contract.expiryDate.month == now.month &&
        contract.expiryDate.day == now.day;
    final expiryCutoff = config.enhancements.optionExpiryCutoffTime;
    if (!forceManual &&
        config.enhancements.enableOptionThetaClock &&
        isExpiryToday &&
        expiryCutoff.isNotEmpty &&
        timeStr.compareTo(expiryCutoff) >= 0) {
      return ExecutionResult(
        success: false,
        message: 'Expiry-Day Cut-Off ($expiryCutoff IST): Naked option buying blocked to avoid afternoon Gamma/Theta crush.',
      );
    }

    // Guard 5b: Midday Lunch Dead-Zone Filter (11:30 - 13:15 IST)
    if (!forceManual && isWithinLunchDeadZone(now)) {
      return ExecutionResult(
        success: false,
        message: 'Midday Lunch Dead-Zone Active (${config.lunchDeadZoneStart} - ${config.lunchDeadZoneEnd} IST). Auto-entries paused.',
      );
    }

    // Guard 5c: Minimum Option Premium & Delta Sweet Spot (config-driven, always-on)
    final minPremium = config.enhancements.optionMinPremium;
    if (!forceManual && minPremium > 0 && contract.estimatedPremium < minPremium) {
      return ExecutionResult(
        success: false,
        message: 'Liquidity Guard: Option premium ₹${contract.estimatedPremium.toStringAsFixed(1)} is below ₹${minPremium.toStringAsFixed(0)} minimum.',
      );
    }
    final absDelta = contract.greeks.delta.abs();
    final deltaMin = config.enhancements.optionDeltaMin;
    final deltaMax = config.enhancements.optionDeltaMax;
    if (!forceManual && absDelta.isFinite && (absDelta < deltaMin || absDelta > deltaMax)) {
      return ExecutionResult(
        success: false,
        message: 'Delta Guard: Option Delta (${absDelta.toStringAsFixed(2)}) outside ${deltaMin.toStringAsFixed(2)} - ${deltaMax.toStringAsFixed(2)} sweet spot.',
      );
    }

    // Guard 6: Prevent duplicate option trades on same contract today
    if (tradedSymbolsToday.contains(contract.tradingSymbol)) {
      return ExecutionResult(
        success: false,
        message: '${contract.tradingSymbol} was already traded today. Duplicate prevented.',
      );
    }

    final timestamp = DateFormat('yyyy-MM-dd HH:mm:ss').format(now);
    // M2: hold the entry mutex synchronously across the slow live placement path.
    _entryInFlight = true;
    try {
    final isSim = forceManual ? (!config.isLiveTrading) : (!config.isLiveTrading || config.isAutoPaperTrading);

    if (isSim) {
      final simOrderId = 'OPT_SIM_${DateTime.now().millisecondsSinceEpoch}';
      final trade = ActiveTrade(
        orderId: simOrderId,
        uniqueOrderId: simOrderId,
        ticker: contract.tradingSymbol,
        tradingSymbol: contract.tradingSymbol,
        symbolToken: contract.symbolToken,
        action: 'BUY',
        quantity: qty,
        entryPrice: ScripMasterService.roundToTick(contract.entryPrice),
        stopLossPrice: ScripMasterService.roundToTick(contract.stopLossPrice),
        targetPrice: ScripMasterService.roundToTick(contract.targetPrice),
        trailingJump: 1.0,
        status: 'OPEN',
        timestamp: timestamp,
        isSimulation: true,
        currentPrice: ScripMasterService.roundToTick(contract.entryPrice),
        segment: 'NFO',
        entrySpot: spotAtEntry,
      );

      activeTrades.add(trade);
      dailyTradesCount++;
      tradedSymbolsToday.add(contract.tradingSymbol);
      await _persistActiveTrades();

      AlertService.sendNotification(
        title: '🤖 OPTION FILLED (PAPER): ${contract.tradingSymbol}',
        message: 'Bought $qty Qty @ ₹${trade.entryPrice.toStringAsFixed(2)}. SL: ₹${trade.stopLossPrice.toStringAsFixed(2)} | TP: ₹${trade.targetPrice.toStringAsFixed(2)}',
      );
      AlertService.speak('Option paper order executed: ${contract.tradingSymbol} at ${trade.entryPrice.toStringAsFixed(1)}.');
      AlertService.hapticPulse('medium');

      _notify();
      return ExecutionResult(
        success: true,
        message: 'Simulated NFO Option Order filled for ${contract.tradingSymbol} ($qty qty)',
        trade: trade,
      );
    } else {
      // Live Angel One SmartAPI Option Order:
      // 1. Ensure session is fresh
      final auth = await AngelApiService.ensureSession(config);
      if (!auth.success) {
        return ExecutionResult(success: false, message: 'Angel One Login Failed: ${auth.message}');
      }

      // 2. Resolve genuine verified NFO contract token & lot size (NO hash tokens in live!)
      final resolution = await ScripMasterService.getNfoOptionResolution(
        contract.tradingSymbol,
        config: config,
        jwtToken: AngelApiService.jwtToken,
      );
      if (!resolution.isVerified || resolution.token == '0') {
        return ExecutionResult(
          success: false,
          message: 'Live Safety Block: Unable to verify real Angel One NFO token for ${contract.tradingSymbol}.',
        );
      }
      if (resolution.lotSize != null && resolution.lotSize! > 0) {
        qty = resolution.lotSize!;
      }

      // 3. Query real live NFO option LTP from Angel One so order fills accurately
      final realOptionLtp = await AngelApiService.getLtpData(
        config: config,
        exchange: 'NFO',
        tradingSymbol: contract.tradingSymbol,
        symbolToken: resolution.token,
      );
      final liveEntry = ScripMasterService.roundToTick(
        (realOptionLtp != null && realOptionLtp > 0) ? realOptionLtp : contract.entryPrice,
      );
      final liveSl = ScripMasterService.roundToTick((liveEntry - contract.stopLossPoints).clamp(0.50, 99999.0));
      final liveTp = ScripMasterService.roundToTick(liveEntry + contract.targetPoints);

      // 4. Margin check vs live RMS balance
      final availableCash = await AngelApiService.getAvailableCash(config);
      final reqMargin = liveEntry * qty;
      if (availableCash != null && availableCash > 0 && reqMargin > availableCash) {
        return ExecutionResult(
          success: false,
          message: 'Margin Guard: ${contract.tradingSymbol} requires ₹${reqMargin.toStringAsFixed(0)} (Available RMS: ₹${availableCash.toStringAsFixed(0)}).',
        );
      }

      // 4b. Phase-2 basket-margin precheck (config-gated; entries only — exits bypass)
      final marginPrecheck = await _marginPrecheckFailure(
        tradingSymbol: contract.tradingSymbol,
        exchange: 'NFO',
        symbolToken: resolution.token,
        quantity: qty,
        price: liveEntry,
      );
      if (marginPrecheck != null) {
        return ExecutionResult(success: false, message: marginPrecheck);
      }

      // 5. Entry routing: freeze-slice (qty above exchange freeze) -> limit-only
      //    NORMAL entry with NO legacy fallback (B2: a timed-out LIMIT may already
      //    be live) -> legacy option order ONLY when useLimitOrdersOnly is off.
      final configFreezeQty = isBankNifty
          ? config.enhancements.bankNiftyFreezeQty
          : config.enhancements.niftyFreezeQty;
      final freezeQty = configFreezeQty > 0
          ? configFreezeQty
          : OptionChainService.freezeQtyFor(
              isBankNifty ? OptionIndex.bankNifty : OptionIndex.nifty50,
            );
      final slicingLotSize = (resolution.lotSize != null && resolution.lotSize! > 0)
          ? resolution.lotSize!
          : contract.lotSize;
      final orderTag = AngelApiService.buildOrderTag(contract.tradingSymbol);
      final offsetLimit = AngelApiService.limitPriceWithOffset(
        price: liveEntry,
        isBuy: true,
        offsetPct: config.enhancements.limitOffsetPct,
      );
      final effectiveLimitPrice = offsetLimit > 0 ? offsetLimit : liveEntry;
      final useLimitEntry = config.enhancements.useLimitOrdersOnly;
      AngelOrderResult orderResult;
      var slicedEntry = false;
      if (config.enhancements.enableFreezeSlicing && freezeQty > 0 && qty > freezeQty) {
        slicedEntry = true;
        // SmartAPI rejects a single order above the quantity freeze: split into lots.
        String? firstOrderId;
        String? firstUniqueOrderId;
        orderResult = await OrderReconciliationService.placeWithSlice(
          quantity: qty,
          lotSize: slicingLotSize,
          freezeQty: freezeQty,
          placeOne: (sliceQty) async {
            final AngelOrderResult sliceResult;
            if (useLimitEntry) {
              sliceResult = await AngelApiService.placeOptionEntryOrder(
                config: config,
                tradingSymbol: contract.tradingSymbol,
                symbolToken: resolution.token,
                action: 'BUY',
                quantity: sliceQty,
                limitPrice: effectiveLimitPrice,
                orderTag: orderTag,
              );
            } else {
              sliceResult = await AngelApiService.placeOptionOrder(
                config: config,
                tradingSymbol: contract.tradingSymbol,
                symbolToken: resolution.token,
                quantity: sliceQty,
                price: liveEntry,
                orderType: 'LIMIT',
              );
            }
            if (sliceResult.success) {
              firstOrderId ??= sliceResult.orderId;
              firstUniqueOrderId ??= sliceResult.uniqueOrderId;
            }
            return sliceResult;
          },
        );
        if (orderResult.success) {
          // placeWithSlice aggregates only the message: restore the first child id.
          orderResult = AngelOrderResult(
            success: true,
            message: orderResult.message,
            orderId: firstOrderId,
            uniqueOrderId: firstUniqueOrderId,
          );
          final rejection = await _reconciliationFailure(orderResult);
          if (rejection != null) {
            return ExecutionResult(success: false, message: rejection);
          }
        } else {
          // Never fall back to one big order after a partial slice: that double-fills.
          AlertService.sendNotification(
            title: '❌ SMARTAPI OPTION SLICE FAILED: ${contract.tradingSymbol}',
            message: orderResult.message,
          );
          return ExecutionResult(success: false, message: orderResult.message);
        }
      } else if (useLimitEntry) {
        orderResult = await _placeLimitOptionEntry(
          tradingSymbol: contract.tradingSymbol,
          symbolToken: resolution.token,
          quantity: qty,
          price: liveEntry,
          orderTag: orderTag,
        );
        if (!orderResult.success) {
          AlertService.sendNotification(
            title: '❌ SMARTAPI OPTION NOT CONFIRMED: ${contract.tradingSymbol}',
            message: '${orderResult.message} (limit-only mode: no legacy retry was placed)',
          );
          return ExecutionResult(
            success: false,
            message: '${orderResult.message} (limit-only mode: no legacy retry was placed)',
          );
        }
        // M1: never record an unfilled/OPEN LIMIT entry as a filled trade.
        if (!await _entryFillConfirmed(orderResult)) {
          try {
            await AngelApiService.cancelOrder(
              config: config,
              orderId: (orderResult.orderId ?? '').trim(),
              variety: 'NORMAL',
            );
          } catch (_) {}
          return ExecutionResult(
            success: false,
            message: 'Entry not filled/confirmed — order cancelled',
          );
        }
      } else {
        orderResult = await AngelApiService.placeOptionOrder(
          config: config,
          tradingSymbol: contract.tradingSymbol,
          symbolToken: resolution.token,
          quantity: qty,
          price: liveEntry,
          orderType: 'LIMIT',
        );
        // M1 (parity for the legacy LIMIT path): only record a CONFIRMED fill.
        if (orderResult.success && !await _entryFillConfirmed(orderResult)) {
          try {
            await AngelApiService.cancelOrder(
              config: config,
              orderId: (orderResult.orderId ?? '').trim(),
              variety: 'NORMAL',
            );
          } catch (_) {}
          return ExecutionResult(
            success: false,
            message: 'Entry not filled/confirmed — order cancelled',
          );
        }
      }

      if (orderResult.success) {
        var trade = ActiveTrade(
          orderId: orderResult.orderId ?? 'OPT_${DateTime.now().millisecondsSinceEpoch}',
          uniqueOrderId: orderResult.uniqueOrderId ?? '',
          ticker: contract.tradingSymbol,
          tradingSymbol: contract.tradingSymbol,
          symbolToken: resolution.token,
          action: 'BUY',
          quantity: qty,
          entryPrice: liveEntry,
          stopLossPrice: liveSl,
          targetPrice: liveTp,
          trailingJump: 1.0,
          status: 'OPEN',
          timestamp: timestamp,
          isSimulation: false,
          currentPrice: liveEntry,
          segment: 'NFO',
          entrySpot: spotAtEntry,
        );

        // Phase-2 broker-side safety net after a CONFIRMED fill (app OCO untouched).
        // Multi-slice entries skip it: the aggregate placement result only carries
        // the first child id, so a full-quantity SL-M cannot be proven covered.
        if (!slicedEntry) {
          final protectiveStopId = await _protectiveStopOrderId(
            fillConfirmed: true, // M1 verified the fill on both live entry paths
            tradingSymbol: contract.tradingSymbol,
            symbolToken: resolution.token,
            quantity: qty,
            triggerPrice: liveSl,
            orderTag: AngelApiService.buildOrderTag('${contract.tradingSymbol}S'),
          );
          if (protectiveStopId != null) {
            trade = trade.copyWith(stopLossOrderId: protectiveStopId);
          }
        }

        activeTrades.add(trade);
        dailyTradesCount++;
        tradedSymbolsToday.add(contract.tradingSymbol);
        await _persistActiveTrades();

        if (AngelApiService.feedToken != null) {
          await SmartStreamService.connect(
            clientCode: config.clientCode,
            feedToken: AngelApiService.feedToken!,
            apiKey: config.apiKey,
          );
          SmartStreamService.subscribeTokens([resolution.token], exchangeType: 2);
        }

        AlertService.sendNotification(
          title: '⚡ LIVE OPTION PLACED: ${contract.tradingSymbol}',
          message: 'ID: ${trade.orderId}. Qty: $qty @ ₹${liveEntry.toStringAsFixed(2)} | SL: ₹${liveSl.toStringAsFixed(2)} | TP: ₹${liveTp.toStringAsFixed(2)}',
        );
        AlertService.speak('Live option order executed: ${contract.tradingSymbol} at ${liveEntry.toStringAsFixed(1)}.');
        AlertService.hapticPulse('medium');

        _notify();
        return ExecutionResult(
          success: true,
          message: 'Live NFO Order placed on Angel One! ID: ${trade.orderId}',
          trade: trade,
        );
      } else {
        AlertService.sendNotification(
          title: '❌ SMARTAPI OPTION REJECTED: ${contract.tradingSymbol}',
          message: orderResult.message,
        );
        return ExecutionResult(
          success: false,
          message: orderResult.message,
        );
      }
    }
    } finally {
      _entryInFlight = false;
    }
  }

  /// Close a live exchange position and return TRUE only when the broker has
  /// CONFIRMED the position is flat.
  ///
  /// B3 ordering: (1) reconcile an exit order placed on an earlier tick, else
  /// verify the protective stop did not already execute; (2) place the market
  /// exit and require a terminal COMPLETE; (3) only then cancel the resting
  /// protective SL-M. If the exit is unconfirmed the broker stop is left in
  /// place, the trade stays monitored, a throttled alert is sent and false is
  /// returned — callers must NOT book P&L or remove the trade.
  ///
  /// Exits deliberately bypass every entry gate (eligibility/forward-test/margin/
  /// limit-entry logic); this path only talks to the broker.
  static Future<bool> _executeLiveBrokerExit(ActiveTrade trade) async {
    if (trade.isSimulation) return true;
    try {
      // 1. An exit order from a previous tick may still be working.
      final pendingUniqueId = _pendingExitUniqueOrderIds[trade.orderId];
      if (pendingUniqueId != null) {
        final status =
            pendingUniqueId.isEmpty ? null : await _awaitOrderTerminalStatus(pendingUniqueId);
        if (_isFilledOrderStatus(status)) {
          _pendingExitUniqueOrderIds.remove(trade.orderId);
          _clearExitRetry(trade.orderId);
          final stopCancelled = await _cancelProtectiveStop(trade);
          if (!stopCancelled) await _alertProtectiveStopCancelUnconfirmed(trade);
          return true;
        }
        if (_isRejectedOrderStatus(status)) {
          // Terminal failure of the previous exit order: drop it and let the next
          // throttled tick place a fresh exit attempt.
          _pendingExitUniqueOrderIds.remove(trade.orderId);
          await _alertExitFailed(trade);
          return false;
        }
        // Still working / unverifiable: never place a duplicate SELL.
        await _alertExitFailed(trade);
        return false;
      }

      // 2. A broker protective stop that already executed means we are flat.
      final protectiveStopRef = (trade.stopLossOrderId ?? '').trim();
      if (protectiveStopRef.isNotEmpty &&
          await _protectiveStopExecuted(_protectiveStopUniqueIdPart(protectiveStopRef))) {
        _clearExitRetry(trade.orderId);
        return true;
      }

      // 3. If the parent entry is still open (unfilled LIMIT), just cancel it.
      final entryVariety = trade.isOptionTrade
          ? 'NORMAL'
          : (_bracketlessEntryOrderIds.contains(trade.orderId) ? 'NORMAL' : 'ROBO');
      if (trade.uniqueOrderId.isNotEmpty) {
        try {
          final details = await AngelApiService.getOrderDetails(
            config: config,
            uniqueOrderId: trade.uniqueOrderId,
          );
          final parentStatus = '${details?['status'] ?? details?['orderstatus'] ?? ''}'
              .trim()
              .toUpperCase();
          if (parentStatus == 'OPEN' ||
              parentStatus == 'TRIGGER PENDING' ||
              parentStatus == 'VALIDATION PENDING') {
            final cancelled = await AngelApiService.cancelOrder(
              config: config,
              orderId: trade.orderId,
              variety: entryVariety,
            );
            if (cancelled) {
              _clearExitRetry(trade.orderId);
              return true; // nothing was filled -> nothing to exit
            }
            await _alertExitFailed(trade);
            return false;
          }
          if (_isRejectedOrderStatus(parentStatus)) {
            // The entry never reached the book; there is no position to exit and
            // placing a market SELL here would open a naked short.
            _clearExitRetry(trade.orderId);
            return true;
          }
        } catch (_) {}
      }

      // 4. Place the market exit BEFORE touching the protective stop.
      final exitResult = await AngelApiService.placeMarketExitOrder(
        config: config,
        exchange: trade.isOptionTrade ? 'NFO' : 'NSE',
        tradingSymbol: trade.tradingSymbol,
        symbolToken: trade.symbolToken,
        quantity: trade.quantity,
        productType: 'INTRADAY',
        variety: 'NORMAL',
      );
      if (!exitResult.success) {
        await _alertExitFailed(trade);
        return false;
      }
      final exitUniqueId = (exitResult.uniqueOrderId ?? '').trim();
      // Register the pending exit so a later tick can never double-SELL.
      _pendingExitUniqueOrderIds[trade.orderId] = exitUniqueId;
      final exitStatus =
          exitUniqueId.isEmpty ? null : await _awaitOrderTerminalStatus(exitUniqueId);
      if (!_isFilledOrderStatus(exitStatus)) {
        if (_isRejectedOrderStatus(exitStatus)) {
          _pendingExitUniqueOrderIds.remove(trade.orderId);
        }
        await _alertExitFailed(trade);
        return false;
      }

      // 5. Exit confirmed flat -> only now cancel the resting protective stop.
      _pendingExitUniqueOrderIds.remove(trade.orderId);
      _clearExitRetry(trade.orderId);
      final stopCancelled = await _cancelProtectiveStop(trade);
      if (!stopCancelled) await _alertProtectiveStopCancelUnconfirmed(trade);
      return true;
    } catch (_) {
      await _alertExitFailed(trade);
      return false;
    }
  }

  /// Emergency 1-tap manual square-off or cancel.
  ///
  /// Returns false and leaves the trade active/monitored when a LIVE broker exit
  /// could not be confirmed (B3); the caller must not book/remove it then.
  static Future<bool> emergencySquareOff(ActiveTrade trade) async {
    if (!trade.isSimulation) {
      if (!_canAttemptExit(trade)) return false; // 12 s per-trade retry throttle
      final exited = await _executeLiveBrokerExit(trade);
      if (!exited) {
        _markExitRetry(trade);
        return false;
      }
    }

    final exitPrice = trade.currentPrice > 0 ? trade.currentPrice : trade.entryPrice;
    final breakdown = BrokerageCalculator.calculateForSegment(
      segment: trade.isOptionTrade ? 'NFO' : trade.segment,
      buyPrice: trade.entryPrice,
      sellPrice: exitPrice,
      quantity: trade.quantity,
    );

    dailyGrossPnl += breakdown.grossPnl;
    dailyTotalCharges += breakdown.totalCharges;
    dailyRealizedPnl += breakdown.netPnl;

    final closedTrade = trade.copyWith(
      status: 'COMPLETE',
      currentPrice: exitPrice,
      realizedPnl: breakdown.netPnl,
      grossPnl: breakdown.grossPnl,
      estimatedCharges: breakdown.totalCharges,
    );

    activeTrades.removeWhere((t) => t.orderId == trade.orderId);
    tradeHistory.insert(0, closedTrade);
    allTradeLedger.insert(0, closedTrade);
    _clearExitRetry(trade.orderId);
    _pendingExitUniqueOrderIds.remove(trade.orderId);

    await _persistActiveTrades();
    await _persistTradeHistory();
    await _persistAllLedger();
    await syncBackgroundService();

    AlertService.sendNotification(
      title: '🛑 TRADE CLOSED: ${trade.tradingSymbol}',
      message: 'Square-off complete. Gross: ₹${breakdown.grossPnl.toStringAsFixed(2)} | Charges: -₹${breakdown.totalCharges.toStringAsFixed(2)} | Net: ₹${breakdown.netPnl.toStringAsFixed(2)}',
    );

    _notify();
    return true;
  }

  /// Emergency 1-Tap panic button: square off all open positions immediately
  static Future<void> emergencySquareOffAll() async {
    if (_squareOffInFlight) return;
    _squareOffInFlight = true;
    try {
      final toClose = List<ActiveTrade>.from(activeTrades.where((t) => t.isActive));
      if (toClose.isEmpty) return;
      var closed = 0;
      var failed = 0;
      for (final t in toClose) {
        if (await emergencySquareOff(t)) {
          closed++;
        } else {
          failed++;
        }
      }
      if (failed > 0) {
        AlertService.sendNotification(
          title: '⚠️ PANIC SQUARE-OFF INCOMPLETE',
          message: '$closed closed, $failed could not be confirmed and remain monitored with their broker protective stops in force. Retrying automatically.',
          force: true,
        );
      } else {
        AlertService.sendNotification(
          title: '🛑 EMERGENCY PANIC SQUARE-OFF',
          message: 'All ${toClose.length} active positions were immediately closed.',
          force: true,
        );
        AlertService.speak('Emergency square off complete. All positions closed.');
      }
    } finally {
      _squareOffInFlight = false;
    }
  }

  /// 1-Tap move Stop Loss to Entry Price (Risk-Free Breakeven)
  static Future<bool> moveStopLossToBreakeven(ActiveTrade trade) async {
    for (var i = 0; i < activeTrades.length; i++) {
      if (activeTrades[i].orderId == trade.orderId) {
        final updated = activeTrades[i].copyWith(
          stopLossPrice: ScripMasterService.roundToTick(trade.entryPrice),
        );
        activeTrades[i] = updated;
        // B1: move the resting broker SL-M too, never just the app-side SL.
        /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!updated.isSimulation) {
          await _syncProtectiveStop(updated, updated.stopLossPrice);
        }
        await _persistActiveTrades();
        AlertService.sendNotification(
          title: '🛡️ SL MOVED TO BREAKEVEN: ${trade.tradingSymbol}',
          message: 'Stop-loss adjusted to entry ₹${trade.entryPrice.toStringAsFixed(2)}. Trade is now 100% risk-free!',
          force: true,
        );
        AlertService.speak('Risk-Free: Stop loss moved to entry price.');
        AlertService.hapticPulse('breakeven');
        _notify();
        return true;
      }
    }
    return false;
  }

  /// Update live prices and evaluate OCO / Auto-Breakeven / Profit Lock
  static Future<void> updateLiveTick(String ticker, double currentPrice) async {
    var modified = false;
    for (var i = 0; i < activeTrades.length; i++) {
      final t = activeTrades[i];
      if (t.ticker == ticker && t.isActive) {
        activeTrades[i] = t.copyWith(currentPrice: currentPrice);
        modified = true;

        // Phase-4 MFE / MAE tracking in R multiples (analytics only; never exits)
        if (config.enhancements.enableMfeMaeTracking) {
          final rawRisk = (t.entryPrice - t.stopLossPrice).abs();
          final riskPerShare = rawRisk.isFinite && rawRisk >= 0.05 ? rawRisk : 0.05;
          final direction = t.action == 'BUY' ? 1.0 : -1.0;
          final progressR = (currentPrice - t.entryPrice) * direction / riskPerShare;
          if (progressR.isFinite) {
            // m3: maeR is stored as a POSITIVE magnitude (analytics aggregates
            // maeR > 0); abs() also normalises any legacy negative values.
            final adverseR = math.min(progressR, 0.0).abs();
            activeTrades[i] = activeTrades[i].copyWith(
              mfeR: math.max(activeTrades[i].mfeR, progressR),
              maeR: math.max(activeTrades[i].maeR.abs(), adverseR),
            );
          }
        }

        final isLong = t.action == 'BUY';
        final oneRDistance = (t.targetPrice - t.entryPrice).abs() / (t.partialScaledOut ? 3.0 : 2.0);

        // 1. Multi-Lot Staggered Scale-Out Exits (+1.2R Locks 1st Lot / 50% & moves SL to Breakeven)
        final isMultiLotOption = t.isOptionTrade &&
            (t.tradingSymbol.startsWith('BANKNIFTY') ? t.quantity >= 60 : t.quantity >= 150);
        final isMultiLotEquity = !t.isOptionTrade && t.quantity >= 2;
        final canStagger = config.staggeredExitsEnabled &&
            t.isSimulation &&
            (isMultiLotOption || isMultiLotEquity);

        if (canStagger && t.staggerStage == 0) {
          final target12R = isLong
              ? (t.entryPrice + 1.2 * oneRDistance)
              : (t.entryPrice - 1.2 * oneRDistance);
          final hasReached12R = isLong
              ? (currentPrice - target12R) >= -0.01
              : (target12R - currentPrice) >= -0.01;

          if (hasReached12R) {
            final closeLots = t.quantity ~/ 2;
            final remainingLots = t.quantity - closeLots;
            final partialPnl = (currentPrice - t.entryPrice).abs() * closeLots;

            dailyRealizedPnl += partialPnl;
            dailyGrossPnl += partialPnl;
            if (dailyRealizedPnl > peakDailyRealizedPnl) {
              peakDailyRealizedPnl = dailyRealizedPnl;
            }

            final breakevenStop = ScripMasterService.roundToTick(
              isLong ? (t.entryPrice + 0.10) : (t.entryPrice - 0.10),
            );

            activeTrades[i] = activeTrades[i].copyWith(
              quantity: remainingLots,
              partialScaledOut: true,
              staggerStage: 1,
              partialRealizedPnl: (activeTrades[i].partialRealizedPnl) + partialPnl,
              stopLossPrice: breakevenStop,
            );
            // B1 (no-op for simulation): keep a live broker stop in sync if present.
            /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!activeTrades[i].isSimulation) {
              await _syncProtectiveStop(activeTrades[i], breakevenStop);
            }

            AlertService.sendNotification(
              title: '💰 STAGE 1 LOCKED (+1.2R): ${t.tradingSymbol}',
              message: 'Banked +₹${partialPnl.toStringAsFixed(2)} on $closeLots ${t.isOptionTrade ? "qty" : "shs"} at +1.2R! SL moved to breakeven ₹${breakevenStop.toStringAsFixed(2)}. $remainingLots ${t.isOptionTrade ? "qty" : "shs"} running risk-free.',
              force: true,
            );
            AlertService.playCashRegister();
            AlertService.speakPersonality('stage_locked', params: {'symbol': t.tradingSymbol, 'r': '+1.2R'});
            AlertService.hapticPulse('breakeven');
          }
        } else if (canStagger && t.staggerStage == 1 && t.quantity >= 2) {
          // Stage 2 (+2.0R)
          final target20R = isLong
              ? (t.entryPrice + 2.0 * oneRDistance)
              : (t.entryPrice - 2.0 * oneRDistance);
          final hasReached20R = isLong
              ? (currentPrice - target20R) >= -0.01
              : (target20R - currentPrice) >= -0.01;

          if (hasReached20R) {
            final closeLots = t.quantity ~/ 2;
            final remainingLots = t.quantity - closeLots;
            final partialPnl = (currentPrice - t.entryPrice).abs() * closeLots;

            dailyRealizedPnl += partialPnl;
            dailyGrossPnl += partialPnl;
            if (dailyRealizedPnl > peakDailyRealizedPnl) {
              peakDailyRealizedPnl = dailyRealizedPnl;
            }

            final runnerStop = ScripMasterService.roundToTick(
              isLong ? (t.entryPrice + 1.0 * oneRDistance) : (t.entryPrice - 1.0 * oneRDistance),
            );

            activeTrades[i] = activeTrades[i].copyWith(
              quantity: remainingLots,
              staggerStage: 2,
              partialRealizedPnl: (activeTrades[i].partialRealizedPnl) + partialPnl,
              stopLossPrice: runnerStop,
            );
            // B1 (no-op for simulation): keep a live broker stop in sync if present.
            /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!activeTrades[i].isSimulation) {
              await _syncProtectiveStop(activeTrades[i], runnerStop);
            }

            AlertService.sendNotification(
              title: '🚀 STAGE 2 LOCKED (+2.0R): ${t.tradingSymbol}',
              message: 'Banked additional +₹${partialPnl.toStringAsFixed(2)} on $closeLots ${t.isOptionTrade ? "qty" : "shs"}! SL trailed to +1R ₹${runnerStop.toStringAsFixed(2)}.',
              force: true,
            );
            AlertService.playCashRegister();
            AlertService.speakPersonality('stage_locked', params: {'symbol': t.tradingSymbol, 'r': '+2.0R'});
            AlertService.hapticPulse('target');
          }
        } else if (config.partialScaleOutEnabled && !t.partialScaledOut && isMultiLotEquity && t.isSimulation) {
          // Standard 50% Scale-Out (Simulation multi-share equity only)
          final target15R = isLong
              ? (t.entryPrice + 1.5 * oneRDistance)
              : (t.entryPrice - 1.5 * oneRDistance);
          final hasReached15R = isLong
              ? (currentPrice - target15R) >= -0.01
              : (target15R - currentPrice) >= -0.01;

          if (hasReached15R) {
            final closeLots = t.quantity ~/ 2;
            final remainingLots = t.quantity - closeLots;
            final partialPnl = (currentPrice - t.entryPrice).abs() * closeLots;

            dailyRealizedPnl += partialPnl;
            dailyGrossPnl += partialPnl;

            final runnerTarget = isLong
                ? (t.entryPrice + 3.0 * oneRDistance)
                : (t.entryPrice - 3.0 * oneRDistance);
            final breakevenStop = isLong ? (t.entryPrice + 0.10) : (t.entryPrice - 0.10);

            activeTrades[i] = activeTrades[i].copyWith(
              quantity: remainingLots,
              partialScaledOut: true,
              partialRealizedPnl: partialPnl,
              stopLossPrice: breakevenStop,
              targetPrice: runnerTarget,
            );
            // B1 (no-op for simulation): keep a live broker stop in sync if present.
            /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!activeTrades[i].isSimulation) {
              await _syncProtectiveStop(activeTrades[i], breakevenStop);
            }

            AlertService.sendNotification(
              title: '💰 50% PROFIT BANKED: ${t.tradingSymbol}',
              message: 'Banked +₹${partialPnl.toStringAsFixed(2)} on $closeLots shs at +1.5R! Remaining $remainingLots shs riding to 3R runner ₹${runnerTarget.toStringAsFixed(2)}.',
              force: true,
            );
          }
        }

        // 2. Auto-Breakeven Protection at +1.0R
        if (config.trailingSlEnabled || config.autoBreakevenEnabled) {
          final hasReached1R = isLong
              ? (currentPrice - (t.entryPrice + oneRDistance)) >= -0.01
              : ((t.entryPrice - oneRDistance) - currentPrice) >= -0.01;
          final isAlreadyAtOrAboveBreakeven = isLong
              ? activeTrades[i].stopLossPrice >= t.entryPrice
              : activeTrades[i].stopLossPrice <= t.entryPrice;

          if (hasReached1R && !isAlreadyAtOrAboveBreakeven) {
            final double beOffset = t.isOptionTrade ? 1.00 : 0.10; // Fee-adjusted BE for NFO Options
            final breakevenPrice = ScripMasterService.roundToTick(
              isLong ? (t.entryPrice + beOffset) : (t.entryPrice - beOffset),
            );
            activeTrades[i] = activeTrades[i].copyWith(
              stopLossPrice: breakevenPrice,
            );
            // B1: mirror the move on the resting broker protective stop.
            if (!activeTrades[i].isSimulation) {
              /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!activeTrades[i].isSimulation) {
                await _syncProtectiveStop(activeTrades[i], breakevenPrice);
              }
            }
            AlertService.sendNotification(
              title: '🛡️ AUTO-BREAKEVEN LOCKED: ${t.tradingSymbol}',
              message: 'Trade surged past +1R! SL moved to entry ₹${breakevenPrice.toStringAsFixed(2)}.',
              force: true,
            );
            AlertService.speak('Auto Breakeven Locked: ${t.tradingSymbol} stop moved to entry.');
            AlertService.hapticPulse('breakeven');
          }
        }

        // 3. Dynamic Profit-Lock Trailing SL at +1.5R (Guarantees +0.5R profit on pullbacks)
        if (config.trailingSlEnabled) {
          final hasReached15R = isLong
              ? (currentPrice - (t.entryPrice + 1.5 * oneRDistance)) >= -0.01
              : ((t.entryPrice - 1.5 * oneRDistance) - currentPrice) >= -0.01;
          final targetProfitLock = ScripMasterService.roundToTick(
            isLong ? (t.entryPrice + 0.5 * oneRDistance) : (t.entryPrice - 0.5 * oneRDistance),
          );
          final isBelowProfitLock = isLong
              ? activeTrades[i].stopLossPrice < targetProfitLock
              : activeTrades[i].stopLossPrice > targetProfitLock;

          if (hasReached15R && isBelowProfitLock) {
            activeTrades[i] = activeTrades[i].copyWith(
              stopLossPrice: targetProfitLock,
            );
            // B1: mirror the move on the resting broker protective stop.
            if (!activeTrades[i].isSimulation) {
              /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!activeTrades[i].isSimulation) {
                await _syncProtectiveStop(activeTrades[i], targetProfitLock);
              }
            }
            AlertService.sendNotification(
              title: '🔒 PROFIT LOCKED (+0.5R): ${t.tradingSymbol}',
              message: 'Trade hit +1.5R! Trailing SL locked at ₹${targetProfitLock.toStringAsFixed(2)}.',
              force: true,
            );
            AlertService.speak('Profit Secured: Trailing stop secured at plus zero point five R.');
            AlertService.hapticPulse('target');
          }
        }

        // 3b. Dynamic Technical Trailing (5m EMA-9 / Momentum Step Trail)
        if (config.enableTechnicalTrailing) {
          final hasPassed1R = isLong
              ? (currentPrice - (t.entryPrice + oneRDistance)) >= 0
              : ((t.entryPrice - oneRDistance) - currentPrice) >= 0;
          if (hasPassed1R) {
            final techTrailPrice = ScripMasterService.roundToTick(
              isLong ? (currentPrice - 0.75 * oneRDistance) : (currentPrice + 0.75 * oneRDistance),
            );
            final shouldMoveTech = isLong
                ? (techTrailPrice > activeTrades[i].stopLossPrice && techTrailPrice < currentPrice)
                : (techTrailPrice < activeTrades[i].stopLossPrice && techTrailPrice > currentPrice);
            if (shouldMoveTech) {
              activeTrades[i] = activeTrades[i].copyWith(stopLossPrice: techTrailPrice);
              // B1: mirror the move on the resting broker protective stop.
              /// B1: keep a live broker stop in sync (simulation stays synchronous).
 if (!activeTrades[i].isSimulation) {
                await _syncProtectiveStop(activeTrades[i], techTrailPrice);
              }
            }
          }
        }

        // 3c. Stale Trade / Theta-Bleed Timeout (45 Minutes for NFO Options)
        if (t.isOptionTrade && activeTrades[i].stopLossPrice < t.entryPrice) {
          final entryDt = DateTime.tryParse(t.timestamp.replaceAll(' ', 'T'));
          if (entryDt != null) {
            final istUtc = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
            // Construct naive wall-clock DateTime so difference() matches entryDt's wall-clock format
            final istWall = DateTime(
              istUtc.year,
              istUtc.month,
              istUtc.day,
              istUtc.hour,
              istUtc.minute,
              istUtc.second,
            );
            final elapsedMins = istWall.difference(entryDt).inMinutes;
            if (elapsedMins >= 45) {
              final thetaClosed = await emergencySquareOff(activeTrades[i]);
              if (!thetaClosed) {
                // B3: exit unconfirmed -> keep the trade monitored and retry later.
                break;
              }
              AlertService.sendNotification(
                title: '⏳ THETA-BLEED TIMEOUT: ${t.tradingSymbol}',
                message: 'Option trade stayed sideways for 45m without +1R. Closed to protect premium.',
                force: true,
              );
              break;
            }
          }
        }

        // 4. Target Hit Check
        final isTargetHit = isLong
            ? currentPrice >= activeTrades[i].targetPrice
            : currentPrice <= activeTrades[i].targetPrice;
        if (isTargetHit) {
          final targetHitTrade = activeTrades[i];
          // B3: bracketless NORMAL/LIMIT and option live entries need a CONFIRMED
          // broker exit before we book P&L or drop the trade — otherwise an open
          // position would be orphaned with no monitor and no protective stop.
          final requiresConfirmedBrokerExit = !targetHitTrade.isSimulation &&
              (targetHitTrade.isOptionTrade ||
                  _bracketlessEntryOrderIds.contains(targetHitTrade.orderId));
          if (requiresConfirmedBrokerExit) {
            if (!_canAttemptExit(targetHitTrade)) break; // 12 s retry throttle
            final exitConfirmed = await _executeLiveBrokerExit(targetHitTrade);
            if (!exitConfirmed) {
              _markExitRetry(targetHitTrade);
              break; // keep trade active + monitored; retry on a later tick
            }
            _clearExitRetry(targetHitTrade.orderId);
          }

          final breakdown = BrokerageCalculator.calculateForSegment(
            segment: targetHitTrade.isOptionTrade ? 'NFO' : targetHitTrade.segment,
            buyPrice: targetHitTrade.entryPrice,
            sellPrice: targetHitTrade.targetPrice,
            quantity: targetHitTrade.quantity,
          );
          dailyGrossPnl += breakdown.grossPnl;
          dailyTotalCharges += breakdown.totalCharges;
          dailyRealizedPnl += breakdown.netPnl;
          if (dailyRealizedPnl > peakDailyRealizedPnl) {
            peakDailyRealizedPnl = dailyRealizedPnl;
          }
          consecutiveLossesToday = 0;

          final closed = targetHitTrade.copyWith(
            status: 'COMPLETE',
            currentPrice: targetHitTrade.targetPrice,
            realizedPnl: breakdown.netPnl,
            grossPnl: breakdown.grossPnl,
            estimatedCharges: breakdown.totalCharges,
          );
          activeTrades.removeAt(i);
          tradeHistory.insert(0, closed);
          allTradeLedger.insert(0, closed);
          await _persistActiveTrades();
          await _persistTradeHistory();
          await _persistAllLedger();
          await syncBackgroundService();
          _notify();

          AlertService.sendNotification(
            title: '🎯 TARGET REACHED: ${targetHitTrade.tradingSymbol}',
            message: 'Profit booked! Gross: +₹${breakdown.grossPnl.toStringAsFixed(2)} | Net: +₹${breakdown.netPnl.toStringAsFixed(2)}! Slot freed.',
          );
          AlertService.playCashRegister();
          AlertService.speakPersonality('target_hit', params: {'symbol': targetHitTrade.tradingSymbol});
          AlertService.hapticPulse('target');

          if (config.enableDailyProfitCap && dailyRealizedPnl >= config.dailyProfitCap) {
            AlertService.sendNotification(
              title: '🏆 DAILY PROFIT TARGET HIT: +₹${dailyRealizedPnl.toStringAsFixed(2)}',
              message: 'Target goal (+₹${config.dailyProfitCap.toStringAsFixed(0)}) achieved! Terminal auto-locked for today to secure profits.',
              force: true,
            );
            AlertService.playCashRegister();
            AlertService.speak('Daily profit target reached! Terminal locked to preserve gains.');
          }
          break;
        }

        // 5. Stop-Loss Hit Check
        final isSlHit = isLong
            ? currentPrice <= activeTrades[i].stopLossPrice
            : currentPrice >= activeTrades[i].stopLossPrice;
        if (isSlHit) {
          final slHitTrade = activeTrades[i];
          // B3: for live app-managed exits the broker must confirm the position is
          // flat before we book P&L. A resting broker SL-M is given a grace window
          // to fill first; only if it has not executed do we take over with a
          // confirmed market exit. The trade stays monitored on any ambiguity.
          final requiresAppBrokerExit = !slHitTrade.isSimulation &&
              (slHitTrade.isOptionTrade ||
                  _bracketlessEntryOrderIds.contains(slHitTrade.orderId));
          if (requiresAppBrokerExit) {
            final protectiveStopRef = (slHitTrade.stopLossOrderId ?? '').trim();
            var flatConfirmed = false;
            if (protectiveStopRef.isNotEmpty) {
              flatConfirmed = await _protectiveStopExecuted(
                _protectiveStopUniqueIdPart(protectiveStopRef),
              );
              if (!flatConfirmed) {
                final graceScheduled = _exitRetryAt.containsKey(slHitTrade.orderId);
                if (!graceScheduled) {
                  // First SL detection: give the exchange SL-M 12 s to fire.
                  _markExitRetry(slHitTrade);
                  break;
                }
                if (!_canAttemptExit(slHitTrade)) break; // still inside grace window
              }
            }
            if (!flatConfirmed) {
              if (!_canAttemptExit(slHitTrade)) break;
              flatConfirmed = await _executeLiveBrokerExit(slHitTrade);
              if (!flatConfirmed) {
                _markExitRetry(slHitTrade);
                break; // keep monitored; broker stop remains in force
              }
            }
            _clearExitRetry(slHitTrade.orderId);
          }

          final breakdown = BrokerageCalculator.calculateForSegment(
            segment: slHitTrade.isOptionTrade ? 'NFO' : slHitTrade.segment,
            buyPrice: slHitTrade.entryPrice,
            sellPrice: slHitTrade.stopLossPrice,
            quantity: slHitTrade.quantity,
          );
          dailyGrossPnl += breakdown.grossPnl;
          dailyTotalCharges += breakdown.totalCharges;
          dailyRealizedPnl += breakdown.netPnl;

          if (breakdown.netPnl < 0) {
            consecutiveLossesToday++;
            if (config.enableAntiTiltCooldown && consecutiveLossesToday >= config.consecutiveLossLimit) {
              antiTiltCooldownUntil = DateTime.now().add(Duration(minutes: config.antiTiltCooldownMinutes));
              AlertService.playRiskAlarm();
              AlertService.sendNotification(
                title: '⏸️ ANTI-TILT COOLDOWN ACTIVATED',
                message: '$consecutiveLossesToday consecutive losses. Autopilot paused for ${config.antiTiltCooldownMinutes} minutes to avoid revenge trading.',
                force: true,
              );
            } else if (dailyRealizedPnl <= -config.maxDailyLoss) {
              AlertService.playRiskAlarm();
              AlertService.sendNotification(
                title: '🚨 MAX DAILY LOSS LIMIT HIT',
                message: 'Daily net P&L (₹${dailyRealizedPnl.toStringAsFixed(2)}) reached -₹${config.maxDailyLoss.toStringAsFixed(0)} cap. Terminal locked.',
                force: true,
              );
            }
          } else {
            consecutiveLossesToday = 0;
          }

          final closed = slHitTrade.copyWith(
            status: 'COMPLETE',
            currentPrice: slHitTrade.stopLossPrice,
            realizedPnl: breakdown.netPnl,
            grossPnl: breakdown.grossPnl,
            estimatedCharges: breakdown.totalCharges,
          );
          activeTrades.removeAt(i);
          tradeHistory.insert(0, closed);
          allTradeLedger.insert(0, closed);
          await _persistActiveTrades();
          await _persistTradeHistory();
          await _persistAllLedger();
          await syncBackgroundService();
          _notify();

          final isGreenLock = breakdown.netPnl >= 0;
          AlertService.sendNotification(
            title: isGreenLock
                ? '🔒 PROFIT-LOCK EXIT: ${slHitTrade.tradingSymbol}'
                : '🛡️ STOP-LOSS HIT: ${slHitTrade.tradingSymbol}',
            message: 'Closed @ ₹${slHitTrade.stopLossPrice.toStringAsFixed(2)}: Net ${isGreenLock ? '+' : '-'}₹${breakdown.netPnl.abs().toStringAsFixed(2)} (Charges: ₹${breakdown.totalCharges.toStringAsFixed(2)}). Slot freed.',
          );
          AlertService.speak(isGreenLock
              ? 'Profit Locked: Closed ${slHitTrade.tradingSymbol} in profit.'
              : 'Stop loss hit for ${slHitTrade.tradingSymbol}. Slot freed.');
          AlertService.hapticPulse(isGreenLock ? 'target' : 'stoploss');

          if (config.profitRetentionEnabled && peakDailyRealizedPnl >= config.profitRetentionThreshold) {
            final minAllowed = peakDailyRealizedPnl * (config.profitRetentionPct / 100.0);
            if (dailyRealizedPnl < minAllowed) {
              AlertService.sendNotification(
                title: '🛡️ PROFIT RETENTION CIRCUIT ACTIVATED',
                message: 'Morning profit of +₹${dailyRealizedPnl.toStringAsFixed(2)} secured (Peak: +₹${peakDailyRealizedPnl.toStringAsFixed(2)}). Trading locked for today to protect capital!',
                force: true,
              );
              AlertService.speak('Profit Retention Circuit activated. Capital protected for today.');
            }
          }
          break;
        }
      }
    }

    if (modified) {
      _persistActiveTrades();
      _notify();
    }
  }

  static Future<void> _persistActiveTrades() async {
    await StorageService.setJson(_prefsTradesKey, activeTrades.map((t) => t.toJson()).toList());
  }

  static Future<void> _persistTradeHistory() async {
    await StorageService.setJson(_prefsHistoryKey, tradeHistory.map((t) => t.toJson()).toList());
  }

  static bool _isPollingLivePrices = false;
  static bool _isPollingBackgroundSignals = false;

  static Future<void> _pollBackgroundEntrySignals() async {
    if (_isPollingBackgroundSignals || !canTakeNewTrade) return;
    _isPollingBackgroundSignals = true;
    try {
      final istNow = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
      final istTimeStr = DateFormat('HH:mm').format(istNow);
      if (istTimeStr.compareTo(config.squareOffCutoff) >= 0) return;
      // Phase-1 clock rule: no new BACKGROUND entries after lastEntryTime (default 14:00).
      if (config.enhancements.enableTimeWindows &&
          istTimeStr.compareTo(config.enhancements.lastEntryTime) >= 0) {
        return;
      }

      // 1. Evaluate Options Signal if enabled
      if (canTakeNewTrade) {
        if (config.enableNiftyOptions && canTakeNewTrade) {
          final opt = await TradingEngine.fetchNiftyOptionCandidate(
            index: OptionIndex.nifty50,
            rewardRisk: config.defaultRiskReward,
          );
          if (opt.isTriggered && canTakeNewTrade) {
            if (AlertService.alertsEnabled && AlertService.breakoutAlerts) {
              AlertService.sendNotification(
                title: '⚡ ${opt.index.displayName} BREAKOUT: ${opt.selectedContract.tradingSymbol}',
                message:
                    'Spot ₹${opt.spotPrice.toStringAsFixed(1)} | 1 Lot ${opt.selectedContract.optionType} Entry ₹${opt.selectedContract.entryPrice.toStringAsFixed(2)} | SL ₹${opt.selectedContract.stopLossPrice.toStringAsFixed(2)}',
                alertKey: 'opt_breakout_${opt.selectedContract.tradingSymbol}',
              );
            }
            await attemptOptionExecute(
              contract: opt.selectedContract,
              quantity: opt.selectedContract.lotSize,
              entrySpot: opt.spotPrice,
            );
            return;
          }
        }

        if (config.enableBankNiftyOptions && canTakeNewTrade) {
          final opt = await TradingEngine.fetchNiftyOptionCandidate(
            index: OptionIndex.bankNifty,
            rewardRisk: config.defaultRiskReward,
          );
          if (opt.isTriggered && canTakeNewTrade) {
            if (AlertService.alertsEnabled && AlertService.breakoutAlerts) {
              AlertService.sendNotification(
                title: '⚡ ${opt.index.displayName} BREAKOUT: ${opt.selectedContract.tradingSymbol}',
                message:
                    'Spot ₹${opt.spotPrice.toStringAsFixed(1)} | 1 Lot ${opt.selectedContract.optionType} Entry ₹${opt.selectedContract.entryPrice.toStringAsFixed(2)} | SL ₹${opt.selectedContract.stopLossPrice.toStringAsFixed(2)}',
                alertKey: 'opt_breakout_${opt.selectedContract.tradingSymbol}',
              );
            }
            await attemptOptionExecute(
              contract: opt.selectedContract,
              quantity: opt.selectedContract.lotSize,
              entrySpot: opt.spotPrice,
            );
            return;
          }
        }
      }

      // 2. Evaluate Equities Signal if enabled
      if (config.enableEquitiesRadar && canTakeNewTrade) {
        for (final sym in MarketConfig.india.symbols.take(5)) {
          if (!canTakeNewTrade) break;
          final cand = await TradingEngine.fetchCandidate(
            sym,
            MarketConfig.india,
            rewardRisk: config.defaultRiskReward,
            tradingConfig: config,
          );
          updateLiveTick(cand.symbol, cand.currentPrice);
          if (cand.isTriggered && canTakeNewTrade) {
            if (AlertService.alertsEnabled) {
              AlertService.triggerBreakoutAlert(
                symbol: cand.cleanSymbol,
                breakoutPrice: cand.entryPrice,
                stopLoss: cand.stopLoss,
                targetPrice: cand.targetPrice,
              );
            }
            final sizing = TradingEngine.calculateSizing(
              budget: MarketConfig.india.defaultBudget,
              entryPrice: cand.entryPrice,
              stopLoss: cand.stopLoss,
              targetPrice: cand.targetPrice,
              leverage: MarketConfig.india.leverage,
              trailingSlJump: cand.trailingSlJump,
              maxRiskCap: config.maxDailyLoss,
            );
            await attemptAutoExecute(
              candidate: cand,
              quantity: sizing['sharesMis'] ?? 1,
              entryPrice: cand.entryPrice,
              stopLoss: cand.stopLoss,
              targetPrice: cand.targetPrice,
              trailingJump: cand.trailingSlJump,
              // m9: keep gate/risk sizing budget consistent with the sizing above.
              capitalBudget: MarketConfig.india.defaultBudget,
            );
            return;
          }
        }
      }
    } catch (_) {
    } finally {
      _isPollingBackgroundSignals = false;
    }
  }

  static void _startActiveMonitor() {
    _activeMonitorTimer?.cancel();
    _activeMonitorTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      final istNow = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
      final istTimeStr = DateFormat('HH:mm').format(istNow);
      _resetEnhancementDailyStateIfNeeded(DateFormat('yyyy-MM-dd').format(istNow));

      // Pro Soundboard: Indian Market 09:15 Opening Bell
      if (istTimeStr == '09:15' && !AlertService.openingBellPlayedToday) {
        AlertService.openingBellPlayedToday = true;
        AlertService.playOpeningBell();
      }

      if (activeTrades.isEmpty) {
        if (canTakeNewTrade && (config.isAutoTradeArmed || config.isAutoPaperTrading)) {
          await _pollBackgroundEntrySignals();
        }
        return;
      }

      // Phase-0 proactive self square-off ahead of the CAS/broker cutoffs (default 15:05).
      // The hard config.squareOffCutoff block below stays the absolute invariant/backstop.
      final selfSquareOffTime = config.enhancements.selfSquareOffTime;
      if (!_selfSquareOffTriggered &&
          selfSquareOffTime.isNotEmpty &&
          istTimeStr.compareTo(selfSquareOffTime) >= 0 &&
          istTimeStr.compareTo(config.squareOffCutoff) < 0) {
        _selfSquareOffTriggered = true;
        if (_squareOffInFlight) return; // M6: never overlap square-off sweeps
        _squareOffInFlight = true;
        try {
          final toClose = List<ActiveTrade>.from(activeTrades.where((t) => t.isActive));
          var closed = 0;
          var failed = 0;
          for (final t in toClose) {
            if (await emergencySquareOff(t)) {
              closed++;
            } else {
              failed++;
            }
          }
          final nowWall = DateTime.now();
          final lastNotice = _selfSquareOffNoticeAt;
          final shouldNotify = failed == 0 ||
              lastNotice == null ||
              nowWall.difference(lastNotice) >= _exitAlertThrottle;
          if (shouldNotify) {
            _selfSquareOffNoticeAt = nowWall;
            await AlertService.sendNotification(
              title: '🕒 SELF SQUARE-OFF',
              message: failed > 0
                  ? 'Self square-off: $closed closed at $istTimeStr, $failed unconfirmed and still monitored with broker stops in force (CAS/broker cutoff 15:10/15:20). Retrying automatically.'
                  : 'Self square-off: positions closed at $istTimeStr (CAS/broker cutoff 15:10/15:20)',
              force: true,
            );
          }
          if (failed > 0) {
            // B3: keep retrying the unconfirmed positions on later monitor ticks
            // (per-trade 12 s throttle + 60 s notice throttle prevent hot loops).
            _selfSquareOffTriggered = false;
          }
        } finally {
          _squareOffInFlight = false;
        }
        return;
      }

      // Strictly enforce India NSE / NFO mandatory square-off (default 15:15 IST)
      if (istTimeStr.compareTo(config.squareOffCutoff) >= 0) {
        if (_squareOffInFlight) return; // M6: never overlap square-off sweeps
        _squareOffInFlight = true;
        try {
          final toClose = List<ActiveTrade>.from(activeTrades.where((t) => t.isActive));
          for (final t in toClose) {
            // Unconfirmed exits stay in activeTrades and are retried on later ticks
            // (per-trade 12 s throttle); the broker protective stop remains in force.
            await emergencySquareOff(t);
          }
        } finally {
          _squareOffInFlight = false;
        }
        return;
      }

      // Phase-2 watchdog: alert (max once per 60 s) when the smart-stream feed is
      // stale. NEVER auto-flatten here — the REST poller below keeps monitoring and
      // the hard square-off invariant above is untouched. No audio alarm loops.
      if (config.enhancements.enableSessionWatchdog &&
          SmartStreamService.lastTickAt != null &&
          SmartStreamService.isTickStale(config.enhancements.tickStalenessMs)) {
        final nowWall = DateTime.now();
        final lastAlert = _lastStaleFeedAlertAt;
        if (lastAlert == null || nowWall.difference(lastAlert) >= const Duration(seconds: 60)) {
          _lastStaleFeedAlertAt = nowWall;
          final staleSeconds = nowWall.difference(SmartStreamService.lastTickAt!).inSeconds;
          await AlertService.sendNotification(
            title: '⚠️ STALE FEED',
            message: 'No market tick for ${staleSeconds}s. Positions are still monitored via the REST poller; automatic flattening is intentionally suppressed.',
          );
        }
      }

      if (_isPollingLivePrices) return;
      _isPollingLivePrices = true;
      try {
        for (final t in List<ActiveTrade>.from(activeTrades)) {
          if (!t.isActive) continue;

          // Live Broker Mode: prefer real-time Angel One SmartAPI getLtpData!
          if (!t.isSimulation && t.symbolToken.isNotEmpty && t.symbolToken != '0') {
            final exchange = t.isOptionTrade ? 'NFO' : 'NSE';
            final brokerLtp = await AngelApiService.getLtpData(
              config: config,
              exchange: exchange,
              tradingSymbol: t.tradingSymbol,
              symbolToken: t.symbolToken,
            );
            if (brokerLtp != null && brokerLtp > 0) {
              updateLiveTick(t.ticker, brokerLtp);
              continue;
            }
          }

          // Paper Trading / Fallback Mode
          if (t.isOptionTrade) {
            final isBankNifty = t.tradingSymbol.startsWith('BANKNIFTY');
            final ticker = isBankNifty ? '%5ENSEBANK' : '%5ENSEI';
            final liveSpot = await TradingEngine.fetchLivePrice(ticker, config: config);
            if (liveSpot != null && liveSpot > 0) {
              final optionPrice = OptionChainService.calculateOptionLivePrice(
                entryPrice: t.entryPrice,
                entrySpot: t.entrySpot > 0 ? t.entrySpot : liveSpot,
                currentSpot: liveSpot,
                isCall: t.tradingSymbol.endsWith('CE'),
              );
              updateLiveTick(t.ticker, optionPrice);
            }
          } else {
            final livePrice = await TradingEngine.fetchLivePrice(t.ticker, config: config);
            if (livePrice != null && livePrice > 0) {
              updateLiveTick(t.ticker, livePrice);
            }
          }
        }
      } catch (_) {
      } finally {
        _isPollingLivePrices = false;
      }
    });
  }
}
