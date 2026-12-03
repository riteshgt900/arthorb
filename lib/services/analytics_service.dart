import 'dart:math' as math;

import '../models/active_trade.dart';
import '../models/enhancement_config.dart';

/// Immutable, JSON-serialisable snapshot of closed-trade performance.
///
/// Unit conventions (the ledger UI relies on these):
/// * ₹ fields are net/gross realised INR aggregated over closed trades.
/// * [winRate] is a **fraction** in `[0, 1]` (`0.5` == 50%). Multiply by 100 to
///   display as a percentage.
/// * R fields ([expectancyR], [avgWinR], [avgLossR], [payoffRatio],
///   [maxDrawdownR]) are R-multiples (`1.0` == one unit of initial risk).
/// * [mfeCapturePct] is a **fraction** in `[0, 1.5]` (`1.0` == 100% of MFE).
/// * [avgMaeR] is the mean adverse-excursion **magnitude** (always >= 0).
/// * [sharpe] / [sortino] are dimensionless, annualised (`sqrt(252)`) ratios
///   computed from daily net P&L in ₹ (not percentage returns); they are `0`
///   until at least 10 distinct trading days exist.
/// * Undefined ratios are `0.0`, never `Infinity`/`NaN`.
class TradeStats {
  final int totalTrades;
  final int wins;
  final int losses;
  final int breakEvens;

  final double netPnl;
  final double grossPnl;
  final double charges;

  final double winRate;
  final double avgWinR;
  final double avgLossR;
  final double payoffRatio;
  final double expectancyR;
  final double profitFactor;

  final double maxDrawdownInr;
  final double maxDrawdownR;
  final double recoveryFactor;
  final double costRatio;

  final int longestLossStreak;
  final int currentLossStreak;

  final double avgMfeR;
  final double avgMaeR;
  final double mfeCapturePct;

  final List<double> rMultiples;

  final double sharpe;
  final double sortino;

  const TradeStats({
    required this.totalTrades,
    required this.wins,
    required this.losses,
    required this.breakEvens,
    required this.netPnl,
    required this.grossPnl,
    required this.charges,
    required this.winRate,
    required this.avgWinR,
    required this.avgLossR,
    required this.payoffRatio,
    required this.expectancyR,
    required this.profitFactor,
    required this.maxDrawdownInr,
    required this.maxDrawdownR,
    required this.recoveryFactor,
    required this.costRatio,
    required this.longestLossStreak,
    required this.currentLossStreak,
    required this.avgMfeR,
    required this.avgMaeR,
    required this.mfeCapturePct,
    required this.rMultiples,
    required this.sharpe,
    required this.sortino,
  });

  /// Zero-valued snapshot used when no closed trades exist.
  static const TradeStats empty = TradeStats(
    totalTrades: 0,
    wins: 0,
    losses: 0,
    breakEvens: 0,
    netPnl: 0.0,
    grossPnl: 0.0,
    charges: 0.0,
    winRate: 0.0,
    avgWinR: 0.0,
    avgLossR: 0.0,
    payoffRatio: 0.0,
    expectancyR: 0.0,
    profitFactor: 0.0,
    maxDrawdownInr: 0.0,
    maxDrawdownR: 0.0,
    recoveryFactor: 0.0,
    costRatio: 0.0,
    longestLossStreak: 0,
    currentLossStreak: 0,
    avgMfeR: 0.0,
    avgMaeR: 0.0,
    mfeCapturePct: 0.0,
    rMultiples: <double>[],
    sharpe: 0.0,
    sortino: 0.0,
  );

  bool get isEmpty => totalTrades == 0;

