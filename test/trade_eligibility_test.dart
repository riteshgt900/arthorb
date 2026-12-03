import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/models/enhancement_config.dart';
import 'package:day_trader_mobile/services/trade_eligibility.dart';

/// Production defaults: every gate enabled at its conservative threshold.
const EnhancementConfig _defaultConfig = EnhancementConfig();

/// Every gate disabled — the "a toxic input must still pass" control.
const EnhancementConfig _allGatesOff = EnhancementConfig(
  enableCloseConfirmGate: false,
  enableVolumeConfirmGate: false,
  enableRvolGate: false,
  enableIndexAlignmentGate: false,
  enableOrWidthFilter: false,
  enableGapFilter: false,
  enableVwapSigmaGate: false,
  enableCprRegimeFilter: false,
  enableTimeWindows: false,
  enableVixRegimeFilter: false,
  enableEventBlackout: false,
  enableFnoBanFilter: false,
  enableLiquidityFilter: false,
  enableCostGate: false,
  enableForwardRiskGuard: false,
  enableOptionIvGate: false,
  enableOptionThetaClock: false,
  eventBlackoutCsv: '2026-12-01',
  fnoBanCsv: 'RELIANCE',
);

/// Baseline decision time: 2026-12-01 (IST) at 10:15, inside the morning window.
final DateTime _cleanNow = DateTime(2026, 12, 1, 10, 15);

/// A fully-qualified equity input that trips no gate under [_defaultConfig].
///
/// Override a single parameter to isolate the gate under test. `indexAligned`
/// defaults to the direction-appropriate value (`isLong`), so the baseline is
/// clean for both longs and shorts.
GateInput cleanEquityInput({
  String symbol = 'RELIANCE.NS',
  bool isLong = true,
  DateTime? istNow,
  double price = 2500.0,
  double stopDistance = 25.0,
  double targetDistance = 50.0,
  double atr14d = 20.0,
  double gapPct = 0.25,
  double orAtrRatio = 0.35,
  double breakoutVolumeRatio = 1.8,
  double rvolProjected = 2.0,
  double vwapSigma = 0.5,
  double cprWidthPct = 0.20,
  double indiaVix = 14.5,
  double turnoverLakhs = 500.0,
  double spreadPct = 0.02,
  bool closeConfirmed = true,
  bool? indexAligned,
  bool breadthPositive = true,
  double capitalBudget = 500000.0,
  double roundTripCost = 2.0, // per-share charges (total round-trip ÷ quantity)
  double dailyRealizedPnl = 0.0,
  double maxDailyLoss = 5000.0,
  bool isOption = false,
  bool isExpiryDay = false,
  double optionPremium = 120.0,
  double optionDelta = 0.50,
  double? ivPercentile,
}) {
  return GateInput(
    symbol: symbol,
    isLong: isLong,
    istNow: istNow ?? _cleanNow,
    price: price,
    stopDistance: stopDistance,
    targetDistance: targetDistance,
    atr14d: atr14d,
    gapPct: gapPct,
    orAtrRatio: orAtrRatio,
    breakoutVolumeRatio: breakoutVolumeRatio,
    rvolProjected: rvolProjected,
    vwapSigma: vwapSigma,
    cprWidthPct: cprWidthPct,
    indiaVix: indiaVix,
    turnoverLakhs: turnoverLakhs,
    spreadPct: spreadPct,
    closeConfirmed: closeConfirmed,
    indexAligned: indexAligned ?? isLong,
    breadthPositive: breadthPositive,
    capitalBudget: capitalBudget,
    roundTripCost: roundTripCost,
    dailyRealizedPnl: dailyRealizedPnl,
    maxDailyLoss: maxDailyLoss,
    isOption: isOption,
    isExpiryDay: isExpiryDay,
    optionPremium: optionPremium,
    optionDelta: optionDelta,
    ivPercentile: ivPercentile,
  );
}

