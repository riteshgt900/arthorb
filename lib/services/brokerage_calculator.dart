class BrokerageBreakdown {
  final double buyTurnover;
  final double sellTurnover;
  final double totalTurnover;
  final double brokerage;
  final double stt;
  final double exchangeCharges;
  final double gst;
  final double sebiCharges;
  final double stampDuty;
  final double totalCharges;
  final double grossPnl;
  final double netPnl;

  const BrokerageBreakdown({
    required this.buyTurnover,
    required this.sellTurnover,
    required this.totalTurnover,
    required this.brokerage,
    required this.stt,
    required this.exchangeCharges,
    required this.gst,
    required this.sebiCharges,
    required this.stampDuty,
    required this.totalCharges,
    required this.grossPnl,
    required this.netPnl,
  });

  Map<String, dynamic> toJson() => {
    'buyTurnover': buyTurnover,
    'sellTurnover': sellTurnover,
    'totalTurnover': totalTurnover,
    'brokerage': brokerage,
    'stt': stt,
    'exchangeCharges': exchangeCharges,
    'gst': gst,
    'sebiCharges': sebiCharges,
    'stampDuty': stampDuty,
    'totalCharges': totalCharges,
    'grossPnl': grossPnl,
    'netPnl': netPnl,
  };
}

class BrokerageCalculator {
  /// Calculate exact Indian intraday equity charges (NSE MIS) for Angel One
  /// - Brokerage: ₹20 per executed order (Buy + Sell = ₹40 max round trip)
  /// - STT (Securities Transaction Tax): 0.025% on sell side
  /// - Exchange Transaction Charges (NSE): 0.00297% on total turnover
  /// - SEBI Turnover Fee: ₹10 per crore (0.0001% of turnover)
  /// - Stamp Duty: 0.003% on buy turnover
  /// - GST: 18% on (Brokerage + Exchange Charges + SEBI Turnover Fee)
  static BrokerageBreakdown calculate({
    required double buyPrice,
    required double sellPrice,
    required int quantity,
  }) {
    if (quantity <= 0 || buyPrice <= 0 || sellPrice <= 0) {
      return const BrokerageBreakdown(
        buyTurnover: 0,
        sellTurnover: 0,
        totalTurnover: 0,
        brokerage: 0,
        stt: 0,
        exchangeCharges: 0,
        gst: 0,
        sebiCharges: 0,
        stampDuty: 0,
        totalCharges: 0,
        grossPnl: 0,
        netPnl: 0,
      );
    }

    final double buyTurnover = buyPrice * quantity;
    final double sellTurnover = sellPrice * quantity;
    final double totalTurnover = buyTurnover + sellTurnover;

    // 1. Brokerage: ₹20 per executed order, or 0.25% if lower (Angel One iTrade Prime)
    final double buyBrokerage = (buyTurnover * 0.0025).clamp(0.0, 20.0);
    final double sellBrokerage = (sellTurnover * 0.0025).clamp(0.0, 20.0);
    final double brokerage = buyBrokerage + sellBrokerage;

    // 2. STT: 0.025% on sell side
    final double stt = sellTurnover * 0.00025;

    // 3. Exchange Turnover Charge: 0.00297% of total turnover
    final double exchangeCharges = totalTurnover * 0.0000297;

    // 4. SEBI Turnover Fee: ₹10 per crore
    final double sebiCharges = totalTurnover * 0.000001;

    // 5. Stamp Duty: 0.003% on buy side
    final double stampDuty = buyTurnover * 0.00003;

    // 6. GST: 18% on (Brokerage + Exchange Charges + SEBI)
    final double gst = (brokerage + exchangeCharges + sebiCharges) * 0.18;

    final double totalCharges =
        brokerage + stt + exchangeCharges + gst + sebiCharges + stampDuty;
    final double grossPnl = (sellPrice - buyPrice) * quantity;
    final double netPnl = grossPnl - totalCharges;

    return BrokerageBreakdown(
      buyTurnover: buyTurnover,
      sellTurnover: sellTurnover,
      totalTurnover: totalTurnover,
      brokerage: brokerage,
      stt: stt,
      exchangeCharges: exchangeCharges,
      gst: gst,
      sebiCharges: sebiCharges,
      stampDuty: stampDuty,
      totalCharges: totalCharges,
      grossPnl: grossPnl,
      netPnl: netPnl,
    );
  }