  /// [winRate] expressed as a percentage (`0.5` => `50.0`) for display/CSV.
  double get winRatePct => winRate * 100.0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'totalTrades': totalTrades,
        'wins': wins,
        'losses': losses,
        'breakEvens': breakEvens,
        'netPnl': netPnl,
        'grossPnl': grossPnl,
        'charges': charges,
        'winRate': winRate,
        'avgWinR': avgWinR,
        'avgLossR': avgLossR,
        'payoffRatio': payoffRatio,
        'expectancyR': expectancyR,
        'profitFactor': profitFactor,
        'maxDrawdownInr': maxDrawdownInr,
        'maxDrawdownR': maxDrawdownR,
        'recoveryFactor': recoveryFactor,
        'costRatio': costRatio,
        'longestLossStreak': longestLossStreak,
        'currentLossStreak': currentLossStreak,
        'avgMfeR': avgMfeR,
        'avgMaeR': avgMaeR,
        'mfeCapturePct': mfeCapturePct,
        'rMultiples': List<double>.from(rMultiples),
        'sharpe': sharpe,
        'sortino': sortino,
      };
}

/// Pure, stateless trading-performance analytics over the app's trade ledger.
///
/// Everything here is deterministic and side-effect free, which keeps it
/// trivially unit-testable (see `test/analytics_test.dart`) and safe to call
/// from the ledger UI or the auto-trade gate on every rebuild.
class AnalyticsService {
  /// R denominator floor: protects against absurd R values when a ledger row
  /// has an (almost) zero stop distance.
  static const double _minimumRiskAmount = 0.05;

  /// MFE capture is capped at 1.5R so one runaway winner cannot hide a system
  /// that routinely gives back its excursion.
  static const double _mfeCaptureCap = 1.5;

  /// Annualisation factor used by [TradeStats.sharpe] / [TradeStats.sortino].
  static const double _tradingDaysPerYear = 252.0;

  /// Below this many distinct trading days a daily Sharpe/Sortino is noise, so
  /// the service reports `0.0` instead of a statistically meaningless number.
  static const int _minDaysForRiskRatios = 10;

  static double _finite(double value, [double fallback = 0.0]) =>
      value.isFinite ? value : fallback;

  /// Initial risk in ₹ = |entry − stop| × quantity.
  static double _riskAmount(ActiveTrade trade) {
    final double risk =
        (trade.entryPrice - trade.stopLossPrice).abs() * trade.quantity;
    return _finite(risk);
  }

  /// Net R-multiple of a single trade: `realizedPnl / riskAmount`.
  ///
  /// The denominator is the initial ₹ risk (`|entry − stop| × quantity`),
  /// floored at ₹0.05 to keep malformed near-zero-stop rows finite. When there
  /// is no defensible risk basis (quantity <= 0, degenerate stop, non-finite
  /// inputs) this returns `0.0` rather than Infinity: a charges-relative
  /// pseudo-R would silently mix units, so no fallback is used.
  static double rMultiple(ActiveTrade trade) {
    if (trade.quantity <= 0) return 0.0;
    final double riskAmount = _riskAmount(trade);
    if (riskAmount <= 0.0) return 0.0;
    final double denominator =
        riskAmount < _minimumRiskAmount ? _minimumRiskAmount : riskAmount;
    return _finite(trade.realizedPnl / denominator);
  }

  /// Closed trades worth analysing.
  ///
  /// A trade is closed when it is no longer working (`!isActive`; the app uses
  /// `COMPLETE` / `STOPPED` / `TARGET` / `SQUARED_OFF`, but any non-active
  /// status is treated as settled) and it actually filled (`quantity > 0`).
  /// Rows with non-finite money fields are skipped defensively so one corrupt
  /// persisted ledger row cannot poison the whole snapshot.
  static List<ActiveTrade> closedOnly(List<ActiveTrade> trades) {
    final List<ActiveTrade> closed = <ActiveTrade>[];
    for (final ActiveTrade trade in trades) {
      if (trade.isActive) continue;
      if (trade.quantity <= 0) continue;
      if (!trade.realizedPnl.isFinite) continue;
      if (!trade.grossPnl.isFinite) continue;
      if (!trade.estimatedCharges.isFinite) continue;
      if (!trade.entryPrice.isFinite) continue;
      if (!trade.stopLossPrice.isFinite) continue;
      closed.add(trade);
    }
    return closed;
  }

