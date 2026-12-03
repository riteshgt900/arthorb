// Evidence-based pre-trade eligibility gate engine (ArthOrb).
//
// Pure Dart: no Flutter, no networking, no persistence. The trading engine
// builds a [GateInput] snapshot from live market/account context, calls
// [TradeEligibility.evaluate] BEFORE any order is created, and refuses to place
// the order when [GateResult.passed] is false. A rejected setup costs nothing;
// a low-expectancy fill costs real capital.
//
// Conventions used by this file (matching the rest of the app):
//  * [GateInput.istNow] is IST *wall-clock* time. Its DateTime fields are read
//    directly; no UTC conversion is applied here.
//  * Times are "HH:mm" strings and dates are "yyyy-MM-dd" strings.
//  * Percentage fields and thresholds are in percent units (1.5 == 1.5%).
//  * The OR-width band (orWidthMinAtrPct / orWidthMaxAtrPct) is a fraction of
//    daily ATR on the same scale as [GateInput.orAtrRatio]
//    (0.15 == opening range is 15% of ATR(14)).

import '../models/enhancement_config.dart';

/// Immutable market, account and option-leg snapshot for one prospective trade.
///
/// Every value is supplied by the caller: this engine performs no lookups, no
/// networking and no clock reads, which keeps gate decisions deterministic and
/// trivially unit-testable.
class GateInput {
  /// Instrument identifier, e.g. 'RELIANCE.NS'.
  final String symbol;

  /// True for a long (buy) setup, false for a short setup.
  final bool isLong;

  /// IST wall-clock timestamp of the decision (read directly, never converted).
  final DateTime istNow;

  // ───────────────────────── price / volatility context ─────────────────────

  /// Last traded price (for options: the underlying/reference price used by the
  /// percentage-based gates).
  final double price;

  /// Stop distance in ₹ per share.
  final double stopDistance;

  /// Target distance in ₹ per share (the 2R expected move).
  final double targetDistance;

  /// Daily ATR(14) in ₹; `<= 0` means the value is unavailable.
  final double atr14d;

  /// Session gap vs previous close, in percent (negative == gap-down).
  final double gapPct;

  /// Opening-range width as a fraction of ATR(14), e.g. 0.35 == 35% of ATR.
  final double orAtrRatio;

  /// Breakout candle volume divided by the mean of the prior bars.
  final double breakoutVolumeRatio;

  /// Time-matched projected relative volume for the session.
  final double rvolProjected;

  /// Signed VWAP standard-deviation extension (+ above VWAP, − below).
  final double vwapSigma;

  /// CPR width in percent.
  final double cprWidthPct;

  /// India VIX level at decision time.
  final double indiaVix;

  /// Average daily turnover in ₹ lakh.
  final double turnoverLakhs;

  /// Bid-ask spread as a percentage of [price].
  final double spreadPct;

  /// True when a 5-minute candle closed beyond the opening range.
  final bool closeConfirmed;

  /// True when the index context agrees with a long (diverges for a short).
  final bool indexAligned;

  /// Market breadth at decision time (advances > declines).
  ///
  /// Captured for the engine's sizing/advisory layer; this gate engine does not
  /// block on breadth (no breadth gate is configured in [EnhancementConfig]).
  final bool breadthPositive;

  // ───────────────────────── account context ─────────────────────────────────

  /// Capital budget available for this trade, in ₹.
  final double capitalBudget;

  /// Estimated round-trip charges + slippage for this trade, in ₹.
  final double roundTripCost;

  /// Realised P&L so far today, in ₹.
  final double dailyRealizedPnl;

  /// Maximum acceptable loss for the day, in ₹ (positive magnitude).
  final double maxDailyLoss;

  // ───────────────────────── options-only context ────────────────────────────

  /// True when the prospective trade is an option leg (NFO premium).
  final bool isOption;

  /// True when today is the expiry day of the option contract.
  final bool isExpiryDay;

  /// Option premium per unit, in ₹ (ignored when [isOption] is false).
  final double optionPremium;

  /// Signed option delta; the absolute value is validated (0 when unknown).
  final double optionDelta;

  /// ATM implied-volatility percentile (0..100), or null when unavailable.
  final double? ivPercentile;

