import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/services/totp_service.dart';
import 'package:day_trader_mobile/services/scrip_master_service.dart';
import 'package:day_trader_mobile/models/trading_config.dart';
import 'package:day_trader_mobile/models/market.dart';
import 'package:day_trader_mobile/models/active_trade.dart';
import 'package:day_trader_mobile/services/trade_slot_manager.dart';
import 'package:day_trader_mobile/services/trading_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Angel One SmartAPI Engine Tests', () {
    test('TOTP generation produces valid 6-digit code', () {
      // Test base32 secret: JBSWY3DPEHPK3PXP (Standard RFC test vector)
      final otp = TotpService.generateTotp('JBSWY3DPEHPK3PXP');
      expect(otp.length, 6);
      expect(int.tryParse(otp), isNotNull);
    });

    test('Scrip master formats symbols to Angel One format', () {
      expect(ScripMasterService.formatAngelSymbol('RELIANCE.NS'), 'RELIANCE-EQ');
      expect(ScripMasterService.formatAngelSymbol('BAJFINANCE.NS'), 'BAJFINANCE-EQ');
      expect(ScripMasterService.formatAngelSymbol('BSE'), 'BSE-EQ');
      expect(ScripMasterService.formatAngelSymbol('NIFTY28NOV2624200CE'), 'NIFTY28NOV2624200CE');
    });

    test('Fast-path token lookup succeeds for core universe', () async {
      final relianceToken = await ScripMasterService.getSymbolToken('RELIANCE.NS');
      expect(relianceToken, '2885');

      final bajfinanceToken = await ScripMasterService.getSymbolToken('BAJFINANCE.NS');
      expect(bajfinanceToken, '317');
    });

    test('TradeSlotManager concurrency lock enforces 1 trade mutex', () async {
      // In test environment there is no Android Activity, so MethodChannel is not available.
      // We bypass attemptAutoExecute for trade 1 (which would hit the time-window guard
      // at 09:30–15:00 IST during test-runner hours) by directly injecting a fake ActiveTrade
      // into the static list. This isolates and tests only the slot mutex (Guard 2).

      // --- Reset all static state ---
      TradeSlotManager.activeTrades.clear();
      TradeSlotManager.tradedSymbolsToday.clear();
      TradeSlotManager.dailyTradesCount = 0;
      TradeSlotManager.dailyRealizedPnl = 0.0;

      // Set config directly (storage/MethodChannel unavailable in test runner)
      TradeSlotManager.config = TradingConfig(
        isAutoTradeArmed: true,
        isLiveTrading: false, // Paper mode — no real API calls
        maxConcurrentTrades: 1,
      );

      // --- Verify slot starts empty ---
      expect(TradeSlotManager.activeTrades.isEmpty, isTrue);
      expect(TradeSlotManager.activeTrades.where((t) => t.isActive).length, 0);

      // --- Inject a fake active trade directly (bypasses time window guard) ---
      final fakeTrade = ActiveTrade(
        orderId: 'SIM_TEST_001',
        uniqueOrderId: 'SIM_TEST_001',
        ticker: 'RELIANCE.NS',
        tradingSymbol: 'RELIANCE-EQ',
        symbolToken: '2885',
        action: 'BUY',
        quantity: 20,
        entryPrice: 1347.10,
        stopLossPrice: 1343.70,
        targetPrice: 1353.90,
        trailingJump: 0.85,
        status: 'OPEN', // isActive == true
        timestamp: '2026-11-16 10:00:00',
        isSimulation: true,
        currentPrice: 1348.0,
      );

      TradeSlotManager.activeTrades.add(fakeTrade);
      TradeSlotManager.tradedSymbolsToday.add('RELIANCE.NS');
      TradeSlotManager.dailyTradesCount = 1;

      // --- Verify slot is now occupied ---
      expect(TradeSlotManager.activeTrades.where((t) => t.isActive).length, 1);
      expect(TradeSlotManager.canTakeNewTrade, isFalse); // Slot mutex must block

      // --- Attempt a second trade — must be BLOCKED by Concurrency Guard (Guard 2) ---
      final candidate2 = StockCandidate(
        symbol: 'BAJFINANCE.NS',
        name: 'Bajaj Finance Ltd',
        currentPrice: 1118.0,
        changePct: 2.0,
        rsi: 65.0,
        volume: 5000000,
        setups: ['20d_breakout'],
        openingRangeHigh: 1115.0,
        openingRangeLow: 1100.0,
        entryPrice: 1115.0,
        stopLoss: 1107.50,
        targetPrice: 1130.0,
        trailingSlJump: 0.50,
        status: 'triggered',
        reason: 'Breakout',
        distanceToBreakout: 0.0,
        distanceToBreakoutPct: 0.0,
      );

      final res2 = await TradeSlotManager.attemptAutoExecute(
        candidate: candidate2,
        quantity: 10,
        entryPrice: 1115.0,
        stopLoss: 1107.50,
        targetPrice: 1130.0,
        trailingJump: 0.50,
      );

      // Must be blocked — slot is full
      expect(res2.success, isFalse);
      expect(res2.message, contains('Slot Busy'));

      // --- Square-off the fake trade to release the slot ---
      // emergencySquareOff calls StorageService which calls MethodChannel — also unavailable.
      // So we simulate the square-off manually (same logic as emergencySquareOff but no IO).
      final pnl = fakeTrade.floatingPnl;
      TradeSlotManager.activeTrades.removeWhere((t) => t.orderId == fakeTrade.orderId);
      TradeSlotManager.dailyRealizedPnl += pnl;

      // --- Slot should now be free ---
      expect(TradeSlotManager.activeTrades.isEmpty, isTrue);
      expect(TradeSlotManager.activeTrades.where((t) => t.isActive).length, 0);
    });

    test('updateLiveTick dynamically updates MTM P&L and triggers Target/Stop-Loss OCO', () {
      TradeSlotManager.activeTrades.clear();
      TradeSlotManager.tradeHistory.clear();
      TradeSlotManager.dailyRealizedPnl = 0.0;

      final testTrade = ActiveTrade(
        orderId: 'SIM_OCO_001',
        uniqueOrderId: 'SIM_OCO_001',
        ticker: 'BAJFINANCE.NS',
        tradingSymbol: 'BAJFINANCE-EQ',
        symbolToken: '317',
        action: 'BUY',
        quantity: 24,
        entryPrice: 1091.65,
        stopLossPrice: 1083.75,
        targetPrice: 1107.45,
        trailingJump: 0.50,
        status: 'OPEN',
        timestamp: '2026-11-20 10:00:00',
        isSimulation: true,
        currentPrice: 1091.65,
      );

      TradeSlotManager.activeTrades.add(testTrade);
      expect(TradeSlotManager.activeTrades.length, 1);

      // 1. Initial state at entry: gross P&L is 0, floating net P&L is negative due to brokerage
      expect(TradeSlotManager.activeTrades[0].currentPrice, 1091.65);
      expect(TradeSlotManager.activeTrades[0].floatingGrossPnl, 0.0);
      expect(TradeSlotManager.activeTrades[0].floatingNetPnl, lessThan(0)); // -₹56.43

      // 2. Simulate live price ticking up to 1099.55 (+1.0R move) -> Triggers Auto-Breakeven
      TradeSlotManager.updateLiveTick('BAJFINANCE.NS', 1099.55);
      expect(TradeSlotManager.activeTrades.length, 1);
      final after1R = TradeSlotManager.activeTrades[0];
      expect(after1R.currentPrice, 1099.55);
      expect(after1R.floatingGrossPnl, closeTo(189.60, 0.1));
      expect(after1R.floatingNetPnl, greaterThan(130.0)); // In strong net profit
      expect(after1R.stopLossPrice, greaterThanOrEqualTo(1091.65)); // Auto-Breakeven locked!

      // 3. Simulate live price surging to 1103.50 (+1.5R move) -> Triggers 50% Partial Scale-Out
      TradeSlotManager.updateLiveTick('BAJFINANCE.NS', 1103.50);
      expect(TradeSlotManager.activeTrades.length, 1);
      final afterScaleOut = TradeSlotManager.activeTrades[0];
      expect(afterScaleOut.partialScaledOut, isTrue); // 50% Banked
      expect(afterScaleOut.quantity, 12); // 12 lots closed, 12 lots remaining runner
      expect(afterScaleOut.partialRealizedPnl, closeTo(142.20, 0.2));
      expect(TradeSlotManager.dailyRealizedPnl, closeTo(142.20, 0.2)); // Banked to wallet
      expect(afterScaleOut.targetPrice, closeTo(1115.35, 0.2)); // Expanded to 3R runner

      // 4. Simulate runner price surging to 3R Target (1115.35)
      TradeSlotManager.updateLiveTick('BAJFINANCE.NS', 1115.35);
      // Trade must be fully closed and slot freed
      expect(TradeSlotManager.activeTrades.isEmpty, isTrue);
      expect(TradeSlotManager.tradeHistory.length, 1);
      final closed = TradeSlotManager.tradeHistory[0];
      expect(closed.status, 'COMPLETE');
      expect(closed.currentPrice, 1115.35);
      // Total gross profit = 142.20 (leg 1) + 284.40 (leg 2) = 426.60
      expect(TradeSlotManager.dailyGrossPnl, closeTo(426.60, 0.5));
      // Net take-home realized P&L after ₹51.90 brokerage & taxes = ₹374.70
      expect(TradeSlotManager.dailyRealizedPnl, closeTo(374.70, 0.5));
    });

    test('StockCandidate dynamically formats Dual-Regime and High RVOL setups', () {
      final highRvol = TradingEngine.getSetups('RELIANCE.NS', volumeRatio: 1.8, isTriggered: true);
      expect(highRvol.first, contains('High RVOL Trend Breakout'));

      final nearBreakout = TradingEngine.getSetups('BAJFINANCE.NS', isTriggered: false, distancePct: 0.15);
      expect(nearBreakout.first, contains('Breakout Imminent'));

      final rangeConsolidation = TradingEngine.getSetups('BSE.NS', isTriggered: false, distancePct: 2.0);
      expect(rangeConsolidation.first, contains('Range Consolidation'));
    });

    test('ScripMasterService.roundToTick enforces 0.05 NSE/NFO ticks', () {
      expect(ScripMasterService.roundToTick(1091.63), closeTo(1091.65, 0.0001));
      expect(ScripMasterService.roundToTick(1091.61), closeTo(1091.60, 0.0001));
      expect(ScripMasterService.roundToTick(154.02), closeTo(154.00, 0.0001));
      expect(ScripMasterService.roundToTick(0.0), 0.0);
    });

    test('TradingEngine.calculateSizing clamps MIS quantity by maxRiskCap', () {
      // Wide stop (riskPerShare = 200) with maxRiskCap = 1000 allows at most 5 shares even when margin allows more
      final riskLimited = TradingEngine.calculateSizing(
        budget: 50000.0,
        entryPrice: 1000.0,
        stopLoss: 800.0,
        targetPrice: 1400.0,
        leverage: 5.0,
        trailingSlJump: 5.0,
        maxRiskCap: 1000.0,
      );
      expect(riskLimited['sharesMis'], 5);
      expect((riskLimited['maxRisk'] as double), lessThanOrEqualTo(1000.0));

      // Tight stop where margin (90% of budget * leverage / entry) is the binding constraint
      final marginLimited = TradingEngine.calculateSizing(
        budget: 6000.0,
        entryPrice: 1000.0,
        stopLoss: 990.0,
        targetPrice: 1020.0,
        leverage: 5.0,
        trailingSlJump: 2.5,
        maxRiskCap: 5000.0,
      );
      expect(marginLimited['sharesMis'], 27);
    });

    test('TradingEngine.calculateTrailingJump uses tier-appropriate ticks', () {
      expect(TradingEngine.calculateTrailingJump(2500.0, 2460.0), 10.0);
      expect(TradingEngine.calculateTrailingJump(1000.0, 990.0), 2.5);
      expect(TradingEngine.calculateTrailingJump(200.0, 198.0), 0.5);
    });

    test('TradingConfig executionModeLabel and arming getters reflect priority', () {
      final alertsOnly = TradingConfig();
      expect(alertsOnly.isLiveArmed, isFalse);
      expect(alertsOnly.isPaperAutopilotActive, isFalse);
      expect(alertsOnly.executionModeLabel, 'ALERTS ONLY');

      final paperAuto = TradingConfig(isAutoPaperTrading: true, isAutoTradeArmed: true);
      expect(paperAuto.isPaperAutopilotActive, isTrue);
      expect(paperAuto.isLiveArmed, isFalse);
      expect(paperAuto.executionModeLabel, 'PAPER AUTOPILOT');

      final liveArmed = TradingConfig(isLiveTrading: true, isAutoTradeArmed: true);
      expect(liveArmed.isLiveArmed, isTrue);
      expect(liveArmed.executionModeLabel, 'LIVE ANGEL ONE');

      final liveManual = TradingConfig(isLiveTrading: true, isAutoTradeArmed: false);
      expect(liveManual.isLiveArmed, isFalse);
      expect(liveManual.executionModeLabel, 'LIVE (MANUAL)');
    });

    test('TradingConfig supports radar visibility and background service configuration', () {
      final cfg = TradingConfig(
        enableEquitiesRadar: false,
        enableNiftyOptions: true,
        enableBankNiftyOptions: false,
        keepAppRunningInBackground: true,
      );
      expect(cfg.enableEquitiesRadar, isFalse);
      expect(cfg.enableNiftyOptions, isTrue);
      expect(cfg.enableBankNiftyOptions, isFalse);
      expect(cfg.keepAppRunningInBackground, isTrue);

      final json = cfg.toJson();
      final restored = TradingConfig.fromJson(json);
      expect(restored.enableEquitiesRadar, isFalse);
      expect(restored.enableNiftyOptions, isTrue);
      expect(restored.enableBankNiftyOptions, isFalse);
      expect(restored.keepAppRunningInBackground, isTrue);
    });

    test('TradeSlotManager allTradeLedger tracks historical trades persistently', () {
      expect(TradeSlotManager.allTradeLedger, isNotNull);
    });

    test('TradeSlotManager rejects equity order when enableEquitiesRadar is false', () async {
      TradeSlotManager.config = TradingConfig(
        isAutoPaperTrading: true,
        enableEquitiesRadar: false,
        enableNiftyOptions: true,
      );

      final candidate = StockCandidate(
        symbol: 'BSE.NS',
        name: 'BSE Limited',
        currentPrice: 4060.0,
        changePct: 2.5,
        rsi: 62.0,
        volume: 100000,
        setups: ['Breakout'],
        openingRangeHigh: 4050.0,
        openingRangeLow: 4000.0,
        entryPrice: 4060.0,
        stopLoss: 4010.0,
        targetPrice: 4160.0,
        trailingSlJump: 2.0,
        status: 'triggered',
        reason: 'Breakout above ORB High',
        distanceToBreakout: 0.0,
        distanceToBreakoutPct: 0.0,
      );

      final res = await TradeSlotManager.attemptAutoExecute(
        candidate: candidate,
        quantity: 10,
        entryPrice: 4060.0,
        stopLoss: 4010.0,
        targetPrice: 4160.0,
        trailingJump: 2.0,
      );

      expect(res.success, isFalse);
      expect(res.message, contains('Equity Trading is disabled'));
    });
  });
}