  /// Computes the full performance snapshot for [trades].
  ///
  /// Only [closedOnly] rows contribute. Returns the shared [TradeStats.empty]
  /// instance (identical) when nothing is analysable.
  static TradeStats compute(List<ActiveTrade> trades) {
    final List<ActiveTrade> closed = closedOnly(trades);
    if (closed.isEmpty) return TradeStats.empty;
    final int totalTrades = closed.length;

    final List<double> rMultiples = <double>[];
    int wins = 0;
    int losses = 0;
    int breakEvens = 0;
    int rWins = 0;
    int rLosses = 0;
    double netPnl = 0.0;
    double grossPnl = 0.0;
    double charges = 0.0;
    double sumWinR = 0.0;
    double sumLossR = 0.0;
    double sumR = 0.0;
    double positivePnl = 0.0;
    double negativePnlMagnitude = 0.0;
    double sumMfeR = 0.0;
    int mfeSamples = 0;
    double sumMaeR = 0.0;
    int maeSamples = 0;
    double sumMfeCapture = 0.0;
    int mfeCaptureSamples = 0;

    for (final ActiveTrade trade in closed) {
      final double net = _finite(trade.realizedPnl);
      final double gross = _finite(trade.grossPnl);
      final double tradeCharges = _finite(trade.estimatedCharges);
      netPnl += net;
      grossPnl += gross;
      charges += tradeCharges;
      if (net > 0.0) {
        positivePnl += net;
      } else if (net < 0.0) {
        negativePnlMagnitude += -net;
      }

      final double r = rMultiple(trade);
      rMultiples.add(r);
      sumR += r;

      // Wins/losses are decided by net R when a risk basis exists; legacy rows
      // without a usable stop fall back to the sign of realised ₹ P&L.
      final bool hasRiskBasis = _riskAmount(trade) > 0.0;
      if (r > 0.0) {
        wins++;
        rWins++;
        sumWinR += r;
      } else if (r < 0.0) {
        losses++;
        rLosses++;
        sumLossR += r;
      } else if (!hasRiskBasis && net > 0.0) {
        wins++;
      } else if (!hasRiskBasis && net < 0.0) {
        losses++;
      } else {
        breakEvens++;
      }

      final double mfeR = _finite(trade.mfeR);
      if (mfeR > 0.0) {
        sumMfeR += mfeR;
        mfeSamples++;
      }
      final double maeR = _finite(trade.maeR);
      if (maeR > 0.0) {
        sumMaeR += maeR;
        maeSamples++;
      }
      if (r > 0.0 && mfeR > 0.0) {
        double capture = r / mfeR;
        if (capture < 0.0) capture = 0.0;
        if (capture > _mfeCaptureCap) capture = _mfeCaptureCap;
        sumMfeCapture += capture;
        mfeCaptureSamples++;
      }
    }

    final double winRate = _finite(wins / totalTrades);
    final double avgWinR = rWins == 0 ? 0.0 : _finite(sumWinR / rWins);
    final double avgLossR = rLosses == 0 ? 0.0 : _finite(sumLossR / rLosses);
    final double payoffRatio =
        avgLossR == 0.0 ? 0.0 : _finite(avgWinR / avgLossR.abs());
    final double expectancyR = _finite(sumR / totalTrades);
    // Profit factors are reported as 0.0 (not Infinity/99) when the denominator
    // is zero, i.e. when there are no losing trades or no trades at all. A
    // pristine win-only sample therefore fails the forward-test gate instead of
    // being awarded a fake infinite score.
    final double profitFactor = negativePnlMagnitude <= 0.0
        ? 0.0
        : _finite(positivePnl / negativePnlMagnitude);

    // Drawdown walks the ledger chronologically (input order is only kept when
    // a timestamp cannot be parsed). Peaks start from a 0.0 opening equity.
    final List<ActiveTrade> ordered = _orderedChronologically(closed);
    double runningPnl = 0.0;
    double runningR = 0.0;
    double peakPnl = 0.0;
    double peakR = 0.0;
    double maxDrawdownInr = 0.0;
    double maxDrawdownR = 0.0;
    int longestLossStreak = 0;
    int currentLossStreak = 0;
    for (final ActiveTrade trade in ordered) {
      final double net = _finite(trade.realizedPnl);
      runningPnl += net;
      if (runningPnl > peakPnl) peakPnl = runningPnl;
      final double drawdownInr = peakPnl - runningPnl;
      if (drawdownInr > maxDrawdownInr) maxDrawdownInr = drawdownInr;

      runningR += rMultiple(trade);
      if (runningR > peakR) peakR = runningR;
      final double drawdownR = peakR - runningR;
      if (drawdownR > maxDrawdownR) maxDrawdownR = drawdownR;

      if (net < 0.0) {
        currentLossStreak++;
        if (currentLossStreak > longestLossStreak) {
          longestLossStreak = currentLossStreak;
        }
      } else {
        currentLossStreak = 0;
      }
    }

    final double recoveryFactor =
        _finite(netPnl / math.max(1.0, maxDrawdownInr));
    final double costRatio = _finite(charges / math.max(1.0, grossPnl.abs()));
    final double avgMfeR =
        mfeSamples == 0 ? 0.0 : _finite(sumMfeR / mfeSamples);
    final double avgMaeR =
        maeSamples == 0 ? 0.0 : _finite(sumMaeR / maeSamples);
    final double mfeCapturePct = mfeCaptureSamples == 0
        ? 0.0
        : _finite(sumMfeCapture / mfeCaptureSamples);

    final _RiskRatios riskRatios = _dailyRiskRatios(closed);

    return TradeStats(
      totalTrades: totalTrades,
      wins: wins,
      losses: losses,
      breakEvens: breakEvens,
      netPnl: _finite(netPnl),
      grossPnl: _finite(grossPnl),
      charges: _finite(charges),
      winRate: winRate,
      avgWinR: avgWinR,
      avgLossR: avgLossR,
      payoffRatio: payoffRatio,
      expectancyR: expectancyR,
      profitFactor: profitFactor,
      maxDrawdownInr: _finite(maxDrawdownInr),
      maxDrawdownR: _finite(maxDrawdownR),
      recoveryFactor: recoveryFactor,
      costRatio: costRatio,
      longestLossStreak: longestLossStreak,
      currentLossStreak: currentLossStreak,
      avgMfeR: avgMfeR,
      avgMaeR: avgMaeR,
      mfeCapturePct: mfeCapturePct,
      rMultiples: List<double>.unmodifiable(rMultiples),
      sharpe: riskRatios.sharpe,
      sortino: riskRatios.sortino,
    );
  }