  const GateInput({
    required this.symbol,
    required this.isLong,
    required this.istNow,
    required this.price,
    required this.stopDistance,
    required this.targetDistance,
    required this.atr14d,
    required this.gapPct,
    required this.orAtrRatio,
    required this.breakoutVolumeRatio,
    required this.rvolProjected,
    required this.vwapSigma,
    required this.cprWidthPct,
    required this.indiaVix,
    required this.turnoverLakhs,
    required this.spreadPct,
    required this.closeConfirmed,
    required this.indexAligned,
    required this.breadthPositive,
    required this.capitalBudget,
    required this.roundTripCost,
    required this.dailyRealizedPnl,
    required this.maxDailyLoss,
    this.isOption = false,
    this.isExpiryDay = false,
    this.optionPremium = 0,
    this.optionDelta = 0,
    this.ivPercentile,
  });
}

/// Outcome of one eligibility evaluation.
///
/// [passed] is true only when [blockers] is empty. [score] is a deterministic
/// 0..10 quality grade (see [TradeEligibility]) and is advisory: it never
/// overrides a hard blocker.
class GateResult {
  /// True when no hard blocker fired.
  final bool passed;

  /// 0..10 A+ quality score; hard blockers force this to <= 3.
  final int score;

  /// Hard failures; each message starts with the gate name.
  final List<String> blockers;

  /// Advisory findings (missing data, marginal regime); never blocking.
  final List<String> warnings;

  const GateResult({
    required this.passed,
    required this.score,
    required this.blockers,
    required this.warnings,
  });

  /// A passing sentinel for the trivial case (all gates clear, perfect score).
  static const GateResult clean = GateResult(
    passed: true,
    score: 10,
    blockers: [],
    warnings: [],
  );
}

/// Evidence-based trade eligibility gate engine.
///
/// [evaluate] applies every enabled gate from [EnhancementConfig] to a
/// [GateInput]. Gates are hard vetoes unless documented as advisory; each
/// blocker message starts with its gate name so the UI can group/filter it.
///
/// Gate list (in evaluation order):
///  1. Close confirmation — 5m close beyond the opening range.
///  2. Breakout volume — ratio vs prior-bars mean.
///  3. Projected RVOL — time-matched relative volume.
///  4. Index alignment — longs need alignment, shorts need divergence.
///  5. OR width vs ATR(14) band.
///  6. Gap veto — absolute cap plus directional gap filters.
///  7. VWAP standard-deviation extension.
///  8. CPR width regime (narrow = breakout, wide = stand down, mid = advisory).
///  9. Entry time windows + last-entry cut-off (IST wall clock).
/// 10. India VIX long ceiling.
/// 11. Event blackout dates.
/// 12. F&O ban symbols.
/// 13. Liquidity (turnover, price floor, spread ceiling).
/// 14. Cost gate (stop width, charges vs risk budget, target vs charges).
/// 15. Option premium + delta discipline (always enforced for option legs).
/// 16. Option IV percentile ceiling for long premium.
/// 17. Expiry-day theta clock for new long premium.
/// 18. Forward risk guard — new trade must not breach the daily loss cap.
///
/// Scoring: start at 10 and subtract 1 per advisory weakness:
///  * ATR unavailable (OR-width gate skipped),
///  * CPR in the mid zone (breakout regime unconfirmed),
///  * IV percentile unknown for a long option,
///  * projected RVOL in [1.0, minProjectedRvol) — a marginal miss,
///  * OR width inside but near either band edge (within 10% of the width band).
///
/// The result is clamped to 0..10 and capped at 3 whenever at least one hard
/// blocker fired, so a blocked setup can never outrank a clean one.
///
/// Cost-gate assumption: [GateInput.roundTripCost] is a per-share charge
  /// estimate (total round-trip charges divided by the intended quantity), so it is
  /// directly comparable with [GateInput.stopDistance] and [GateInput.targetDistance].
class TradeEligibility {
  /// Evaluate [input] against [config] and return the full [GateResult].
  static GateResult evaluate(GateInput input, EnhancementConfig config) {
    final run = _evaluate(input, config);
    return GateResult(
      passed: run.blockers.isEmpty,
      score: run.score,
      blockers: List<String>.unmodifiable(run.blockers),
      warnings: List<String>.unmodifiable(run.warnings),
    );
  }

