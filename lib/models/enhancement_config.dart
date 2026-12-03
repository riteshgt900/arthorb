/// Phase 0–4 profit-enhancement configuration.
///
/// All new engine gates/parameters live here so [TradingConfig] stays stable.
/// Defaults are deliberately conservative: capital-protection gates default ON,
/// anything that would change live trading behaviour aggressively defaults OFF
/// or is only advisory.
class EnhancementConfig {
  // ───────────────────────── Phase 1: data & selectivity ─────────────────────────
  /// Use SmartAPI (real-time) quotes/candles for the scanner; falls back to the
  /// legacy Yahoo path automatically on failure.
  final bool useSmartapiMarketData;
  /// Require a 5-minute candle CLOSE beyond the opening range (not just a wick).
  final bool enableCloseConfirmGate;
  /// Breakout candle volume must be >= this multiple of the mean of the prior bars.
  final bool enableVolumeConfirmGate;
  final double breakoutVolumeMult;
  /// Time-matched projected relative volume gate.
  final bool enableRvolGate;
  final double minProjectedRvol;
  /// Long only when NIFTY/BANKNIFTY context agrees; short only when they disagree.
  final bool enableIndexAlignmentGate;
  /// Opening range width vs daily ATR(14) band filter.
  final bool enableOrWidthFilter;
  final double orWidthMinAtrPct;
  final double orWidthMaxAtrPct;
  /// Gap bucket veto.
  final bool enableGapFilter;
  final double maxAbsGapPct;
  final double noLongGapDownPct;
  /// VWAP standard-deviation extension guard.
  final bool enableVwapSigmaGate;
  final double vwapSigmaMax;
  /// CPR width regime filter (narrow => breakout only, wide => stand down).
  final bool enableCprRegimeFilter;
  final double cprNarrowPct;
  final double cprWidePct;
  /// Entry time windows + last new entry + forced exit.
  final bool enableTimeWindows;
  final String entryWindows; // "09:30-11:00,13:45-14:45"
  final String lastEntryTime; // "14:00"
  final String forceExitTime; // "14:30"
  /// India VIX regime guard for breakout/long trades.
  final bool enableVixRegimeFilter;
  final double vixMaxForLong;
  /// Event blackout dates (yyyy-MM-dd csv) and F&O ban list (symbol csv).
  final bool enableEventBlackout;
  final String eventBlackoutCsv;
  final bool enableFnoBanFilter;
  final String fnoBanCsv;
  /// Liquidity gate.
  final bool enableLiquidityFilter;
  final double minTurnoverLakhs;
  final double maxSpreadPct;
  final double minStockPrice;
  /// Cost gate: round-trip charges + expected slippage must be small vs risk.
  final bool enableCostGate;
  final double maxCostToRiskRatio; // charges as fraction of 1R
  final double minStopPct; // minimum stop distance, % of price
  final double minTargetToCostMult; // 2R target must be >= k x round-trip cost

  // ───────────────────────── Phase 0/6: risk ─────────────────────────
  /// Port the option "forward" risk guard to equities: reject a new trade if
  /// (dailyRealizedPnl − newTradeRisk) would breach −maxDailyLoss.
  final bool enableForwardRiskGuard;
  /// Risk per trade as % of capital budget (0.5 = 0.5%).
  final double riskPerTradePct;
  /// Self square-off time (CAS-aware). Hard 15:15 invariant remains in the slot manager.
  final String selfSquareOffTime;
  /// When true, the daily profit cap behaves as advisory only (does not lock the terminal).
  final bool advisoryProfitCap;

