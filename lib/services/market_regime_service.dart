// Quantitative market-regime / selectivity math for NSE intraday setups.
//
// This file is deliberately free of networking, persistence and Flutter
// concerns: every member is a pure function over inputs supplied by the
// integration layer, so each gate can be unit-tested in isolation.
//
// Time conventions:
//  * [CandleBar.time] values are interpreted as **IST wall-clock** times. No
//    timezone conversion is performed anywhere in this file; callers that hold
//    UTC instants must shift them before building regime inputs.
//  * Helpers taking an "HH:mm" string compare minutes-since-midnight in IST.
//  * [MarketRegimeService.istNow] returns IST wall-clock components as a
//    UTC-flagged [DateTime] (see its documentation).

import 'dart:math' as math;

import '../models/candle_bar.dart';
import '../models/enhancement_config.dart';

/// First minute (inclusive) of the opening-range window, IST wall clock.
const int _orStartMinute = 9 * 60 + 15;

/// Last minute (inclusive) of the opening-range window, IST wall clock.
const int _orEndMinute = 9 * 60 + 30;

/// Pivot, top-central and bottom-central levels of the previous day's
/// Central Pivot Range (CPR), plus the normalised CPR width used to switch
/// between breakout ("narrow") and fade/stand-down ("wide") regimes.
class CprLevels {
  final double pivot;
  final double topCentral;
  final double bottomCentral;

  /// `|topCentral - bottomCentral| / pivot * 100`. Zero when the pivot is not
  /// positive or any input was non-finite.
  final double widthPct;

  const CprLevels({
    required this.pivot,
    required this.topCentral,
    required this.bottomCentral,
    required this.widthPct,
  });
}

/// Snapshot of the quantitative regime context for one symbol on one session.
///
/// Every numeric field is guaranteed to be finite: non-finite computations are
/// flattened to `0.0` by [MarketRegimeService.build] so downstream gates never
/// propagate `NaN`/`Infinity`.
class MarketRegime {
  /// Percentage gap of the day's open versus the previous day's close.
  final double gapPct;

  /// Wilder-style daily ATR(14) in price points (`0.0` when unavailable).
  final double atr14d;

  /// Opening-range width divided by [atr14d].
  final double orAtrRatio;

  /// Breakout-bar volume divided by the mean volume of the prior lookback
  /// bars. `1.0` means "no confirmation available".
  final double breakoutVolumeRatio;

  /// Time-matched projected relative volume (today vs history at the same
  /// minute), clamped to `0..50`.
  final double rvolProjected;

  /// Session VWAP (volume-weighted typical price).
  final double vwap;

  /// Signed VWAP z-score of the current price: `(price - vwap) / sigma`.
  final double vwapSigma;

  /// Previous day CPR width in percent of the pivot.
  final double cprWidthPct;

  final double prevDayHigh;
  final double prevDayLow;
  final double prevDayClose;

  /// True when NIFTY / BANKNIFTY context agrees with the trade direction.
  final bool indexAligned;

  /// True when advance/decline breadth is positive.
  final bool breadthPositive;

  /// India VIX level (0.0 when unavailable).
  final double indiaVix;

  /// One of `NORMAL`, `GAP_UP_SMALL`, `GAP_UP_LARGE`, `GAP_DOWN_SMALL`,
  /// `GAP_DOWN_LARGE`, `STAND_ASIDE`.
  final String gapBucket;

  /// Human-readable derivation log, safe to surface in the UI / analytics.
  final List<String> notes;

  const MarketRegime({
    required this.gapPct,
    required this.atr14d,
    required this.orAtrRatio,
    required this.breakoutVolumeRatio,
    required this.rvolProjected,
    required this.vwap,
    required this.vwapSigma,
    required this.cprWidthPct,
    required this.prevDayHigh,
    required this.prevDayLow,
    required this.prevDayClose,
    required this.indexAligned,
    required this.breadthPositive,
    required this.indiaVix,
    required this.gapBucket,
    required this.notes,
  });
}

