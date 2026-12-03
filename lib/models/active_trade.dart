import '../services/brokerage_calculator.dart';

class ActiveTrade {
  final String orderId;
  final String uniqueOrderId;
  final String ticker;
  final String tradingSymbol;
  final String symbolToken;
  final String action; // BUY or SELL
  final int quantity;
  final int initialQuantity;
  final double entryPrice;
  final double stopLossPrice;
  final double targetPrice;
  final double trailingJump;
  final String status; // PENDING, OPEN, COMPLETE, CANCELLED, REJECTED
  final String? stopLossOrderId;
  final String? targetOrderId;
  final String timestamp;
  final bool isSimulation;
  final double currentPrice;
  final double realizedPnl; // Net P&L after brokerage & taxes
  final double grossPnl; // P&L before charges
  final double estimatedCharges; // Total brokerage & taxes
  final bool partialScaledOut; // True if 50% lots were banked at Tier 1.5R
  final double partialRealizedPnl; // Realized P&L from the banked leg
  final int staggerStage; // 0 = full, 1 = stage 1 banked (+1.2R), 2 = stage 2 banked (+2.0R)
  final String segment; // 'NSE' or 'NFO'
  final double entrySpot; // Underlying index spot price at entry (for F&O Delta pricing)
  final double mfeR; // Max favourable excursion in R (Phase-4 analytics)
  final double maeR; // Max adverse excursion in R (Phase-4 analytics)

  ActiveTrade({
    required this.orderId,
    required this.uniqueOrderId,
    required this.ticker,
    required this.tradingSymbol,
    required this.symbolToken,
    required this.action,
    required this.quantity,
    int? initialQuantity,
    required this.entryPrice,
    required this.stopLossPrice,
    required this.targetPrice,
    required this.trailingJump,
    required this.status,
    this.stopLossOrderId,
    this.targetOrderId,
    required this.timestamp,
    this.isSimulation = false,
    this.currentPrice = 0.0,
    this.realizedPnl = 0.0,
    this.grossPnl = 0.0,
    this.estimatedCharges = 0.0,
    this.partialScaledOut = false,
    this.partialRealizedPnl = 0.0,
    this.staggerStage = 0,
    this.segment = 'NSE',
    this.entrySpot = 0.0,
    this.mfeR = 0.0,
    this.maeR = 0.0,
  }) : initialQuantity = initialQuantity ?? quantity;

  bool get isOptionTrade =>
      segment == 'NFO' ||
      tradingSymbol.endsWith('CE') ||
      tradingSymbol.endsWith('PE') ||
      ticker.contains('NIFTY');

  double get floatingGrossPnl {
    if (currentPrice <= 0) return 0.0;
    if (action == 'BUY') {
      return (currentPrice - entryPrice) * quantity;
    } else {
      return (entryPrice - currentPrice) * quantity;
    }
  }

  double get floatingEstimatedCharges {
    if (currentPrice <= 0 || quantity <= 0) return 0.0;
    return BrokerageCalculator.calculateForSegment(
      segment: isOptionTrade ? 'NFO' : segment,
      buyPrice: entryPrice,
      sellPrice: currentPrice,
      quantity: quantity,
    ).totalCharges;
  }

  double get floatingNetPnl => floatingGrossPnl - floatingEstimatedCharges;

  // Real take-home P&L after brokerages
  double get floatingPnl => floatingNetPnl;

  double get floatingPnlPercent {
    if (entryPrice <= 0 || currentPrice <= 0) return 0.0;
    return ((currentPrice - entryPrice) / entryPrice) * 100.0;
  }

  bool get isActive => status == 'PENDING' || status == 'OPEN' || status == 'TRIGGER_PENDING';

  Map<String, dynamic> toJson() => {
    'orderId': orderId,
    'uniqueOrderId': uniqueOrderId,
    'ticker': ticker,
    'tradingSymbol': tradingSymbol,
    'symbolToken': symbolToken,
    'action': action,
    'quantity': quantity,
    'initialQuantity': initialQuantity,
    'entryPrice': entryPrice,
    'stopLossPrice': stopLossPrice,
    'targetPrice': targetPrice,
    'trailingJump': trailingJump,
    'status': status,
    'stopLossOrderId': stopLossOrderId,
    'targetOrderId': targetOrderId,
    'timestamp': timestamp,
    'isSimulation': isSimulation,
    'currentPrice': currentPrice,
    'realizedPnl': realizedPnl,
    'grossPnl': grossPnl,
    'estimatedCharges': estimatedCharges,
    'partialScaledOut': partialScaledOut,
    'partialRealizedPnl': partialRealizedPnl,
    'staggerStage': staggerStage,
    'segment': segment,
    'entrySpot': entrySpot,
    'mfeR': mfeR,
    'maeR': maeR,
  };