  // ───────────────────────── Phase 2: execution ─────────────────────────
  /// Send only LIMIT orders (never MARKET/MPP-converted orders).
  final bool useLimitOrdersOnly;
  /// Limit price offset as % of price (buy +, sell −).
  final double limitOffsetPct;
  /// Place a broker-side protective stop (SL-M) after an entry fill.
  final bool enableProtectiveStop;
  /// Verify-before-retry order reconciliation.
  final bool enableOrderReconciliation;
  /// Split quantities above the exchange freeze limit into whole-lot slices.
  final bool enableFreezeSlicing;
  final int niftyFreezeQty;
  final int bankNiftyFreezeQty;
  /// Pre-trade broker RMS + basket-margin check.
  final bool enableMarginPrecheck;
  /// Session/TOTP/NTP watchdog gate before auto-trading.
  final bool enableSessionWatchdog;
  /// A position is considered unprotected when the last tick is older than this.
  final int tickStalenessMs;
  /// SmartStream reconnect with exponential backoff.
  final bool enableSmartStreamReconnect;

  // ───────────────────────── Phase 3: options ─────────────────────────
  /// Block new long premium when India VIX > threshold or ATM-IV percentile > threshold.
  final bool enableOptionIvGate;
  final double ivpMaxForLong;
  /// Theta clock: no new long after cutoff; hard exit for long options.
  final bool enableOptionThetaClock;
  final String optionExpiryCutoffTime; // "13:30"
  final String optionLongExitTime; // "14:30"
  /// Strike discipline.
  final double optionMinPremium;
  final double optionDeltaMin;
  final double optionDeltaMax;
  /// Spread structure validation: width >= target move, debit <= % of width.
  final bool enableSpreadStructureRules;
  final double spreadMaxDebitPctOfWidth;
  final int spreadMinWidthPointsNifty;
  final int spreadMinWidthPointsBankNifty;
  /// Use OI walls as target/stop references.
  final bool enableOiWallTargets;

  // ───────────────────────── Phase 4: analytics & discipline ─────────────────────────
  final bool enableMfeMaeTracking;
  /// Forward-test gate: live auto-trade only after statistically meaningful paper results.
  final bool enableExpectancyGate;
  final double minExpectancyR;
  final double minProfitFactor;
  final double maxDrawdownPct;
  final int minPaperTradesForLive;
  /// Kelly-capped sizing (fraction of full Kelly, never above riskPerTradePct).
  final bool enableKellyCap;
  final double kellyFraction;

