import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/services/option_chain_service.dart';
import 'package:day_trader_mobile/services/brokerage_calculator.dart';
import 'package:day_trader_mobile/services/trade_slot_manager.dart';
import 'package:day_trader_mobile/models/trading_config.dart';
import 'package:day_trader_mobile/models/active_trade.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NIFTY Options Trading Engine Tests', () {
    test('calculateAtmStrike calculates nearest multiple of 50 points', () {
      expect(OptionChainService.calculateAtmStrike(24180.0), 24200);
      expect(OptionChainService.calculateAtmStrike(24174.0), 24150);
      expect(OptionChainService.calculateAtmStrike(24225.0), 24250);
      expect(OptionChainService.calculateAtmStrike(24200.0), 24200);
      expect(OptionChainService.calculateAtmStrike(23999.0), 24000);
      expect(OptionChainService.calculateAtmStrike(24024.9), 24000);
      expect(OptionChainService.calculateAtmStrike(24025.1), 24050);
    });

    test('getNearestExpiryDate handles Thursday same-day vs 11:30 AM rollover', () {
      // Monday Nov 16, 2026 -> Nearest Thursday is Nov 19, 2026
      final monday = DateTime(2026, 11, 16, 10, 0);
      final expFromMonday = OptionChainService.getNearestExpiryDate(monday);
      expect(expFromMonday.day, 19);
      expect(expFromMonday.month, 11);

      // Thursday Nov 19, 2026 at 09:30 AM -> Same day expiry
      final thuMorning = DateTime(2026, 11, 19, 9, 30);
      final expThuMorning = OptionChainService.getNearestExpiryDate(thuMorning);
      expect(expThuMorning.day, 19);

      // Thursday Nov 19, 2026 at 11:35 AM -> Post 11:30 AM rollover to next week (Nov 26)
      final thuNoon = DateTime(2026, 11, 19, 11, 35);
      final expThuNoon = OptionChainService.getNearestExpiryDate(thuNoon);
      expect(expThuNoon.day, 26);
      expect(expThuNoon.month, 11);

      // Friday Nov 20, 2026 -> Next Thursday is Nov 26, 2026
      final friday = DateTime(2026, 11, 20, 10, 0);
      final expFriday = OptionChainService.getNearestExpiryDate(friday);
      expect(expFriday.day, 26);
    });

    test('formatOptionSymbol creates exact Angel One NFO standard symbol', () {
      final date = DateTime(2024, 11, 28);
      final ceSymbol = OptionChainService.formatOptionSymbol(
        expiryDate: date,
        strike: 24200,
        isCall: true,
      );
      expect(ceSymbol, 'NIFTY28NOV2424200CE');

      final peSymbol = OptionChainService.formatOptionSymbol(
        expiryDate: date,
        strike: 24150,
        isCall: false,
      );
      expect(peSymbol, 'NIFTY28NOV2424150PE');
    });

    test('SEBI post-Nov 2024 lot size is 75 shares and enforces 1:2 R:R limits', () {
      expect(OptionChainService.niftyLotSize, 75);

      final contract = OptionChainService.getOptionContract(
        spotPrice: 24210.0,
        isCall: true,
        stopLossPoints: 15.0,
        targetPoints: 30.0,
      );

      expect(contract.strike, 24200);
      expect(contract.optionType, 'CE');
      expect(contract.lotSize, 75);
      expect(contract.stopLossPoints, 15.0);
      expect(contract.targetPoints, 30.0);

      // Max risk is strictly capped at ₹1,125 per lot
      expect(contract.maxRisk, 1125.0);
      // Target reward is ₹2,250 per lot
      expect(contract.targetProfit, 2250.0);
    });

    test('BrokerageCalculator calculates exact NFO options brokerage & charges', () {
      // 1 Lot = 75 shares, bought at ₹120, sold at target ₹150 (+30 pts target)
      final breakdown = BrokerageCalculator.calculateOptionCharges(
        buyPrice: 120.0,
        sellPrice: 150.0,
        quantity: 75,
      );

      expect(breakdown.buyTurnover, 9000.0);
      expect(breakdown.sellTurnover, 11250.0);
      expect(breakdown.totalTurnover, 20250.0);

      // Brokerage: flat ₹20 buy + ₹20 sell = ₹40.0
      expect(breakdown.brokerage, 40.0);

      // STT on options: 0.10% on sell turnover (11,250 * 0.0010 = 11.25)
      expect(breakdown.stt, closeTo(11.25, 0.01));

      // Exchange turnover charges: 0.0505% on total turnover
      expect(breakdown.exchangeCharges, closeTo(10.23, 0.05));

      // GST: 18% on (brokerage + exchange + sebi)
      expect(breakdown.gst, closeTo(9.05, 0.1));

      // Total round-trip charges: ~₹70.82
      expect(breakdown.totalCharges, closeTo(70.82, 0.5));

      // Gross profit: (150 - 120) * 75 = ₹2,250
      expect(breakdown.grossPnl, 2250.0);

      // Take-home Net Profit: 2250 - 70.82 = ~₹2,179.18
      expect(breakdown.netPnl, closeTo(2179.18, 0.5));

      // Brokerage friction percentage is ~3.1% of gross profit
      final frictionPct = (breakdown.totalCharges / breakdown.grossPnl) * 100.0;
      expect(frictionPct, closeTo(3.15, 0.2));
      expect(frictionPct, lessThan(4.0)); // Far below 5% friction ceiling!
    });

    test('BrokerageCalculator.calculateForSegment routes correctly between NSE and NFO', () {
      final nfo = BrokerageCalculator.calculateForSegment(
        segment: 'NFO',
        buyPrice: 100.0,
        sellPrice: 130.0,
        quantity: 75,
      );
      expect(nfo.brokerage, 40.0); // Flat ₹40 for NFO

      final nse = BrokerageCalculator.calculateForSegment(
        segment: 'NSE',
        buyPrice: 100.0,
        sellPrice: 130.0,
        quantity: 10,
      );
      expect(nse.brokerage, lessThan(40.0)); // Value percentage clamp for tiny equity trade
    });

    test('TradeSlotManager executes NFO option trade with auto-breakeven and exit', () async {
      TradeSlotManager.activeTrades.clear();
      TradeSlotManager.tradeHistory.clear();
      TradeSlotManager.tradedSymbolsToday.clear();
      TradeSlotManager.dailyTradesCount = 0;
      TradeSlotManager.dailyRealizedPnl = 0.0;
      TradeSlotManager.dailyGrossPnl = 0.0;
      TradeSlotManager.dailyTotalCharges = 0.0;

      TradeSlotManager.config = TradingConfig(
        isAutoTradeArmed: true,
        isAutoPaperTrading: true,
        isLiveTrading: false,
        maxConcurrentTrades: 1,
        autoBreakevenEnabled: true,
      );

      final contract = OptionContract(
        tradingSymbol: 'NIFTY28NOV2424200CE',
        symbolToken: '55667',
        underlying: 'NIFTY',
        strike: 24200,
        optionType: 'CE',
        expiryDate: DateTime(2024, 11, 28),
        expiryString: '28NOV24',
        lotSize: 75,
        estimatedPremium: 120.0,
        stopLossPoints: 15.0,
        targetPoints: 30.0,
      );

      // Execute option trade (forceManual bypasses 9:30-15:00 clock guard for test suite)
      final exec = await TradeSlotManager.attemptOptionExecute(
        contract: contract,
        quantity: 75,
        forceManual: true,
      );

      expect(exec.success, isTrue);
      expect(TradeSlotManager.activeTrades.length, 1);
      final active = TradeSlotManager.activeTrades[0];
      expect(active.tradingSymbol, 'NIFTY28NOV2424200CE');
      expect(active.quantity, 75);
      expect(active.entryPrice, 120.0);
      expect(active.stopLossPrice, 105.0); // 120 - 15 pts SL
      expect(active.targetPrice, 150.0); // 120 + 30 pts TP (2R)
      expect(active.isOptionTrade, isTrue);
      expect(active.segment, 'NFO');

      // Slot concurrency guard must now block any new trade
      expect(TradeSlotManager.canTakeNewTrade, isFalse);

      // Price surges by +15 pts (+1R) to 135.0 -> Auto-Breakeven moves SL to entry (120.0)
      TradeSlotManager.updateLiveTick('NIFTY28NOV2424200CE', 135.0);
      final updatedTrade = TradeSlotManager.activeTrades[0];
      expect(updatedTrade.currentPrice, 135.0);
      expect(updatedTrade.stopLossPrice, greaterThanOrEqualTo(120.0)); // Risk-free breakeven!

      // Price hits Target (150.0) -> Position closes and slot is freed
      TradeSlotManager.updateLiveTick('NIFTY28NOV2424200CE', 150.0);
      expect(TradeSlotManager.activeTrades.isEmpty, isTrue);
      expect(TradeSlotManager.tradeHistory.length, 1);

      final closed = TradeSlotManager.tradeHistory[0];
      expect(closed.status, 'COMPLETE');
      expect(closed.grossPnl, 2250.0);
      expect(closed.realizedPnl, closeTo(2179.18, 0.5)); // Net profit after ₹40 brok + STT + GST
      expect(TradeSlotManager.dailyGrossPnl, 2250.0);
      expect(TradeSlotManager.dailyRealizedPnl, closeTo(2179.18, 0.5));
    });

    test('calculateOptionLivePrice anchors to entryPrice and moves with Black-Scholes Delta (0.50)', () {
      // 1. Call Option (CE)
      const entrySpot = 24200.0;
      const entryPrice = 120.0;

      // At entry: currentSpot == entrySpot -> optionPrice == entryPrice (0 jump!)
      final initialPrice = OptionChainService.calculateOptionLivePrice(
        entryPrice: entryPrice,
        entrySpot: entrySpot,
        currentSpot: entrySpot,
        isCall: true,
      );
      expect(initialPrice, 120.0);

      // Spot advances +30 pts (24230) -> Call moves +15 pts (135.0) -> Triggers Auto-Breakeven (+1R)
      final priceAt1R = OptionChainService.calculateOptionLivePrice(
        entryPrice: entryPrice,
        entrySpot: entrySpot,
        currentSpot: 24230.0,
        isCall: true,
      );
      expect(priceAt1R, 135.0);

      // Spot advances +60 pts (24260) -> Call moves +30 pts (150.0) -> Triggers Target (+2R)
      final priceAtTarget = OptionChainService.calculateOptionLivePrice(
        entryPrice: entryPrice,
        entrySpot: entrySpot,
        currentSpot: 24260.0,
        isCall: true,
      );
      expect(priceAtTarget, 150.0);

      // Spot drops -30 pts against trade (24170) -> Call drops -15 pts (105.0) -> Triggers Stop-Loss
      final priceAtSl = OptionChainService.calculateOptionLivePrice(
        entryPrice: entryPrice,
        entrySpot: entrySpot,
        currentSpot: 24170.0,
        isCall: true,
      );
      expect(priceAtSl, 105.0);

      // 2. Put Option (PE)
      const peEntryPrice = 130.0;
      // At entry: currentSpot == entrySpot -> optionPrice == entryPrice
      final peInitialPrice = OptionChainService.calculateOptionLivePrice(
        entryPrice: peEntryPrice,
        entrySpot: entrySpot,
        currentSpot: entrySpot,
        isCall: false,
      );
      expect(peInitialPrice, 130.0);

      // Spot drops -30 pts in favor of Put (24170) -> Put moves +15 pts (145.0) -> +1R
      final pePriceAt1R = OptionChainService.calculateOptionLivePrice(
        entryPrice: peEntryPrice,
        entrySpot: entrySpot,
        currentSpot: 24170.0,
        isCall: false,
      );
      expect(pePriceAt1R, 145.0);

      // Spot drops -60 pts in favor of Put (24140) -> Put moves +30 pts (160.0) -> Target +2R
      final pePriceAtTarget = OptionChainService.calculateOptionLivePrice(
        entryPrice: peEntryPrice,
        entrySpot: entrySpot,
        currentSpot: 24140.0,
        isCall: false,
      );
      expect(pePriceAtTarget, 160.0);

      // Spot rallies +30 pts against Put (24230) -> Put drops -15 pts (115.0) -> Stop-Loss
      final pePriceAtSl = OptionChainService.calculateOptionLivePrice(
        entryPrice: peEntryPrice,
        entrySpot: entrySpot,
        currentSpot: 24230.0,
        isCall: false,
      );
      expect(pePriceAtSl, 115.0);
    });

    test('ActiveTrade stores entrySpot correctly and preserves it across copyWith and JSON', () {
      final trade = ActiveTrade(
        orderId: 'ORD_1',
        uniqueOrderId: 'ORD_1',
        ticker: 'NIFTY28NOV2424200PE',
        tradingSymbol: 'NIFTY28NOV2424200PE',
        symbolToken: '12345',
        action: 'BUY',
        quantity: 75,
        entryPrice: 154.0,
        stopLossPrice: 139.0,
        targetPrice: 184.0,
        trailingJump: 1.0,
        status: 'OPEN',
        timestamp: '2026-11-23 09:39:42',
        entrySpot: 25680.0,
        segment: 'NFO',
      );

      expect(trade.entrySpot, 25680.0);

      final json = trade.toJson();
      expect(json['entrySpot'], 25680.0);

      final revived = ActiveTrade.fromJson(json);
      expect(revived.entrySpot, 25680.0);

      final copied = trade.copyWith(currentPrice: 160.0);
      expect(copied.entrySpot, 25680.0);
      expect(copied.currentPrice, 160.0);
    });

    test('Multi-Index support handles BANK NIFTY lot size (30), strike step (100) and Wednesday expiry', () {
      expect(OptionIndex.bankNifty.lotSize, 30);
      expect(OptionIndex.nifty50.lotSize, 75);

      // Bank Nifty strike calculation (multiples of 100)
      expect(OptionChainService.calculateAtmStrike(52140.0, OptionIndex.bankNifty), 52100);
      expect(OptionChainService.calculateAtmStrike(52160.0, OptionIndex.bankNifty), 52200);

      // Bank Nifty weekly expiry on Wednesday
      final monday = DateTime(2026, 11, 16, 10, 0); // Monday
      final exp = OptionChainService.getNearestExpiryDate(monday, OptionIndex.bankNifty);
      expect(exp.weekday, DateTime.wednesday);
      expect(exp.day, 18);

      final contract = OptionChainService.getOptionContract(
        spotPrice: 52150.0,
        isCall: true,
        index: OptionIndex.bankNifty,
      );
      expect(contract.lotSize, 30);
      expect(contract.underlying, 'BANKNIFTY');
      expect(contract.strike, 52200);
      expect(contract.stopLossPoints, 35.0);
      expect(contract.targetPoints, 70.0);
    });

    test('OptionChainService calculates realistic Black-Scholes Greeks (Delta, Theta, Gamma, Vega, IV)', () {
      final greeks = OptionChainService.calculateGreeks(
        spotPrice: 24200.0,
        strike: 24200,
        isCall: true,
        expiryDate: DateTime.now().add(const Duration(days: 3)),
        iv: 13.5,
      );

      // ATM Call Delta should be ~0.50
      expect(greeks.delta, closeTo(0.50, 0.08));
      // Theta should be negative (time decay)
      expect(greeks.theta, lessThan(0.0));
      // Gamma should be positive
      expect(greeks.gamma, greaterThan(0.0));
      // Vega should be positive
      expect(greeks.vega, greaterThan(0.0));
      expect(greeks.iv, 13.5);

      // ATM Put Delta should be ~ -0.50
      final peGreeks = OptionChainService.calculateGreeks(
        spotPrice: 24200.0,
        strike: 24200,
        isCall: false,
        expiryDate: DateTime.now().add(const Duration(days: 3)),
        iv: 13.5,
      );
      expect(peGreeks.delta, closeTo(-0.50, 0.08));
    });

    test('buildChainLadder builds a balanced 5-strike ladder around ATM with Call & Put quotes', () {
      final ladder = OptionChainService.buildChainLadder(
        spotPrice: 24200.0,
        expiryDate: DateTime.now().add(const Duration(days: 3)),
        index: OptionIndex.nifty50,
      );

      expect(ladder.length, 5);
      // Strikes should be: 24100, 24150, 24200, 24250, 24300
      expect(ladder[0].strike, 24100);
      expect(ladder[1].strike, 24150);
      expect(ladder[2].strike, 24200);
      expect(ladder[3].strike, 24250);
      expect(ladder[4].strike, 24300);

      // Middle strike is ATM
      expect(ladder[2].isAtm, isTrue);
      expect(ladder[0].isAtm, isFalse);

      // In-the-money Call (24100) has higher premium and delta than OTM Call (24300)
      expect(ladder[0].cePremium, greaterThan(ladder[4].cePremium));
      expect(ladder[0].ceDelta, greaterThan(ladder[4].ceDelta));
    });

    test('calculatePcr produces sentiment-driven Put-Call Ratios', () {
      final bullishPcr = OptionChainService.calculatePcr(spotPrice: 24200.0, spotChangePct: 1.5);
      expect(bullishPcr, greaterThan(1.10));
      expect(OptionChainService.getPcrSentiment(bullishPcr), contains('Bullish'));

      final bearishPcr = OptionChainService.calculatePcr(spotPrice: 24200.0, spotChangePct: -1.5);
      expect(bearishPcr, lessThan(0.90));
      expect(OptionChainService.getPcrSentiment(bearishPcr), contains('Bearish'));
    });

    test('Dynamic Profit-Lock Trailing SL moves stop to +0.5R when position reaches +1.5R', () async {
      TradeSlotManager.activeTrades.clear();
      TradeSlotManager.tradeHistory.clear();
      TradeSlotManager.tradedSymbolsToday.clear();
      TradeSlotManager.dailyTradesCount = 0;
      TradeSlotManager.dailyRealizedPnl = 0.0;
      TradeSlotManager.config = TradingConfig(
        isAutoTradeArmed: true,
        isAutoPaperTrading: true,
        isLiveTrading: false,
        trailingSlEnabled: true,
        autoBreakevenEnabled: true,
      );

      final contract = OptionContract(
        tradingSymbol: 'NIFTY28NOV2424200CE',
        symbolToken: '55667',
        underlying: 'NIFTY',
        strike: 24200,
        optionType: 'CE',
        expiryDate: DateTime(2024, 11, 28),
        expiryString: '28NOV24',
        lotSize: 75,
        estimatedPremium: 100.0,
        stopLossPoints: 15.0,
        targetPoints: 30.0,
      );

      final exec = await TradeSlotManager.attemptOptionExecute(
        contract: contract,
        quantity: 75,
        forceManual: true,
      );
      expect(exec.success, isTrue);

      final trade = TradeSlotManager.activeTrades[0];
      expect(trade.entryPrice, 100.0);
      expect(trade.stopLossPrice, 85.0);

      // Price surges to +1.0R (115.0) -> Auto-Breakeven moves SL to entry
      TradeSlotManager.updateLiveTick('NIFTY28NOV2424200CE', 115.0);
      expect(TradeSlotManager.activeTrades[0].stopLossPrice, greaterThanOrEqualTo(100.0));

      // Price surges to +1.5R (122.5) -> Profit-Lock Trailing moves SL to +0.5R (+7.5 pts = 107.5)
      TradeSlotManager.updateLiveTick('NIFTY28NOV2424200CE', 123.0);
      expect(TradeSlotManager.activeTrades[0].stopLossPrice, greaterThanOrEqualTo(107.4));
    });
  });
}