  factory ActiveTrade.fromJson(Map<String, dynamic> json) => ActiveTrade(
    orderId: json['orderId'] ?? '',
    uniqueOrderId: json['uniqueOrderId'] ?? '',
    ticker: json['ticker'] ?? '',
    tradingSymbol: json['tradingSymbol'] ?? '',
    symbolToken: json['symbolToken'] ?? '',
    action: json['action'] ?? 'BUY',
    quantity: json['quantity'] ?? 0,
    initialQuantity: json['initialQuantity'],
    entryPrice: (json['entryPrice'] as num?)?.toDouble() ?? 0.0,
    stopLossPrice: (json['stopLossPrice'] as num?)?.toDouble() ?? 0.0,
    targetPrice: (json['targetPrice'] as num?)?.toDouble() ?? 0.0,
    trailingJump: (json['trailingJump'] as num?)?.toDouble() ?? 0.0,
    status: json['status'] ?? 'PENDING',
    stopLossOrderId: json['stopLossOrderId'],
    targetOrderId: json['targetOrderId'],
    timestamp: json['timestamp'] ?? '',
    isSimulation: json['isSimulation'] ?? false,
    currentPrice: (json['currentPrice'] as num?)?.toDouble() ?? 0.0,
    realizedPnl: (json['realizedPnl'] as num?)?.toDouble() ?? 0.0,
    grossPnl: (json['grossPnl'] as num?)?.toDouble() ?? 0.0,
    estimatedCharges: (json['estimatedCharges'] as num?)?.toDouble() ?? 0.0,
    partialScaledOut: json['partialScaledOut'] ?? false,
    partialRealizedPnl: (json['partialRealizedPnl'] as num?)?.toDouble() ?? 0.0,
    staggerStage: json['staggerStage'] ?? 0,
    segment: json['segment'] ?? 'NSE',
    entrySpot: (json['entrySpot'] as num?)?.toDouble() ?? 0.0,
    mfeR: (json['mfeR'] as num?)?.toDouble() ?? 0.0,
    maeR: (json['maeR'] as num?)?.toDouble() ?? 0.0,
  );

  ActiveTrade copyWith({
    String? status,
    int? quantity,
    int? initialQuantity,
    double? currentPrice,
    double? realizedPnl,
    double? grossPnl,
    double? estimatedCharges,
    double? stopLossPrice,
    double? targetPrice,
    String? stopLossOrderId,
    String? targetOrderId,
    bool? partialScaledOut,
    double? partialRealizedPnl,
    int? staggerStage,
    String? segment,
    double? entrySpot,
    double? mfeR,
    double? maeR,
  }) {
    return ActiveTrade(
      orderId: orderId,
      uniqueOrderId: uniqueOrderId,
      ticker: ticker,
      tradingSymbol: tradingSymbol,
      symbolToken: symbolToken,
      action: action,
      quantity: quantity ?? this.quantity,
      initialQuantity: initialQuantity ?? this.initialQuantity,
      entryPrice: entryPrice,
      stopLossPrice: stopLossPrice ?? this.stopLossPrice,
      targetPrice: targetPrice ?? this.targetPrice,
      trailingJump: trailingJump,
      status: status ?? this.status,
      stopLossOrderId: stopLossOrderId ?? this.stopLossOrderId,
      targetOrderId: targetOrderId ?? this.targetOrderId,
      timestamp: timestamp,
      isSimulation: isSimulation,
      currentPrice: currentPrice ?? this.currentPrice,
      realizedPnl: realizedPnl ?? this.realizedPnl,
      grossPnl: grossPnl ?? this.grossPnl,
      estimatedCharges: estimatedCharges ?? this.estimatedCharges,
      partialScaledOut: partialScaledOut ?? this.partialScaledOut,
      partialRealizedPnl: partialRealizedPnl ?? this.partialRealizedPnl,
      staggerStage: staggerStage ?? this.staggerStage,
      segment: segment ?? this.segment,
      entrySpot: entrySpot ?? this.entrySpot,
      mfeR: mfeR ?? this.mfeR,
      maeR: maeR ?? this.maeR,
    );
  }
}