  /// Convenience accessor for just the 0..10 quality grade.
  ///
  /// Always equals `evaluate(input, config).score`; provided for callers that
  /// only need ranking (e.g. scanner sorting) without materialising messages.
  static int score(GateInput input, EnhancementConfig config) =>
      _evaluate(input, config).score;

  static _GateRun _evaluate(GateInput input, EnhancementConfig config) {
    final run = _GateRun();
    final int minutesNow = input.istNow.hour * 60 + input.istNow.minute;
    final double rawRiskBudget =
        input.capitalBudget * config.riskPerTradePct / 100.0;
    // A non-positive budget is a configuration error, never a bigger bet.
    final double riskBudget = rawRiskBudget > 0 ? rawRiskBudget : 0.0;

    // 1. Close confirmation: the opening-range break must be closed beyond, not
    //    merely wicked, by a 5-minute candle.
    if (config.enableCloseConfirmGate && !input.closeConfirmed) {
      run.block(
        'Close-confirm gate: opening-range break not confirmed by a 5m close',
      );
    }

    // 2. Breakout volume vs prior-bars mean.
    if (config.enableVolumeConfirmGate &&
        input.breakoutVolumeRatio < config.breakoutVolumeMult) {
      run.block(
        'Volume gate: breakout volume ${_fmtNum(input.breakoutVolumeRatio)}x '
        '< ${_fmtNum(config.breakoutVolumeMult)}x',
      );
    }

    // 3. Time-matched projected RVOL.
    if (config.enableRvolGate && input.rvolProjected < config.minProjectedRvol) {
      run.block(
        'RVOL gate: projected RVOL ${_fmtNum(input.rvolProjected)}x '
        '< ${_fmtNum(config.minProjectedRvol)}x',
      );
      if (input.rvolProjected >= 1.0) {
        run.weak(
          'RVOL gate: projected RVOL ${_fmtNum(input.rvolProjected)}x is a '
          'marginal miss of the ${_fmtNum(config.minProjectedRvol)}x floor',
        );
      }
    }

    // 4. Index alignment: longs need aligned index context, shorts need
    //    divergence from it.
    if (config.enableIndexAlignmentGate) {
      if (input.isLong && !input.indexAligned) {
        run.block(
          'Index alignment gate: long blocked — NIFTY/BANKNIFTY context is '
          'not aligned',
        );
      } else if (!input.isLong && input.indexAligned) {
        run.block(
          'Index alignment gate: short blocked — NIFTY/BANKNIFTY context is '
          'aligned (a short needs divergence)',
        );
      }
    }

    // 5. Opening-range width vs daily ATR(14) band. Without ATR the ratio is
    //    meaningless, so the gate degrades to an advisory warning.
    if (config.enableOrWidthFilter) {
      if (input.atr14d <= 0) {
        run.weak('ATR unavailable — OR-width gate skipped');
      } else if (input.orAtrRatio < config.orWidthMinAtrPct) {
        run.block(
          'OR-width gate: OR width ${_fmtNum(input.orAtrRatio)}x ATR is below '
          'the ${_fmtNum(config.orWidthMinAtrPct)}x floor',
        );
      } else if (input.orAtrRatio > config.orWidthMaxAtrPct) {
        run.block(
          'OR-width gate: OR width ${_fmtNum(input.orAtrRatio)}x ATR is above '
          'the ${_fmtNum(config.orWidthMaxAtrPct)}x cap',
        );
      } else if (input.orAtrRatio < config.orWidthMinAtrPct * 1.10 ||
          input.orAtrRatio > config.orWidthMaxAtrPct * 0.90) {
        run.weak(
          'OR-width gate: OR width ${_fmtNum(input.orAtrRatio)}x ATR sits near '
          'the regime band edge — thin margin',
        );
      }
    }

    // 6. Gap veto: hard absolute cap first, then the directional gap filters
    //    (longs are blocked on deep gap-downs, shorts on strong gap-ups).
    if (config.enableGapFilter) {
      final double absGap = input.gapPct.abs();
      if (absGap > config.maxAbsGapPct) {
        run.block(
          'Gap gate: gap ${_fmtNum(input.gapPct)}% exceeds '
          '±${_fmtNum(config.maxAbsGapPct)}% max',
        );
      } else if (input.isLong && input.gapPct <= config.noLongGapDownPct) {
        run.block(
          'Gap gate: long blocked on gap-down ${_fmtNum(absGap)}% '
          '(limit ${_fmtNum(config.noLongGapDownPct)}%)',
        );
      } else if (!input.isLong && input.gapPct >= -config.noLongGapDownPct) {
        run.block(
          'Gap gate: short blocked on gap-up ${_fmtNum(absGap)}% '
          '(limit ${_fmtNum(-config.noLongGapDownPct)}%)',
        );
      }
    }

    // 7. VWAP standard-deviation extension veto.
    if (config.enableVwapSigmaGate) {
      if (input.isLong && input.vwapSigma > config.vwapSigmaMax) {
        run.block(
          'VWAP gate: long extended ${_fmtNum(input.vwapSigma)}σ above VWAP '
          '(max ${_fmtNum(config.vwapSigmaMax)}σ)',
        );
      } else if (!input.isLong && input.vwapSigma < -config.vwapSigmaMax) {
        run.block(
          'VWAP gate: short extended ${_fmtNum(input.vwapSigma)}σ below VWAP '
          '(max -${_fmtNum(config.vwapSigmaMax)}σ)',
        );
      }
    }

    // 8. CPR width regime: narrow CPR favours a breakout, wide CPR means stand
    //    down, the mid zone only lowers the quality score.
    if (config.enableCprRegimeFilter) {
      if (input.cprWidthPct >= config.cprWidePct) {
        run.block(
          'CPR gate: wide CPR (${_fmtNum(input.cprWidthPct)}%) — stand down',
        );
      } else if (input.cprWidthPct > config.cprNarrowPct) {
        run.weak(
          'CPR gate: mid-zone CPR (${_fmtNum(input.cprWidthPct)}%) — breakout '
          'regime unconfirmed',
        );
      }
    }

    // 9. Entry windows + last-entry cut-off (IST wall clock, inclusive bounds).
    if (config.enableTimeWindows) {
      var parsedWindows = 0;
      var insideWindow = false;
      for (final String window in config.entryWindowList) {
        final int dash = window.indexOf('-');
        if (dash <= 0 || dash == window.length - 1) {
          run.warn('Time gate: invalid entry window "$window" ignored');
          continue;
        }
        final int? start = _parseClock(window.substring(0, dash));
        final int? end = _parseClock(window.substring(dash + 1));
        if (start == null || end == null) {
          run.warn('Time gate: invalid entry window "$window" ignored');
          continue;
        }
        parsedWindows++;
        if (minutesNow >= start && minutesNow <= end) {
          insideWindow = true;
        }
      }
      if (parsedWindows == 0) {
        run.warn(
          'Time gate: no valid entry windows configured — window check skipped',
        );
      } else if (!insideWindow) {
        run.block(
          'Time gate: ${_hhmm(minutesNow)} outside entry windows '
          '(${config.entryWindows})',
        );
      }
      final int? lastEntry = _parseClock(config.lastEntryTime);
      if (lastEntry == null) {
        run.warn(
          'Time gate: invalid last-entry time "${config.lastEntryTime}" — '
          'check skipped',
        );
      } else if (minutesNow >= lastEntry) {
        run.block('Time gate: past last-entry ${config.lastEntryTime}');
      }
    }

    // 10. India VIX ceiling for longs (also applies to long option premium).
    if (config.enableVixRegimeFilter &&
        input.isLong &&
        input.indiaVix > config.vixMaxForLong) {
      run.block(
        'VIX gate: India VIX ${_fmtNum(input.indiaVix)} > '
        '${_fmtNum(config.vixMaxForLong)} long ceiling',
      );
    }

    // 11. Event blackout dates (IST calendar date, yyyy-MM-dd).
    if (config.enableEventBlackout) {
      final String today = _istDateKey(input.istNow);
      if (config.eventBlackoutDates.contains(today)) {
        run.block('Event gate: $today is an event-blackout date');
      }
    }

    // 12. F&O ban list (symbol normalised by stripping .NS/.BO suffixes).
    if (config.enableFnoBanFilter) {
      final String base = _baseSymbol(input.symbol);
      final Set<String> banned = config.fnoBanSymbols.map(_baseSymbol).toSet();
      if (banned.contains(base)) {
        run.block('F&O ban gate: $base is on the exchange F&O ban list');
      }
    }

    // 13. Liquidity: turnover floor, price floor and spread ceiling.
    if (config.enableLiquidityFilter) {
      if (input.turnoverLakhs < config.minTurnoverLakhs) {
        run.block(
          'Liquidity gate: turnover ₹${_fmtNum(input.turnoverLakhs)}L < '
          '₹${_fmtNum(config.minTurnoverLakhs)}L minimum',
        );
      }
      if (input.price < config.minStockPrice) {
        run.block(
          'Liquidity gate: price ₹${_money(input.price)} < '
          '₹${_money(config.minStockPrice)} minimum',
        );
      }
      if (input.spreadPct > config.maxSpreadPct) {
        run.block(
          'Liquidity gate: spread ${_fmtNum(input.spreadPct)}% > '
          '${_fmtNum(config.maxSpreadPct)}% max',
        );
      }
    }

    // 14. Cost gate: stop too tight, charges too large vs the risk budget, or a
    //     2R target that cannot cover the round-trip cost multiple.
    if (config.enableCostGate) {
      if (input.price > 0) {
        final double stopPct = input.stopDistance / input.price * 100.0;
        if (stopPct < config.minStopPct) {
          run.block(
            'Cost gate: stop ${_fmtNum(stopPct)}% of price < '
            '${_fmtNum(config.minStopPct)}% minimum',
          );
        }
      } else {
        run.warn('Cost gate: price unavailable — stop-percent check skipped');
      }
      if (input.stopDistance > 0) {
        // Per-share cost vs per-share risk (GateInput.roundTripCost is documented
        // as a per-share figure so it is dimensionally consistent everywhere).
        final double maxCostPerShare =
            config.maxCostToRiskRatio * input.stopDistance;
        if (input.roundTripCost > maxCostPerShare) {
          run.block(
            'Cost gate: round-trip cost ₹${_money(input.roundTripCost)}/share > '
            '${_fmtNum(config.maxCostToRiskRatio * 100.0)}% of '
            '₹${_money(input.stopDistance)}/share risk',
          );
        }
      } else {
        run.warn(
          'Cost gate: stop distance unavailable — cost-to-risk check skipped',
        );
      }
      final double targetFloor =
          config.minTargetToCostMult * input.roundTripCost;
      if (input.targetDistance < targetFloor) {
        run.block(
          'Cost gate: target ₹${_money(input.targetDistance)} < '
          '${_fmtNum(config.minTargetToCostMult)}x round-trip cost '
          '(₹${_money(targetFloor)})',
        );
      }
    }

    // 15. Option strike discipline. Premium/delta checks have no enable flag:
    //     an option leg is never allowed through with an untradeable strike.
    if (input.isOption) {
      if (input.optionPremium < config.optionMinPremium) {
        run.block(
          'Premium gate: option premium ₹${_money(input.optionPremium)} < '
          '₹${_money(config.optionMinPremium)} minimum',
        );
      }
      final double absDelta = input.optionDelta.abs();
      if (absDelta < config.optionDeltaMin ||
          absDelta > config.optionDeltaMax) {
        run.block(
          'Delta gate: |delta| ${_fmtNum(absDelta)} outside '
          '[${_fmtNum(config.optionDeltaMin)}, '
          '${_fmtNum(config.optionDeltaMax)}]',
        );
      }

      // 16. IV percentile ceiling for long premium.
      if (config.enableOptionIvGate && input.isLong) {
        final double? ivp = input.ivPercentile;
        if (ivp == null) {
          run.weak('IV gate: IV percentile unavailable — IV check skipped');
        } else if (ivp > config.ivpMaxForLong) {
          run.block(
            'IV gate: IV percentile ${_fmtNum(ivp)} > '
            '${_fmtNum(config.ivpMaxForLong)} long ceiling',
          );
        }
      }

      // 17. Expiry-day theta clock for new long premium.
      if (config.enableOptionThetaClock && input.isExpiryDay && input.isLong) {
        final int? cutoff = _parseClock(config.optionExpiryCutoffTime);
        if (cutoff == null) {
          run.warn(
            'Expiry-day theta gate: invalid cutoff '
            '"${config.optionExpiryCutoffTime}" — check skipped',
          );
        } else if (minutesNow >= cutoff) {
          run.block(
            'Expiry-day theta gate: no new long premium after '
            '${config.optionExpiryCutoffTime}',
          );
        }
      }
    }

    // 18. Forward risk guard: a new trade must not push the day past its loss
    //     cap. Estimated risk is the per-trade risk budget, hard-capped at 2% of
    //     capital so a bad config can never over-state the guard.
    if (config.enableForwardRiskGuard) {
      final double hardCap =
          input.capitalBudget > 0 ? input.capitalBudget * 0.02 : 0.0;
      final double estimatedRisk = riskBudget < hardCap ? riskBudget : hardCap;
      if (input.dailyRealizedPnl - estimatedRisk < -input.maxDailyLoss) {
        run.block(
          'Risk gate: new trade risk (₹${_money(estimatedRisk)}) would breach '
          'daily loss cap',
        );
      }
    }

    return run;
  }
}

