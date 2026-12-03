import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:day_trader_mobile/models/candle_bar.dart';
import 'package:day_trader_mobile/models/enhancement_config.dart';
import 'package:day_trader_mobile/services/market_regime_service.dart';

DateTime _time(int hour, int minute) => DateTime(2026, 12, 1, hour, minute);

CandleBar _bar({
  required DateTime time,
  required double open,
  required double high,
  required double low,
  required double close,
  int volume = 1000,
}) {
  return CandleBar(
    time: time,
    open: open,
    high: high,
    low: low,
    close: close,
    volume: volume,
  );
}

/// A bar whose typical price is exactly [price].
CandleBar _flatBar(DateTime time, double price, {int volume = 1000}) {
  return CandleBar(
    time: time,
    open: price,
    high: price,
    low: price,
    close: price,
    volume: volume,
  );
}

/// 15 five-minute bars from 09:15 to 10:25 IST. Typical prices rise from 100
/// to 114 in steps of 1; every bar has the same volume, so VWAP = 107.
List<CandleBar> _syntheticIntraday() {
  return List<CandleBar>.generate(15, (int i) {
    final double typical = 100.0 + i;
    return CandleBar(
      time: DateTime(2026, 12, 1, 9, 15).add(Duration(minutes: 5 * i)),
      open: typical,
      high: typical + 1.0,
      low: typical - 1.0,
      close: typical,
      volume: 1000,
    );
  });
}

/// 20 daily bars with a constant true range of exactly 4 points, so
/// ATR(14) = 4.0.
List<CandleBar> _syntheticDaily() {
  return List<CandleBar>.generate(20, (int i) {
    final double base = 100.0 + i;
    return CandleBar(
      time: DateTime(2026, 11, 1).add(Duration(days: i)),
      open: base,
      high: base + 2.0,
      low: base - 2.0,
      close: base,
      volume: 100000,
    );
  });
}

/// The canonical end-to-end snapshot: 09:15-09:30 opening range of 5 points,
/// a 5/6% gap, RVOL 1.5 and CPR width of 100/181 %.
MarketRegime _buildRegime({
  List<CandleBar>? intraday,
  List<CandleBar>? daily,
  double prevDayHigh = 124.0,
  double prevDayLow = 118.0,
  double prevDayClose = 120.0,
  double dayOpen = 121.0,
  double indiaVix = 16.5,
  int breakoutIndex = -1,
  List<int> rvolHistory = const <int>[10000, 20000, 30000],
  EnhancementConfig? config,
}) {
  return MarketRegimeService.build(
    intradayBars: intraday ?? _syntheticIntraday(),
    dailyBars: daily ?? _syntheticDaily(),
    prevDayHigh: prevDayHigh,
    prevDayLow: prevDayLow,
    prevDayClose: prevDayClose,
    dayOpen: dayOpen,
    indexAligned: true,
    breadthPositive: true,
    indiaVix: indiaVix,
    cumulativeVolumeToday: 30000,
    cumulativeVolumeHistorySameMinute: rvolHistory,
    breakoutIndex: breakoutIndex,
    config: config,
  );
}

void _expectAllFinite(MarketRegime regime) {
  final List<double> values = <double>[
    regime.gapPct,
    regime.atr14d,
    regime.orAtrRatio,
    regime.breakoutVolumeRatio,
    regime.rvolProjected,
    regime.vwap,
    regime.vwapSigma,
    regime.cprWidthPct,
    regime.prevDayHigh,
    regime.prevDayLow,
    regime.prevDayClose,
    regime.indiaVix,
  ];
  for (final double value in values) {
    expect(value.isFinite, isTrue, reason: 'non-finite regime value: $value');
  }
}

