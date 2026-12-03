import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/models/active_trade.dart';
import 'package:day_trader_mobile/models/enhancement_config.dart';
import 'package:day_trader_mobile/services/analytics_service.dart';

/// Builds a settled trade with a fixed ₹50 risk basis by default:
/// entry ₹100, stop ₹95, quantity 10 => 1R == ₹50. [r] is the net R outcome.
ActiveTrade _closedTrade({
  double r = 0.0,
  String status = 'COMPLETE',
  String timestamp = '2026-12-01 09:30:00',
  int quantity = 10,
  double entryPrice = 100.0,
  double stopLossPrice = 95.0,
  double charges = 5.0,
  double mfeR = 0.0,
  double maeR = 0.0,
  bool isSimulation = true,
  double? realizedPnl,
}) {
  final double stopDistance = (entryPrice - stopLossPrice).abs();
  final double riskAmount = stopDistance * quantity;
  final double netPnl = realizedPnl ?? r * riskAmount;
  return ActiveTrade(
    orderId: 'T_${timestamp}_$r',
    uniqueOrderId: 'U_${timestamp}_$r',
    ticker: 'RELIANCE.NS',
    tradingSymbol: 'RELIANCE-EQ',
    symbolToken: '2885',
    action: 'BUY',
    quantity: quantity,
    entryPrice: entryPrice,
    stopLossPrice: stopLossPrice,
    targetPrice: entryPrice + stopDistance * 2,
    trailingJump: 0.5,
    status: status,
    timestamp: timestamp,
    isSimulation: isSimulation,
    realizedPnl: netPnl,
    grossPnl: netPnl + charges,
    estimatedCharges: charges,
    mfeR: mfeR,
    maeR: maeR,
  );
}

/// 4 clean winners (R: +2, +1, +3, +1.5) then 4 clean losers (R: −1, −0.5, −1,
/// −1.5) in chronological order. 1R == ₹50.
List<ActiveTrade> _winnersThenLosersLedger() => <ActiveTrade>[
      _closedTrade(r: 2.0, timestamp: '2026-12-01 09:30:00'),
      _closedTrade(r: 1.0, timestamp: '2026-12-01 10:00:00'),
      _closedTrade(r: 3.0, timestamp: '2026-12-01 11:00:00'),
      _closedTrade(r: 1.5, timestamp: '2026-12-01 12:00:00'),
      _closedTrade(r: -1.0, timestamp: '2026-12-01 13:00:00'),
      _closedTrade(r: -0.5, timestamp: '2026-12-01 13:30:00'),
      _closedTrade(r: -1.0, timestamp: '2026-12-01 14:00:00'),
      _closedTrade(r: -1.5, timestamp: '2026-12-01 14:30:00'),
    ];

/// Hand-built stats for gate/Kelly tests where the metric values themselves are
/// the input under test (not the ledger aggregation).
TradeStats _stats({
  int totalTrades = 100,
  int wins = 60,
  int losses = 40,
  int breakEvens = 0,
  double winRate = 0.6,
  double avgWinR = 2.0,
  double avgLossR = -1.0,
  double payoffRatio = 2.0,
  double expectancyR = 0.5,
  double profitFactor = 2.0,
  double maxDrawdownR = 2.0,
}) {
  return TradeStats(
    totalTrades: totalTrades,
    wins: wins,
    losses: losses,
    breakEvens: breakEvens,
    netPnl: 1000.0,
    grossPnl: 1100.0,
    charges: 100.0,
    winRate: winRate,
    avgWinR: avgWinR,
    avgLossR: avgLossR,
    payoffRatio: payoffRatio,
    expectancyR: expectancyR,
    profitFactor: profitFactor,
    maxDrawdownInr: 500.0,
    maxDrawdownR: maxDrawdownR,
    recoveryFactor: 2.0,
    costRatio: 0.1,
    longestLossStreak: 3,
    currentLossStreak: 0,
    avgMfeR: 1.5,
    avgMaeR: 0.8,
    mfeCapturePct: 0.6,
    rMultiples: const <double>[],
    sharpe: 1.0,
    sortino: 1.5,
  );
}