/// Pure calculations behind the Phase-1 selectivity gates.
///
/// All methods are static and side-effect free. Candle lists are expected to be
/// ordered oldest -> newest; the service never reorders caller data.
class MarketRegimeService {
  static const String _gapNormal = 'NORMAL';
  static const String _gapUpSmall = 'GAP_UP_SMALL';
  static const String _gapUpLarge = 'GAP_UP_LARGE';
  static const String _gapDownSmall = 'GAP_DOWN_SMALL';
  static const String _gapDownLarge = 'GAP_DOWN_LARGE';
  static const String _gapStandAside = 'STAND_ASIDE';

  static const int _atrPeriod = 14;
  static const int _breakoutVolumeLookback = 10;

  static final RegExp _hhmmPattern = RegExp(r'^(\d{1,2}):(\d{2})$');

  /// Average True Range over the last [period] bars.
  ///
  /// True range is `max(high - low, |high - prevClose|, |low - prevClose|)`
  /// using the previous bar in [dailyBars] as reference. Returns `0.0` when
  /// there are fewer than `period + 1` bars, when [period] is not positive, or
  /// when the result is not finite. Values are not Wilder-smoothed; the gate
  /// only needs an order-of-magnitude daily range.
  static double computeAtr(List<CandleBar> dailyBars, {int period = 14}) {
    if (period <= 0 || dailyBars.length < period + 1) {
      return 0.0;
    }
    final int start = dailyBars.length - period;
    double sum = 0.0;
    for (int i = start; i < dailyBars.length; i++) {
      final CandleBar bar = dailyBars[i];
      final double prevClose = dailyBars[i - 1].close;
      final double trueRange = math.max(
        bar.high - bar.low,
        math.max((bar.high - prevClose).abs(), (bar.low - prevClose).abs()),
      );
      sum += trueRange;
    }
    return _finite(sum / period);
  }

  /// Gap of the day's open versus the previous close, in percent.
  ///
  /// Returns `0.0` when [prevClose] is not positive or any input is
  /// non-finite.
  static double gapPct({required double open, required double prevClose}) {
    if (!open.isFinite || !prevClose.isFinite || prevClose <= 0) {
      return 0.0;
    }
    return _finite((open - prevClose) / prevClose * 100.0);
  }

  /// Classifies a gap into the Phase-1 veto buckets.
  ///
  /// Thresholds are applied in this exact order:
  /// 1. `|gap| >= maxAbsGapPct` -> `STAND_ASIDE`
  /// 2. `gap <= noLongGapDownPct` -> `GAP_DOWN_LARGE`
  /// 3. `gap <= -0.5` -> `GAP_DOWN_SMALL`
  /// 4. `gap >= 2.0` -> `GAP_UP_LARGE`
  /// 5. `gap >= 0.5` -> `GAP_UP_SMALL`
  /// 6. otherwise -> `NORMAL`
  ///
  /// A non-finite [gapPct] is treated as `STAND_ASIDE`: an unclassifiable gap
  /// must never green-light a trade.
  static String gapBucket(
    double gapPct, {
    double maxAbsGapPct = 1.0,
    double noLongGapDownPct = -1.5,
  }) {
    if (!gapPct.isFinite) {
      return _gapStandAside;
    }
    if (gapPct.abs() >= maxAbsGapPct) {
      return _gapStandAside;
    }
    if (gapPct <= noLongGapDownPct) {
      return _gapDownLarge;
    }
    if (gapPct <= -0.5) {
      return _gapDownSmall;
    }
    if (gapPct >= 2.0) {
      return _gapUpLarge;
    }
    if (gapPct >= 0.5) {
      return _gapUpSmall;
    }
    return _gapNormal;
  }

  /// Opening-range width in percent of the previous day's close.
  ///
  /// Returns `0.0` when [prevClose] is not positive or any input is
  /// non-finite.
  static double orWidthPct({
    required double orHigh,
    required double orLow,
    required double prevClose,
  }) {
    if (!orHigh.isFinite ||
        !orLow.isFinite ||
        !prevClose.isFinite ||
        prevClose <= 0) {
      return 0.0;
    }
    return _finite((orHigh - orLow).abs() / prevClose * 100.0);
  }