/// A clean NFO long-premium input (underlying context still clean).
GateInput cleanOptionInput({
  bool isLong = true,
  DateTime? istNow,
  bool isExpiryDay = false,
  double optionPremium = 120.0,
  double optionDelta = 0.50,
  double? ivPercentile = 50.0,
  double indiaVix = 14.5,
}) {
  return cleanEquityInput(
    isOption: true,
    isLong: isLong,
    istNow: istNow,
    isExpiryDay: isExpiryDay,
    optionPremium: optionPremium,
    optionDelta: optionDelta,
    ivPercentile: ivPercentile,
    indiaVix: indiaVix,
  );
}

/// Deliberately toxic equity setup: every major gate must veto it.
GateInput toxicEquityInput() {
  return cleanEquityInput(
    istNow: DateTime(2026, 12, 1, 15, 30),
    closeConfirmed: false,
    breakoutVolumeRatio: 0.4,
    rvolProjected: 0.5,
    indexAligned: false,
    atr14d: 20.0,
    orAtrRatio: 0.90,
    gapPct: -3.0,
    vwapSigma: 3.5,
    cprWidthPct: 0.90,
    indiaVix: 30.0,
    turnoverLakhs: 2.0,
    price: 40.0,
    spreadPct: 0.20,
    stopDistance: 0.1,
    targetDistance: 50.0,
    roundTripCost: 500.0,
    capitalBudget: 100000.0,
    dailyRealizedPnl: -9000.0,
  );
}

/// Config that also arms the event-blackout and F&O-ban gates.
EnhancementConfig toxicConfig() {
  return const EnhancementConfig(
    eventBlackoutCsv: '2026-12-01',
    fnoBanCsv: 'RELIANCE',
  );
}

bool _hasBlockerPrefix(GateResult result, String prefix) =>
    result.blockers.any((String blocker) => blocker.startsWith(prefix));

bool _hasWarningPrefix(GateResult result, String prefix) =>
    result.warnings.any((String warning) => warning.startsWith(prefix));

