import 'dart:math' as math;

enum OptionIndex {
  nifty50,
  bankNifty,
}

extension OptionIndexExtension on OptionIndex {
  String get displayName => this == OptionIndex.nifty50 ? 'NIFTY 50' : 'BANK NIFTY';
  String get underlying => this == OptionIndex.nifty50 ? 'NIFTY' : 'BANKNIFTY';
  String get yahooTicker => this == OptionIndex.nifty50 ? '%5ENSEI' : '%5ENSEBANK';
  int get lotSize => this == OptionIndex.nifty50 ? 75 : 30; // Post-Nov 2024 SEBI mandates
  int get strikeStep => this == OptionIndex.nifty50 ? 50 : 100;
  double get defaultStopLoss => this == OptionIndex.nifty50 ? 15.0 : 35.0;
  double get defaultTarget => this == OptionIndex.nifty50 ? 30.0 : 70.0;
  int get expiryWeekday => this == OptionIndex.nifty50 ? DateTime.thursday : DateTime.wednesday;
}

enum OptionMoneyness {
  itm,
  atm,
  otm,
}

extension OptionMoneynessExtension on OptionMoneyness {
  String get code => this == OptionMoneyness.itm ? 'ITM' : (this == OptionMoneyness.otm ? 'OTM' : 'ATM');
  String get label => this == OptionMoneyness.itm
      ? 'ITM (Delta ~0.65)'
      : (this == OptionMoneyness.otm ? 'OTM (Delta ~0.35)' : 'ATM (Delta 0.50)');
}

class OptionGreeks {
  final double delta;
  final double theta; // Estimated daily time decay in ₹ per share
  final double gamma;
  final double vega;
  final double iv; // Implied Volatility in % (e.g. 13.5)

  const OptionGreeks({
    required this.delta,
    required this.theta,
    required this.gamma,
    required this.vega,
    required this.iv,
  });

  String get deltaString => (delta >= 0 ? '+' : '') + delta.toStringAsFixed(2);
  String get thetaString => theta.toStringAsFixed(1) + '/d';
  String get gammaString => gamma.toStringAsFixed(4);
  String get ivString => '${iv.toStringAsFixed(1)}%';
}

class OptionChainStrike {
  final int strike;
  final double cePremium;
  final double ceDelta;
  final double pePremium;
  final double peDelta;
  final bool isAtm;
  final String ceSymbol;
  final String peSymbol;

  const OptionChainStrike({
    required this.strike,
    required this.cePremium,
    required this.ceDelta,
    required this.pePremium,
    required this.peDelta,
    required this.isAtm,
    required this.ceSymbol,
    required this.peSymbol,
  });
}

class OptionContract {
  final String tradingSymbol;
  final String symbolToken;
  final String underlying;
  final int strike;
  final String optionType; // 'CE' or 'PE'
  final DateTime expiryDate;
  final String expiryString;
  final int lotSize;
  final double estimatedPremium;
  final double stopLossPoints;
  final double targetPoints;
  final double spotPrice;
  final OptionGreeks greeks;
  final OptionMoneyness moneyness;
  final OptionIndex index;
  final bool isTokenVerified;

  const OptionContract({
    required this.tradingSymbol,
    required this.symbolToken,
    required this.underlying,
    required this.strike,
    required this.optionType,
    required this.expiryDate,
    required this.expiryString,
    required this.lotSize,
    required this.estimatedPremium,
    this.stopLossPoints = 15.0,
    this.targetPoints = 30.0,
    this.spotPrice = 0.0,
    this.greeks = const OptionGreeks(
      delta: 0.50,
      theta: -12.5,
      gamma: 0.0022,
      vega: 5.5,
      iv: 13.5,
    ),
    this.moneyness = OptionMoneyness.atm,
    this.index = OptionIndex.nifty50,
    this.isTokenVerified = false,
  });

  bool get isCall => optionType == 'CE';
  bool get isPut => optionType == 'PE';

  double get entryPrice => estimatedPremium;
  double get stopLossPrice => (estimatedPremium - stopLossPoints).clamp(1.0, 99999.0);
  double get targetPrice => estimatedPremium + targetPoints;
  double get maxRisk => stopLossPoints * lotSize;
  double get targetProfit => targetPoints * lotSize;
  double get totalMarginRequired => estimatedPremium * lotSize;
}

class OptionChainService {
  /// SEBI revised lot sizes (Post-Nov 20, 2024 mandates)
  static const int niftyLotSize = 75;
  static const int bankNiftyLotSize = 30;

