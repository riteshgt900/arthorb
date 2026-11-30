import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/active_trade.dart';
import '../models/market.dart';
import '../models/trading_config.dart';
import 'alert_service.dart';
import 'angel_api_service.dart';
import 'brokerage_calculator.dart';
import 'option_chain_service.dart';
import 'scrip_master_service.dart';
import 'smart_stream_service.dart';
import 'storage_service.dart';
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

      if (savedDate != null && savedDate != today) {
        // New trading day: auto-reset today's counters and daily cap, but PRESERVE all-time ledger
        await StorageService.setString(_prefsSessionDateKey, today);
        activeTrades.clear();
        tradeHistory.clear();
        tradedSymbolsToday.clear();
        dailyRealizedPnl = 0.0;
        dailyGrossPnl = 0.0;
        dailyTotalCharges = 0.0;
        dailyTradesCount = 0;
        await _persistActiveTrades();
        await _persistTradeHistory();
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
    AlertService.openingBellPlayedToday = false;

    // 5. Persist the reset state immediately
    await StorageService.setString(_prefsSessionDateKey, today);
    await _persistActiveTrades();
    await _persistTradeHistory();
    await _persistAllLedger();

    // 6. Notify all UI listeners
    _notify();
  }

  static Future<void> _persistAllLedger() async {
    await StorageService.setJson(_prefsAllLedgerKey, allTradeLedger.map((t) => t.toJson()).toList());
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
    final activeCount = activeTrades.where((t) => t.isActive).length;
    if (activeCount >= config.maxConcurrentTrades) {
      return ExecutionResult(
        success: false,
        message: 'Slot Busy: Max concurrent trades (${config.maxConcurrentTrades}) reached. Waiting for active trade to exit.',
      );
    }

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

      final orderResult = await AngelApiService.placeRoboOrder(
        config: config,
        tradingSymbol: angelSymbol,
        symbolToken: symbolToken,
        quantity: quantity,
        entryPrice: liveEntry,
        stopLossPrice: liveSl,
        targetPrice: liveTp,
        trailingJump: trailingJump,
      );

      if (orderResult.success) {
        final trade = ActiveTrade(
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
          title: '⚡ LIVE ROBO ORDER PLACED: $angelSymbol',
          message: 'Order ID: ${trade.orderId}. Qty: $quantity @ ₹${liveEntry.toStringAsFixed(2)}',
        );
        AlertService.speak('Live order executed: $angelSymbol at ${liveEntry.toStringAsFixed(1)}.');
        AlertService.hapticPulse('medium');

        _notify();
        return ExecutionResult(
          success: true,
          message: 'Live ROBO Order placed on Angel One! ID: ${trade.orderId}',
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

    // Guard 4: Daily trade cap
    if (!forceManual && dailyTradesCount >= config.maxTradesPerDay) {
      return ExecutionResult(
        success: false,
        message: 'Daily Trade Cap (${config.maxTradesPerDay}) reached for today.',
      );
    }

    // Guard 5: Time window check (09:30 - 15:00 IST)
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final timeStr = DateFormat('HH:mm').format(now);
    if (!forceManual && (timeStr.compareTo('09:30') < 0 || timeStr.compareTo('15:00') > 0)) {
      return ExecutionResult(
        success: false,
        message: 'Time Filter: Option auto-execution permitted only 09:30 - 15:00 IST.',
      );
    }

    // Guard 5b: Midday Lunch Dead-Zone Filter (11:30 - 13:15 IST)
    if (!forceManual && isWithinLunchDeadZone(now)) {
      return ExecutionResult(
        success: false,
        message: 'Midday Lunch Dead-Zone Active (${config.lunchDeadZoneStart} - ${config.lunchDeadZoneEnd} IST). Auto-entries paused.',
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

      final orderResult = await AngelApiService.placeOptionOrder(
        config: config,
        tradingSymbol: contract.tradingSymbol,
        symbolToken: resolution.token,
        quantity: qty,
        price: liveEntry,
        orderType: 'LIMIT',
      );

      if (orderResult.success) {
        final trade = ActiveTrade(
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
  }

  /// Close live exchange position cleanly (cancelling unfilled order OR placing Market SELL)
  static Future<void> _executeLiveBrokerExit(ActiveTrade trade) async {
    if (trade.isSimulation) return;
    try {
      if (trade.isOptionTrade) {
        // Check if parent entry order is still open (unfilled limit); if so cancel, else Market SELL
        bool cancelledUnfilled = false;
        if (trade.uniqueOrderId.isNotEmpty) {
          final details = await AngelApiService.getOrderDetails(
            config: config,
            uniqueOrderId: trade.uniqueOrderId,
          );
          final status = details?['orderstatus']?.toString().toLowerCase() ?? '';
          if (status == 'open' || status == 'trigger pending' || status == 'validation pending') {
            cancelledUnfilled = await AngelApiService.cancelOrder(
              config: config,
              orderId: trade.orderId,
              variety: 'NORMAL',
            );
          }
        }
        if (!cancelledUnfilled) {
          await AngelApiService.placeMarketExitOrder(
            config: config,
            exchange: 'NFO',
            tradingSymbol: trade.tradingSymbol,
            symbolToken: trade.symbolToken,
            quantity: trade.quantity,
            productType: 'INTRADAY',
            variety: 'NORMAL',
          );
        }
      } else {
        // Equity ROBO bracket: cancel parent if still open; if already filled, close position with MARKET SELL
        bool cancelledUnfilled = false;
        if (trade.uniqueOrderId.isNotEmpty) {
          final details = await AngelApiService.getOrderDetails(
            config: config,
            uniqueOrderId: trade.uniqueOrderId,
          );
          final status = details?['orderstatus']?.toString().toLowerCase() ?? '';
          if (status == 'open' || status == 'validation pending') {
            cancelledUnfilled = await AngelApiService.cancelOrder(
              config: config,
              orderId: trade.orderId,
              variety: 'ROBO',
            );
          }
        }
        if (!cancelledUnfilled) {
          await AngelApiService.placeMarketExitOrder(
            config: config,
            exchange: 'NSE',
            tradingSymbol: trade.tradingSymbol,
            symbolToken: trade.symbolToken,
            quantity: trade.quantity,
            productType: 'INTRADAY',
            variety: 'NORMAL',
          );
        }
      }
    } catch (_) {}
  }

  /// Emergency 1-tap manual square-off or cancel
  static Future<bool> emergencySquareOff(ActiveTrade trade) async {
    if (!trade.isSimulation) {
      await _executeLiveBrokerExit(trade);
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
    final toClose = List<ActiveTrade>.from(activeTrades.where((t) => t.isActive));
    if (toClose.isEmpty) return;
    for (final t in toClose) {
      await emergencySquareOff(t);
    }
    AlertService.sendNotification(
      title: '🛑 EMERGENCY PANIC SQUARE-OFF',
      message: 'All ${toClose.length} active positions were immediately closed.',
      force: true,
    );
    AlertService.speak('Emergency square off complete. All positions closed.');
  }

  /// 1-Tap move Stop Loss to Entry Price (Risk-Free Breakeven)
  static Future<bool> moveStopLossToBreakeven(ActiveTrade trade) async {
    for (var i = 0; i < activeTrades.length; i++) {
      if (activeTrades[i].orderId == trade.orderId) {
        final updated = activeTrades[i].copyWith(
          stopLossPrice: ScripMasterService.roundToTick(trade.entryPrice),
        );
        activeTrades[i] = updated;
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
            final breakevenPrice = ScripMasterService.roundToTick(
              isLong ? (t.entryPrice + 0.10) : (t.entryPrice - 0.10),
            );
            activeTrades[i] = activeTrades[i].copyWith(
              stopLossPrice: breakevenPrice,
            );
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
            AlertService.sendNotification(
              title: '🔒 PROFIT LOCKED (+0.5R): ${t.tradingSymbol}',
              message: 'Trade hit +1.5R! Trailing SL locked at ₹${targetProfitLock.toStringAsFixed(2)}.',
              force: true,
            );
            AlertService.speak('Profit Secured: Trailing stop secured at plus zero point five R.');
            AlertService.hapticPulse('target');
          }
        }

        // 4. Target Hit Check
        if (currentPrice >= activeTrades[i].targetPrice) {
          final targetHitTrade = activeTrades[i];
          if (!targetHitTrade.isSimulation && targetHitTrade.isOptionTrade) {
            _executeLiveBrokerExit(targetHitTrade);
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
        if (currentPrice <= activeTrades[i].stopLossPrice) {
          final slHitTrade = activeTrades[i];
          if (!slHitTrade.isSimulation && slHitTrade.isOptionTrade) {
            _executeLiveBrokerExit(slHitTrade);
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
              AlertService.speakPersonality('risk_alarm');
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

      // Strictly enforce India NSE / NFO mandatory square-off (default 15:15 IST)
      if (istTimeStr.compareTo(config.squareOffCutoff) >= 0) {
        final toClose = List<ActiveTrade>.from(activeTrades.where((t) => t.isActive));
        for (final t in toClose) {
          await emergencySquareOff(t);
        }
        return;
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
            final liveSpot = await TradingEngine.fetchLivePrice(ticker);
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
            final livePrice = await TradingEngine.fetchLivePrice(t.ticker);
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