  /// Forward-test / paper-record gate for live auto-trading.
  ///
  /// Returns `true` immediately when `config.enableExpectancyGate` is false
  /// (the gate is not enforced; all other live guards still apply). When it is
  /// enabled, live auto-trading is blocked unless ALL of the following hold:
  ///
  /// 1. `stats.totalTrades >= 1` — there is at least some closed record.
  /// 2. `paperTradeCount >= config.minPaperTradesForLive` — a statistically
  ///    meaningful paper sample exists.
  /// 3. `stats.expectancyR >= config.minExpectancyR`.
  /// 4. `stats.profitFactor >= config.minProfitFactor`.
  /// 5. Drawdown cap — see the capital proxy note below.
  ///
  /// **Capital proxy:** this pure function never receives account capital, so
  /// the ₹ drawdown cap cannot be evaluated exactly. The documented proxy is
  /// `stats.maxDrawdownR <= config.maxDrawdownPct / 2.0` (a 10% capital cap is
  /// treated as a 5R tolerance). Using R instead of ₹ keeps the gate
  /// comparable across account sizes, but it is an approximation: it assumes a
  /// stop/account relationship of roughly 10 R == 100% of capital.
  static bool passesForwardTestGate(
    TradeStats stats,
    EnhancementConfig config, {
    required int paperTradeCount,
  }) {
    if (!config.enableExpectancyGate) return true;
    if (stats.totalTrades < 1) return false;
    if (paperTradeCount < config.minPaperTradesForLive) return false;
    if (!stats.expectancyR.isFinite) return false;
    if (stats.expectancyR < config.minExpectancyR) return false;
    if (!stats.profitFactor.isFinite) return false;
    if (stats.profitFactor < config.minProfitFactor) return false;
    if (!stats.maxDrawdownR.isFinite) return false;
    final double drawdownCapR = config.maxDrawdownPct / 2.0;
    if (stats.maxDrawdownR > drawdownCapR) return false;
    return true;
  }