  /// Opening-range width expressed as a multiple of the daily ATR(14).
  ///
  /// Returns `0.0` when [atr14d] is not positive or any input is non-finite.
  static double orAtrRatio({
    required double orHigh,
    required double orLow,
    required double atr14d,
  }) {
    if (!orHigh.isFinite || !orLow.isFinite || !atr14d.isFinite || atr14d <= 0) {
      return 0.0;
    }
    return _finite((orHigh - orLow).abs() / atr14d);
  }

  /// Session VWAP: `sum(typicalPrice * volume) / sum(volume)`.
  ///
  /// Returns `0.0` for an empty list, a non-positive total volume, or when the
  /// result is not finite.
  static double vwapOf(List<CandleBar> bars) {
    double weighted = 0.0;
    double volume = 0.0;
    for (final CandleBar bar in bars) {
      weighted += bar.typicalPrice * bar.volume;
      volume += bar.volume;
    }
    if (!weighted.isFinite || !volume.isFinite || volume <= 0) {
      return 0.0;
    }
    return _finite(weighted / volume);
  }

  /// Volume-free population standard deviation of typical prices around
  /// [vwap].
  ///
  /// Returns `0.0` when [bars] is empty, [vwap] is non-finite, or the result is
  /// not finite.
  static double sessionSigma({
    required List<CandleBar> bars,
    required double vwap,
  }) {
    if (bars.isEmpty || !vwap.isFinite) {
      return 0.0;
    }
    double sumSquares = 0.0;
    for (final CandleBar bar in bars) {
      final double deviation = bar.typicalPrice - vwap;
      sumSquares += deviation * deviation;
    }
    if (!sumSquares.isFinite) {
      return 0.0;
    }
    return _finite(math.sqrt(sumSquares / bars.length));
  }

  /// Signed VWAP z-score: `(price - vwap) / sigma`.
  ///
  /// Returns `0.0` when [sigma] is not positive or any input is non-finite.
  static double vwapSigma({
    required double price,
    required double vwap,
    required double sigma,
  }) {
    if (!price.isFinite || !vwap.isFinite || !sigma.isFinite || sigma <= 0) {
      return 0.0;
    }
    return _finite((price - vwap) / sigma);
  }

  /// Breakout-bar volume divided by the mean volume of the [lookback] bars
  /// immediately before [breakoutIndex].
  ///
  /// Returns `1.0` (neutral / unconfirmed) when:
  ///  * [breakoutIndex] is negative or past the end of [bars],
  ///  * fewer than [lookback] prior bars exist,
  ///  * [lookback] is not positive, or
  ///  * the prior mean volume is not positive / not finite.
  static double breakoutVolumeRatio({
    required List<CandleBar> bars,
    required int breakoutIndex,
    int lookback = 10,
  }) {
    if (breakoutIndex < 0 || breakoutIndex >= bars.length || lookback <= 0) {
      return 1.0;
    }
    final int start = breakoutIndex - lookback;
    if (start < 0) {
      return 1.0;
    }
    double sum = 0.0;
    for (int i = start; i < breakoutIndex; i++) {
      sum += bars[i].volume;
    }
    final double mean = sum / lookback;
    if (!mean.isFinite || mean <= 0) {
      return 1.0;
    }
    final double ratio = bars[breakoutIndex].volume / mean;
    if (!ratio.isFinite) {
      return 1.0;
    }
    return ratio;
  }