  const EnhancementConfig({
    this.useSmartapiMarketData = true,
    this.enableCloseConfirmGate = true,
    this.enableVolumeConfirmGate = true,
    this.breakoutVolumeMult = 1.5,
    this.enableRvolGate = true,
    this.minProjectedRvol = 1.5,
    this.enableIndexAlignmentGate = true,
    this.enableOrWidthFilter = true,
    this.orWidthMinAtrPct = 0.15,
    this.orWidthMaxAtrPct = 0.60,
    this.enableGapFilter = true,
    this.maxAbsGapPct = 1.0,
    this.noLongGapDownPct = -1.5,
    this.enableVwapSigmaGate = true,
    this.vwapSigmaMax = 2.0,
    this.enableCprRegimeFilter = true,
    this.cprNarrowPct = 0.25,
    this.cprWidePct = 0.50,
    this.enableTimeWindows = true,
    this.entryWindows = '09:30-11:00,13:45-14:45',
    this.lastEntryTime = '14:00',
    this.forceExitTime = '14:30',
    this.enableVixRegimeFilter = true,
    this.vixMaxForLong = 20.0,
    this.enableEventBlackout = true,
    this.eventBlackoutCsv = '',
    this.enableFnoBanFilter = true,
    this.fnoBanCsv = '',
    this.enableLiquidityFilter = true,
    this.minTurnoverLakhs = 10.0,
    this.maxSpreadPct = 0.05,
    this.minStockPrice = 60.0,
    this.enableCostGate = true,
    this.maxCostToRiskRatio = 0.40, // ~0.14–0.30R typical; ₹6k accounts run 0.3–0.5R
    this.minStopPct = 0.40,
    this.minTargetToCostMult = 3.0,
    this.enableForwardRiskGuard = true,
    this.riskPerTradePct = 0.5,
    this.selfSquareOffTime = '15:05',
    this.advisoryProfitCap = false,
    this.useLimitOrdersOnly = true,
    this.limitOffsetPct = 0.05,
    this.enableProtectiveStop = true,
    this.enableOrderReconciliation = true,
    this.enableFreezeSlicing = true,
    this.niftyFreezeQty = 1755,
    this.bankNiftyFreezeQty = 600,
    this.enableMarginPrecheck = true,
    this.enableSessionWatchdog = true,
    this.tickStalenessMs = 5000,
    this.enableSmartStreamReconnect = true,
    this.enableOptionIvGate = true,
    this.ivpMaxForLong = 70.0,
    this.enableOptionThetaClock = true,
    this.optionExpiryCutoffTime = '13:30',
    this.optionLongExitTime = '14:30',
    this.optionMinPremium = 50.0,
    this.optionDeltaMin = 0.35,
    this.optionDeltaMax = 0.65,
    this.enableSpreadStructureRules = true,
    this.spreadMaxDebitPctOfWidth = 45.0,
    this.spreadMinWidthPointsNifty = 50, // 1 strike step minimum; 100–200 recommended for targets
    this.spreadMinWidthPointsBankNifty = 100,
    this.enableOiWallTargets = true,
    this.enableMfeMaeTracking = true,
    this.enableExpectancyGate = true,
    this.minExpectancyR = 0.15,
    this.minProfitFactor = 1.3,
    this.maxDrawdownPct = 10.0,
    this.minPaperTradesForLive = 100,
    this.enableKellyCap = false,
    this.kellyFraction = 0.25,
  });

