import 'dart:math' as math;

enum OptionIndex {
  nifty50,
  bankNifty,
}

extension OptionIndexExtension on OptionIndex {
  String get displayName => this == OptionIndex.nifty50 ? 'NIFTY 50' : 'BANK NIFTY';
  String get underlying => this == OptionIndex.nifty50 ? 'NIFTY' : 'BANKNIFTY';
  String get yahooTicker => this == OptionIndex.nifty50 ? '%5ENSEI' : '%5ENSEBANK';
  /// NSE FAOP70616 (3-Oct-2025): NIFTY lot becomes 65 from the **January-2026**
  /// contracts (75 applied only through the 30-Dec-2025 expiry). BANKNIFTY 30.
  int get lotSize => this == OptionIndex.nifty50 ? 65 : 30;
  int get strikeStep => this == OptionIndex.nifty50 ? 50 : 100;
  double get defaultStopLoss => this == OptionIndex.nifty50 ? 15.0 : 35.0;
  double get defaultTarget => this == OptionIndex.nifty50 ? 30.0 : 70.0;

  /// Weekday anchor of the regular expiry.
  ///
  /// - NIFTY: **Tuesday** weekly (from 1-Sep-2025; SEBI 26-May-2025 circular /
  ///   NSE FAOP68747).
  /// - BANKNIFTY: **Tuesday** is only the monthly *anchor* — weekly expiries were
  ///   discontinued on 20-Nov-2024, so the contract expires on the **last**
  ///   Tuesday of the month. Never assume a plain weekly cadence here; use
  ///   [OptionChainService.getNearestExpiryDate].
  int get expiryWeekday => DateTime.tuesday;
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
  String get thetaString => '${theta.toStringAsFixed(1)}/d';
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

  /// Open interest for the CE leg.
  ///
  /// Defaults to `0.0`, which intentionally means **"OI unknown / synthetic"** —
  /// e.g. the locally modelled ladder in
  /// [OptionChainService.buildChainLadder] carries no exchange OI. A zero must
  /// never be rendered as a real wall: [OptionChainService.oiWallStrike] returns
  /// null when the requested side carries no real OI.
  final double ceOi;

  /// Open interest for the PE leg (same unknown-OI convention as [ceOi]).
  final double peOi;

  /// Provenance flag: `true` when [ceOi]/[peOi] are synthetic/unknown rather
  /// than real exchange open interest. The UI must label or suppress such data.
  final bool oiIsSynthetic;

  const OptionChainStrike({
    required this.strike,
    required this.cePremium,
    required this.ceDelta,
    required this.pePremium,
    required this.peDelta,
    required this.isAtm,
    required this.ceSymbol,
    required this.peSymbol,
    this.ceOi = 0.0,
    this.peOi = 0.0,
    this.oiIsSynthetic = true,
  });
}

/// Result of validating a vertical (debit) option spread structure.
///
/// Price fields ([debit], [width], [breakeven]) are expressed in **index points**
/// (the same units as quoted premiums/strikes), while the rupee P&L fields
/// ([maxProfit], [maxLoss]) are per **lot** using [OptionIndex.lotSize].
class SpreadValidation {
  /// True when [violations] is empty and the spread may be traded.
  final bool valid;

  /// Human-readable reasons the spread was rejected (empty when [valid]).
  final List<String> violations;

  /// Net debit per share: `longPremium - shortPremium` (negative = credit).
  final double debit;

  /// Distance between the two strikes in index points.
  final double width;

  /// Debit as a percentage of [width] (the app caps this, e.g. 45%).
  final double debitPctOfWidth;

  /// Maximum profit per lot in ₹ once the spread expires fully in-the-money.
  final double maxProfit;

  /// Maximum loss per lot in ₹ (the net debit paid).
  final double maxLoss;

  /// Underlying level at which the spread breaks even at expiry.
  final double breakeven;

  const SpreadValidation({
    required this.valid,
    required this.violations,
    required this.debit,
    required this.width,
    required this.debitPctOfWidth,
    required this.maxProfit,
    required this.maxLoss,
    required this.breakeven,
  });
}

/// A two-leg vertical spread quote used by
/// [OptionChainService.validateVerticalSpread].
///
/// Build a bull call spread with a lower-strike long CE and a higher-strike short
/// CE, or a bear put spread with a higher-strike long PE and a lower-strike short
/// PE. Premiums are per share (₹).
class OptionSpreadSpec {
  final int longStrike;
  final int shortStrike;
  final bool isCall;
  final double longPremium;
  final double shortPremium;