  /// Time-matched projected relative volume, clamped to `0..50`.
  ///
  /// `cumulativeVolumeToday` is divided by the mean cumulative volume observed
  /// at the same minute in history. Returns `1.0` (neutral) when history is
  /// empty, when the history mean is not positive, or when the ratio is not
  /// finite.
  static double projectedRvol({
    required int cumulativeVolumeToday,
    required List<int> cumulativeVolumeHistorySameMinute,
  }) {
    if (cumulativeVolumeHistorySameMinute.isEmpty) {
      return 1.0;
    }
    double sum = 0.0;
    for (final int value in cumulativeVolumeHistorySameMinute) {
      sum += value;
    }
    final double mean = sum / cumulativeVolumeHistorySameMinute.length;
    if (!mean.isFinite || mean <= 0) {
      return 1.0;
    }
    final double raw = cumulativeVolumeToday / mean;
    if (!raw.isFinite) {
      return 1.0;
    }
    if (raw <= 0.0) {
      return 0.0;
    }
    if (raw >= 50.0) {
      return 50.0;
    }
    return raw;
  }

  /// Central Pivot Range from the previous session's high, low and close.
  ///
  /// `pivot = (H + L + C) / 3`, `BC = (H + L) / 2`, `TC = 2 * pivot - BC`,
  /// `widthPct = |TC - BC| / pivot * 100`.
  ///
  /// Returns zeroed levels when any input is non-finite; [CprLevels.widthPct]
  /// is additionally `0.0` when the pivot is not positive.
  static CprLevels computeCpr({
    required double prevHigh,
    required double prevLow,
    required double prevClose,
  }) {
    if (!prevHigh.isFinite || !prevLow.isFinite || !prevClose.isFinite) {
      return const CprLevels(
        pivot: 0.0,
        topCentral: 0.0,
        bottomCentral: 0.0,
        widthPct: 0.0,
      );
    }
    final double pivot = (prevHigh + prevLow + prevClose) / 3.0;
    final double bottomCentral = (prevHigh + prevLow) / 2.0;
    final double topCentral = 2.0 * pivot - bottomCentral;
    final double widthPct = pivot > 0.0
        ? (topCentral - bottomCentral).abs() / pivot * 100.0
        : 0.0;
    return CprLevels(
      pivot: _finite(pivot),
      topCentral: _finite(topCentral),
      bottomCentral: _finite(bottomCentral),
      widthPct: _finite(widthPct),
    );
  }

  /// True when [hhmm] falls inside any `HH:mm-HH:mm` window in [windowsCsv].
  ///
  /// `windowsCsv` is a comma-separated list such as
  /// `"09:30-11:00,13:45-14:45"`. A window includes its start minute and
  /// excludes its end minute. Empty list entries are ignored. Returns `false`
  /// on any parse error: a malformed time, a malformed window, a window whose
  /// start is not before its end, or a blank [windowsCsv].
  static bool isWithinEntryWindows(String hhmm, String windowsCsv) {
    final int? current = _parseHhmm(hhmm);
    if (current == null) {
      return false;
    }
    final String trimmedCsv = windowsCsv.trim();
    if (trimmedCsv.isEmpty) {
      return false;
    }
    bool matched = false;
    for (final String rawWindow in trimmedCsv.split(',')) {
      final String window = rawWindow.trim();
      if (window.isEmpty) {
        continue;
      }
      final List<String> bounds = window.split('-');
      if (bounds.length != 2) {
        return false;
      }
      final int? start = _parseHhmm(bounds[0]);
      final int? end = _parseHhmm(bounds[1]);
      if (start == null || end == null || start >= end) {
        return false;
      }
      if (current >= start && current < end) {
        matched = true;
      }
    }
    return matched;
  }

  /// True when [hhmm] is at or after [cutoff] ("14:30" style).
  ///
  /// Returns `false` when either time fails to parse.
  static bool isTimeAtOrAfter(String hhmm, String cutoff) {
    final int? current = _parseHhmm(hhmm);
    final int? limit = _parseHhmm(cutoff);
    if (current == null || limit == null) {
      return false;
    }
    return current >= limit;
  }

  /// Current IST wall-clock time as a [DateTime].
  ///
  /// [utc] may be a UTC or local `DateTime` (local values are converted to UTC
  /// first); it defaults to `DateTime.now()`. The returned `DateTime` is
  /// flagged [DateTime.isUtc] and its components already represent IST
  /// (UTC+05:30) wall-clock time, i.e. `date.toUtc() + 5h30m`. Read
  /// `.year`/`.month`/`.day`/`.hour`/`.minute` directly from it and never
  /// convert it again.
  static DateTime istNow([DateTime? utc]) {
    final DateTime base = utc ?? DateTime.now();
    return base.toUtc().add(const Duration(hours: 5, minutes: 30));
  }