  /// Fractional Kelly position size (fraction of capital to risk), capped.
  ///
  /// `fullKelly = (p·b − q) / b` with `p = winRate` (fraction), `q = 1 − p`
  /// and `b = avgWinR / |avgLossR|` (the payoff ratio). Because `q = 1 − p`,
  /// break-even trades are conservatively treated as losses here. The result is
  /// `fullKelly × config.kellyFraction` (e.g. `0.25` == quarter-Kelly) and is
  /// hard-capped at `config.riskPerTradePct / 100` (the app-wide risk ceiling)
  /// and at 100% of capital. Returns `0.0` when the edge is not computable or
  /// non-positive (no wins, no losses, no R data, negative expectancy).
  static double cappedKellyFraction(
    TradeStats stats,
    EnhancementConfig config,
  ) {
    if (stats.totalTrades < 1) return 0.0;
    final double p = stats.winRate;
    final double b = stats.payoffRatio;
    if (!p.isFinite || !b.isFinite || p <= 0.0 || b <= 0.0) return 0.0;
    final double q = 1.0 - p;
    final double fullKelly = (p * b - q) / b;
    if (!fullKelly.isFinite || fullKelly <= 0.0) return 0.0;
    final double scale =
        math.min(1.0, math.max(0.0, config.kellyFraction));
    final double fractional = fullKelly * scale;
    if (!fractional.isFinite || fractional <= 0.0) return 0.0;
    final double hardCap = math.max(0.0, config.riskPerTradePct) / 100.0;
    if (hardCap <= 0.0) return 0.0;
    return _finite(math.min(fractional, hardCap));
  }

  /// One flat, CSV-friendly analytics row for the ledger export.
  ///
  /// Keys are stable: `total`, `wins`, `losses`, `winRate` (fraction, like the
  /// [TradeStats] field), `expectancyR`, `profitFactor`, `netPnl`,
  /// `maxDrawdownInr`, `avgMfeR`, `avgMaeR`, `mfeCapturePct`, `costRatio`.
  /// All numeric values are finite.
  static Map<String, dynamic> summaryRow(TradeStats stats) => <String, dynamic>{
        'total': stats.totalTrades,
        'wins': stats.wins,
        'losses': stats.losses,
        'winRate': _finite(stats.winRate),
        'expectancyR': _finite(stats.expectancyR),
        'profitFactor': _finite(stats.profitFactor),
        'netPnl': _finite(stats.netPnl),
        'maxDrawdownInr': _finite(stats.maxDrawdownInr),
        'avgMfeR': _finite(stats.avgMfeR),
        'avgMaeR': _finite(stats.avgMaeR),
        'mfeCapturePct': _finite(stats.mfeCapturePct),
        'costRatio': _finite(stats.costRatio),
      };