  /// Parsed entry windows as inclusive "HH:mm" range strings.
  List<String> get entryWindowList => entryWindows
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.contains('-'))
      .toList(growable: false);

  /// yyyy-MM-dd blackout dates.
  Set<String> get eventBlackoutDates => eventBlackoutCsv
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet();

  /// F&O ban symbols (case-insensitive, with and without .NS suffix handled by caller).
  Set<String> get fnoBanSymbols => fnoBanCsv
      .split(',')
      .map((e) => e.trim().toUpperCase())
      .where((e) => e.isNotEmpty)
      .toSet();

  Map<String, dynamic> toJson() => {
        'useSmartapiMarketData': useSmartapiMarketData,
        'enableCloseConfirmGate': enableCloseConfirmGate,
        'enableVolumeConfirmGate': enableVolumeConfirmGate,
        'breakoutVolumeMult': breakoutVolumeMult,
        'enableRvolGate': enableRvolGate,
        'minProjectedRvol': minProjectedRvol,
        'enableIndexAlignmentGate': enableIndexAlignmentGate,
        'enableOrWidthFilter': enableOrWidthFilter,
        'orWidthMinAtrPct': orWidthMinAtrPct,
        'orWidthMaxAtrPct': orWidthMaxAtrPct,
        'enableGapFilter': enableGapFilter,
        'maxAbsGapPct': maxAbsGapPct,
        'noLongGapDownPct': noLongGapDownPct,
        'enableVwapSigmaGate': enableVwapSigmaGate,
        'vwapSigmaMax': vwapSigmaMax,
        'enableCprRegimeFilter': enableCprRegimeFilter,
        'cprNarrowPct': cprNarrowPct,
        'cprWidePct': cprWidePct,
        'enableTimeWindows': enableTimeWindows,
        'entryWindows': entryWindows,
        'lastEntryTime': lastEntryTime,
        'forceExitTime': forceExitTime,
        'enableVixRegimeFilter': enableVixRegimeFilter,
        'vixMaxForLong': vixMaxForLong,
        'enableEventBlackout': enableEventBlackout,
        'eventBlackoutCsv': eventBlackoutCsv,
        'enableFnoBanFilter': enableFnoBanFilter,
        'fnoBanCsv': fnoBanCsv,
        'enableLiquidityFilter': enableLiquidityFilter,
        'minTurnoverLakhs': minTurnoverLakhs,
        'maxSpreadPct': maxSpreadPct,
        'minStockPrice': minStockPrice,
        'enableCostGate': enableCostGate,
        'maxCostToRiskRatio': maxCostToRiskRatio,
        'minStopPct': minStopPct,
        'minTargetToCostMult': minTargetToCostMult,
        'enableForwardRiskGuard': enableForwardRiskGuard,
        'riskPerTradePct': riskPerTradePct,
        'selfSquareOffTime': selfSquareOffTime,
        'advisoryProfitCap': advisoryProfitCap,
        'useLimitOrdersOnly': useLimitOrdersOnly,
        'limitOffsetPct': limitOffsetPct,
        'enableProtectiveStop': enableProtectiveStop,
        'enableOrderReconciliation': enableOrderReconciliation,
        'enableFreezeSlicing': enableFreezeSlicing,
        'niftyFreezeQty': niftyFreezeQty,
        'bankNiftyFreezeQty': bankNiftyFreezeQty,
        'enableMarginPrecheck': enableMarginPrecheck,
        'enableSessionWatchdog': enableSessionWatchdog,
        'tickStalenessMs': tickStalenessMs,
        'enableSmartStreamReconnect': enableSmartStreamReconnect,
        'enableOptionIvGate': enableOptionIvGate,
        'ivpMaxForLong': ivpMaxForLong,
        'enableOptionThetaClock': enableOptionThetaClock,
        'optionExpiryCutoffTime': optionExpiryCutoffTime,
        'optionLongExitTime': optionLongExitTime,
        'optionMinPremium': optionMinPremium,
        'optionDeltaMin': optionDeltaMin,
        'optionDeltaMax': optionDeltaMax,
        'enableSpreadStructureRules': enableSpreadStructureRules,
        'spreadMaxDebitPctOfWidth': spreadMaxDebitPctOfWidth,
        'spreadMinWidthPointsNifty': spreadMinWidthPointsNifty,
        'spreadMinWidthPointsBankNifty': spreadMinWidthPointsBankNifty,
        'enableOiWallTargets': enableOiWallTargets,
        'enableMfeMaeTracking': enableMfeMaeTracking,
        'enableExpectancyGate': enableExpectancyGate,
        'minExpectancyR': minExpectancyR,
        'minProfitFactor': minProfitFactor,
        'maxDrawdownPct': maxDrawdownPct,
        'minPaperTradesForLive': minPaperTradesForLive,
        'enableKellyCap': enableKellyCap,
        'kellyFraction': kellyFraction,
      };

  factory EnhancementConfig.fromJson(Map<String, dynamic> json) {
    double d(String k, double fallback) => (json[k] as num?)?.toDouble() ?? fallback;
    int i(String k, int fallback) => (json[k] as num?)?.toInt() ?? fallback;
    bool b(String k, bool fallback) => json[k] as bool? ?? fallback;
    String s(String k, String fallback) => json[k] as String? ?? fallback;
    const def = EnhancementConfig();
    return EnhancementConfig(
      useSmartapiMarketData: b('useSmartapiMarketData', def.useSmartapiMarketData),
      enableCloseConfirmGate: b('enableCloseConfirmGate', def.enableCloseConfirmGate),
      enableVolumeConfirmGate: b('enableVolumeConfirmGate', def.enableVolumeConfirmGate),
      breakoutVolumeMult: d('breakoutVolumeMult', def.breakoutVolumeMult),
      enableRvolGate: b('enableRvolGate', def.enableRvolGate),
      minProjectedRvol: d('minProjectedRvol', def.minProjectedRvol),
      enableIndexAlignmentGate: b('enableIndexAlignmentGate', def.enableIndexAlignmentGate),
      enableOrWidthFilter: b('enableOrWidthFilter', def.enableOrWidthFilter),
      orWidthMinAtrPct: d('orWidthMinAtrPct', def.orWidthMinAtrPct),
      orWidthMaxAtrPct: d('orWidthMaxAtrPct', def.orWidthMaxAtrPct),
      enableGapFilter: b('enableGapFilter', def.enableGapFilter),
      maxAbsGapPct: d('maxAbsGapPct', def.maxAbsGapPct),
      noLongGapDownPct: d('noLongGapDownPct', def.noLongGapDownPct),
      enableVwapSigmaGate: b('enableVwapSigmaGate', def.enableVwapSigmaGate),
      vwapSigmaMax: d('vwapSigmaMax', def.vwapSigmaMax),
      enableCprRegimeFilter: b('enableCprRegimeFilter', def.enableCprRegimeFilter),
      cprNarrowPct: d('cprNarrowPct', def.cprNarrowPct),
      cprWidePct: d('cprWidePct', def.cprWidePct),
      enableTimeWindows: b('enableTimeWindows', def.enableTimeWindows),
      entryWindows: s('entryWindows', def.entryWindows),
      lastEntryTime: s('lastEntryTime', def.lastEntryTime),
      forceExitTime: s('forceExitTime', def.forceExitTime),
      enableVixRegimeFilter: b('enableVixRegimeFilter', def.enableVixRegimeFilter),
      vixMaxForLong: d('vixMaxForLong', def.vixMaxForLong),
      enableEventBlackout: b('enableEventBlackout', def.enableEventBlackout),
      eventBlackoutCsv: s('eventBlackoutCsv', def.eventBlackoutCsv),
      enableFnoBanFilter: b('enableFnoBanFilter', def.enableFnoBanFilter),
      fnoBanCsv: s('fnoBanCsv', def.fnoBanCsv),
      enableLiquidityFilter: b('enableLiquidityFilter', def.enableLiquidityFilter),
      minTurnoverLakhs: d('minTurnoverLakhs', def.minTurnoverLakhs),
      maxSpreadPct: d('maxSpreadPct', def.maxSpreadPct),
      minStockPrice: d('minStockPrice', def.minStockPrice),
      enableCostGate: b('enableCostGate', def.enableCostGate),
      maxCostToRiskRatio: d('maxCostToRiskRatio', def.maxCostToRiskRatio),
      minStopPct: d('minStopPct', def.minStopPct),
      minTargetToCostMult: d('minTargetToCostMult', def.minTargetToCostMult),
      enableForwardRiskGuard: b('enableForwardRiskGuard', def.enableForwardRiskGuard),
      riskPerTradePct: d('riskPerTradePct', def.riskPerTradePct),
      selfSquareOffTime: s('selfSquareOffTime', def.selfSquareOffTime),
      advisoryProfitCap: b('advisoryProfitCap', def.advisoryProfitCap),
      useLimitOrdersOnly: b('useLimitOrdersOnly', def.useLimitOrdersOnly),
      limitOffsetPct: d('limitOffsetPct', def.limitOffsetPct),
      enableProtectiveStop: b('enableProtectiveStop', def.enableProtectiveStop),
      enableOrderReconciliation: b('enableOrderReconciliation', def.enableOrderReconciliation),
      enableFreezeSlicing: b('enableFreezeSlicing', def.enableFreezeSlicing),
      niftyFreezeQty: i('niftyFreezeQty', def.niftyFreezeQty),
      bankNiftyFreezeQty: i('bankNiftyFreezeQty', def.bankNiftyFreezeQty),
      enableMarginPrecheck: b('enableMarginPrecheck', def.enableMarginPrecheck),
      enableSessionWatchdog: b('enableSessionWatchdog', def.enableSessionWatchdog),
      tickStalenessMs: i('tickStalenessMs', def.tickStalenessMs),
      enableSmartStreamReconnect: b('enableSmartStreamReconnect', def.enableSmartStreamReconnect),
      enableOptionIvGate: b('enableOptionIvGate', def.enableOptionIvGate),
      ivpMaxForLong: d('ivpMaxForLong', def.ivpMaxForLong),
      enableOptionThetaClock: b('enableOptionThetaClock', def.enableOptionThetaClock),
      optionExpiryCutoffTime: s('optionExpiryCutoffTime', def.optionExpiryCutoffTime),
      optionLongExitTime: s('optionLongExitTime', def.optionLongExitTime),
      optionMinPremium: d('optionMinPremium', def.optionMinPremium),
      optionDeltaMin: d('optionDeltaMin', def.optionDeltaMin),
      optionDeltaMax: d('optionDeltaMax', def.optionDeltaMax),
      enableSpreadStructureRules: b('enableSpreadStructureRules', def.enableSpreadStructureRules),
      spreadMaxDebitPctOfWidth: d('spreadMaxDebitPctOfWidth', def.spreadMaxDebitPctOfWidth),
      spreadMinWidthPointsNifty: i('spreadMinWidthPointsNifty', def.spreadMinWidthPointsNifty),
      spreadMinWidthPointsBankNifty: i('spreadMinWidthPointsBankNifty', def.spreadMinWidthPointsBankNifty),
      enableOiWallTargets: b('enableOiWallTargets', def.enableOiWallTargets),
      enableMfeMaeTracking: b('enableMfeMaeTracking', def.enableMfeMaeTracking),
      enableExpectancyGate: b('enableExpectancyGate', def.enableExpectancyGate),
      minExpectancyR: d('minExpectancyR', def.minExpectancyR),
      minProfitFactor: d('minProfitFactor', def.minProfitFactor),
      maxDrawdownPct: d('maxDrawdownPct', def.maxDrawdownPct),
      minPaperTradesForLive: i('minPaperTradesForLive', def.minPaperTradesForLive),
      enableKellyCap: b('enableKellyCap', def.enableKellyCap),
      kellyFraction: d('kellyFraction', def.kellyFraction),
    );
  }

  EnhancementConfig copyWith({
    bool? useSmartapiMarketData,
    bool? enableCloseConfirmGate,
    bool? enableVolumeConfirmGate,
    double? breakoutVolumeMult,
    bool? enableRvolGate,
    double? minProjectedRvol,
    bool? enableIndexAlignmentGate,
    bool? enableOrWidthFilter,
    double? orWidthMinAtrPct,
    double? orWidthMaxAtrPct,
    bool? enableGapFilter,
    double? maxAbsGapPct,
    double? noLongGapDownPct,
    bool? enableVwapSigmaGate,
    double? vwapSigmaMax,
    bool? enableCprRegimeFilter,
    double? cprNarrowPct,
    double? cprWidePct,
    bool? enableTimeWindows,
    String? entryWindows,
    String? lastEntryTime,
    String? forceExitTime,
    bool? enableVixRegimeFilter,
    double? vixMaxForLong,
    bool? enableEventBlackout,
    String? eventBlackoutCsv,
    bool? enableFnoBanFilter,
    String? fnoBanCsv,
    bool? enableLiquidityFilter,
    double? minTurnoverLakhs,
    double? maxSpreadPct,
    double? minStockPrice,
    bool? enableCostGate,
    double? maxCostToRiskRatio,
    double? minStopPct,
    double? minTargetToCostMult,
    bool? enableForwardRiskGuard,
    double? riskPerTradePct,
    String? selfSquareOffTime,
    bool? advisoryProfitCap,
    bool? useLimitOrdersOnly,
    double? limitOffsetPct,
    bool? enableProtectiveStop,
    bool? enableOrderReconciliation,
    bool? enableFreezeSlicing,
    int? niftyFreezeQty,
    int? bankNiftyFreezeQty,
    bool? enableMarginPrecheck,
    bool? enableSessionWatchdog,
    int? tickStalenessMs,
    bool? enableSmartStreamReconnect,
    bool? enableOptionIvGate,
    double? ivpMaxForLong,
    bool? enableOptionThetaClock,
    String? optionExpiryCutoffTime,
    String? optionLongExitTime,
    double? optionMinPremium,
    double? optionDeltaMin,
    double? optionDeltaMax,
    bool? enableSpreadStructureRules,
    double? spreadMaxDebitPctOfWidth,
    int? spreadMinWidthPointsNifty,
    int? spreadMinWidthPointsBankNifty,
    bool? enableOiWallTargets,
    bool? enableMfeMaeTracking,
    bool? enableExpectancyGate,
    double? minExpectancyR,
    double? minProfitFactor,
    double? maxDrawdownPct,
    int? minPaperTradesForLive,
    bool? enableKellyCap,
    double? kellyFraction,
  }) {
    return EnhancementConfig(
      useSmartapiMarketData: useSmartapiMarketData ?? this.useSmartapiMarketData,
      enableCloseConfirmGate: enableCloseConfirmGate ?? this.enableCloseConfirmGate,
      enableVolumeConfirmGate: enableVolumeConfirmGate ?? this.enableVolumeConfirmGate,
      breakoutVolumeMult: breakoutVolumeMult ?? this.breakoutVolumeMult,
      enableRvolGate: enableRvolGate ?? this.enableRvolGate,
      minProjectedRvol: minProjectedRvol ?? this.minProjectedRvol,
      enableIndexAlignmentGate: enableIndexAlignmentGate ?? this.enableIndexAlignmentGate,
      enableOrWidthFilter: enableOrWidthFilter ?? this.enableOrWidthFilter,
      orWidthMinAtrPct: orWidthMinAtrPct ?? this.orWidthMinAtrPct,
      orWidthMaxAtrPct: orWidthMaxAtrPct ?? this.orWidthMaxAtrPct,
      enableGapFilter: enableGapFilter ?? this.enableGapFilter,
      maxAbsGapPct: maxAbsGapPct ?? this.maxAbsGapPct,
      noLongGapDownPct: noLongGapDownPct ?? this.noLongGapDownPct,
      enableVwapSigmaGate: enableVwapSigmaGate ?? this.enableVwapSigmaGate,
      vwapSigmaMax: vwapSigmaMax ?? this.vwapSigmaMax,
      enableCprRegimeFilter: enableCprRegimeFilter ?? this.enableCprRegimeFilter,
      cprNarrowPct: cprNarrowPct ?? this.cprNarrowPct,
      cprWidePct: cprWidePct ?? this.cprWidePct,
      enableTimeWindows: enableTimeWindows ?? this.enableTimeWindows,
      entryWindows: entryWindows ?? this.entryWindows,
      lastEntryTime: lastEntryTime ?? this.lastEntryTime,
      forceExitTime: forceExitTime ?? this.forceExitTime,
      enableVixRegimeFilter: enableVixRegimeFilter ?? this.enableVixRegimeFilter,
      vixMaxForLong: vixMaxForLong ?? this.vixMaxForLong,
      enableEventBlackout: enableEventBlackout ?? this.enableEventBlackout,
      eventBlackoutCsv: eventBlackoutCsv ?? this.eventBlackoutCsv,
      enableFnoBanFilter: enableFnoBanFilter ?? this.enableFnoBanFilter,
      fnoBanCsv: fnoBanCsv ?? this.fnoBanCsv,
      enableLiquidityFilter: enableLiquidityFilter ?? this.enableLiquidityFilter,
      minTurnoverLakhs: minTurnoverLakhs ?? this.minTurnoverLakhs,
      maxSpreadPct: maxSpreadPct ?? this.maxSpreadPct,
      minStockPrice: minStockPrice ?? this.minStockPrice,
      enableCostGate: enableCostGate ?? this.enableCostGate,
      maxCostToRiskRatio: maxCostToRiskRatio ?? this.maxCostToRiskRatio,
      minStopPct: minStopPct ?? this.minStopPct,
      minTargetToCostMult: minTargetToCostMult ?? this.minTargetToCostMult,
      enableForwardRiskGuard: enableForwardRiskGuard ?? this.enableForwardRiskGuard,
      riskPerTradePct: riskPerTradePct ?? this.riskPerTradePct,
      selfSquareOffTime: selfSquareOffTime ?? this.selfSquareOffTime,
      advisoryProfitCap: advisoryProfitCap ?? this.advisoryProfitCap,
      useLimitOrdersOnly: useLimitOrdersOnly ?? this.useLimitOrdersOnly,
      limitOffsetPct: limitOffsetPct ?? this.limitOffsetPct,
      enableProtectiveStop: enableProtectiveStop ?? this.enableProtectiveStop,
      enableOrderReconciliation: enableOrderReconciliation ?? this.enableOrderReconciliation,
      enableFreezeSlicing: enableFreezeSlicing ?? this.enableFreezeSlicing,
      niftyFreezeQty: niftyFreezeQty ?? this.niftyFreezeQty,
      bankNiftyFreezeQty: bankNiftyFreezeQty ?? this.bankNiftyFreezeQty,
      enableMarginPrecheck: enableMarginPrecheck ?? this.enableMarginPrecheck,
      enableSessionWatchdog: enableSessionWatchdog ?? this.enableSessionWatchdog,
      tickStalenessMs: tickStalenessMs ?? this.tickStalenessMs,
      enableSmartStreamReconnect: enableSmartStreamReconnect ?? this.enableSmartStreamReconnect,
      enableOptionIvGate: enableOptionIvGate ?? this.enableOptionIvGate,
      ivpMaxForLong: ivpMaxForLong ?? this.ivpMaxForLong,
      enableOptionThetaClock: enableOptionThetaClock ?? this.enableOptionThetaClock,
      optionExpiryCutoffTime: optionExpiryCutoffTime ?? this.optionExpiryCutoffTime,
      optionLongExitTime: optionLongExitTime ?? this.optionLongExitTime,
      optionMinPremium: optionMinPremium ?? this.optionMinPremium,
      optionDeltaMin: optionDeltaMin ?? this.optionDeltaMin,
      optionDeltaMax: optionDeltaMax ?? this.optionDeltaMax,
      enableSpreadStructureRules: enableSpreadStructureRules ?? this.enableSpreadStructureRules,
      spreadMaxDebitPctOfWidth: spreadMaxDebitPctOfWidth ?? this.spreadMaxDebitPctOfWidth,
      spreadMinWidthPointsNifty: spreadMinWidthPointsNifty ?? this.spreadMinWidthPointsNifty,
      spreadMinWidthPointsBankNifty: spreadMinWidthPointsBankNifty ?? this.spreadMinWidthPointsBankNifty,
      enableOiWallTargets: enableOiWallTargets ?? this.enableOiWallTargets,
      enableMfeMaeTracking: enableMfeMaeTracking ?? this.enableMfeMaeTracking,
      enableExpectancyGate: enableExpectancyGate ?? this.enableExpectancyGate,
      minExpectancyR: minExpectancyR ?? this.minExpectancyR,
      minProfitFactor: minProfitFactor ?? this.minProfitFactor,
      maxDrawdownPct: maxDrawdownPct ?? this.maxDrawdownPct,
      minPaperTradesForLive: minPaperTradesForLive ?? this.minPaperTradesForLive,
      enableKellyCap: enableKellyCap ?? this.enableKellyCap,
      kellyFraction: kellyFraction ?? this.kellyFraction,
    );
  }
}