void main() {
  group('R-multiples', () {
    test('rMultiple uses |entry - stop| * quantity as the risk denominator', () {
      final ActiveTrade trade = _closedTrade(r: 2.0);
      expect(AnalyticsService.rMultiple(trade), closeTo(2.0, 1e-12));

      // Degenerate stop distance -> no defensible R => 0, never Infinity.
      final ActiveTrade zeroStop =
          _closedTrade(r: 2.0, stopLossPrice: 100.0);
      expect(AnalyticsService.rMultiple(zeroStop), 0.0);

      final ActiveTrade noQuantity = _closedTrade(r: 2.0, quantity: 0);
      expect(AnalyticsService.rMultiple(noQuantity), 0.0);

      final ActiveTrade notFinite =
          _closedTrade(r: 2.0, realizedPnl: double.nan);
      expect(AnalyticsService.rMultiple(notFinite), 0.0);
    });

    test('known 4-winner / 4-loser ledger yields exact expectancy and PF', () {
      final TradeStats stats =
          AnalyticsService.compute(_winnersThenLosersLedger());

      expect(stats.totalTrades, 8);
      expect(stats.wins, 4);
      expect(stats.losses, 4);
      expect(stats.breakEvens, 0);
      expect(stats.winRate, closeTo(0.5, 1e-12));
      expect(stats.winRatePct, closeTo(50.0, 1e-12));
      expect(stats.expectancyR, closeTo(0.4375, 1e-12));
      expect(stats.avgWinR, closeTo(1.875, 1e-12));
      expect(stats.avgLossR, closeTo(-1.0, 1e-12));
      expect(stats.payoffRatio, closeTo(1.875, 1e-12));
      expect(stats.profitFactor, closeTo(1.875, 1e-12));
      expect(stats.netPnl, closeTo(175.0, 1e-9));
      expect(stats.grossPnl, closeTo(215.0, 1e-9));
      expect(stats.charges, closeTo(40.0, 1e-9));
      expect(stats.costRatio, closeTo(40.0 / 215.0, 1e-12));
      expect(stats.rMultiples.length, 8);
      expect(stats.sharpe, 0.0);
      expect(stats.sortino, 0.0);
    });

    test('profit factor and payoff are 0 (never Infinity) without losses', () {
      final TradeStats stats = AnalyticsService.compute(<ActiveTrade>[
        _closedTrade(r: 1.0),
        _closedTrade(r: 2.0),
      ]);
      expect(stats.profitFactor, 0.0);
      expect(stats.payoffRatio, 0.0);
      expect(stats.avgLossR, 0.0);
    });

    test('break-even trades are counted separately from wins and losses', () {
      final TradeStats stats = AnalyticsService.compute(<ActiveTrade>[
        _closedTrade(r: 1.0),
        _closedTrade(r: 0.0),
        _closedTrade(r: -1.0),
      ]);
      expect(stats.wins, 1);
      expect(stats.losses, 1);
      expect(stats.breakEvens, 1);
      expect(stats.winRate, closeTo(1.0 / 3.0, 1e-12));
      expect(stats.expectancyR, closeTo(0.0, 1e-12));
    });
  });

  group('Drawdown and streaks', () {
    test('drawdown follows timestamp order even when input order is shuffled', () {
      // Cherry-picked so input order would understate the drawdown:
      // listed order: -1R, +2R, -1R. Chronological: +2R, -1R, -1R.
      final TradeStats stats = AnalyticsService.compute(<ActiveTrade>[
        _closedTrade(r: -1.0, timestamp: '2026-12-01 13:00:00'),
        _closedTrade(r: 2.0, timestamp: '2026-12-01 10:00:00'),
        _closedTrade(r: -1.0, timestamp: '2026-12-01 12:00:00'),
      ]);
      expect(stats.maxDrawdownInr, closeTo(100.0, 1e-9));
      expect(stats.maxDrawdownR, closeTo(2.0, 1e-12));
    });

    test('known ledger drawdown and recovery factor', () {
      final TradeStats stats =
          AnalyticsService.compute(_winnersThenLosersLedger());
      // Equity peaks at +375 (7.5R) and troughs at +175 (3.5R).
      expect(stats.maxDrawdownInr, closeTo(200.0, 1e-9));
      expect(stats.maxDrawdownR, closeTo(4.0, 1e-12));
      expect(stats.recoveryFactor, closeTo(0.875, 1e-12));
    });

    test('falls back to input order when a timestamp cannot be parsed', () {
      final TradeStats stats = AnalyticsService.compute(<ActiveTrade>[
        _closedTrade(r: 1.0, timestamp: 'not-a-date'),
        _closedTrade(r: -1.0, timestamp: 'not-a-date'),
        _closedTrade(r: -1.0, timestamp: 'not-a-date'),
      ]);
      // Input order (+1R, -1R, -1R) => peak 1R, trough -1R => 2R drawdown.
      expect(stats.maxDrawdownR, closeTo(2.0, 1e-12));
    });

    test('tracks longest and current loss streaks in chronological order', () {
      const List<double> outcomes = <double>[1.0, -1.0, -1.0, -1.0, 0.5, -1.0, -1.0];
      final List<ActiveTrade> trades = <ActiveTrade>[
        for (int i = 0; i < outcomes.length; i++)
          _closedTrade(
            r: outcomes[i],
            timestamp:
                '2026-12-01 09:${(30 + i).toString().padLeft(2, '0')}:00',
          ),
      ];
      final TradeStats stats = AnalyticsService.compute(trades);
      expect(stats.longestLossStreak, 3);
      expect(stats.currentLossStreak, 2);
    });
  });

  group('MFE / MAE', () {
    test('aggregates excursions and captures MFE for winners only', () {
      final TradeStats stats = AnalyticsService.compute(<ActiveTrade>[
        _closedTrade(r: 1.0, mfeR: 2.0, maeR: 0.5),
        _closedTrade(r: 2.0, mfeR: 2.0, maeR: 0.3),
        _closedTrade(r: -1.0, mfeR: 1.0, maeR: 1.2),
      ]);
      expect(stats.avgMfeR, closeTo(5.0 / 3.0, 1e-12));
      expect(stats.avgMaeR, closeTo(2.0 / 3.0, 1e-12));
      // Winners: (1R / 2R + 2R / 2R) / 2 == 0.75.
      expect(stats.mfeCapturePct, closeTo(0.75, 1e-12));
    });

    test('clamps runaway MFE capture at 1.5 (150%)', () {
      final TradeStats stats = AnalyticsService.compute(<ActiveTrade>[
        _closedTrade(r: 10.0, mfeR: 1.0),
        _closedTrade(r: 0.5, mfeR: 1.0),
        // No MFE data on this winner -> excluded from excursion/capture means.
        _closedTrade(r: 1.0),
      ]);
      expect(stats.avgMfeR, closeTo(1.0, 1e-12));
      // ((10/1 clamped to 1.5) + (0.5/1)) / 2 == 1.0.
      expect(stats.mfeCapturePct, closeTo(1.0, 1e-12));
    });
  });

  group('Empty and malformed ledger', () {
    test('empty ledger returns the shared TradeStats.empty instance', () {
      final TradeStats stats = AnalyticsService.compute(const <ActiveTrade>[]);
      expect(stats, same(TradeStats.empty));
      expect(stats.isEmpty, isTrue);
      expect(stats.totalTrades, 0);
      expect(stats.rMultiples, isEmpty);
      expect(stats.winRate, 0.0);
      expect(stats.profitFactor, 0.0);
      expect(stats.sharpe, 0.0);
      expect(stats.sortino, 0.0);
      expect(stats.toJson()['rMultiples'], isEmpty);
      expect(TradeStats.empty.isEmpty, isTrue);
    });

    test('open trades and malformed rows are skipped defensively', () {
      final ActiveTrade active = _closedTrade(r: 5.0, status: 'OPEN');
      final ActiveTrade pending = _closedTrade(r: 5.0, status: 'PENDING');
      final ActiveTrade zeroQuantity = _closedTrade(r: 1.0, quantity: 0);
      final ActiveTrade nonFinitePnl =
          _closedTrade(r: 1.0, realizedPnl: double.nan);
      final ActiveTrade filled = _closedTrade(r: 1.0, status: 'TARGET');

      final List<ActiveTrade> closed = AnalyticsService.closedOnly(
        <ActiveTrade>[active, pending, zeroQuantity, nonFinitePnl, filled],
      );
      expect(closed, <ActiveTrade>[filled]);

      final TradeStats stats = AnalyticsService.compute(
        <ActiveTrade>[active, pending, zeroQuantity, nonFinitePnl, filled],
      );
      expect(stats.totalTrades, 1);
      expect(stats.wins, 1);
      expect(stats.netPnl, closeTo(50.0, 1e-9));
    });
  });

  group('Sharpe / Sortino', () {
    test('stays 0 until at least 10 distinct trading days exist', () {
      final List<ActiveTrade> trades = <ActiveTrade>[
        for (int day = 1; day <= 5; day++)
          _closedTrade(
            r: 1.0,
            timestamp: '2026-11-0$day 10:00:00',
          ),
      ];
      final TradeStats stats = AnalyticsService.compute(trades);
      expect(stats.totalTrades, 5);
      expect(stats.sharpe, 0.0);
      expect(stats.sortino, 0.0);
    });

    test('annualises daily Sharpe/Sortino from daily net P&L', () {
      // 11 days at +₹50 and one day at -₹100.
      final List<ActiveTrade> trades = <ActiveTrade>[
        for (int day = 1; day <= 11; day++)
          _closedTrade(
            r: 1.0,
            timestamp: '2026-11-${day.toString().padLeft(2, '0')} 10:00:00',
          ),
        _closedTrade(r: -2.0, timestamp: '2026-11-12 10:00:00'),
      ];
      final TradeStats stats = AnalyticsService.compute(trades);
      expect(stats.sharpe, closeTo(13.74772708486752, 1e-6));
      expect(stats.sortino, closeTo(20.62159062730128, 1e-6));
      expect(stats.sharpe.isFinite, isTrue);
      expect(stats.sortino.isFinite, isTrue);
    });

    test('stays 0 when daily P&L has zero variance', () {
      final List<ActiveTrade> trades = <ActiveTrade>[
        for (int day = 1; day <= 12; day++)
          _closedTrade(
            r: 1.0,
            timestamp: '2026-11-${day.toString().padLeft(2, '0')} 10:00:00',
          ),
      ];
      final TradeStats stats = AnalyticsService.compute(trades);
      expect(stats.sharpe, 0.0);
      expect(stats.sortino, 0.0);
    });
  });

  group('Forward-test gate', () {
    test('disabled gate is a no-op', () {
      const EnhancementConfig disabled =
          EnhancementConfig(enableExpectancyGate: false);
      expect(
        AnalyticsService.passesForwardTestGate(
          TradeStats.empty,
          disabled,
          paperTradeCount: 0,
        ),
        isTrue,
      );
      expect(
        AnalyticsService.passesForwardTestGate(
          _stats(expectancyR: -1.0, profitFactor: 0.1, maxDrawdownR: 99.0),
          disabled,
          paperTradeCount: 0,
        ),
        isTrue,
      );
    });

    test('pass/fail matrix for paper size, expectancy, PF and drawdown proxy', () {
      const EnhancementConfig gate = EnhancementConfig(
        enableExpectancyGate: true,
        minExpectancyR: 0.15,
        minProfitFactor: 1.3,
        maxDrawdownPct: 10.0,
        minPaperTradesForLive: 100,
      );
      final TradeStats good = _stats();

      expect(
        AnalyticsService.passesForwardTestGate(
          good,
          gate,
          paperTradeCount: 100,
        ),
        isTrue,
      );
      // Too few paper trades.
      expect(
        AnalyticsService.passesForwardTestGate(
          good,
          gate,
          paperTradeCount: 99,
        ),
        isFalse,
      );
      // No closed records at all.
      final TradeStats none = _stats(
        totalTrades: 0,
        wins: 0,
        losses: 0,
        breakEvens: 0,
        expectancyR: 0.0,
        profitFactor: 0.0,
        maxDrawdownR: 0.0,
      );
      expect(
        AnalyticsService.passesForwardTestGate(
          none,
          gate,
          paperTradeCount: 100,
        ),
        isFalse,
      );
      // Expectancy below threshold.
      expect(
        AnalyticsService.passesForwardTestGate(
          _stats(expectancyR: 0.10),
          gate,
          paperTradeCount: 100,
        ),
        isFalse,
      );
      // Profit factor below threshold.
      expect(
        AnalyticsService.passesForwardTestGate(
          _stats(profitFactor: 1.29),
          gate,
          paperTradeCount: 100,
        ),
        isFalse,
      );
      // Drawdown proxy breach: 10% cap => 5R tolerance, 5.01R breaches.
      expect(
        AnalyticsService.passesForwardTestGate(
          _stats(maxDrawdownR: 5.01),
          gate,
          paperTradeCount: 100,
        ),
        isFalse,
      );
      // Exact boundaries are inclusive.
      final TradeStats boundary = _stats(
        expectancyR: 0.15,
        profitFactor: 1.3,
        maxDrawdownR: 5.0,
      );
      expect(
        AnalyticsService.passesForwardTestGate(
          boundary,
          gate,
          paperTradeCount: 100,
        ),
        isTrue,
      );
      // Non-finite stats never sneak a pass.
      expect(
        AnalyticsService.passesForwardTestGate(
          _stats(expectancyR: double.nan),
          gate,
          paperTradeCount: 100,
        ),
        isFalse,
      );
    });
  });

  group('Kelly-capped sizing', () {
    test('is fractionally scaled and hard-capped at risk-per-trade', () {
      final TradeStats stats = _stats(winRate: 0.6, payoffRatio: 2.0);
      // Full Kelly = (0.6*2 - 0.4)/2 = 0.4; quarter Kelly = 0.1; the 0.5%
      // per-trade hard cap wins.
      const EnhancementConfig tight = EnhancementConfig(
        enableKellyCap: true,
        kellyFraction: 0.25,
        riskPerTradePct: 0.5,
      );
      final double tightFraction =
          AnalyticsService.cappedKellyFraction(stats, tight);
      expect(tightFraction, closeTo(0.005, 1e-12));
      expect(tightFraction, lessThanOrEqualTo(0.5 / 100.0));

      // Larger hard cap lets the quarter-Kelly number through.
      const EnhancementConfig loose = EnhancementConfig(
        enableKellyCap: true,
        kellyFraction: 0.25,
        riskPerTradePct: 2.0,
      );
      expect(
        AnalyticsService.cappedKellyFraction(stats, loose),
        closeTo(0.02, 1e-12),
      );

      // Tenth Kelly with a generous hard cap is not clipped.
      const EnhancementConfig tenth = EnhancementConfig(
        enableKellyCap: true,
        kellyFraction: 0.1,
        riskPerTradePct: 10.0,
      );
      expect(
        AnalyticsService.cappedKellyFraction(stats, tenth),
        closeTo(0.04, 1e-12),
      );
    });

    test('never exceeds the risk-per-trade hard cap for any edge', () {
      final TradeStats hotStreak = _stats(winRate: 0.9, payoffRatio: 5.0);
      const List<double> riskCaps = <double>[0.25, 0.5, 1.0, 2.0];
      for (final double riskPct in riskCaps) {
        final EnhancementConfig config = EnhancementConfig(
          enableKellyCap: true,
          kellyFraction: 1.0,
          riskPerTradePct: riskPct,
        );
        final double fraction =
            AnalyticsService.cappedKellyFraction(hotStreak, config);
        expect(fraction, greaterThanOrEqualTo(0.0));
        expect(fraction, lessThanOrEqualTo(riskPct / 100.0 + 1e-12));
      }
    });

    test('returns 0 when the edge is not computable or non-positive', () {
      const EnhancementConfig config = EnhancementConfig(
        enableKellyCap: true,
        kellyFraction: 0.25,
        riskPerTradePct: 1.0,
      );
      expect(
        AnalyticsService.cappedKellyFraction(TradeStats.empty, config),
        0.0,
      );
      // Negative expectancy: full Kelly = (0.2*1 - 0.8)/1 = -0.6.
      expect(
        AnalyticsService.cappedKellyFraction(
          _stats(winRate: 0.2, payoffRatio: 1.0),
          config,
        ),
        0.0,
      );
      // No loss data => payoff ratio undefined => no Kelly.
      expect(
        AnalyticsService.cappedKellyFraction(
          _stats(winRate: 1.0, avgLossR: 0.0, payoffRatio: 0.0),
          config,
        ),
        0.0,
      );
      // Zero hard cap => nothing can be sized.
      expect(
        AnalyticsService.cappedKellyFraction(
          _stats(),
          const EnhancementConfig(
            enableKellyCap: true,
            kellyFraction: 0.25,
            riskPerTradePct: 0.0,
          ),
        ),
        0.0,
      );
    });
  });

  group('CSV summary row', () {
    test('summaryRow exposes the stable export keys and values', () {
      final TradeStats stats =
          AnalyticsService.compute(_winnersThenLosersLedger());
      final Map<String, dynamic> row = AnalyticsService.summaryRow(stats);

      expect(
        row.keys.toSet(),
        const <String>{
          'total',
          'wins',
          'losses',
          'winRate',
          'expectancyR',
          'profitFactor',
          'netPnl',
          'maxDrawdownInr',
          'avgMfeR',
          'avgMaeR',
          'mfeCapturePct',
          'costRatio',
        },
      );
      expect(row['total'], 8);
      expect(row['wins'], 4);
      expect(row['losses'], 4);
      expect(row['winRate'], closeTo(0.5, 1e-12));
      expect(row['expectancyR'], closeTo(0.4375, 1e-12));
      expect(row['profitFactor'], closeTo(1.875, 1e-12));
      expect(row['netPnl'], closeTo(175.0, 1e-9));
      expect(row['maxDrawdownInr'], closeTo(200.0, 1e-9));
      expect(row['avgMfeR'], 0.0);
      expect(row['avgMaeR'], 0.0);
      expect(row['mfeCapturePct'], 0.0);
      expect(row['costRatio'], closeTo(40.0 / 215.0, 1e-12));
    });

    test('toJson snapshot only contains finite numbers', () {
      final TradeStats stats =
          AnalyticsService.compute(_winnersThenLosersLedger());
      for (final dynamic value in stats.toJson().values) {
        if (value is num) {
          expect(value.isFinite, isTrue);
        }
      }
      expect(stats.toJson()['rMultiples'], hasLength(8));
    });
  });
}