  /// Calculate exact Indian Index Options charges (NFO segment) for Angel One
  /// - Brokerage: Flat ₹20 per executed order (Buy + Sell = ₹40 flat round trip)
  /// - STT (Securities Transaction Tax): 0.15% on sell turnover (premium value)
  ///   — effective 1-Apr-2026 (raised from 0.10%)
  /// - Exchange Transaction Charges (NSE F&O Options): 0.03553% on total turnover
  ///   — effective 1-Mar-2026 (NSE circular FA73061; was 0.0505%)
  /// - SEBI Turnover Fee: ₹10 per crore (0.0001% of turnover)
  /// - Stamp Duty: 0.003% on buy turnover
  /// - GST: 18% on (Brokerage + Exchange Charges + SEBI Turnover Fee)
  static BrokerageBreakdown calculateOptionCharges({
    required double buyPrice,
    required double sellPrice,
    required int quantity,
  }) {
    if (quantity <= 0 || buyPrice <= 0 || sellPrice <= 0) {
      return const BrokerageBreakdown(
        buyTurnover: 0,
        sellTurnover: 0,
        totalTurnover: 0,
        brokerage: 0,
        stt: 0,
        exchangeCharges: 0,
        gst: 0,
        sebiCharges: 0,
        stampDuty: 0,
        totalCharges: 0,
        grossPnl: 0,
        netPnl: 0,
      );
    }

    final double buyTurnover = buyPrice * quantity;
    final double sellTurnover = sellPrice * quantity;
    final double totalTurnover = buyTurnover + sellTurnover;

    // 1. Brokerage: Flat ₹20 per executed order (₹40 round trip)
    const double brokerage = 40.0;

    // 2. STT: 0.15% on sell premium turnover (effective 1-Apr-2026)
    final double stt = sellTurnover * 0.0015;

    // 3. Exchange Turnover Charge: 0.03553% of total premium turnover
    //    (NSE FA73061, effective 1-Mar-2026)
    final double exchangeCharges = totalTurnover * 0.0003553;

    // 4. SEBI Turnover Fee: ₹10 per crore (0.0001%)
    final double sebiCharges = totalTurnover * 0.000001;

    // 5. Stamp Duty: 0.003% on buy turnover
    final double stampDuty = buyTurnover * 0.00003;

    // 6. GST: 18% on (Brokerage + Exchange Charges + SEBI)
    final double gst = (brokerage + exchangeCharges + sebiCharges) * 0.18;

    final double totalCharges =
        brokerage + stt + exchangeCharges + gst + sebiCharges + stampDuty;
    final double grossPnl = (sellPrice - buyPrice) * quantity;
    final double netPnl = grossPnl - totalCharges;

    return BrokerageBreakdown(
      buyTurnover: buyTurnover,
      sellTurnover: sellTurnover,
      totalTurnover: totalTurnover,
      brokerage: brokerage,
      stt: stt,
      exchangeCharges: exchangeCharges,
      gst: gst,
      sebiCharges: sebiCharges,
      stampDuty: stampDuty,
      totalCharges: totalCharges,
      grossPnl: grossPnl,
      netPnl: netPnl,
    );
  }

  /// Segment-aware brokerage calculator
  static BrokerageBreakdown calculateForSegment({
    required String segment,
    required double buyPrice,
    required double sellPrice,
    required int quantity,
  }) {
    if (segment.toUpperCase() == 'NFO') {
      return calculateOptionCharges(
        buyPrice: buyPrice,
        sellPrice: sellPrice,
        quantity: quantity,
      );
    }
    return calculate(
      buyPrice: buyPrice,
      sellPrice: sellPrice,
      quantity: quantity,
    );
  }
}