void main() {
  group('Clean baseline', () {
    test('clean equity long passes with a perfect score', () {
      final GateInput input = cleanEquityInput();
      final GateResult result =
          TradeEligibility.evaluate(input, _defaultConfig);

      expect(result.passed, isTrue);
      expect(result.blockers, isEmpty);
      expect(result.warnings, isEmpty);
      expect(result.score, 10);
      expect(TradeEligibility.score(input, _defaultConfig), 10);
      expect(TradeEligibility.score(input, _defaultConfig), result.score);
    });

    test('clean equity short passes (index divergence is direction-aware)', () {
      final GateResult result =
          TradeEligibility.evaluate(cleanEquityInput(isLong: false), _defaultConfig);

      expect(result.passed, isTrue);
      expect(result.blockers, isEmpty);
      expect(result.score, 10);
    });

    test('GateResult.clean is the passing sentinel', () {
      expect(GateResult.clean.passed, isTrue);
      expect(GateResult.clean.score, 10);
      expect(GateResult.clean.blockers, isEmpty);
      expect(GateResult.clean.warnings, isEmpty);
    });

    test('clean option long passes with a perfect score', () {
      final GateResult result =
          TradeEligibility.evaluate(cleanOptionInput(), _defaultConfig);

      expect(result.passed, isTrue);
      expect(result.blockers, isEmpty);
      expect(result.warnings, isEmpty);
      expect(result.score, 10);
    });
  });

  group('Hard gate vetoes', () {
    test('close-confirm gate blocks unconfirmed opening-range breaks', () {
      final GateInput input = cleanEquityInput(closeConfirmed: false);
      final GateResult result =
          TradeEligibility.evaluate(input, _defaultConfig);

      expect(result.passed, isFalse);
      expect(
        result.blockers,
        contains(
          'Close-confirm gate: opening-range break not confirmed by a 5m close',
        ),
      );

      final GateResult disabled = TradeEligibility.evaluate(
        input,
        const EnhancementConfig(enableCloseConfirmGate: false),
      );
      expect(disabled.passed, isTrue);
    });

    test('volume gate requires the breakout volume multiple', () {
      final GateInput input = cleanEquityInput(breakoutVolumeRatio: 1.1);
      final GateResult result =
          TradeEligibility.evaluate(input, _defaultConfig);

      expect(result.passed, isFalse);
      expect(
        result.blockers,
        contains('Volume gate: breakout volume 1.1x < 1.5x'),
      );

      expect(
        TradeEligibility.evaluate(
          input,
          const EnhancementConfig(enableVolumeConfirmGate: false),
        ).passed,
        isTrue,
      );
    });

    test('projected RVOL gate requires the minimum relative volume', () {
      final GateInput input = cleanEquityInput(rvolProjected: 1.2);
      final GateResult result =
          TradeEligibility.evaluate(input, _defaultConfig);

      expect(result.passed, isFalse);
      expect(
        result.blockers,
        contains('RVOL gate: projected RVOL 1.2x < 1.5x'),
      );

      expect(
        TradeEligibility.evaluate(
          input,
          const EnhancementConfig(enableRvolGate: false),
        ).passed,
        isTrue,
      );
    });

    test('index alignment gate enforces direction-aware index context', () {
      final GateInput misalignedLong = cleanEquityInput(indexAligned: false);
      final GateResult longResult =
          TradeEligibility.evaluate(misalignedLong, _defaultConfig);
      expect(longResult.passed, isFalse);
      expect(_hasBlockerPrefix(longResult, 'Index alignment gate:'), isTrue);

      final GateInput alignedShort =
          cleanEquityInput(isLong: false, indexAligned: true);
      final GateResult shortResult =
          TradeEligibility.evaluate(alignedShort, _defaultConfig);
      expect(shortResult.passed, isFalse);
      expect(_hasBlockerPrefix(shortResult, 'Index alignment gate:'), isTrue);

      const EnhancementConfig disabled =
          EnhancementConfig(enableIndexAlignmentGate: false);
      expect(TradeEligibility.evaluate(misalignedLong, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(alignedShort, disabled).passed, isTrue);
    });

    test('OR-width gate enforces the ATR band', () {
      final GateInput tooNarrow = cleanEquityInput(orAtrRatio: 0.10);
      final GateResult narrowResult =
          TradeEligibility.evaluate(tooNarrow, _defaultConfig);
      expect(narrowResult.passed, isFalse);
      expect(_hasBlockerPrefix(narrowResult, 'OR-width gate:'), isTrue);

      final GateInput tooWide = cleanEquityInput(orAtrRatio: 0.90);
      final GateResult wideResult =
          TradeEligibility.evaluate(tooWide, _defaultConfig);
      expect(wideResult.passed, isFalse);
      expect(_hasBlockerPrefix(wideResult, 'OR-width gate:'), isTrue);

      const EnhancementConfig disabled =
          EnhancementConfig(enableOrWidthFilter: false);
      expect(TradeEligibility.evaluate(tooNarrow, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(tooWide, disabled).passed, isTrue);

      // Band edges are inclusive.
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(orAtrRatio: 0.15),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(orAtrRatio: 0.60),
          _defaultConfig,
        ).passed,
        isTrue,
      );
    });

    test('OR-width gate warns instead of blocking when ATR is unavailable', () {
      final GateResult result = TradeEligibility.evaluate(
        cleanEquityInput(atr14d: 0),
        _defaultConfig,
      );

      expect(result.passed, isTrue);
      expect(
        result.warnings,
        contains('ATR unavailable — OR-width gate skipped'),
      );
      expect(result.score, 9);
    });

    test('gap gate blocks oversized and wrong-direction gaps', () {
      final GateInput oversized = cleanEquityInput(gapPct: 2.0);
      final GateResult oversizedResult =
          TradeEligibility.evaluate(oversized, _defaultConfig);
      expect(oversizedResult.passed, isFalse);
      expect(_hasBlockerPrefix(oversizedResult, 'Gap gate:'), isTrue);

      // Relax the absolute cap so the directional rules are exercised alone.
      const EnhancementConfig relaxed =
          EnhancementConfig(maxAbsGapPct: 10.0);
      final GateInput gapDown = cleanEquityInput(gapPct: -1.8);
      final GateResult gapDownResult =
          TradeEligibility.evaluate(gapDown, relaxed);
      expect(gapDownResult.passed, isFalse);
      expect(_hasBlockerPrefix(gapDownResult, 'Gap gate:'), isTrue);

      final GateInput gapUp = cleanEquityInput(isLong: false, gapPct: 1.8);
      final GateResult gapUpResult = TradeEligibility.evaluate(gapUp, relaxed);
      expect(gapUpResult.passed, isFalse);
      expect(_hasBlockerPrefix(gapUpResult, 'Gap gate:'), isTrue);

      expect(
        TradeEligibility.evaluate(
          oversized,
          const EnhancementConfig(enableGapFilter: false),
        ).passed,
        isTrue,
      );
    });

    test('VWAP sigma gate blocks over-extended entries', () {
      final GateInput extendedLong = cleanEquityInput(vwapSigma: 2.5);
      final GateResult longResult =
          TradeEligibility.evaluate(extendedLong, _defaultConfig);
      expect(longResult.passed, isFalse);
      expect(_hasBlockerPrefix(longResult, 'VWAP gate:'), isTrue);

      final GateInput extendedShort =
          cleanEquityInput(isLong: false, vwapSigma: -2.5);
      final GateResult shortResult =
          TradeEligibility.evaluate(extendedShort, _defaultConfig);
      expect(shortResult.passed, isFalse);
      expect(_hasBlockerPrefix(shortResult, 'VWAP gate:'), isTrue);

      const EnhancementConfig disabled =
          EnhancementConfig(enableVwapSigmaGate: false);
      expect(TradeEligibility.evaluate(extendedLong, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(extendedShort, disabled).passed, isTrue);
    });

    test('CPR gate blocks wide CPR and warns on the mid zone', () {
      final GateInput wide = cleanEquityInput(cprWidthPct: 0.60);
      final GateResult wideResult =
          TradeEligibility.evaluate(wide, _defaultConfig);
      expect(wideResult.passed, isFalse);
      expect(
        wideResult.blockers,
        contains('CPR gate: wide CPR (0.6%) — stand down'),
      );
      expect(
        TradeEligibility.evaluate(
          wide,
          const EnhancementConfig(enableCprRegimeFilter: false),
        ).passed,
        isTrue,
      );

      final GateResult midResult = TradeEligibility.evaluate(
        cleanEquityInput(cprWidthPct: 0.35),
        _defaultConfig,
      );
      expect(midResult.passed, isTrue);
      expect(_hasWarningPrefix(midResult, 'CPR gate:'), isTrue);
      expect(midResult.score, 9);

      final GateResult narrowResult = TradeEligibility.evaluate(
        cleanEquityInput(cprWidthPct: 0.20),
        _defaultConfig,
      );
      expect(narrowResult.passed, isTrue);
      expect(narrowResult.score, 10);
      expect(narrowResult.warnings, isEmpty);
    });

    test('time gate enforces entry windows and the last-entry cut-off', () {
      final GateInput outsideWindow =
          cleanEquityInput(istNow: DateTime(2026, 12, 1, 12, 0));
      final GateResult outsideResult =
          TradeEligibility.evaluate(outsideWindow, _defaultConfig);
      expect(outsideResult.passed, isFalse);
      expect(_hasBlockerPrefix(outsideResult, 'Time gate:'), isTrue);

      // 14:00 is inside the afternoon window but equals the last-entry cut-off.
      final GateResult atCutoff = TradeEligibility.evaluate(
        cleanEquityInput(istNow: DateTime(2026, 12, 1, 14, 0)),
        _defaultConfig,
      );
      expect(
        atCutoff.blockers,
        contains('Time gate: past last-entry 14:00'),
      );

      // Window bounds are inclusive: 11:00 is allowed, 11:01 is not.
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(istNow: DateTime(2026, 12, 1, 11, 0)),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(istNow: DateTime(2026, 12, 1, 11, 1)),
          _defaultConfig,
        ).passed,
        isFalse,
      );

      expect(
        TradeEligibility.evaluate(
          outsideWindow,
          const EnhancementConfig(enableTimeWindows: false),
        ).passed,
        isTrue,
      );
    });

    test('time gate degrades to warnings on malformed time config', () {
      const EnhancementConfig malformed = EnhancementConfig(
        entryWindows: 'bad-window',
        lastEntryTime: 'nope',
      );
      final GateResult result =
          TradeEligibility.evaluate(cleanEquityInput(), malformed);

      expect(result.passed, isTrue);
      expect(_hasWarningPrefix(result, 'Time gate:'), isTrue);
      expect(
        result.warnings.where((String w) => w.startsWith('Time gate:')).length,
        greaterThanOrEqualTo(2),
      );
    });

    test('VIX gate blocks longs above the ceiling but not shorts', () {
      final GateInput hotVix = cleanEquityInput(indiaVix: 25.0);
      final GateResult longResult =
          TradeEligibility.evaluate(hotVix, _defaultConfig);
      expect(longResult.passed, isFalse);
      expect(_hasBlockerPrefix(longResult, 'VIX gate:'), isTrue);

      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(isLong: false, indiaVix: 25.0),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          hotVix,
          const EnhancementConfig(enableVixRegimeFilter: false),
        ).passed,
        isTrue,
      );
    });

    test('event blackout gate blocks configured dates', () {
      const EnhancementConfig eventConfig = EnhancementConfig(
        eventBlackoutCsv: '2026-11-27,2026-12-01',
      );
      final GateResult result =
          TradeEligibility.evaluate(cleanEquityInput(), eventConfig);

      expect(result.passed, isFalse);
      expect(
        result.blockers,
        contains('Event gate: 2026-12-01 is an event-blackout date'),
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(istNow: DateTime(2026, 12, 2, 10, 15)),
          eventConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(),
          const EnhancementConfig(
            eventBlackoutCsv: '2026-12-01',
            enableEventBlackout: false,
          ),
        ).passed,
        isTrue,
      );
    });

    test('F&O ban gate strips exchange suffixes before matching', () {
      const EnhancementConfig banConfig =
          EnhancementConfig(fnoBanCsv: 'reliance, INFY');
      final GateInput reliance = cleanEquityInput();
      final GateResult result =
          TradeEligibility.evaluate(reliance, banConfig);

      expect(result.passed, isFalse);
      expect(
        result.blockers,
        contains('F&O ban gate: RELIANCE is on the exchange F&O ban list'),
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(symbol: 'TCS.NS'),
          banConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(symbol: 'INFY.BO'),
          banConfig,
        ).passed,
        isFalse,
      );
      expect(
        TradeEligibility.evaluate(
          reliance,
          const EnhancementConfig(
            fnoBanCsv: 'RELIANCE',
            enableFnoBanFilter: false,
          ),
        ).passed,
        isTrue,
      );
    });

    test('liquidity gate enforces turnover, price and spread limits', () {
      final GateInput thinTurnover = cleanEquityInput(turnoverLakhs: 5.0);
      final GateResult turnoverResult =
          TradeEligibility.evaluate(thinTurnover, _defaultConfig);
      expect(turnoverResult.passed, isFalse);
      expect(
        _hasBlockerPrefix(turnoverResult, 'Liquidity gate:'),
        isTrue,
      );

      final GateInput lowPrice = cleanEquityInput(price: 30.0);
      final GateResult priceResult =
          TradeEligibility.evaluate(lowPrice, _defaultConfig);
      expect(priceResult.passed, isFalse);
      expect(_hasBlockerPrefix(priceResult, 'Liquidity gate:'), isTrue);

      final GateInput wideSpread = cleanEquityInput(spreadPct: 0.10);
      final GateResult spreadResult =
          TradeEligibility.evaluate(wideSpread, _defaultConfig);
      expect(spreadResult.passed, isFalse);
      expect(_hasBlockerPrefix(spreadResult, 'Liquidity gate:'), isTrue);

      const EnhancementConfig disabled =
          EnhancementConfig(enableLiquidityFilter: false);
      expect(TradeEligibility.evaluate(thinTurnover, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(lowPrice, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(wideSpread, disabled).passed, isTrue);
    });

    test('cost gate enforces stop width, charge-to-risk and target-to-cost', () {
      final GateInput tightStop =
          cleanEquityInput(stopDistance: 5.0, targetDistance: 10.0);
      final GateResult stopResult =
          TradeEligibility.evaluate(tightStop, _defaultConfig);
      expect(stopResult.passed, isFalse);
      expect(
        stopResult.blockers,
        contains('Cost gate: stop 0.2% of price < 0.4% minimum'),
      );

      final GateInput expensive = cleanEquityInput(roundTripCost: 400.0);
      final GateResult costResult =
          TradeEligibility.evaluate(expensive, _defaultConfig);
      expect(costResult.passed, isFalse);
      expect(_hasBlockerPrefix(costResult, 'Cost gate:'), isTrue);

      final GateInput smallTarget = cleanEquityInput(targetDistance: 5.0);
      final GateResult targetResult =
          TradeEligibility.evaluate(smallTarget, _defaultConfig);
      expect(targetResult.passed, isFalse);
      expect(_hasBlockerPrefix(targetResult, 'Cost gate:'), isTrue);

      const EnhancementConfig disabled =
          EnhancementConfig(enableCostGate: false);
      expect(TradeEligibility.evaluate(tightStop, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(expensive, disabled).passed, isTrue);
      expect(TradeEligibility.evaluate(smallTarget, disabled).passed, isTrue);
    });

    test('forward risk guard blocks a trade that breaches the daily loss cap',
        () {
      final GateInput atRisk = cleanEquityInput(
        dailyRealizedPnl: -4000.0,
        maxDailyLoss: 5000.0,
      );
      final GateResult result =
          TradeEligibility.evaluate(atRisk, _defaultConfig);

      expect(result.passed, isFalse);
      expect(result.blockers, hasLength(1));
      expect(_hasBlockerPrefix(result, 'Risk gate:'), isTrue);

      expect(
        TradeEligibility.evaluate(
          atRisk,
          const EnhancementConfig(enableForwardRiskGuard: false),
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(dailyRealizedPnl: -1000.0),
          _defaultConfig,
        ).passed,
        isTrue,
      );
    });

    test('gate boundaries are honoured exactly', () {
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(breakoutVolumeRatio: 1.5),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(rvolProjected: 1.5),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(vwapSigma: 2.0),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(gapPct: 1.0),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(cprWidthPct: 0.25),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(cprWidthPct: 0.50),
          _defaultConfig,
        ).passed,
        isFalse,
      );
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(gapPct: -1.5),
          const EnhancementConfig(maxAbsGapPct: 10.0),
        ).passed,
        isFalse,
      );
    });
  });

  group('Options guards', () {
    test('option premium gate always enforces the minimum premium', () {
      final GateInput cheap = cleanOptionInput(optionPremium: 20.0);
      final GateResult result =
          TradeEligibility.evaluate(cheap, _defaultConfig);

      expect(result.passed, isFalse);
      expect(_hasBlockerPrefix(result, 'Premium gate:'), isTrue);

      // There is no enable flag for strike discipline: it stays a hard reject.
      expect(TradeEligibility.evaluate(cheap, _allGatesOff).passed, isFalse);

      // Equity inputs ignore the option-only fields entirely.
      expect(
        TradeEligibility.evaluate(
          cleanEquityInput(optionPremium: 20.0),
          _allGatesOff,
        ).passed,
        isTrue,
      );
    });

    test('option delta gate enforces the absolute delta band', () {
      final GateInput lowDelta = cleanOptionInput(optionDelta: 0.20);
      final GateResult lowResult =
          TradeEligibility.evaluate(lowDelta, _defaultConfig);
      expect(lowResult.passed, isFalse);
      expect(_hasBlockerPrefix(lowResult, 'Delta gate:'), isTrue);

      final GateInput highDelta = cleanOptionInput(optionDelta: 0.90);
      final GateResult highResult =
          TradeEligibility.evaluate(highDelta, _defaultConfig);
      expect(highResult.passed, isFalse);
      expect(_hasBlockerPrefix(highResult, 'Delta gate:'), isTrue);

      // Signed delta: a put's negative delta is valid when |delta| is in band.
      expect(
        TradeEligibility.evaluate(
          cleanOptionInput(optionDelta: -0.50),
          _defaultConfig,
        ).passed,
        isTrue,
      );
    });

    test('option IV gate blocks rich long premium and warns when IV is unknown',
        () {
      final GateInput richIv = cleanOptionInput(ivPercentile: 85.0);
      final GateResult richResult =
          TradeEligibility.evaluate(richIv, _defaultConfig);
      expect(richResult.passed, isFalse);
      expect(_hasBlockerPrefix(richResult, 'IV gate:'), isTrue);
      expect(
        TradeEligibility.evaluate(
          richIv,
          const EnhancementConfig(enableOptionIvGate: false),
        ).passed,
        isTrue,
      );

      final GateResult unknownIv = TradeEligibility.evaluate(
        cleanOptionInput(ivPercentile: null),
        _defaultConfig,
      );
      expect(unknownIv.passed, isTrue);
      expect(_hasWarningPrefix(unknownIv, 'IV gate:'), isTrue);
      expect(unknownIv.score, 9);

      // The IV ceiling only guards long premium; a short is not gated by it.
      expect(
        TradeEligibility.evaluate(
          cleanOptionInput(isLong: false, ivPercentile: 95.0),
          _defaultConfig,
        ).passed,
        isTrue,
      );
    });

    test('expiry-day theta gate blocks late long premium only', () {
      final GateInput lateLong = cleanOptionInput(
        isExpiryDay: true,
        istNow: DateTime(2026, 12, 1, 13, 50),
      );
      final GateResult result =
          TradeEligibility.evaluate(lateLong, _defaultConfig);
      expect(result.passed, isFalse);
      expect(result.blockers, hasLength(1));
      expect(
        result.blockers,
        contains('Expiry-day theta gate: no new long premium after 13:30'),
      );
      expect(
        TradeEligibility.evaluate(
          lateLong,
          const EnhancementConfig(enableOptionThetaClock: false),
        ).passed,
        isTrue,
      );

      // Not expiry day: no theta veto.
      expect(
        TradeEligibility.evaluate(
          cleanOptionInput(istNow: DateTime(2026, 12, 1, 13, 50)),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      // Before the cutoff: allowed.
      expect(
        TradeEligibility.evaluate(
          cleanOptionInput(isExpiryDay: true),
          _defaultConfig,
        ).passed,
        isTrue,
      );
      // Short premium is not blocked by the theta clock.
      expect(
        TradeEligibility.evaluate(
          cleanOptionInput(
            isLong: false,
            isExpiryDay: true,
            istNow: DateTime(2026, 12, 1, 13, 50),
          ),
          _defaultConfig,
        ).passed,
        isTrue,
      );
    });
  });

  group('Scoring', () {
    test('advisory weaknesses lower the score without blocking', () {
      final GateResult clean =
          TradeEligibility.evaluate(cleanEquityInput(), _defaultConfig);
      final GateResult noAtr = TradeEligibility.evaluate(
        cleanEquityInput(atr14d: 0),
        _defaultConfig,
      );
      final GateResult midCpr = TradeEligibility.evaluate(
        cleanEquityInput(cprWidthPct: 0.35),
        _defaultConfig,
      );
      final GateResult both = TradeEligibility.evaluate(
        cleanEquityInput(atr14d: 0, cprWidthPct: 0.35),
        _defaultConfig,
      );

      expect(clean.score, 10);
      expect(noAtr.score, 9);
      expect(midCpr.score, 9);
      expect(both.score, 8);
      expect(
        <bool>[clean.passed, noAtr.passed, midCpr.passed, both.passed],
        everyElement(isTrue),
      );
      expect(clean.score, greaterThan(noAtr.score));
      expect(noAtr.score, greaterThan(both.score));
    });

    test('OR width near a band edge is an advisory weakness', () {
      final GateResult result = TradeEligibility.evaluate(
        cleanEquityInput(orAtrRatio: 0.16),
        _defaultConfig,
      );

      expect(result.passed, isTrue);
      expect(result.score, 9);
      expect(_hasWarningPrefix(result, 'OR-width gate:'), isTrue);
    });

    test('hard blockers cap the score at 3', () {
      final GateResult blocked = TradeEligibility.evaluate(
        cleanEquityInput(breakoutVolumeRatio: 1.1),
        _defaultConfig,
      );
      final GateResult clean =
          TradeEligibility.evaluate(cleanEquityInput(), _defaultConfig);

      expect(blocked.passed, isFalse);
      expect(blocked.score, lessThanOrEqualTo(3));
      expect(blocked.score, 3);
      expect(blocked.score, lessThan(clean.score));
    });

    test('kitchen-sink input trips every major gate', () {
      final GateResult result =
          TradeEligibility.evaluate(toxicEquityInput(), toxicConfig());

      expect(result.passed, isFalse);
      expect(result.blockers.length, greaterThanOrEqualTo(15));
      expect(result.score, inInclusiveRange(0, 3));
      for (final String blocker in result.blockers) {
        expect(
          blocker.contains(':'),
          isTrue,
          reason: 'blocker is missing its gate prefix: $blocker',
        );
      }

      final String joined = result.blockers.join(' | ');
      for (final String prefix in <String>[
        'Close-confirm gate:',
        'Volume gate:',
        'RVOL gate:',
        'Index alignment gate:',
        'OR-width gate:',
        'Gap gate:',
        'VWAP gate:',
        'CPR gate:',
        'Time gate:',
        'VIX gate:',
        'Event gate:',
        'F&O ban gate:',
        'Liquidity gate:',
        'Cost gate:',
        'Risk gate:',
      ]) {
        expect(joined.contains(prefix), isTrue, reason: 'missing $prefix');
      }
    });

    test('disabling every gate lets a toxic input through', () {
      final GateResult result =
          TradeEligibility.evaluate(toxicEquityInput(), _allGatesOff);

      expect(result.passed, isTrue);
      expect(result.blockers, isEmpty);
      expect(result.score, 10);
    });

    test('score is deterministic and always inside 0..10', () {
      final GateInput kitchenSink = toxicEquityInput();
      final EnhancementConfig config = toxicConfig();
      final int first = TradeEligibility.score(kitchenSink, config);
      final int second = TradeEligibility.score(kitchenSink, config);
      final GateResult result =
          TradeEligibility.evaluate(kitchenSink, config);

      expect(first, second);
      expect(first, result.score);
      expect(first, inInclusiveRange(0, 10));
      expect(result.score, inInclusiveRange(0, 10));
    });
  });
}
