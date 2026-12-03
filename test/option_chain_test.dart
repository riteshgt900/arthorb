import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/services/option_chain_service.dart';
import 'package:day_trader_mobile/services/brokerage_calculator.dart';
import 'package:day_trader_mobile/services/trade_slot_manager.dart';
import 'package:day_trader_mobile/models/trading_config.dart';
import 'package:day_trader_mobile/models/active_trade.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NSE market structure (verified Dec-2026)', () {
    test('NIFTY lot is 65 from Jan-2026 contracts, BANKNIFTY stays 30 + freeze qty', () {
      // NSE FAOP70616 (3-Oct-2025): 75 applied only until the 30-Dec-2025 expiry.
      expect(OptionChainService.niftyLotSize, 65);
      expect(OptionChainService.bankNiftyLotSize, 30);
      expect(OptionIndex.nifty50.lotSize, 65);
      expect(OptionIndex.bankNifty.lotSize, 30);

      expect(OptionChainService.lotSizeFor(OptionIndex.nifty50), 65);
      expect(OptionChainService.lotSizeFor(OptionIndex.bankNifty), 30);

      // NSE freeze-qty circular: NIFTY 1,755 (27 lots) / BANKNIFTY 600 (20 lots).
      expect(OptionChainService.freezeQtyFor(OptionIndex.nifty50), 1755);
      expect(OptionChainService.freezeQtyFor(OptionIndex.bankNifty), 600);
      expect(
        OptionChainService.freezeQtyFor(OptionIndex.nifty50) %
            OptionChainService.niftyLotSize,
        0,
      );
      expect(
        OptionChainService.freezeQtyFor(OptionIndex.bankNifty) %
            OptionChainService.bankNiftyLotSize,
        0,
      );

      // Both indices anchor on Tuesday (BANKNIFTY monthly = last Tuesday only).
      expect(OptionIndex.nifty50.expiryWeekday, DateTime.tuesday);
      expect(OptionIndex.bankNifty.expiryWeekday, DateTime.tuesday);
      expect(OptionIndex.nifty50.strikeStep, 50);
      expect(OptionIndex.bankNifty.strikeStep, 100);
    });

    test('calculateAtmStrike calculates nearest multiple of 50 points', () {
      expect(OptionChainService.calculateAtmStrike(24180.0), 24200);
      expect(OptionChainService.calculateAtmStrike(24174.0), 24150);
      expect(OptionChainService.calculateAtmStrike(24225.0), 24250);
      expect(OptionChainService.calculateAtmStrike(24200.0), 24200);
      expect(OptionChainService.calculateAtmStrike(23999.0), 24000);
      expect(OptionChainService.calculateAtmStrike(24024.9), 24000);
      expect(OptionChainService.calculateAtmStrike(24025.1), 24050);
    });

    test('getNearestExpiryDate returns NIFTY Tuesday weekly with 11:30 AM rollover', () {
      // Nov-2026 calendar: 16th = Monday, 17th = Tuesday, 24th = next Tuesday.
      final monday = DateTime(2026, 11, 16, 10, 0);
      final expFromMonday = OptionChainService.getNearestExpiryDate(monday);
      expect(expFromMonday.weekday, DateTime.tuesday);
      expect(expFromMonday, DateTime(2026, 11, 17));

      // Tuesday 09:30 -> same-day expiry.
      expect(
        OptionChainService.getNearestExpiryDate(DateTime(2026, 11, 17, 9, 30)),
        DateTime(2026, 11, 17),
      );

      // Tuesday 11:35 -> post 11:30 theta-shield rollover to next Tuesday.
      expect(
        OptionChainService.getNearestExpiryDate(DateTime(2026, 11, 17, 11, 35)),
        DateTime(2026, 11, 24),
      );

      // Boundary: at exactly 11:30 IST the expiry-day rollover applies.
      expect(
        OptionChainService.getNearestExpiryDate(DateTime(2026, 11, 17, 11, 30)),
        DateTime(2026, 11, 24),
      );

      // Wednesday after expiry -> next Tuesday; Saturday -> next Tuesday.
      expect(
        OptionChainService.getNearestExpiryDate(DateTime(2026, 11, 18, 10, 0)),
        DateTime(2026, 11, 24),
      );
      expect(
        OptionChainService.getNearestExpiryDate(DateTime(2026, 11, 21, 10, 0)),
        DateTime(2026, 11, 24),
      );
    });

    test('BANKNIFTY has monthly-only expiry on the last Tuesday of the month', () {
      // Nov-2026 last Tuesday = 24-Nov; Dec-2026 last Tuesday = 29-Dec.
      expect(
        OptionChainService.getNearestExpiryDate(
          DateTime(2026, 11, 16, 10, 0),
          OptionIndex.bankNifty,
        ),
        DateTime(2026, 11, 24),
      );

      // On the expiry day before the 11:30 cut-off -> same day.
      expect(
        OptionChainService.getNearestExpiryDate(
          DateTime(2026, 11, 24, 10, 0),
          OptionIndex.bankNifty,
        ),
        DateTime(2026, 11, 24),
      );

      // On the expiry day after 11:30 -> next month's last Tuesday.
      expect(
        OptionChainService.getNearestExpiryDate(
          DateTime(2026, 11, 24, 11, 35),
          OptionIndex.bankNifty,
        ),
        DateTime(2026, 12, 29),
      );

      // Any later day -> next month's last Tuesday.
      final afterExpiry = OptionChainService.getNearestExpiryDate(
        DateTime(2026, 11, 25, 10, 0),
        OptionIndex.bankNifty,
      );
      expect(afterExpiry, DateTime(2026, 12, 29));
      expect(afterExpiry.weekday, DateTime.tuesday);
    });

    test('holiday roll-back resolves expiry to the previous trading day', () {
      // NIFTY weekly due Tue 17-Nov-2026 is an exchange holiday -> Mon 16-Nov.
      final friday = DateTime(2026, 11, 13, 10, 0);
      final withHoliday = OptionChainService.getNearestExpiryDate(
        friday,
        OptionIndex.nifty50,
        const {'2026-11-17'},
      );
      expect(withHoliday, DateTime(2026, 11, 16));
      expect(withHoliday.weekday, DateTime.monday);

      // If Monday is also a holiday the roll-back crosses the weekend to Friday.
      final deepHoliday = OptionChainService.getNearestExpiryDate(
        friday,
        OptionIndex.nifty50,
        const {'2026-11-17', '2026-11-16'},
      );
      expect(deepHoliday, DateTime(2026, 11, 13));
      expect(deepHoliday.weekday, DateTime.friday);

      // BANKNIFTY monthly anchor (last Tuesday 24-Nov) rolls back too.
      expect(
        OptionChainService.getNearestExpiryDate(
          DateTime(2026, 11, 16, 10, 0),
          OptionIndex.bankNifty,
          const {'2026-11-24'},
        ),
        DateTime(2026, 11, 23),
      );
    });

    test('lastWeekdayOfMonth and adjustToPreviousTradingDay are pure calendar helpers', () {
      expect(
        OptionChainService.lastWeekdayOfMonth(2026, 11, DateTime.tuesday),
        DateTime(2026, 11, 24),
      );
      expect(
        OptionChainService.lastWeekdayOfMonth(2026, 12, DateTime.tuesday),
        DateTime(2026, 12, 29),
      );
      expect(
        OptionChainService.lastWeekdayOfMonth(2026, 11, DateTime.monday),
        DateTime(2026, 11, 30),
      );

      // Weekend -> previous Friday.
      expect(
        OptionChainService.adjustToPreviousTradingDay(
          DateTime(2026, 11, 15),
          const {},
        ),
        DateTime(2026, 11, 13),
      );
      // Holiday Tuesday -> Monday; chained Monday holiday -> Friday.
      expect(
        OptionChainService.adjustToPreviousTradingDay(
          DateTime(2026, 11, 17),
          const {'2026-11-17'},
        ),
        DateTime(2026, 11, 16),
      );
      expect(
        OptionChainService.adjustToPreviousTradingDay(
          DateTime(2026, 11, 17),
          const {'2026-11-17', '2026-11-16'},
        ),
        DateTime(2026, 11, 13),
      );
    });

    test('isExpiryDay and daysToExpiry use IST calendar dates', () {
      final expiry = DateTime(2026, 11, 17);
      expect(
        OptionChainService.isExpiryDay(expiry, DateTime(2026, 11, 17, 9, 30)),
        isTrue,
      );
      expect(
        OptionChainService.isExpiryDay(expiry, DateTime(2026, 11, 17, 15, 0)),
        isTrue,
      );
      expect(
        OptionChainService.isExpiryDay(expiry, DateTime(2026, 11, 18, 9, 30)),
        isFalse,
      );

      expect(
        OptionChainService.daysToExpiry(expiry, DateTime(2026, 11, 17, 9, 30)),
        0,
      );
      expect(
        OptionChainService.daysToExpiry(expiry, DateTime(2026, 11, 16, 10, 0)),
        1,
      );
      expect(
        OptionChainService.daysToExpiry(expiry, DateTime(2026, 11, 10, 10, 0)),
        7,
      );
      expect(
        OptionChainService.daysToExpiry(expiry, DateTime(2026, 11, 18, 10, 0)),
        -1,
      );
    });
  });

  group('NIFTY Options Trading Engine Tests', () {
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

      // BANKNIFTY monthly last-Tuesday expiry (29-Dec-2026) symbol format.
      final bankNiftySymbol = OptionChainService.formatOptionSymbol(
        expiryDate: DateTime(2026, 12, 29),
        strike: 52000,
        isCall: false,
        underlying: 'BANKNIFTY',
      );
      expect(bankNiftySymbol, 'BANKNIFTY29DEC2652000PE');
    });

    test('NSE FAOP70616 lot size is 65 shares and enforces 1:2 R:R limits', () {
      expect(OptionChainService.niftyLotSize, 65);

      final contract = OptionChainService.getOptionContract(
        spotPrice: 24210.0,
        isCall: true,
        stopLossPoints: 15.0,
        targetPoints: 30.0,
      );

      expect(contract.strike, 24200);
      expect(contract.optionType, 'CE');
      expect(contract.lotSize, 65);
      expect(contract.index, OptionIndex.nifty50);
      expect(contract.stopLossPoints, 15.0);
      expect(contract.targetPoints, 30.0);

      // Max risk is strictly capped at ₹975 per lot (15 pts × 65).
      expect(contract.maxRisk, 975.0);
      // Target reward is ₹1,950 per lot (30 pts × 65).
      expect(contract.targetProfit, 1950.0);
    });

    test('BrokerageCalculator applies 0.15% options STT and 0.03553% NSE txn charges', () {
      // 1 NIFTY lot = 65 shares, bought at ₹120, sold at target ₹150 (+30 pts).
      final breakdown = BrokerageCalculator.calculateOptionCharges(
        buyPrice: 120.0,
        sellPrice: 150.0,
        quantity: 65,
      );

      expect(breakdown.buyTurnover, 7800.0);
      expect(breakdown.sellTurnover, 9750.0);
      expect(breakdown.totalTurnover, 17550.0);

      // Brokerage: flat ₹20 buy + ₹20 sell = ₹40.0.
      expect(breakdown.brokerage, 40.0);

      // STT (1-Apr-2026): 0.15% of sell premium turnover = 9,750 × 0.0015 = ₹14.625.
      expect(breakdown.stt, closeTo(14.625, 1e-9));

      // NSE options txn (1-Mar-2026): 0.03553% of total = 17,550 × 0.0003553 = ₹6.235515.
      expect(breakdown.exchangeCharges, closeTo(6.235515, 1e-9));

      // SEBI ₹10/crore; stamp duty 0.003% on buy side.
      expect(breakdown.sebiCharges, closeTo(0.01755, 1e-9));
      expect(breakdown.stampDuty, closeTo(0.234, 1e-9));

      // GST 18% on (brokerage + exchange + SEBI) = 46.253065 × 0.18.
      expect(breakdown.gst, closeTo(8.3255517, 1e-6));

      // Round-trip charges: 40 + 14.625 + 6.235515 + 8.3255517 + 0.01755 + 0.234.
      expect(breakdown.totalCharges, closeTo(69.4376167, 1e-6));

      // Gross profit: (150 − 120) × 65 = ₹1,950.
      expect(breakdown.grossPnl, 1950.0);

      // Take-home net profit: 1,950 − 69.4376 = ₹1,880.5624.
      expect(breakdown.netPnl, closeTo(1880.5623833, 1e-5));

      // Friction ≈ 3.56% of gross profit — still far below the 5% ceiling.
      final frictionPct = (breakdown.totalCharges / breakdown.grossPnl) * 100.0;
      expect(frictionPct, closeTo(3.5609, 0.01));
      expect(frictionPct, lessThan(5.0));
    });

    test('BrokerageCalculator.calculateForSegment routes correctly between NSE and NFO', () {
      final nfo = BrokerageCalculator.calculateForSegment(
        segment: 'NFO',
        buyPrice: 100.0,
        sellPrice: 130.0,
        quantity: 65,
      );
      expect(nfo.brokerage, 40.0); // Flat ₹40 for NFO
      expect(nfo.stt, closeTo(12.675, 1e-9)); // 8,450 × 0.0015
      expect(nfo.exchangeCharges, closeTo(5.311735, 1e-9)); // 14,950 × 0.0003553

      final nse = BrokerageCalculator.calculateForSegment(
        segment: 'NSE',
        buyPrice: 100.0,
        sellPrice: 130.0,
        quantity: 10,
      );
      expect(nse.brokerage, lessThan(40.0)); // Value percentage clamp for tiny equity trade
      expect(nse.stt, closeTo(0.325, 1e-9)); // 1,300 × 0.00025 sell-side
      expect(nse.exchangeCharges, closeTo(0.06831, 1e-9)); // 2,300 × 0.0000297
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
        tradingSymbol: 'NIFTY01DEC2624200CE',
        symbolToken: '55667',
        underlying: 'NIFTY',
        strike: 24200,
        optionType: 'CE',
        expiryDate: DateTime(2026, 12, 1),
        expiryString: '01DEC26',
        lotSize: 65,
        estimatedPremium: 120.0,
        stopLossPoints: 15.0,
        targetPoints: 30.0,
      );

      // Execute option trade (forceManual bypasses 9:30-15:00 clock guard for test suite)
      final exec = await TradeSlotManager.attemptOptionExecute(
        contract: contract,
        quantity: 65,
        forceManual: true,
      );

      expect(exec.success, isTrue);
      expect(TradeSlotManager.activeTrades.length, 1);
      final active = TradeSlotManager.activeTrades[0];
      expect(active.tradingSymbol, 'NIFTY01DEC2624200CE');
      expect(active.quantity, 65);
      expect(active.entryPrice, 120.0);
      expect(active.stopLossPrice, 105.0); // 120 - 15 pts SL
      expect(active.targetPrice, 150.0); // 120 + 30 pts TP (2R)
      expect(active.isOptionTrade, isTrue);
      expect(active.segment, 'NFO');

      // Slot concurrency guard must now block any new trade
      expect(TradeSlotManager.canTakeNewTrade, isFalse);

      // Price surges by +15 pts (+1R) to 135.0 -> Auto-Breakeven moves SL to entry (fee-adjusted +₹1)
      TradeSlotManager.updateLiveTick('NIFTY01DEC2624200CE', 135.0);
      final updatedTrade = TradeSlotManager.activeTrades[0];
      expect(updatedTrade.currentPrice, 135.0);
      expect(updatedTrade.stopLossPrice, greaterThanOrEqualTo(120.0)); // Risk-free breakeven!

      // Price hits Target (150.0) -> Position closes and slot is freed
      TradeSlotManager.updateLiveTick('NIFTY01DEC2624200CE', 150.0);
      expect(TradeSlotManager.activeTrades.isEmpty, isTrue);
      expect(TradeSlotManager.tradeHistory.length, 1);

      final closed = TradeSlotManager.tradeHistory[0];
      expect(closed.status, 'COMPLETE');
      // Gross profit: (150 − 120) × 65 = ₹1,950; net after ₹69.44 NFO charges.
      expect(closed.grossPnl, 1950.0);
      expect(closed.realizedPnl, closeTo(1880.56, 0.5));
      expect(TradeSlotManager.dailyGrossPnl, 1950.0);
      expect(TradeSlotManager.dailyRealizedPnl, closeTo(1880.56, 0.5));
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
        ticker: 'NIFTY01DEC2624200PE',
        tradingSymbol: 'NIFTY01DEC2624200PE',
        symbolToken: '12345',
        action: 'BUY',
        quantity: 65,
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

    test('Multi-Index support: BANKNIFTY lot 30, strike step 100, last-Tuesday monthly expiry', () {
      expect(OptionIndex.bankNifty.lotSize, 30);
      expect(OptionIndex.nifty50.lotSize, 65);

      // Bank Nifty strike calculation (multiples of 100)
      expect(OptionChainService.calculateAtmStrike(52140.0, OptionIndex.bankNifty), 52100);
      expect(OptionChainService.calculateAtmStrike(52160.0, OptionIndex.bankNifty), 52200);

      // BANKNIFTY weekly expiries were discontinued on 20-Nov-2024 => monthly only,
      // last Tuesday of the month (Nov-2026: 24th, not a Wednesday weekly).
      final monday = DateTime(2026, 11, 16, 10, 0);
      final exp = OptionChainService.getNearestExpiryDate(monday, OptionIndex.bankNifty);
      expect(exp.weekday, DateTime.tuesday);
      expect(exp, DateTime(2026, 11, 24));

      final contract = OptionChainService.getOptionContract(
        spotPrice: 52150.0,
        isCall: true,
        index: OptionIndex.bankNifty,
      );
      expect(contract.lotSize, 30);
      expect(contract.underlying, 'BANKNIFTY');
      expect(contract.strike, 52200);
      expect(contract.stopLossPoints, inInclusiveRange(25.0, 45.0));
      expect(contract.targetPoints, closeTo(contract.stopLossPoints * 2.0, 0.01));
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

    test('buildChainLadder builds a balanced 5-strike ladder with honest OI provenance', () {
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

      // Modelled ladder carries NO real open interest: OI stays 0 (= unknown)
      // and is explicitly flagged synthetic so no fake wall can be displayed.
      for (final row in ladder) {
        expect(row.oiIsSynthetic, isTrue);
        expect(row.ceOi, 0.0);
        expect(row.peOi, 0.0);
      }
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
        tradingSymbol: 'NIFTY01DEC2624200CE',
        symbolToken: '55667',
        underlying: 'NIFTY',
        strike: 24200,
        optionType: 'CE',
        expiryDate: DateTime(2026, 12, 1),
        expiryString: '01DEC26',
        lotSize: 65,
        estimatedPremium: 100.0,
        stopLossPoints: 15.0,
        targetPoints: 30.0,
      );

      final exec = await TradeSlotManager.attemptOptionExecute(
        contract: contract,
        quantity: 65,
        forceManual: true,
      );
      expect(exec.success, isTrue);

      final trade = TradeSlotManager.activeTrades[0];
      expect(trade.entryPrice, 100.0);
      expect(trade.stopLossPrice, 85.0);

      // Price surges to +1.0R (115.0) -> Auto-Breakeven moves SL to entry
      TradeSlotManager.updateLiveTick('NIFTY01DEC2624200CE', 115.0);
      expect(TradeSlotManager.activeTrades[0].stopLossPrice, greaterThanOrEqualTo(100.0));

      // Price surges to +1.5R (122.5) -> Profit-Lock Trailing moves SL to +0.5R (+7.5 pts = 107.5)
      TradeSlotManager.updateLiveTick('NIFTY01DEC2624200CE', 123.0);
      expect(TradeSlotManager.activeTrades[0].stopLossPrice, greaterThanOrEqualTo(107.4));
    });
  });

  group('Options-phase structural helpers (spread / theta / IV / OI)', () {
    test('validateVerticalSpread accepts a well-structured NIFTY bull call spread', () {
      const spec = OptionSpreadSpec(
        longStrike: 24200,
        shortStrike: 24300,
        isCall: true,
        longPremium: 120.0,
        shortPremium: 80.0,
      );
      final result = OptionChainService.validateVerticalSpread(
        spec: spec,
        index: OptionIndex.nifty50,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 100,
      );

      expect(result.valid, isTrue);
      expect(result.violations, isEmpty);
      expect(result.debit, 40.0);
      expect(result.width, 100.0);
      expect(result.debitPctOfWidth, closeTo(40.0, 1e-9));
      expect(result.maxLoss, 2600.0); // 40 pts × 65
      expect(result.maxProfit, 3900.0); // 60 pts × 65
      expect(result.breakeven, 24240.0); // long strike + debit
    });

    test('validateVerticalSpread rejects too-wide debit and width below minimum', () {
      // Debit 60% of a 100-pt width > 45% cap.
      final richDebit = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 24200,
          shortStrike: 24300,
          isCall: true,
          longPremium: 140.0,
          shortPremium: 80.0,
        ),
        index: OptionIndex.nifty50,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 100,
      );
      expect(richDebit.valid, isFalse);
      expect(richDebit.debitPctOfWidth, closeTo(60.0, 1e-9));
      expect(richDebit.violations.join(' '), contains('Debit 60.0%'));

      // Width 50 pts < 100-pt minimum even at an acceptable 40% debit.
      final narrow = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 24200,
          shortStrike: 24250,
          isCall: true,
          longPremium: 30.0,
          shortPremium: 10.0,
        ),
        index: OptionIndex.nifty50,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 100,
      );
      expect(narrow.valid, isFalse);
      expect(narrow.width, 50.0);
      expect(narrow.violations.join(' '), contains('below the 100-pt minimum'));
    });

    test('validateVerticalSpread rejects credit/inverted legs but prices a bear put correctly', () {
      // Long premium BELOW short premium => net credit, not a debit spread.
      final credit = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 24200,
          shortStrike: 24300,
          isCall: true,
          longPremium: 60.0,
          shortPremium: 100.0,
        ),
        index: OptionIndex.nifty50,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 100,
      );
      expect(credit.valid, isFalse);
      expect(credit.debit, -40.0);
      expect(credit.violations.join(' '), contains('debit'));

      // Call spread with long strike ABOVE short strike is not a bull call spread.
      final inverted = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 24300,
          shortStrike: 24200,
          isCall: true,
          longPremium: 140.0,
          shortPremium: 80.0,
        ),
        index: OptionIndex.nifty50,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 100,
      );
      expect(inverted.valid, isFalse);
      expect(inverted.violations.join(' '), contains('long strike below'));

      // Bear put: long higher strike put / short lower strike put.
      final bearPut = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 24300,
          shortStrike: 24200,
          isCall: false,
          longPremium: 120.0,
          shortPremium: 80.0,
        ),
        index: OptionIndex.nifty50,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 100,
      );
      expect(bearPut.valid, isTrue);
      expect(bearPut.breakeven, 24260.0); // long strike − debit
      expect(bearPut.maxLoss, 2600.0);
      expect(bearPut.maxProfit, 3900.0);
    });

    test('validateVerticalSpread uses BANKNIFTY lot size and 250-pt minimum width', () {
      final result = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 52000,
          shortStrike: 52300,
          isCall: true,
          longPremium: 200.0,
          shortPremium: 120.0,
        ),
        index: OptionIndex.bankNifty,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 250,
      );

      expect(result.valid, isTrue);
      expect(result.debit, 80.0);
      expect(result.debitPctOfWidth, closeTo(26.6666667, 1e-6));
      expect(result.maxLoss, 2400.0); // 80 pts × 30
      expect(result.maxProfit, 6600.0); // 220 pts × 30
      expect(result.breakeven, 52080.0);

      // Same structure but a 200-pt width now fails the BANKNIFTY 250-pt floor.
      final tooNarrow = OptionChainService.validateVerticalSpread(
        spec: const OptionSpreadSpec(
          longStrike: 52000,
          shortStrike: 52200,
          isCall: true,
          longPremium: 200.0,
          shortPremium: 120.0,
        ),
        index: OptionIndex.bankNifty,
        spreadMaxDebitPctOfWidth: 45.0,
        minWidthPoints: 250,
      );
      expect(tooNarrow.valid, isFalse);
      expect(tooNarrow.violations.join(' '), contains('250-pt minimum'));
    });

    test('thetaPerHour converts daily theta to a non-negative session-hour bleed', () {
      const greeks = OptionGreeks(
        delta: 0.50,
        theta: -12.6,
        gamma: 0.002,
        vega: 5.0,
        iv: 13.5,
      );
      final expiry = DateTime(2026, 12, 1); // Tuesday weekly expiry

      // |−12.6| / 6.3 = ₹2.0 per share per session hour.
      expect(
        OptionChainService.thetaPerHour(
          greeks: greeks,
          nowIst: DateTime(2026, 11, 30, 10, 0),
          expiryDate: expiry,
        ),
        closeTo(2.0, 1e-9),
      );

      // A positive-theta (short / credit) leg reports zero bleed, never a credit.
      const shortLeg = OptionGreeks(
        delta: -0.40,
        theta: 5.0,
        gamma: 0.002,
        vega: 5.0,
        iv: 13.5,
      );
      expect(
        OptionChainService.thetaPerHour(
          greeks: shortLeg,
          nowIst: DateTime(2026, 11, 30, 10, 0),
          expiryDate: expiry,
        ),
        0.0,
      );

      // No time value left after the 15:30 IST expiry-day close.
      expect(
        OptionChainService.thetaPerHour(
          greeks: greeks,
          nowIst: DateTime(2026, 12, 1, 15, 31),
          expiryDate: expiry,
        ),
        0.0,
      );
    });

    test('ivGateBlocked gates long premium only and fails open on unknown IVP', () {
      const maxIvp = 70.0;

      expect(
        OptionChainService.ivGateBlocked(
          ivPercentile: 82.0,
          isLong: true,
          ivpMaxForLong: maxIvp,
        ),
        isTrue,
      );
      // At the cap (70) long premium is still allowed.
      expect(
        OptionChainService.ivGateBlocked(
          ivPercentile: 70.0,
          isLong: true,
          ivpMaxForLong: maxIvp,
        ),
        isFalse,
      );
      expect(
        OptionChainService.ivGateBlocked(
          ivPercentile: 55.0,
          isLong: true,
          ivpMaxForLong: maxIvp,
        ),
        isFalse,
      );
      // Short premium profits from IV crush -> not gated here.
      expect(
        OptionChainService.ivGateBlocked(
          ivPercentile: 95.0,
          isLong: false,
          ivpMaxForLong: maxIvp,
        ),
        isFalse,
      );
      // No real IV data (synthetic chain) -> never fabricate a block.
      expect(
        OptionChainService.ivGateBlocked(
          ivPercentile: null,
          isLong: true,
          ivpMaxForLong: maxIvp,
        ),
        isFalse,
      );
    });

    test('oiWallStrike picks the highest-OI wall per side and is null without OI', () {
      OptionChainStrike row(int strike, {double ceOi = 0.0, double peOi = 0.0}) {
        return OptionChainStrike(
          strike: strike,
          cePremium: 100.0,
          ceDelta: 0.50,
          pePremium: 100.0,
          peDelta: -0.50,
          isAtm: false,
          ceSymbol: 'NIFTY01DEC26${strike}CE',
          peSymbol: 'NIFTY01DEC26${strike}PE',
          ceOi: ceOi,
          peOi: peOi,
          oiIsSynthetic: false,
        );
      }

      final ladder = <OptionChainStrike>[
        row(24100, ceOi: 500, peOi: 1200),
        row(24150, ceOi: 800, peOi: 400),
        row(24200, ceOi: 200, peOi: 900),
        row(24250, ceOi: 2500, peOi: 300),
        row(24300, ceOi: 1000, peOi: 200),
      ];
      const spot = 24200.0;

      // CE resistance above spot (target) -> 24,250 with 2,500 OI.
      expect(
        OptionChainService.oiWallStrike(
          ladder: ladder,
          isCall: true,
          spot: spot,
          above: true,
        ),
        24250.0,
      );
      // CE wall below spot (stop) -> 24,150 with 800 OI.
      expect(
        OptionChainService.oiWallStrike(
          ladder: ladder,
          isCall: true,
          spot: spot,
          above: false,
        ),
        24150.0,
      );
      // PE support below spot -> 24,100 with 1,200 OI.
      expect(
        OptionChainService.oiWallStrike(
          ladder: ladder,
          isCall: false,
          spot: spot,
          above: false,
        ),
        24100.0,
      );
      // PE resistance above spot -> 24,250 with 300 OI.
      expect(
        OptionChainService.oiWallStrike(
          ladder: ladder,
          isCall: false,
          spot: spot,
          above: true,
        ),
        24250.0,
      );
      // No strike above the top of the ladder -> no wall.
      expect(
        OptionChainService.oiWallStrike(
          ladder: ladder,
          isCall: true,
          spot: 24350.0,
          above: true,
        ),
        isNull,
      );

      // All-zero OI means "unknown" -> null, never a fabricated wall.
      final zeroOi = <OptionChainStrike>[row(24200), row(24250)];
      expect(
        OptionChainService.oiWallStrike(
          ladder: zeroOi,
          isCall: true,
          spot: spot,
          above: true,
        ),
        isNull,
      );
      expect(
        OptionChainService.oiWallStrike(
          ladder: zeroOi,
          isCall: false,
          spot: spot,
          above: false,
        ),
        isNull,
      );

      // The locally-modelled synthetic ladder carries zero OI as well.
      final synthetic = OptionChainService.buildChainLadder(
        spotPrice: spot,
        expiryDate: DateTime(2026, 12, 1),
      );
      expect(
        OptionChainService.oiWallStrike(
          ladder: synthetic,
          isCall: true,
          spot: spot,
          above: true,
        ),
        isNull,
      );
    });
  });
}