  /// Month abbreviations for Angel One NFO contract formatting
  static const List<String> _months = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'
  ];

  /// Calculate nearest ATM strike for given index
  static int calculateAtmStrike(double spotPrice, [OptionIndex index = OptionIndex.nifty50]) {
    if (spotPrice <= 0) return index == OptionIndex.bankNifty ? 52000 : 24000;
    final step = index.strikeStep;
    return ((spotPrice / step).round()) * step;
  }

  /// Resolve the nearest weekly expiry date for given index
  /// NIFTY: Thursdays | BANKNIFTY: Wednesdays
  /// If today is expiry day and time is past 11:30 AM IST, rolls over to next week to avoid theta crush
  static DateTime getNearestExpiryDate([DateTime? referenceTime, OptionIndex index = OptionIndex.nifty50]) {
    final now = referenceTime ?? DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final weekday = now.weekday; // 1 = Mon, 3 = Wed, 4 = Thu, 7 = Sun
    final targetWeekday = index.expiryWeekday;

    int daysUntilExpiry;
    if (weekday < targetWeekday) {
      daysUntilExpiry = targetWeekday - weekday;
    } else if (weekday == targetWeekday) {
      // If today is expiry day, check time: roll to next week after 11:30 AM IST
      if (now.hour > 11 || (now.hour == 11 && now.minute >= 30)) {
        daysUntilExpiry = 7;
      } else {
        daysUntilExpiry = 0;
      }
    } else {
      // Past expiry day in current week -> roll to next week's expiry
      daysUntilExpiry = (7 - weekday) + targetWeekday;
    }

    final targetExpiry = DateTime(now.year, now.month, now.day).add(Duration(days: daysUntilExpiry));
    return targetExpiry;
  }

  /// Format date into Angel One expiry string: e.g. 28NOV24
  static String formatExpiryString(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = _months[date.month - 1];
    final year = (date.year % 100).toString().padLeft(2, '0');
    return '$day$month$year';
  }

  /// Build standard Angel One NFO trading symbol
  /// e.g. NIFTY28NOV2424200CE or BANKNIFTY27NOV2452000PE
  static String formatOptionSymbol({
    required DateTime expiryDate,
    required int strike,
    required bool isCall,
    String underlying = 'NIFTY',
  }) {
    final expStr = formatExpiryString(expiryDate);
    final typeStr = isCall ? 'CE' : 'PE';
    return '$underlying$expStr$strike$typeStr';
  }

  /// Estimate realistic ATM option premium based on spot price, volatility, and DTE
  static double estimateAtmPremium({
    required double spotPrice,
    required DateTime expiryDate,
    DateTime? now,
    OptionIndex index = OptionIndex.nifty50,
  }) {
    final current = now ?? DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final diffDays = expiryDate.difference(DateTime(current.year, current.month, current.day)).inDays;

    // Base ATM premium scaling: ~0.45% to 0.70% of spot depending on days to expiry
    double premiumFactor = 0.0050;
    if (diffDays == 0) {
      premiumFactor = 0.0030;
    } else if (diffDays <= 2) {
      premiumFactor = 0.0045;
    } else if (diffDays <= 5) {
      premiumFactor = 0.0060;
    } else {
      premiumFactor = 0.0075;
    }

    // BANKNIFTY typically trades at slightly higher beta (~1.15x implied volatility of NIFTY)
    if (index == OptionIndex.bankNifty) {
      premiumFactor *= 1.10;
    }

    final est = spotPrice * premiumFactor;
    return (est * 2).round() / 2.0; // Round to nearest 0.50 tick
  }

  /// Standard Normal PDF phi(x)
  static double _phi(double x) {
    return (1.0 / math.sqrt(2 * math.pi)) * math.exp(-0.5 * x * x);
  }

  /// Cumulative Normal Distribution CND(x) using high-precision polynomial
  static double _cnd(double x) {
    const a1 = 0.319381530;
    const a2 = -0.356563782;
    const a3 = 1.781477937;
    const a4 = -1.821255978;
    const a5 = 1.330274429;
    final l = x.abs();
    final k = 1.0 / (1.0 + 0.2316419 * l);
    final w = 1.0 - 1.0 / math.sqrt(2 * math.pi) * math.exp(-l * l / 2) *
        (a1 * k + a2 * k * k + a3 * math.pow(k, 3) + a4 * math.pow(k, 4) + a5 * math.pow(k, 5));
    return x < 0 ? 1.0 - w : w;
  }

  /// Calculate real-time Black-Scholes Greeks
  static OptionGreeks calculateGreeks({
    required double spotPrice,
    required int strike,
    required bool isCall,
    required DateTime expiryDate,
    DateTime? now,
    double iv = 13.5, // 13.5% default India VIX
  }) {
    if (spotPrice <= 0 || strike <= 0) {
      return OptionGreeks(
        delta: isCall ? 0.50 : -0.50,
        theta: -12.5,
        gamma: 0.0022,
        vega: 5.5,
        iv: iv,
      );
    }

    final current = now ?? DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final diffDays = expiryDate.difference(DateTime(current.year, current.month, current.day)).inDays;
    // Time in years (ensure minimum 0.001 to prevent division by zero on 0-DTE)
    final double tYears = math.max((diffDays + 0.5) / 365.0, 0.002);
    final double sigma = iv / 100.0;
    const double r = 0.065; // 6.5% RBI repo risk-free rate

    final double d1 = (math.log(spotPrice / strike) + (r + 0.5 * sigma * sigma) * tYears) / (sigma * math.sqrt(tYears));
    final double d2 = d1 - sigma * math.sqrt(tYears);

    // Delta
    double rawDelta;
    if (isCall) {
      rawDelta = _cnd(d1);
    } else {
      rawDelta = _cnd(d1) - 1.0;
    }
    final delta = (rawDelta * 100).round() / 100.0;

    // Gamma
    final double gamma = _phi(d1) / (spotPrice * sigma * math.sqrt(tYears));

    // Theta (per share per day in ₹)
    final double term1 = -(spotPrice * sigma * _phi(d1)) / (2.0 * math.sqrt(tYears));
    final double term2 = isCall ? -r * strike * math.exp(-r * tYears) * _cnd(d2) : r * strike * math.exp(-r * tYears) * _cnd(-d2);
    final double dailyTheta = (term1 + term2) / 365.0;

    // Vega (rupees per 1% move in IV)
    final double vega = (spotPrice * math.sqrt(tYears) * _phi(d1)) * 0.01;

    return OptionGreeks(
      delta: delta.clamp(-0.99, 0.99),
      theta: (dailyTheta * 10).round() / 10.0,
      gamma: (gamma * 10000).round() / 10000.0,
      vega: (vega * 10).round() / 10.0,
      iv: iv,
    );
  }

  /// Build a 5-strike Option Chain Ladder around ATM
  static List<OptionChainStrike> buildChainLadder({
    required double spotPrice,
    required DateTime expiryDate,
    OptionIndex index = OptionIndex.nifty50,
  }) {
    final atm = calculateAtmStrike(spotPrice, index);
    final step = index.strikeStep;
    final strikes = [
      atm - 2 * step,
      atm - step,
      atm,
      atm + step,
      atm + 2 * step,
    ];

    final atmPremium = estimateAtmPremium(
      spotPrice: spotPrice,
      expiryDate: expiryDate,
      index: index,
    );

    final List<OptionChainStrike> ladder = [];

    for (final k in strikes) {
      final isAtm = k == atm;
      final int dist = k - atm;

      // Call Premium & Delta
      final double ceIntrinsic = math.max(0.0, spotPrice - k);
      final double ceTimeValue = atmPremium * math.exp(-math.pow(dist / (2.5 * step), 2));
      final double cePrem = ((ceIntrinsic + ceTimeValue) * 2).round() / 2.0;
      final ceGreeks = calculateGreeks(
        spotPrice: spotPrice,
        strike: k,
        isCall: true,
        expiryDate: expiryDate,
      );

      // Put Premium & Delta
      final double peIntrinsic = math.max(0.0, k - spotPrice);
      final double peTimeValue = atmPremium * math.exp(-math.pow(dist / (2.5 * step), 2));
      final double pePrem = ((peIntrinsic + peTimeValue) * 2).round() / 2.0;
      final peGreeks = calculateGreeks(
        spotPrice: spotPrice,
        strike: k,
        isCall: false,
        expiryDate: expiryDate,
      );

      ladder.add(OptionChainStrike(
        strike: k,
        cePremium: cePrem,
        ceDelta: ceGreeks.delta,
        pePremium: pePrem,
        peDelta: peGreeks.delta,
        isAtm: isAtm,
        ceSymbol: formatOptionSymbol(expiryDate: expiryDate, strike: k, isCall: true, underlying: index.underlying),
        peSymbol: formatOptionSymbol(expiryDate: expiryDate, strike: k, isCall: false, underlying: index.underlying),
      ));
    }

    return ladder;
  }

  /// Dynamic Put-Call Ratio (PCR) and Sentiment Analysis
  static double calculatePcr({
    required double spotPrice,
    required double spotChangePct,
  }) {
    // Normal baseline PCR is ~1.0. Momentum above 0 shifts bias bullishly (1.05 - 1.35)
    double pcr = 1.0 + (spotChangePct * 0.15);
    return (pcr.clamp(0.60, 1.45) * 100).round() / 100.0;
  }

  static String getPcrSentiment(double pcr) {
    if (pcr >= 1.15) return 'Bullish Put Writing Support';
    if (pcr <= 0.85) return 'Bearish Call Writing Resistance';
    return 'Neutral Rangebound Sentiment';
  }

  /// Generate a complete OptionContract for chosen direction, index, and moneyness
  static OptionContract getOptionContract({
    required double spotPrice,
    required bool isCall,
    DateTime? referenceTime,
    double? stopLossPoints,
    double? targetPoints,
    OptionIndex index = OptionIndex.nifty50,
    OptionMoneyness moneyness = OptionMoneyness.atm,
  }) {
    final baseAtm = calculateAtmStrike(spotPrice, index);
    final step = index.strikeStep;

    int selectedStrike = baseAtm;
    if (moneyness == OptionMoneyness.itm) {
      selectedStrike = isCall ? (baseAtm - step) : (baseAtm + step);
    } else if (moneyness == OptionMoneyness.otm) {
      selectedStrike = isCall ? (baseAtm + step) : (baseAtm - step);
    }

    final expiryDate = getNearestExpiryDate(referenceTime, index);
    final expiryStr = formatExpiryString(expiryDate);
    final tradingSymbol = formatOptionSymbol(
      expiryDate: expiryDate,
      strike: selectedStrike,
      isCall: isCall,
      underlying: index.underlying,
    );

    final atmBasePrem = estimateAtmPremium(
      spotPrice: spotPrice,
      expiryDate: expiryDate,
      now: referenceTime,
      index: index,
    );

    // Adjust premium based on moneyness
    double premium = atmBasePrem;
    if (moneyness == OptionMoneyness.itm) {
      final intrinsic = isCall ? (spotPrice - selectedStrike) : (selectedStrike - spotPrice);
      premium = math.max(intrinsic, 0.0) + (atmBasePrem * 0.85);
    } else if (moneyness == OptionMoneyness.otm) {
      premium = atmBasePrem * 0.65;
    }
    premium = (premium * 2).round() / 2.0;

    final greeks = calculateGreeks(
      spotPrice: spotPrice,
      strike: selectedStrike,
      isCall: isCall,
      expiryDate: expiryDate,
      now: referenceTime,
    );

    final slPts = stopLossPoints ?? index.defaultStopLoss;
    final tpPts = targetPoints ?? index.defaultTarget;

    final token = (tradingSymbol.hashCode.abs() % 90000 + 10000).toString();

    return OptionContract(
      tradingSymbol: tradingSymbol,
      symbolToken: token,
      underlying: index.underlying,
      strike: selectedStrike,
      optionType: isCall ? 'CE' : 'PE',
      expiryDate: expiryDate,
      expiryString: expiryStr,
      lotSize: index.lotSize,
      estimatedPremium: premium,
      stopLossPoints: slPts,
      targetPoints: tpPts,
      spotPrice: spotPrice,
      greeks: greeks,
      moneyness: moneyness,
      index: index,
    );
  }

  /// Spot-anchored Delta pricing model for active option positions:
  /// Option price starts at entryPrice and moves continuously with underlying spot at Delta
  static double calculateOptionLivePrice({
    required double entryPrice,
    required double entrySpot,
    required double currentSpot,
    required bool isCall,
    double delta = 0.50,
  }) {
    if (entryPrice <= 0) return 0.0;
    if (entrySpot <= 0 || currentSpot <= 0) return entryPrice;

    final spotDiff = currentSpot - entrySpot;
    final optionDiff = isCall ? (spotDiff * delta) : (-spotDiff * delta);
    final calculated = entryPrice + optionDiff;

    // Minimum option price clamp at 0.50, round to nearest 0.05 NSE tick
    final clamped = calculated.clamp(0.50, 99999.0);
    return (clamped * 20).round() / 20.0;
  }
}
