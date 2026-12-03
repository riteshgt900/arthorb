import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/services/brokerage_calculator.dart';

void main() {
  group('Indian Intraday Equity Brokerage & Charges Tests', () {
    test('Calculates exact charges for Reliance MIS intraday trade', () {
      // Buy 20 shares @ 1347.10, Sell @ 1353.90
      final res = BrokerageCalculator.calculate(
        buyPrice: 1347.10,
        sellPrice: 1353.90,
        quantity: 20,
      );

      // Buy turnover: 26,942.00
      expect(res.buyTurnover, closeTo(26942.00, 0.01));
      // Sell turnover: 27,078.00
      expect(res.sellTurnover, closeTo(27078.00, 0.01));
      // Brokerage: 20 + 20 = 40 flat
      expect(res.brokerage, 40.0);
      // STT on sell: 27078 * 0.00025 = ~6.77 (0.025% equity intraday, unchanged)
      expect(res.stt, closeTo(27078.00 * 0.00025, 1e-9));
      expect(res.stt, closeTo(6.77, 0.05));
      // NSE cash exchange charge stays at 0.00297% of total turnover
      expect(res.exchangeCharges, closeTo(54020.00 * 0.0000297, 1e-9));
      // Gross Profit: (1353.90 - 1347.10) * 20 = 136.00
      expect(res.grossPnl, closeTo(136.00, 0.01));
      // Total charges: approx 56.70
      expect(res.totalCharges, greaterThan(50.0));
      expect(res.totalCharges, lessThan(65.0));
      // Net Profit: Gross (136.00) - TotalCharges (~56.70) = ~79.30
      expect(res.netPnl, closeTo(res.grossPnl - res.totalCharges, 0.01));
      expect(res.netPnl, greaterThan(70.0));
    });

    test('Zero quantity returns zero charges', () {
      final res = BrokerageCalculator.calculate(
        buyPrice: 1000.0,
        sellPrice: 1010.0,
        quantity: 0,
      );
      expect(res.totalCharges, 0.0);
      expect(res.netPnl, 0.0);
    });
  });

  group('NFO Index Options Charges (Dec-2026 rates)', () {
    test('NIFTY 1 lot (65) round trip applies 0.15% STT and 0.03553% NSE txn', () {
      // Buy ₹120, sell ₹150, 1 NIFTY lot = 65 shares.
      final res = BrokerageCalculator.calculateOptionCharges(
        buyPrice: 120.0,
        sellPrice: 150.0,
        quantity: 65,
      );

      expect(res.buyTurnover, 7800.0);
      expect(res.sellTurnover, 9750.0);
      expect(res.totalTurnover, 17550.0);

      // Flat ₹20/order brokerage.
      expect(res.brokerage, 40.0);

      // STT (w.e.f. 1-Apr-2026): 0.15% of sell premium turnover.
      expect(res.stt, closeTo(9750.0 * 0.0015, 1e-9));
      expect(res.stt, closeTo(14.625, 1e-9));

      // NSE F&O options txn (w.e.f. 1-Mar-2026): 0.03553% of total turnover.
      expect(res.exchangeCharges, closeTo(17550.0 * 0.0003553, 1e-9));
      expect(res.exchangeCharges, closeTo(6.235515, 1e-9));

      // SEBI ₹10/crore; stamp duty 0.003% on buy leg.
      expect(res.sebiCharges, closeTo(0.01755, 1e-9));
      expect(res.stampDuty, closeTo(0.234, 1e-9));

      // GST 18% on (brokerage + exchange + SEBI).
      expect(
        res.gst,
        closeTo((40.0 + 6.235515 + 0.01755) * 0.18, 1e-9),
      );

      // Round-trip total: 40 + 14.625 + 6.235515 + 8.3255517 + 0.01755 + 0.234.
      expect(res.totalCharges, closeTo(69.4376167, 1e-6));

      // Gross: (150 − 120) × 65 = ₹1,950; net after all charges.
      expect(res.grossPnl, 1950.0);
      expect(res.netPnl, closeTo(1880.5623833, 1e-5));
    });

    test('BANKNIFTY 1 lot (30) round trip uses the same new NFO rates', () {
      // Buy ₹200, sell ₹250, 1 BANKNIFTY lot = 30 shares.
      final res = BrokerageCalculator.calculateOptionCharges(
        buyPrice: 200.0,
        sellPrice: 250.0,
        quantity: 30,
      );

      expect(res.buyTurnover, 6000.0);
      expect(res.sellTurnover, 7500.0);
      expect(res.totalTurnover, 13500.0);

      expect(res.brokerage, 40.0);
      // STT: 7,500 × 0.0015 = ₹11.25
      expect(res.stt, closeTo(11.25, 1e-9));
      // NSE txn: 13,500 × 0.0003553 = ₹4.79655
      expect(res.exchangeCharges, closeTo(4.79655, 1e-9));
      // GST: (40 + 4.79655 + 0.0135) × 0.18 = ₹8.065809
      expect(res.gst, closeTo(8.065809, 1e-6));
      // Total: 40 + 11.25 + 4.79655 + 8.065809 + 0.0135 + 0.18 = ₹64.305859
      expect(res.totalCharges, closeTo(64.305859, 1e-6));

      expect(res.grossPnl, 1500.0);
      expect(res.netPnl, closeTo(1435.694141, 1e-5));
    });

    test('calculateForSegment routes NFO options through the new option charge table', () {
      final nfo = BrokerageCalculator.calculateForSegment(
        segment: 'nfo', // case-insensitive routing
        buyPrice: 120.0,
        sellPrice: 150.0,
        quantity: 65,
      );
      expect(nfo.brokerage, 40.0);
      expect(nfo.stt, closeTo(14.625, 1e-9));

      final equity = BrokerageCalculator.calculateForSegment(
        segment: 'NSE',
        buyPrice: 120.0,
        sellPrice: 150.0,
        quantity: 65,
      );
      // Equity intraday: 0.025% sell-side STT, not the 0.15% options rate.
      expect(equity.stt, closeTo(150.0 * 65 * 0.00025, 1e-9));
      expect(equity.stt, closeTo(2.4375, 1e-9));
    });
  });
}
