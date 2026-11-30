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
      // STT on sell: 27078 * 0.00025 = ~6.77
      expect(res.stt, closeTo(6.77, 0.05));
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
}