/// Accumulator for one evaluation. Messages keep gate order; the score is
/// derived from advisory weaknesses and the hard-blocker cap.
class _GateRun {
  final List<String> blockers = <String>[];
  final List<String> warnings = <String>[];
  int _weaknesses = 0;

  void block(String message) => blockers.add(message);

  void warn(String message) => warnings.add(message);

  /// Advisory weakness: surfaced as a warning and costs one score point.
  void weak(String message) {
    warnings.add(message);
    _weaknesses++;
  }

  int get score {
    var value = 10 - _weaknesses;
    if (value < 0) {
      value = 0;
    }
    if (blockers.isNotEmpty && value > 3) {
      value = 3;
    }
    return value;
  }
}

// ───────────────────────────── helpers ──────────────────────────────────────

/// Formats a number for gate messages with at most two decimals, trimming
/// trailing zeros: 2.0 -> "2", 1.50 -> "1.5", 0.35 -> "0.35".
String _fmtNum(double value) => _trimZeros(value.toStringAsFixed(2));

String _trimZeros(String value) {
  if (!value.contains('.')) {
    return value;
  }
  var result = value;
  while (result.endsWith('0')) {
    result = result.substring(0, result.length - 1);
  }
  if (result.endsWith('.')) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

/// Formats a ₹ amount, always with two decimals: "₹2500.00".
String _money(double value) => '₹${value.toStringAsFixed(2)}';

int? _parseClock(String raw) {
  final List<String> parts = raw.trim().split(':');
  if (parts.length != 2) {
    return null;
  }
  final int? hours = int.tryParse(parts[0]);
  final int? minutes = int.tryParse(parts[1]);
  if (hours == null || minutes == null) {
    return null;
  }
  if (hours < 0 || hours > 23 || minutes < 0 || minutes > 59) {
    return null;
  }
  return hours * 60 + minutes;
}

/// Renders minutes-since-midnight back as "HH:mm".
String _hhmm(int minutes) {
  final String hh = (minutes ~/ 60).toString().padLeft(2, '0');
  final String mm = (minutes % 60).toString().padLeft(2, '0');
  return '$hh:$mm';
}

/// IST calendar date key for [EnhancementConfig.eventBlackoutDates] lookups.
String _istDateKey(DateTime ist) {
  final String year = ist.year.toString().padLeft(4, '0');
  final String month = ist.month.toString().padLeft(2, '0');
  final String day = ist.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Uppercases an exchange symbol and strips a trailing '.NS'/'.BO' suffix so it
/// can be matched against [EnhancementConfig.fnoBanSymbols] entries either way.
String _baseSymbol(String symbol) {
  final String upper = symbol.trim().toUpperCase();
  for (final String suffix in const <String>['.NS', '.BO']) {
    if (upper.endsWith(suffix)) {
      return upper.substring(0, upper.length - suffix.length);
    }
  }
  return upper;
}