  const OptionSpreadSpec({
    required this.longStrike,
    required this.shortStrike,
    required this.isCall,
    required this.longPremium,
    required this.shortPremium,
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
  /// Lot sizes per NSE circular FAOP70616 (3-Oct-2025): NIFTY **65** from the
  /// January-2026 contracts (75 applied only until the 30-Dec-2025 expiry);
  /// BANKNIFTY **30**.
  static const int niftyLotSize = 65;
  static const int bankNiftyLotSize = 30;

  /// Per-order quantity-freeze limits (NSE freeze-quantity circular).
  ///
  /// These are **dated config** — the same values also live in
  /// `EnhancementConfig.niftyFreezeQty` / `.bankNiftyFreezeQty`, and live sizing
  /// must prefer the daily scrip master's real freeze/lot fields over constants.
  static const int niftyFreezeQty = 1755;
  static const int bankNiftyFreezeQty = 600;

  /// Contract lot size for [index] (NIFTY 65, BANKNIFTY 30).
  static int lotSizeFor(OptionIndex index) =>
      index == OptionIndex.nifty50 ? niftyLotSize : bankNiftyLotSize;

  /// Per-order quantity-freeze limit for [index] (NIFTY 1,755 / BANKNIFTY 600).
  static int freezeQtyFor(OptionIndex index) =>
      index == OptionIndex.nifty50 ? niftyFreezeQty : bankNiftyFreezeQty;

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

  /// Resolve the nearest tradeable expiry for [index] at [referenceTime].
  ///
  /// NSE market-structure rules encoded here (verified Dec-2026):
  /// - **NIFTY** has a weekly expiry every **Tuesday** (from 1-Sep-2025; SEBI
  ///   circular 26-May-2025 / NSE FAOP68747). Weekends are skipped.
  /// - **BANKNIFTY** (and FINNIFTY/MIDCPNIFTY) weekly expiries were
  ///   **discontinued on 20-Nov-2024** — only the **monthly** contract remains,
  ///   expiring on the **last Tuesday of the month**.
  /// - **Theta shield (existing app heuristic):** if the reference instant is the
  ///   expiry day and IST time is **>= 11:30**, that expiry is treated as done and
  ///   the next weekly / next monthly expiry is returned. This mirrors the app's
  ///   existing 11:30 cut-off that keeps fresh premium out of the expiry-day
  ///   afternoon gamma/theta crush.
  /// - **Holiday roll-back:** an expiry scheduled on a weekend/holiday resolves to
  ///   the **previous trading day** (SEBI/NSE convention). [holidays] is a set of
  ///   `'yyyy-MM-dd'` IST dates (normally fed from the NSE holiday master / app
  ///   config) used for that roll-back.
  ///
  /// [referenceTime] is interpreted as IST wall-clock time (the naive convention
  /// used across this service); `null` uses the current IST clock. The result is
  /// a date-only IST wall-clock DateTime.
  static DateTime getNearestExpiryDate([
    DateTime? referenceTime,
    OptionIndex index = OptionIndex.nifty50,
    Set<String> holidays = const {},
  ]) {
    final now = referenceTime ?? _nowIst();
    if (index == OptionIndex.bankNifty) {
      return _bankNiftyMonthlyExpiry(now, holidays);
    }
    return _niftyWeeklyExpiry(now, holidays);
  }

  /// Last occurrence of [weekday] in calendar month [month] of [year].
  ///
  /// [weekday] uses the [DateTime] constants (`DateTime.monday` … `DateTime.sunday`).
  /// Used as BANKNIFTY's monthly "last Tuesday" expiry anchor.
  static DateTime lastWeekdayOfMonth(int year, int month, int weekday) {
    return _localDate(_lastWeekdayOfMonthUtc(year, month, weekday));
  }

  /// Roll [d] back to the previous trading day (Mon–Fri and not in [holidays]).
  ///
  /// NSE rule: an expiry scheduled on a weekend/holiday expires on the previous
  /// trading day. [holidays] holds `'yyyy-MM-dd'` IST holiday strings.
  static DateTime adjustToPreviousTradingDay(DateTime d, Set<String> holidays) {
    return _localDate(_adjustToPreviousTradingDayUtc(_utcDate(d), holidays));
  }

  /// True when [expiryDate] is the current IST calendar date.
  ///
  /// This is a pure date comparison: it deliberately does NOT apply the 11:30
  /// roll-over heuristic (call [getNearestExpiryDate] for the tradeable expiry).
  static bool isExpiryDay(DateTime expiryDate, [DateTime? referenceTime]) {
    final now = referenceTime ?? _nowIst();
    return expiryDate.year == now.year &&
        expiryDate.month == now.month &&
        expiryDate.day == now.day;
  }

  /// Whole calendar days from [referenceTime] (IST) to [expiryDate].
  ///
  /// Returns `0` on expiry day and a negative value for an already-expired date.
  static int daysToExpiry(DateTime expiryDate, [DateTime? referenceTime]) {
    final now = referenceTime ?? _nowIst();
    return _utcDate(expiryDate).difference(_utcDate(now)).inDays;
  }

  // ─────────────────────────── expiry internals ───────────────────────────

  /// Current IST wall-clock time (naive DateTime, the service-wide convention).
  static DateTime _nowIst() =>
      DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

  /// Date-only UTC anchor so calendar arithmetic never shifts across DST.
  static DateTime _utcDate(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day);

  static DateTime _localDate(DateTime utcDate) =>
      DateTime(utcDate.year, utcDate.month, utcDate.day);

  static String _dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// The app's 11:30 IST theta shield: at/after 11:30 an expiry-day contract is
  /// considered too gamma/theta-risky to be used as the "nearest" expiry.
  static bool _isPastExpiryCutoff(DateTime timeIst) =>
      timeIst.hour > 11 || (timeIst.hour == 11 && timeIst.minute >= 30);

  static bool _isTradingDay(DateTime d, Set<String> holidays) =>
      d.weekday != DateTime.saturday &&
      d.weekday != DateTime.sunday &&
      !holidays.contains(_dateKey(d));

  static DateTime _adjustToPreviousTradingDayUtc(
    DateTime dUtc,
    Set<String> holidays,
  ) {
    var candidate = dUtc;
    var guard = 0;
    while (!_isTradingDay(candidate, holidays) && guard < 366) {
      candidate = candidate.subtract(const Duration(days: 1));
      guard++;
    }
    return candidate;
  }

  static DateTime _lastWeekdayOfMonthUtc(int year, int month, int weekday) {
    // Day 0 of month+1 is the last calendar day of `month`; Dart normalises
    // out-of-range components, so month == 12 correctly rolls into next year.
    var candidate = DateTime.utc(year, month + 1, 0);
    while (candidate.weekday != weekday) {
      candidate = candidate.subtract(const Duration(days: 1));
    }
    return candidate;
  }

  /// NIFTY: nearest Tuesday weekly, honouring the 11:30 roll-over and holidays.
  static DateTime _niftyWeeklyExpiry(DateTime nowIst, Set<String> holidays) {
    final todayUtc = _utcDate(nowIst);
    var daysUntil = (DateTime.tuesday - nowIst.weekday + 7) % 7;
    if (daysUntil == 0 && _isPastExpiryCutoff(nowIst)) {
      daysUntil = 7;
    }
    var scheduled = todayUtc.add(Duration(days: daysUntil));
    var resolved = _adjustToPreviousTradingDayUtc(scheduled, holidays);
    // If the holiday roll-back lands the expiry in the past, that contract has
    // already expired -> walk forward to the next weekly slot (bounded loop).
    var guard = 0;
    while (resolved.isBefore(todayUtc) && guard < 8) {
      guard++;
      scheduled = scheduled.add(const Duration(days: 7));
      resolved = _adjustToPreviousTradingDayUtc(scheduled, holidays);
    }
    return _localDate(resolved);
  }

  /// BANKNIFTY: last Tuesday of the current month, else last Tuesday of next
  /// month once the current month's expiry instant has passed; holidays roll the
  /// expiry back to the previous trading day.
  static DateTime _bankNiftyMonthlyExpiry(
    DateTime nowIst,
    Set<String> holidays,
  ) {
    final nowWallClock = DateTime.utc(
      nowIst.year,
      nowIst.month,
      nowIst.day,
      nowIst.hour,
      nowIst.minute,
      nowIst.second,
    );
    var year = nowIst.year;
    var month = nowIst.month;
    var guard = 0;
    while (guard < 13) {
      guard++;
      final scheduled = _lastWeekdayOfMonthUtc(year, month, DateTime.tuesday);
      final resolved =
          _adjustToPreviousTradingDayUtc(scheduled, holidays);
      final cutoff = DateTime.utc(
        resolved.year,
        resolved.month,
        resolved.day,
        11,
        30,
      );
      if (nowWallClock.isBefore(cutoff)) {
        return _localDate(resolved);
      }
      month++;
      if (month > 12) {
        month = 1;
        year++;
      }
    }
    // Unreachable in practice (13 months of holidays/expired anchors).
    return _localDate(_lastWeekdayOfMonthUtc(year, month, DateTime.tuesday));
  }

  /// Format date into Angel One expiry string: e.g. 28NOV24
  static String formatExpiryString(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = _months[date.month - 1];
    final year = (date.year % 100).toString().padLeft(2, '0');
    return '$day$month$year';
  }

  /// Build standard Angel One NFO trading symbol
  /// e.g. NIFTY01DEC2624200CE (Tuesday weekly) or BANKNIFTY29DEC2652000PE
  /// (last-Tuesday monthly).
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

  /// Estimate ATM premium from a local volatility/DTE model.
  ///
  /// This is a **modelled estimate**, not a live NSE/broker quote — label it as
  /// synthetic wherever a real option chain (LTP/IV/OI) has not been merged in.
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

  /// Model-based Black-Scholes Greeks (Δ, Θ, Γ, ν, IV).
  ///
  /// There is no live IV feed in the app: [iv] defaults to India-VIX-like 13.5%,
  /// so these Greeks are **model estimates** — pass a real ATM IV when one is
  /// available and label synthetic values in the UI.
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

  /// Build a 5-strike Option Chain Ladder around ATM.
  ///
  /// Premiums/deltas are **locally estimated** (Black-Scholes + shape model), not
  /// live quotes. The ladder intentionally carries **no open interest**:
  /// [OptionChainStrike.ceOi]/[OptionChainStrike.peOi] stay `0.0` ("unknown") and
  /// [OptionChainStrike.oiIsSynthetic] is `true` so consumers cannot mistake a
  /// modelled premium ladder for real OI — merge a real NSE/broker chain to
  /// populate OI and keep [oiWallStrike] honest.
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
        // OI stays 0.0 = "unknown" for this synthetic ladder; the explicit
        // provenance flag stops the UI from presenting a fabricated OI wall.
        ceOi: 0.0,
        peOi: 0.0,
        oiIsSynthetic: true,
      ));
    }

    return ladder;
  }

  /// Synthetic momentum-based Put-Call-Ratio *proxy* + sentiment label.
  ///
  /// This is **not** a real OI-based PCR — the app has no live option-chain OI
  /// feed yet (see [OptionChainStrike.oiIsSynthetic]). It is a spot-momentum
  /// mapping clamped to 0.60–1.45; replace with real put/call OI when available.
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

  // ──────────────────── options-phase helpers (pure, no I/O) ────────────────────

  /// Validate a two-leg vertical debit spread against the app's structural rules
  /// (profit-enhancement roadmap O5 / `EnhancementConfig` spread gates).
  ///
  /// Rejects the spread when:
  /// - the strikes do not describe a debit vertical (long strike must be below the
  ///   short strike for calls, above it for puts) or the strikes are equal;
  /// - the net premium is not a debit
  ///   ([OptionSpreadSpec.longPremium] must exceed the short premium);
  /// - `width` is below [minWidthPoints] (defaults: NIFTY 100 / BANKNIFTY 250+);
  /// - `debit` exceeds [spreadMaxDebitPctOfWidth] percent of the width
  ///   (45% default — do not pay up for a narrow structure).
  ///
  /// [index] supplies the contract lot size used to report rupee
  /// [SpreadValidation.maxProfit] / [SpreadValidation.maxLoss] per lot.
  /// Price fields stay in index points so they line up with quoted premiums.
  static SpreadValidation validateVerticalSpread({
    required OptionSpreadSpec spec,
    required OptionIndex index,
    required double spreadMaxDebitPctOfWidth,
    required int minWidthPoints,
  }) {
    final double debit = spec.longPremium - spec.shortPremium;
    final double width = (spec.longStrike - spec.shortStrike).abs().toDouble();
    final double debitPctOfWidth = width > 0 ? (debit / width) * 100.0 : 0.0;
    final double lotSize = index.lotSize.toDouble();
    final List<String> violations = <String>[];

    if (spec.longStrike == spec.shortStrike) {
      violations.add('Long and short strikes must differ.');
    } else if (spec.isCall && spec.longStrike > spec.shortStrike) {
      violations.add(
        'Bull call spread needs the long strike below the short strike.',
      );
    } else if (!spec.isCall && spec.longStrike < spec.shortStrike) {
      violations.add(
        'Bear put spread needs the long strike above the short strike.',
      );
    }
    if (debit <= 0) {
      violations.add(
        'Net premium must be a debit: long premium must exceed short premium.',
      );
    }
    if (width < minWidthPoints.toDouble()) {
      violations.add(
        'Width ${width.toStringAsFixed(0)} pts is below the '
        '$minWidthPoints-pt minimum.',
      );
    }
    if (debitPctOfWidth > spreadMaxDebitPctOfWidth) {
      violations.add(
        'Debit ${debitPctOfWidth.toStringAsFixed(1)}% of width exceeds the '
        '${spreadMaxDebitPctOfWidth.toStringAsFixed(0)}% maximum.',
      );
    }

    return SpreadValidation(
      valid: violations.isEmpty,
      violations: violations,
      debit: debit,
      width: width,
      debitPctOfWidth: debitPctOfWidth,
      maxProfit: (width - debit) * lotSize,
      maxLoss: debit * lotSize,
      breakeven: spec.isCall ? spec.longStrike + debit : spec.longStrike - debit,
    );
  }

  /// Session-hour theta bleed for a long option, in ₹ per share per hour.
  ///
  /// [OptionGreeks.theta] is expressed in ₹ per share per **calendar day** and is
  /// negative for long premium. Theta does not decay linearly around the clock:
  /// most of a day's decay is realised during the ~6.25-hour NSE session
  /// (09:15–15:30 IST), with a smaller overnight remainder. Spreading the daily
  /// theta evenly over 24 hours therefore understates the intraday bleed, so this
  /// documented approximation charges `|theta| / 6.3` per session hour
  /// (6.25 session hours plus a small overnight remainder).
  ///
  /// Always returns a non-negative bleed rate: a positive-theta leg reports `0.0`
  /// rather than a credit, and an already-expired contract (after 15:30 IST on
  /// [expiryDate]) reports `0.0` because no time value is left to decay.
  static double thetaPerHour({
    required OptionGreeks greeks,
    required DateTime nowIst,
    required DateTime expiryDate,
  }) {
    final expiryClose = DateTime(
      expiryDate.year,
      expiryDate.month,
      expiryDate.day,
      15,
      30,
    );
    if (!nowIst.isBefore(expiryClose)) return 0.0;
    return math.max(0.0, -greeks.theta / 6.3);
  }

  /// Long-premium IV gate (roadmap O2): block **new long** option entries when
  /// the ATM implied-volatility percentile is above [ivpMaxForLong] (70 default).
  ///
  /// Only long premium is gated — short/credit structures profit from IV crush and
  /// are governed by their own rules. A `null` [ivPercentile] means the app has
  /// no real IV data (the chain is synthetic): fail **open** rather than
  /// fabricating a block.
  static bool ivGateBlocked({
    required double? ivPercentile,
    required bool isLong,
    required double ivpMaxForLong,
  }) {
    if (!isLong || ivPercentile == null) return false;
    return ivPercentile > ivpMaxForLong;
  }

  /// Strike with the highest real CE/PE open interest on one side of [spot].
  ///
  /// [above] `true` returns the resistance/target wall above spot, `false` the
  /// support/stop wall below spot — CE OI for call resistance (target) and PE OI
  /// for put support (stop). Returns `null` when no row on the requested side
  /// carries OI (`<= 0`), so the UI never renders a fabricated wall; callers must
  /// also check [OptionChainStrike.oiIsSynthetic] before presenting the level as
  /// real exchange OI.
  static double? oiWallStrike({
    required List<OptionChainStrike> ladder,
    required bool isCall,
    required double spot,
    required bool above,
  }) {
    double bestOi = 0.0;
    int? bestStrike;
    for (final row in ladder) {
      if (above ? row.strike <= spot : row.strike >= spot) continue;
      final double oi = isCall ? row.ceOi : row.peOi;
      if (oi > bestOi) {
        bestOi = oi;
        bestStrike = row.strike;
      }
    }
    return bestStrike?.toDouble();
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

    // Volatility-Scaled Option Stop-Loss (~15% of premium, clamped to safe bounds)
    final double minSl = index == OptionIndex.bankNifty ? 25.0 : 12.0;
    final double maxSl = index == OptionIndex.bankNifty ? 45.0 : 22.0;
    final double scaledSl = ((premium * 0.15).clamp(minSl, maxSl) * 20).round() / 20.0;
    final slPts = stopLossPoints ?? scaledSl;
    final tpPts = targetPoints ?? (slPts * 2.0);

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