void main() {
  group('MarketRegimeService.computeAtr', () {
    final List<CandleBar> bars = <CandleBar>[
      _bar(time: _time(9, 15), open: 9, high: 10, low: 8, close: 9),
      _bar(time: _time(9, 20), open: 10, high: 12, low: 9, close: 11),
      _bar(time: _time(9, 25), open: 11, high: 13, low: 9, close: 10),
      _bar(time: _time(9, 30), open: 10, high: 16, low: 12, close: 15),
    ];

    test('averages true ranges over the requested lookback', () {
      // TR = 3, 4, 6 for the last three bars -> ATR = 13 / 3.
      expect(
        MarketRegimeService.computeAtr(bars, period: 3),
        closeTo(13.0 / 3.0, 1e-9),
      );
      // TR = 4, 6 for the last two bars -> ATR = 5.
      expect(MarketRegimeService.computeAtr(bars, period: 2), closeTo(5.0, 1e-9));
    });

    test('returns 0.0 when there are fewer than period + 1 bars', () {
      expect(MarketRegimeService.computeAtr(bars, period: 4), 0.0);
      expect(MarketRegimeService.computeAtr(bars, period: 14), 0.0);
      expect(MarketRegimeService.computeAtr(const <CandleBar>[]), 0.0);
    });

    test('returns 0.0 for a non-positive period', () {
      expect(MarketRegimeService.computeAtr(bars, period: 0), 0.0);
      expect(MarketRegimeService.computeAtr(bars, period: -3), 0.0);
    });

    test('uses only the most recent period true ranges', () {
      // high == low == close and each close is 1 above the prior close, so
      // every true range is exactly 1 point regardless of history length.
      final List<CandleBar> gapped = List<CandleBar>.generate(16, (int i) {
        final double price = 100.0 + i;
        return _bar(
          time: _time(9, 15),
          open: price,
          high: price,
          low: price,
          close: price,
        );
      });
      expect(MarketRegimeService.computeAtr(gapped), closeTo(1.0, 1e-12));
      expect(
        MarketRegimeService.computeAtr(gapped, period: 5),
        closeTo(1.0, 1e-12),
      );
    });

    test('flattens NaN input to 0.0', () {
      final List<CandleBar> daily = _syntheticDaily();
      daily[daily.length - 1] = _bar(
        time: daily.last.time,
        open: 119.0,
        high: double.nan,
        low: 117.0,
        close: 119.0,
      );
      expect(MarketRegimeService.computeAtr(daily), 0.0);
    });
  });

  group('MarketRegimeService.gapPct', () {
    test('computes the percentage gap versus the previous close', () {
      expect(
        MarketRegimeService.gapPct(open: 102.5, prevClose: 100.0),
        closeTo(2.5, 1e-12),
      );
      expect(
        MarketRegimeService.gapPct(open: 98.0, prevClose: 100.0),
        closeTo(-2.0, 1e-12),
      );
      expect(MarketRegimeService.gapPct(open: 100.0, prevClose: 100.0), 0.0);
    });

    test('returns 0.0 for a non-positive or invalid previous close', () {
      expect(MarketRegimeService.gapPct(open: 105.0, prevClose: 0.0), 0.0);
      expect(MarketRegimeService.gapPct(open: 105.0, prevClose: -10.0), 0.0);
      expect(
        MarketRegimeService.gapPct(open: 105.0, prevClose: double.nan),
        0.0,
      );
      expect(
        MarketRegimeService.gapPct(open: double.infinity, prevClose: 100.0),
        0.0,
      );
    });
  });

  group('MarketRegimeService.gapBucket', () {
    test('classifies gaps with the default thresholds and boundaries', () {
      expect(MarketRegimeService.gapBucket(0.0), 'NORMAL');
      expect(MarketRegimeService.gapBucket(0.49), 'NORMAL');
      expect(MarketRegimeService.gapBucket(-0.49), 'NORMAL');
      // 0.5% is the small-gap boundary (inclusive).
      expect(MarketRegimeService.gapBucket(0.5), 'GAP_UP_SMALL');
      expect(MarketRegimeService.gapBucket(0.99), 'GAP_UP_SMALL');
      expect(MarketRegimeService.gapBucket(-0.5), 'GAP_DOWN_SMALL');
      expect(MarketRegimeService.gapBucket(-0.99), 'GAP_DOWN_SMALL');
      // Any absolute gap >= maxAbsGapPct vetoes first, even when a large-gap
      // label would otherwise match.
      expect(MarketRegimeService.gapBucket(1.0), 'STAND_ASIDE');
      expect(MarketRegimeService.gapBucket(-1.0), 'STAND_ASIDE');
      expect(MarketRegimeService.gapBucket(2.0), 'STAND_ASIDE');
      expect(MarketRegimeService.gapBucket(-2.0), 'STAND_ASIDE');
    });

    test('reaches the large buckets when the absolute veto is loosened', () {
      const double maxAbs = 5.0;
      expect(
        MarketRegimeService.gapBucket(2.0, maxAbsGapPct: maxAbs),
        'GAP_UP_LARGE',
      );
      expect(
        MarketRegimeService.gapBucket(1.99, maxAbsGapPct: maxAbs),
        'GAP_UP_SMALL',
      );
      expect(
        MarketRegimeService.gapBucket(-1.5, maxAbsGapPct: maxAbs),
        'GAP_DOWN_LARGE',
      );
      expect(
        MarketRegimeService.gapBucket(-1.49, maxAbsGapPct: maxAbs),
        'GAP_DOWN_SMALL',
      );
      expect(
        MarketRegimeService.gapBucket(-5.0, maxAbsGapPct: maxAbs),
        'STAND_ASIDE',
      );
    });

    test('stands aside on non-finite gaps', () {
      expect(MarketRegimeService.gapBucket(double.nan), 'STAND_ASIDE');
      expect(MarketRegimeService.gapBucket(double.infinity), 'STAND_ASIDE');
      expect(
        MarketRegimeService.gapBucket(double.negativeInfinity),
        'STAND_ASIDE',
      );
    });
  });

  group('MarketRegimeService.computeCpr', () {
    test('derives pivot, central levels and width from previous-day values',
        () {
      final CprLevels cpr = MarketRegimeService.computeCpr(
        prevHigh: 120.0,
        prevLow: 90.0,
        prevClose: 100.0,
      );
      expect(cpr.pivot, closeTo(310.0 / 3.0, 1e-9));
      expect(cpr.bottomCentral, closeTo(105.0, 1e-9));
      expect(cpr.topCentral, closeTo(305.0 / 3.0, 1e-9));
      expect(cpr.widthPct, closeTo(100.0 / 31.0, 1e-9));
      // TC and BC are symmetric around the pivot by construction.
      expect(
        cpr.topCentral + cpr.bottomCentral,
        closeTo(2.0 * cpr.pivot, 1e-9),
      );
      expect(cpr.topCentral - cpr.pivot, closeTo(cpr.pivot - cpr.bottomCentral, 1e-9));
    });

    test('recomputes width for an asymmetric previous day', () {
      final CprLevels cpr = MarketRegimeService.computeCpr(
        prevHigh: 124.0,
        prevLow: 118.0,
        prevClose: 120.0,
      );
      expect(cpr.pivot, closeTo(362.0 / 3.0, 1e-9));
      expect(cpr.bottomCentral, closeTo(121.0, 1e-9));
      expect(cpr.widthPct, closeTo(100.0 / 181.0, 1e-9));
    });

    test('returns zero width for a flat previous day', () {
      final CprLevels cpr = MarketRegimeService.computeCpr(
        prevHigh: 100.0,
        prevLow: 100.0,
        prevClose: 100.0,
      );
      expect(cpr.pivot, 100.0);
      expect(cpr.topCentral, 100.0);
      expect(cpr.bottomCentral, 100.0);
      expect(cpr.widthPct, 0.0);
    });

    test('zeroes levels on non-finite input', () {
      final CprLevels cpr = MarketRegimeService.computeCpr(
        prevHigh: double.nan,
        prevLow: 118.0,
        prevClose: 120.0,
      );
      expect(cpr.pivot, 0.0);
      expect(cpr.topCentral, 0.0);
      expect(cpr.bottomCentral, 0.0);
      expect(cpr.widthPct, 0.0);

      final CprLevels infinite = MarketRegimeService.computeCpr(
        prevHigh: double.infinity,
        prevLow: 118.0,
        prevClose: 120.0,
      );
      expect(infinite.pivot, 0.0);
      expect(infinite.widthPct, 0.0);
    });
  });

  group('MarketRegimeService opening-range helpers', () {
    test('orWidthPct normalises width against the previous close', () {
      expect(
        MarketRegimeService.orWidthPct(
          orHigh: 120.0,
          orLow: 100.0,
          prevClose: 1000.0,
        ),
        closeTo(2.0, 1e-12),
      );
      expect(
        MarketRegimeService.orWidthPct(
          orHigh: 100.0,
          orLow: 120.0,
          prevClose: 1000.0,
        ),
        closeTo(2.0, 1e-12),
      );
      expect(
        MarketRegimeService.orWidthPct(
          orHigh: 120.0,
          orLow: 100.0,
          prevClose: 0.0,
        ),
        0.0,
      );
      expect(
        MarketRegimeService.orWidthPct(
          orHigh: double.nan,
          orLow: 100.0,
          prevClose: 1000.0,
        ),
        0.0,
      );
    });

    test('orAtrRatio normalises width against ATR(14)', () {
      expect(
        MarketRegimeService.orAtrRatio(
          orHigh: 140.0,
          orLow: 100.0,
          atr14d: 10.0,
        ),
        closeTo(4.0, 1e-12),
      );
      expect(
        MarketRegimeService.orAtrRatio(
          orHigh: 140.0,
          orLow: 100.0,
          atr14d: 0.0,
        ),
        0.0,
      );
      expect(
        MarketRegimeService.orAtrRatio(
          orHigh: 140.0,
          orLow: 100.0,
          atr14d: -2.0,
        ),
        0.0,
      );
      expect(
        MarketRegimeService.orAtrRatio(
          orHigh: 140.0,
          orLow: 100.0,
          atr14d: double.infinity,
        ),
        0.0,
      );
    });
  });

  group('MarketRegimeService VWAP helpers', () {
    test('vwapOf weights typical prices by volume', () {
      final List<CandleBar> bars = <CandleBar>[
        _flatBar(_time(9, 15), 100.0, volume: 100),
        _flatBar(_time(9, 20), 110.0, volume: 300),
      ];
      expect(MarketRegimeService.vwapOf(bars), closeTo(107.5, 1e-12));
    });

    test('vwapOf returns 0.0 without tradable volume', () {
      expect(MarketRegimeService.vwapOf(const <CandleBar>[]), 0.0);
      expect(
        MarketRegimeService.vwapOf(<CandleBar>[
          _flatBar(_time(9, 15), 100.0, volume: 0),
        ]),
        0.0,
      );
      expect(
        MarketRegimeService.vwapOf(<CandleBar>[
          _flatBar(_time(9, 15), 100.0, volume: 100),
          _flatBar(_time(9, 20), 110.0, volume: -100),
        ]),
        0.0,
      );
      expect(
        MarketRegimeService.vwapOf(<CandleBar>[
          _flatBar(_time(9, 15), double.nan, volume: 100),
        ]),
        0.0,
      );
    });

    test('sessionSigma is the volume-free population sigma around VWAP', () {
      final List<CandleBar> bars = <CandleBar>[
        _flatBar(_time(9, 15), 100.0),
        _flatBar(_time(9, 20), 102.0),
      ];
      // Deviations -1 and +1 around VWAP 101 -> population sigma 1.0.
      expect(
        MarketRegimeService.sessionSigma(bars: bars, vwap: 101.0),
        closeTo(1.0, 1e-12),
      );
      // Volume weights must not affect the sigma.
      final List<CandleBar> lopsided = <CandleBar>[
        _flatBar(_time(9, 15), 100.0, volume: 1),
        _flatBar(_time(9, 20), 102.0, volume: 1000000),
      ];
      expect(
        MarketRegimeService.sessionSigma(bars: lopsided, vwap: 101.0),
        closeTo(1.0, 1e-12),
      );
    });

    test('sessionSigma returns 0.0 on empty, NaN or non-finite VWAP input',
        () {
      final List<CandleBar> bars = <CandleBar>[
        _flatBar(_time(9, 15), 100.0),
      ];
      expect(MarketRegimeService.sessionSigma(bars: const <CandleBar>[], vwap: 100.0), 0.0);
      expect(
        MarketRegimeService.sessionSigma(bars: bars, vwap: double.nan),
        0.0,
      );
      expect(
        MarketRegimeService.sessionSigma(
          bars: <CandleBar>[_flatBar(_time(9, 15), double.nan)],
          vwap: 100.0,
        ),
        0.0,
      );
    });

    test('vwapSigma returns a signed z-score and guards sigma', () {
      expect(
        MarketRegimeService.vwapSigma(price: 110.0, vwap: 100.0, sigma: 5.0),
        closeTo(2.0, 1e-12),
      );
      expect(
        MarketRegimeService.vwapSigma(price: 90.0, vwap: 100.0, sigma: 5.0),
        closeTo(-2.0, 1e-12),
      );
      expect(
        MarketRegimeService.vwapSigma(price: 100.0, vwap: 100.0, sigma: 5.0),
        0.0,
      );
      expect(
        MarketRegimeService.vwapSigma(price: 110.0, vwap: 100.0, sigma: 0.0),
        0.0,
      );
      expect(
        MarketRegimeService.vwapSigma(price: 110.0, vwap: 100.0, sigma: -5.0),
        0.0,
      );
      expect(
        MarketRegimeService.vwapSigma(
          price: double.nan,
          vwap: 100.0,
          sigma: 5.0,
        ),
        0.0,
      );
      expect(
        MarketRegimeService.vwapSigma(
          price: 110.0,
          vwap: double.nan,
          sigma: 5.0,
        ),
        0.0,
      );
      expect(
        MarketRegimeService.vwapSigma(
          price: 110.0,
          vwap: 100.0,
          sigma: double.infinity,
        ),
        0.0,
      );
    });
  });

  group('MarketRegimeService.breakoutVolumeRatio', () {
    List<CandleBar> barsWithVolumes(List<int> volumes) {
      return List<CandleBar>.generate(volumes.length, (int i) {
        return _flatBar(_time(9, 15), 100.0 + i, volume: volumes[i]);
      });
    }

    test('divides breakout volume by the prior lookback mean', () {
      final List<CandleBar> bars =
          barsWithVolumes(<int>[100, 200, 300, 600]);
      expect(
        MarketRegimeService.breakoutVolumeRatio(
          bars: bars,
          breakoutIndex: 3,
          lookback: 2,
        ),
        closeTo(2.4, 1e-12),
      );

      final List<CandleBar> fifteen = List<CandleBar>.generate(15, (int i) {
        return _flatBar(_time(9, 15), 100.0 + i, volume: i == 14 ? 300 : 100);
      });
      expect(
        MarketRegimeService.breakoutVolumeRatio(
          bars: fifteen,
          breakoutIndex: 14,
        ),
        closeTo(3.0, 1e-12),
      );
    });

    test('returns neutral 1.0 without enough prior bars', () {
      final List<CandleBar> bars =
          barsWithVolumes(<int>[100, 200, 300, 600]);
      // Fewer than lookback prior bars.
      expect(
        MarketRegimeService.breakoutVolumeRatio(
          bars: bars,
          breakoutIndex: 2,
          lookback: 10,
        ),
        1.0,
      );
      expect(
        MarketRegimeService.breakoutVolumeRatio(
          bars: bars,
          breakoutIndex: 0,
          lookback: 10,
        ),
        1.0,
      );
      // Invalid indices or lookback.
      expect(
        MarketRegimeService.breakoutVolumeRatio(bars: bars, breakoutIndex: -1),
        1.0,
      );
      expect(
        MarketRegimeService.breakoutVolumeRatio(bars: bars, breakoutIndex: 4),
        1.0,
      );
      expect(
        MarketRegimeService.breakoutVolumeRatio(
          bars: bars,
          breakoutIndex: 3,
          lookback: 0,
        ),
        1.0,
      );
    });

    test('returns neutral 1.0 when the prior mean volume is zero', () {
      final List<CandleBar> bars = List<CandleBar>.generate(15, (int i) {
        return _flatBar(_time(9, 15), 100.0 + i, volume: 0);
      });
      expect(
        MarketRegimeService.breakoutVolumeRatio(
          bars: bars,
          breakoutIndex: 14,
        ),
        1.0,
      );
    });
  });

  group('MarketRegimeService.projectedRvol', () {
    test('divides today by the time-matched history mean', () {
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 300,
          cumulativeVolumeHistorySameMinute: <int>[100, 200],
        ),
        closeTo(2.0, 1e-12),
      );
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 0,
          cumulativeVolumeHistorySameMinute: <int>[100, 200],
        ),
        0.0,
      );
    });

    test('defaults to neutral 1.0 when history is unusable', () {
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 300,
          cumulativeVolumeHistorySameMinute: const <int>[],
        ),
        1.0,
      );
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 300,
          cumulativeVolumeHistorySameMinute: <int>[0, 0],
        ),
        1.0,
      );
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 300,
          cumulativeVolumeHistorySameMinute: <int>[100, -100],
        ),
        1.0,
      );
    });

    test('clamps the ratio into 0..50', () {
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 25,
          cumulativeVolumeHistorySameMinute: <int>[1],
        ),
        closeTo(25.0, 1e-12),
      );
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: 10000,
          cumulativeVolumeHistorySameMinute: <int>[100],
        ),
        50.0,
      );
      expect(
        MarketRegimeService.projectedRvol(
          cumulativeVolumeToday: -50,
          cumulativeVolumeHistorySameMinute: <int>[100],
        ),
        0.0,
      );
    });
  });

  group('MarketRegimeService time helpers', () {
    test('isWithinEntryWindows is start-inclusive and end-exclusive', () {
      const String windows = '09:30-11:00,13:45-14:45';
      expect(MarketRegimeService.isWithinEntryWindows('09:29', windows), isFalse);
      expect(MarketRegimeService.isWithinEntryWindows('09:30', windows), isTrue);
      expect(MarketRegimeService.isWithinEntryWindows('10:59', windows), isTrue);
      expect(MarketRegimeService.isWithinEntryWindows('11:00', windows), isFalse);
      expect(MarketRegimeService.isWithinEntryWindows('13:45', windows), isTrue);
      expect(MarketRegimeService.isWithinEntryWindows('14:44', windows), isTrue);
      expect(MarketRegimeService.isWithinEntryWindows('14:45', windows), isFalse);
      expect(MarketRegimeService.isWithinEntryWindows('12:00', windows), isFalse);
    });

    test('isWithinEntryWindows tolerates whitespace and the config CSV', () {
      expect(
        MarketRegimeService.isWithinEntryWindows(
          ' 10:15 ',
          ' 09:30 - 11:00 , 13:45-14:45 ',
        ),
        isTrue,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows(
          '10:15',
          const EnhancementConfig().entryWindows,
        ),
        isTrue,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows(
          '12:00',
          const EnhancementConfig().entryWindows,
        ),
        isFalse,
      );
    });

    test('isWithinEntryWindows returns false on malformed input', () {
      expect(
        MarketRegimeService.isWithinEntryWindows('10:00', ''),
        isFalse,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows('10:00', '09:30'),
        isFalse,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows('10:00', '11:00-09:00'),
        isFalse,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows('10:00', '09:30-11:00,nope'),
        isFalse,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows('24:00', '09:30-11:00'),
        isFalse,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows('9:5', '09:30-11:00'),
        isFalse,
      );
      expect(
        MarketRegimeService.isWithinEntryWindows('10:00', '09:30-11:60'),
        isFalse,
      );
    });

    test('isTimeAtOrAfter compares minute-of-day and guards parsing', () {
      expect(MarketRegimeService.isTimeAtOrAfter('14:30', '14:30'), isTrue);
      expect(MarketRegimeService.isTimeAtOrAfter('14:31', '14:30'), isTrue);
      expect(MarketRegimeService.isTimeAtOrAfter('14:29', '14:30'), isFalse);
      expect(MarketRegimeService.isTimeAtOrAfter('09:15', '14:30'), isFalse);
      expect(MarketRegimeService.isTimeAtOrAfter('bad', '14:30'), isFalse);
      expect(MarketRegimeService.isTimeAtOrAfter('14:30', 'bad'), isFalse);
    });

    test('istNow shifts UTC by +05:30 and keeps IST wall-clock components', () {
      final DateTime result = MarketRegimeService.istNow(
        DateTime.utc(2026, 12, 1, 9, 0),
      );
      expect(result.isUtc, isTrue);
      expect(result.day, 1);
      expect(result.hour, 14);
      expect(result.minute, 30);
    });

    test('istNow rolls into the next IST day across UTC midnight', () {
      final DateTime result = MarketRegimeService.istNow(
        DateTime.utc(2026, 12, 1, 20, 0),
      );
      expect(result.day, 2);
      expect(result.hour, 1);
      expect(result.minute, 30);
    });

    test('istNow converts local input to UTC before shifting', () {
      final DateTime localInput = DateTime(2026, 12, 1, 9, 0);
      final DateTime expected = localInput
          .toUtc()
          .add(const Duration(hours: 5, minutes: 30));
      expect(MarketRegimeService.istNow(localInput), expected);
    });

    test('istNow defaults to the current instant', () {
      final DateTime now = DateTime.now();
      final DateTime result = MarketRegimeService.istNow();
      expect(result.isUtc, isTrue);
      expect(
        result.difference(now).inMinutes,
        closeTo(330, 1),
      );
    });
  });

  group('MarketRegimeService.build', () {
    test('builds a consistent snapshot from synthetic 5m and daily bars', () {
      final MarketRegime regime = _buildRegime();

      // Gap: (121 - 120) / 120 * 100 = 5/6%.
      expect(regime.gapPct, closeTo(5.0 / 6.0, 1e-9));
      expect(regime.gapBucket, 'GAP_UP_SMALL');

      // Daily true range is exactly 4 for every bar -> ATR(14) = 4.
      expect(regime.atr14d, closeTo(4.0, 1e-12));

      // Opening range 09:15-09:30 inclusive is 99..104 -> width 5.
      // OR/ATR = 5 / 4 = 1.25.
      expect(regime.orAtrRatio, closeTo(1.25, 1e-12));

      // Typical prices 100..114 with equal volume -> VWAP 107.
      expect(regime.vwap, closeTo(107.0, 1e-12));
      final double expectedSigma = math.sqrt(280.0 / 15.0);
      expect(
        regime.vwapSigma,
        closeTo(7.0 / expectedSigma, 1e-9),
      );

      // CPR: HH = 124, LL = 118, C = 120 -> width = 100/181 %.
      expect(regime.cprWidthPct, closeTo(100.0 / 181.0, 1e-12));

      // Bar 14 volume is the mean of bars 4..13 (all 1000) -> 1.0.
      expect(regime.breakoutVolumeRatio, closeTo(1.0, 1e-12));

      // 30000 / mean(10000, 20000, 30000) = 1.5.
      expect(regime.rvolProjected, closeTo(1.5, 1e-12));

      expect(regime.prevDayHigh, 124.0);
      expect(regime.prevDayLow, 118.0);
      expect(regime.prevDayClose, 120.0);
      expect(regime.indexAligned, isTrue);
      expect(regime.breadthPositive, isTrue);
      expect(regime.indiaVix, 16.5);

      _expectAllFinite(regime);
      expect(regime.notes, isNotEmpty);
      final String log = regime.notes.join(' | ');
      expect(log, contains('GAP_UP_SMALL'));
      expect(log, contains('ATR14D'));
      expect(log, contains('OR/ATR'));
      expect(log, contains('VWAP'));
      expect(log, contains('CPR'));
      expect(log, contains('WIDE'));
    });

    test('uses the last bar as the default breakout index', () {
      final List<CandleBar> intraday = _syntheticIntraday();
      intraday[14] = CandleBar(
        time: intraday[14].time,
        open: 114.0,
        high: 115.0,
        low: 113.0,
        close: 114.0,
        volume: 2500,
      );
      final MarketRegime regime = _buildRegime(intraday: intraday);
      // Prior 10 volumes (bars 4..13) are all 1000.
      expect(regime.breakoutVolumeRatio, closeTo(2.5, 1e-12));
    });

    test('returns neutral breakout ratio when prior history is short', () {
      final MarketRegime regime = _buildRegime(breakoutIndex: 5);
      expect(regime.breakoutVolumeRatio, 1.0);
    });

    test('honours custom gap thresholds from the enhancement config', () {
      final MarketRegime regime = _buildRegime(
        dayOpen: 102.0,
        prevDayClose: 100.0,
        config: const EnhancementConfig(maxAbsGapPct: 5.0),
      );
      expect(regime.gapPct, closeTo(2.0, 1e-12));
      expect(regime.gapBucket, 'GAP_UP_LARGE');
    });

    test('keeps every field finite for empty inputs', () {
      final MarketRegime regime = MarketRegimeService.build(
        intradayBars: const <CandleBar>[],
        dailyBars: const <CandleBar>[],
        prevDayHigh: 110.0,
        prevDayLow: 90.0,
        prevDayClose: 100.0,
        dayOpen: 101.0,
        indexAligned: false,
        breadthPositive: false,
        indiaVix: 18.0,
        cumulativeVolumeToday: 0,
        cumulativeVolumeHistorySameMinute: const <int>[],
      );
      _expectAllFinite(regime);
      expect(regime.gapPct, closeTo(1.0, 1e-12));
      expect(regime.gapBucket, 'STAND_ASIDE');
      expect(regime.atr14d, 0.0);
      expect(regime.orAtrRatio, 0.0);
      expect(regime.breakoutVolumeRatio, 1.0);
      expect(regime.rvolProjected, 1.0);
      expect(regime.vwap, 0.0);
      expect(regime.vwapSigma, 0.0);
      expect(regime.prevDayHigh, 110.0);
      expect(regime.prevDayLow, 90.0);
      expect(regime.prevDayClose, 100.0);
      expect(regime.indiaVix, 18.0);
      final String log = regime.notes.join(' | ');
      expect(log, contains('no intraday bars'));
      expect(log, contains('ATR14D unavailable'));
      expect(log, contains('RVOL history empty'));
    });

    test('clamps NaN and Infinity inputs to finite values', () {
      final List<CandleBar> intraday = <CandleBar>[
        CandleBar(
          time: DateTime(2026, 12, 1, 9, 15),
          open: double.nan,
          high: double.infinity,
          low: double.negativeInfinity,
          close: double.nan,
          volume: 10,
        ),
        _bar(
          time: DateTime(2026, 12, 1, 9, 20),
          open: 100.0,
          high: 101.0,
          low: 99.0,
          close: 100.0,
          volume: 20,
        ),
      ];
      final List<CandleBar> daily = _syntheticDaily();
      daily[daily.length - 1] = _bar(
        time: daily.last.time,
        open: 119.0,
        high: double.nan,
        low: 117.0,
        close: 119.0,
      );

      final MarketRegime regime = MarketRegimeService.build(
        intradayBars: intraday,
        dailyBars: daily,
        prevDayHigh: double.nan,
        prevDayLow: double.infinity,
        prevDayClose: double.negativeInfinity,
        dayOpen: double.nan,
        indexAligned: false,
        breadthPositive: false,
        indiaVix: double.nan,
        cumulativeVolumeToday: 0,
        cumulativeVolumeHistorySameMinute: <int>[0, 0],
      );

      _expectAllFinite(regime);
      expect(regime.gapPct, 0.0);
      expect(regime.gapBucket, 'NORMAL');
      expect(regime.atr14d, 0.0);
      expect(regime.orAtrRatio, 0.0);
      expect(regime.vwap, 0.0);
      expect(regime.vwapSigma, 0.0);
      expect(regime.cprWidthPct, 0.0);
      expect(regime.prevDayHigh, 0.0);
      expect(regime.prevDayLow, 0.0);
      expect(regime.prevDayClose, 0.0);
      expect(regime.indiaVix, 0.0);
      expect(regime.breakoutVolumeRatio, 1.0);
      expect(regime.rvolProjected, 1.0);
    });
  });
}