  /// Builds the full [MarketRegime] snapshot from already-fetched inputs.
  ///
  /// * Gap: [dayOpen] vs [prevDayClose].
  /// * ATR: [computeAtr] over the daily bars (needs 15+ bars for ATR(14)).
  /// * VWAP / sigma: [vwapOf] and [sessionSigma] over [intradayBars]; the
  ///   current price is the last intraday close (or [dayOpen] when there are
  ///   no intraday bars).
  /// * Opening range: bars whose IST `HH:mm` is between 09:15 and 09:30
  ///   **inclusive**, so 5-minute bars 09:15, 09:20, 09:25 and 09:30 are used.
  /// * Breakout volume: [breakoutVolumeRatio] at [breakoutIndex]; when
  ///   [breakoutIndex] is negative the last intraday bar is used.
  /// * CPR: [computeCpr] from the previous-day values.
  ///
  /// Every non-finite result is flattened to `0.0` so the returned regime can
  /// never propagate `NaN`/`Infinity`. The returned `notes` list records each
  /// derivation.
  static MarketRegime build({
    required List<CandleBar> intradayBars,
    required List<CandleBar> dailyBars,
    required double prevDayHigh,
    required double prevDayLow,
    required double prevDayClose,
    required double dayOpen,
    required bool indexAligned,
    required bool breadthPositive,
    required double indiaVix,
    required int cumulativeVolumeToday,
    required List<int> cumulativeVolumeHistorySameMinute,
    int breakoutIndex = -1,
    EnhancementConfig? config,
  }) {
    final EnhancementConfig effectiveConfig =
        config ?? const EnhancementConfig();

    final double gap = _finite(
      gapPct(open: dayOpen, prevClose: prevDayClose),
    );
    final String bucket = gapBucket(
      gap,
      maxAbsGapPct: effectiveConfig.maxAbsGapPct,
      noLongGapDownPct: effectiveConfig.noLongGapDownPct,
    );

    final double atr = _finite(computeAtr(dailyBars));
    final double vwap = _finite(vwapOf(intradayBars));
    final double sigma = _finite(
      sessionSigma(bars: intradayBars, vwap: vwap),
    );
    final double price = intradayBars.isEmpty
        ? _finite(dayOpen)
        : _finite(intradayBars.last.close);
    final double zScore = _finite(
      vwapSigma(price: price, vwap: vwap, sigma: sigma),
    );

    double orHigh = 0.0;
    double orLow = 0.0;
    int orBars = 0;
    for (final CandleBar bar in intradayBars) {
      if (!_inOpeningRange(bar.time) ||
          !bar.high.isFinite ||
          !bar.low.isFinite) {
        continue;
      }
      if (orBars == 0) {
        orHigh = bar.high;
        orLow = bar.low;
      } else {
        orHigh = math.max(orHigh, bar.high);
        orLow = math.min(orLow, bar.low);
      }
      orBars++;
    }
    final double orRatio = _finite(
      orAtrRatio(orHigh: orHigh, orLow: orLow, atr14d: atr),
    );
    final double orWidth = _finite(
      orWidthPct(orHigh: orHigh, orLow: orLow, prevClose: prevDayClose),
    );

    final int effectiveBreakoutIndex = breakoutIndex >= 0
        ? breakoutIndex
        : (intradayBars.isEmpty ? -1 : intradayBars.length - 1);
    final double bvRatio = _finite(
      breakoutVolumeRatio(
        bars: intradayBars,
        breakoutIndex: effectiveBreakoutIndex,
      ),
    );

    final double rvol = _finite(
      projectedRvol(
        cumulativeVolumeToday: cumulativeVolumeToday,
        cumulativeVolumeHistorySameMinute:
            cumulativeVolumeHistorySameMinute,
      ),
    );

    final CprLevels cpr = computeCpr(
      prevHigh: prevDayHigh,
      prevLow: prevDayLow,
      prevClose: prevDayClose,
    );
    final double cprWidth = _finite(cpr.widthPct);
    final String cprRegime = _cprRegimeLabel(cprWidth, effectiveConfig);

    final double safePrevHigh = _finite(prevDayHigh);
    final double safePrevLow = _finite(prevDayLow);
    final double safePrevClose = _finite(prevDayClose);
    final double safeVix = _finite(indiaVix);

    final List<String> notes = <String>[
      'gap ${_format(gap)}% -> $bucket '
          '(maxAbs ${_format(effectiveConfig.maxAbsGapPct)}%, '
          'noLongGapDown ${_format(effectiveConfig.noLongGapDownPct)}%)',
      'ATR14D ${_format(atr)} points from ${dailyBars.length} daily bars',
      'opening range ${_format(orWidth)}% of prevClose from $orBars bars '
          '(09:15-09:30 IST) -> OR/ATR ${_format(orRatio)}',
      'breakout volume ratio ${_format(bvRatio)} at bar '
          '$effectiveBreakoutIndex (lookback $_breakoutVolumeLookback)',
      'projected RVOL ${_format(rvol)}',
      'VWAP ${_format(vwap)} sigma ${_format(sigma)} '
          'price ${_format(price)} z ${_format(zScore)}',
      'CPR width ${_format(cprWidth)}% -> $cprRegime '
          '(narrow <= ${_format(effectiveConfig.cprNarrowPct)}%, '
          'wide >= ${_format(effectiveConfig.cprWidePct)}%)',
      'indexAligned=$indexAligned breadthPositive=$breadthPositive '
          'IndiaVIX ${_format(safeVix)}',
      if (intradayBars.isEmpty)
        'no intraday bars: VWAP, opening range and RVOL are neutral'
      else if (orBars == 0)
        'no opening-range bars found in the 09:15-09:30 IST window',
      if (dailyBars.length < _atrPeriod + 1)
        'ATR14D unavailable: need ${_atrPeriod + 1} daily bars, '
            'got ${dailyBars.length}',
      if (cumulativeVolumeHistorySameMinute.isEmpty)
        'RVOL history empty: projected RVOL defaults to 1.0',
    ];

    return MarketRegime(
      gapPct: gap,
      atr14d: atr,
      orAtrRatio: orRatio,
      breakoutVolumeRatio: bvRatio,
      rvolProjected: rvol,
      vwap: vwap,
      vwapSigma: zScore,
      cprWidthPct: cprWidth,
      prevDayHigh: safePrevHigh,
      prevDayLow: safePrevLow,
      prevDayClose: safePrevClose,
      indexAligned: indexAligned,
      breadthPositive: breadthPositive,
      indiaVix: safeVix,
      gapBucket: bucket,
      notes: List<String>.unmodifiable(notes),
    );
  }

  static String _cprRegimeLabel(double widthPct, EnhancementConfig config) {
    if (widthPct <= config.cprNarrowPct) {
      return 'NARROW';
    }
    if (widthPct >= config.cprWidePct) {
      return 'WIDE';
    }
    return 'NORMAL';
  }

  static bool _inOpeningRange(DateTime time) {
    final int minuteOfDay = time.hour * 60 + time.minute;
    return minuteOfDay >= _orStartMinute && minuteOfDay <= _orEndMinute;
  }

  static int? _parseHhmm(String value) {
    final RegExpMatch? match = _hhmmPattern.firstMatch(value.trim());
    if (match == null) {
      return null;
    }
    final int hours = int.parse(match.group(1)!);
    final int minutes = int.parse(match.group(2)!);
    if (hours > 23 || minutes > 59) {
      return null;
    }
    return hours * 60 + minutes;
  }

  static String _format(double value) => value.toStringAsFixed(2);

  /// Replaces `NaN` / `±Infinity` with `0.0` so the regime never propagates a
  /// non-finite value into the eligibility engine.
  static double _finite(double value) => value.isFinite ? value : 0.0;
}
