/// Market configuration strictly focused on Indian Equities (NSE MIS) & F&O (NFO).
class MarketConfig {
  final String title;
  final String shortName;
  final String currency;
  final String exchangeName;
  final String defaultBroker;
  final String productTypeName;
  final String orderTypeName;
  final String squareOffPolicy;
  final String rangeWindowLabel;
  final int openHour;
  final int openMinute;
  final int closeHour;
  final int closeMinute;
  final int cutoffHour;
  final int cutoffMinute;
  final double leverage;
  final double defaultBudget;
  final List<String> symbols;

  const MarketConfig({
    required this.title,
    required this.shortName,
    required this.currency,
    required this.exchangeName,
    required this.defaultBroker,
    required this.productTypeName,
    required this.orderTypeName,
    required this.squareOffPolicy,
    required this.rangeWindowLabel,
    required this.openHour,
    required this.openMinute,
    required this.closeHour,
    required this.closeMinute,
    required this.cutoffHour,
    required this.cutoffMinute,
    required this.leverage,
    required this.defaultBudget,
    required this.symbols,
  });

  static const MarketConfig india = MarketConfig(
    title: 'India (NSE / NFO)',
    shortName: 'NSE Intraday',
    currency: '₹',
    exchangeName: 'NSE',
    defaultBroker: 'Angel One',
    productTypeName: 'INTRADAY (MIS)',
    orderTypeName: 'Robo Order (Bracket)',
    squareOffPolicy: '15:15 IST (Mandatory Cutoff)',
    rangeWindowLabel: '15-Min Opening Range (09:15 - 09:30 IST)',
    openHour: 9,
    openMinute: 15,
    closeHour: 15,
    closeMinute: 30,
    cutoffHour: 15,
    cutoffMinute: 15,
    leverage: 5.0,
    defaultBudget: 6000.0,
    symbols: [
      'RELIANCE.NS',    // Rank #1 Scanner Pick (Bull Flag)
      'BAJFINANCE.NS',  // Rank #2 (Breakout 20D + Bull Flag)
      'BSE.NS',         // Rank #3 (Breakout 20D + Bull Flag)
      'LT.NS',          // Rank #4 (Bull Flag)
      'MARUTI.NS',      // Rank #5
      'INDIGO.NS',
      'TITAN.NS',
      'JSWSTEEL.NS',
      'HDFCBANK.NS',
      'ICICIBANK.NS',
      'INFY.NS',
      'TCS.NS',
      'SBIN.NS',
      'TATAMOTORS.NS',
      'APOLLOHOSP.NS',
      'KOTAKBANK.NS',
      'AXISBANK.NS',
      'BHARTIARTL.NS',
      'HINDUNILVR.NS',
      'ITC.NS',
      'SUNPHARMA.NS',
      'ADANIENT.NS',
      'TATASTEEL.NS',
      'POWERGRID.NS',
      'NTPC.NS',
    ],
  );
}

class StockCandidate {
  final String symbol;
  final String name;
  final double currentPrice;
  final double changePct;
  final double rsi;
  final int volume;
  final List<String> setups;
  final double openingRangeHigh;
  final double openingRangeLow;
  final double entryPrice;
  final double stopLoss;
  final double targetPrice;
  final double trailingSlJump;
  final double rewardRisk;
  final String status; // 'waiting', 'triggered', 'forming', 'closed'
  final String reason;
  final double distanceToBreakout;
  final double distanceToBreakoutPct;
  final List<double> sparkline;
  final double volumeRatio;
  final double vwap;
  final double ema9;
  final String? whaleFlow;

  StockCandidate({
    required this.symbol,
    required this.name,
    required this.currentPrice,
    required this.changePct,
    required this.rsi,
    required this.volume,
    required this.setups,
    required this.openingRangeHigh,
    required this.openingRangeLow,
    required this.entryPrice,
    required this.stopLoss,
    required this.targetPrice,
    required this.trailingSlJump,
    this.rewardRisk = 2.0,
    required this.status,
    required this.reason,
    required this.distanceToBreakout,
    required this.distanceToBreakoutPct,
    this.sparkline = const [],
    this.volumeRatio = 1.0,
    this.vwap = 0.0,
    this.ema9 = 0.0,
    this.whaleFlow,
  });

  String get cleanSymbol =>
      symbol.replaceAll('.NS', '').replaceAll('.BO', '');

  bool get isTriggered => status == 'triggered';
  bool get isWaiting => status == 'waiting';
  bool get isWhaleActive => whaleFlow != null || volumeRatio >= 3.0;
  double get vwapDistancePct => vwap > 0 ? ((currentPrice - vwap) / vwap) * 100 : 0.0;

  double get riskPerShare => entryPrice > 0 ? (entryPrice - stopLoss).abs() : 0.0;
  double get gainPerShare => entryPrice > 0 ? (targetPrice - entryPrice).abs() : 0.0;

  StockCandidate copyWithRewardRisk(double newRR) {
    final double risk = (entryPrice - stopLoss).abs();
    final double newTarget = ((entryPrice + (newRR * risk)) * 20).round() / 20.0;
    return StockCandidate(
      symbol: symbol,
      name: name,
      currentPrice: currentPrice,
      changePct: changePct,
      rsi: rsi,
      volume: volume,
      setups: setups,
      openingRangeHigh: openingRangeHigh,
      openingRangeLow: openingRangeLow,
      entryPrice: entryPrice,
      stopLoss: stopLoss,
      targetPrice: newTarget,
      trailingSlJump: trailingSlJump,
      rewardRisk: newRR,
      status: status,
      reason: reason,
      distanceToBreakout: distanceToBreakout,
      distanceToBreakoutPct: distanceToBreakoutPct,
      sparkline: sparkline,
      volumeRatio: volumeRatio,
      vwap: vwap,
      ema9: ema9,
      whaleFlow: whaleFlow,
    );
  }
}