  /// Orders [trades] chronologically for drawdown/streak walks.
  ///
  /// The app's canonical timestamp format (`yyyy-MM-dd HH:mm:ss`) sorts
  /// lexicographically, but a parsed comparison is used so zero-padded variants
  /// still order correctly. If ANY timestamp is unparsable, the caller's order
  /// is preserved rather than producing a half-sorted sequence.
  static List<ActiveTrade> _orderedChronologically(
    List<ActiveTrade> trades,
  ) {
    final List<_TimedTrade> timed = <_TimedTrade>[];
    for (int index = 0; index < trades.length; index++) {
      final DateTime? parsed = _parseTimestamp(trades[index].timestamp);
      if (parsed == null) return List<ActiveTrade>.of(trades);
      timed.add(_TimedTrade(index, parsed, trades[index]));
    }
    timed.sort((_TimedTrade a, _TimedTrade b) {
      final int byTime = a.time.compareTo(b.time);
      return byTime != 0 ? byTime : a.index.compareTo(b.index);
    });
    return timed.map((_TimedTrade entry) => entry.trade).toList(growable: false);
  }

  static DateTime? _parseTimestamp(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed.replaceAll(' ', 'T'));
  }

  /// `yyyy-MM-dd` key for daily aggregation, or `null` for malformed dates.
  static String? _dayKey(String timestamp) {
    final String trimmed = timestamp.trim();
    if (trimmed.length < 10) return null;
    final String day = trimmed.substring(0, 10);
    if (DateTime.tryParse(day) == null) return null;
    return day;
  }

  /// Daily-return Sharpe/Sortino.
  ///
  /// Daily buckets are net ₹ P&L (one value per calendar day of `timestamp`;
  /// rows with an unparsable date are omitted from this series only). Both
  /// ratios are unitless and annualised with `sqrt(252)`; they stay `0.0` below
  /// 10 distinct days, when the standard deviation is zero, or when there is no
  /// downside deviation (an all-winning sample has no finite Sortino, so `0.0`
  /// is reported instead of Infinity).
  static _RiskRatios _dailyRiskRatios(List<ActiveTrade> closed) {
    final Map<String, double> dailyPnl = <String, double>{};
    for (final ActiveTrade trade in closed) {
      final String? day = _dayKey(trade.timestamp);
      if (day == null) continue;
      dailyPnl[day] = (dailyPnl[day] ?? 0.0) + _finite(trade.realizedPnl);
    }
    if (dailyPnl.length < _minDaysForRiskRatios) {
      return const _RiskRatios(0.0, 0.0);
    }
    final List<double> days = dailyPnl.values.toList(growable: false);
    final int count = days.length;
    double sum = 0.0;
    for (final double pnl in days) {
      sum += pnl;
    }
    final double mean = sum / count;
    double varianceSum = 0.0;
    double downsideSquares = 0.0;
    for (final double pnl in days) {
      final double deviation = pnl - mean;
      varianceSum += deviation * deviation;
      if (pnl < 0.0) downsideSquares += pnl * pnl;
    }
    final double stdDev = math.sqrt(varianceSum / (count - 1));
    final double downsideDev = math.sqrt(downsideSquares / count);
    final double annualiser = math.sqrt(_tradingDaysPerYear);
    final double sharpe =
        stdDev <= 0.0 ? 0.0 : _finite(mean / stdDev * annualiser);
    final double sortino = downsideDev <= 0.0
        ? 0.0
        : _finite(mean / downsideDev * annualiser);
    return _RiskRatios(sharpe, sortino);
  }
}

/// Trade plus original list position, used for a stable chronological sort.
class _TimedTrade {
  final int index;
  final DateTime time;
  final ActiveTrade trade;

  const _TimedTrade(this.index, this.time, this.trade);
}

/// Internal pair returned by [AnalyticsService._dailyRiskRatios].
class _RiskRatios {
  final double sharpe;
  final double sortino;

  const _RiskRatios(this.sharpe, this.sortino);
}
