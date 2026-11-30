import '../services/option_chain_service.dart';

enum BreakoutDirection { none, bullishCall, bearishPut }

class NiftyOptionCandidate {
  final double spotPrice;
  final double spotChangePct;
  final double openingRangeHigh;
  final double openingRangeLow;
  final int atmStrike;
  final OptionContract ceContract;
  final OptionContract peContract;
  final OptionContract selectedContract;
  final BreakoutDirection direction;
  final String status; // 'waiting', 'triggered', 'forming'
  final String reason;
  final double distanceToCeBreakout;
  final double distanceToPeBreakdown;
  final List<double> sparkline;
  final double pcr; // Put-Call Ratio
  final String pcrSentiment;
  final int dte; // Days to expiry
  final bool isExpiryDay;
  final List<OptionChainStrike> chainLadder;
  final OptionIndex index;
  final OptionMoneyness moneyness;

  const NiftyOptionCandidate({
    required this.spotPrice,
    required this.spotChangePct,
    required this.openingRangeHigh,
    required this.openingRangeLow,
    required this.atmStrike,
    required this.ceContract,
    required this.peContract,
    required this.selectedContract,
    required this.direction,
    required this.status,
    required this.reason,
    required this.distanceToCeBreakout,
    required this.distanceToPeBreakdown,
    this.sparkline = const [],
    this.pcr = 1.05,
    this.pcrSentiment = 'Neutral Rangebound Sentiment',
    this.dte = 2,
    this.isExpiryDay = false,
    this.chainLadder = const [],
    this.index = OptionIndex.nifty50,
    this.moneyness = OptionMoneyness.atm,
  });

  bool get isTriggered => status == 'triggered';
  bool get isWaiting => status == 'waiting';

  double get orMid => (openingRangeHigh + openingRangeLow) / 2.0;

  NiftyOptionCandidate copyWithRewardRisk(double newRR) {
    final updatedCe = OptionContract(
      tradingSymbol: ceContract.tradingSymbol,
      symbolToken: ceContract.symbolToken,
      underlying: ceContract.underlying,
      strike: ceContract.strike,
      optionType: ceContract.optionType,
      expiryDate: ceContract.expiryDate,
      expiryString: ceContract.expiryString,
      lotSize: ceContract.lotSize,
      estimatedPremium: ceContract.estimatedPremium,
      stopLossPoints: ceContract.stopLossPoints,
      targetPoints: ceContract.stopLossPoints * newRR,
      spotPrice: ceContract.spotPrice,
      greeks: ceContract.greeks,
      moneyness: ceContract.moneyness,
      index: ceContract.index,
    );

    final updatedPe = OptionContract(
      tradingSymbol: peContract.tradingSymbol,
      symbolToken: peContract.symbolToken,
      underlying: peContract.underlying,
      strike: peContract.strike,
      optionType: peContract.optionType,
      expiryDate: peContract.expiryDate,
      expiryString: peContract.expiryString,
      lotSize: peContract.lotSize,
      estimatedPremium: peContract.estimatedPremium,
      stopLossPoints: peContract.stopLossPoints,
      targetPoints: peContract.stopLossPoints * newRR,
      spotPrice: peContract.spotPrice,
      greeks: peContract.greeks,
      moneyness: peContract.moneyness,
      index: peContract.index,
    );

    return NiftyOptionCandidate(
      spotPrice: spotPrice,
      spotChangePct: spotChangePct,
      openingRangeHigh: openingRangeHigh,
      openingRangeLow: openingRangeLow,
      atmStrike: atmStrike,
      ceContract: updatedCe,
      peContract: updatedPe,
      selectedContract: selectedContract.isCall ? updatedCe : updatedPe,
      direction: direction,
      status: status,
      reason: reason,
      distanceToCeBreakout: distanceToCeBreakout,
      distanceToPeBreakdown: distanceToPeBreakdown,
      sparkline: sparkline,
      pcr: pcr,
      pcrSentiment: pcrSentiment,
      dte: dte,
      isExpiryDay: isExpiryDay,
      chainLadder: chainLadder,
      index: index,
      moneyness: moneyness,
    );
  }
}
