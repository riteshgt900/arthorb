/// One OHLCV bar from the SmartAPI historical candle endpoint (or the
/// Yahoo fallback path). Shared by the regime calculator, market-data service
/// and the eligibility engine so no service needs its own candle type.
class CandleBar {
  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;
  final int volume;

  const CandleBar({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
  });

  double get typicalPrice => (high + low + close) / 3.0;
  double get range => (high - low).abs();

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'open': open,
        'high': high,
        'low': low,
        'close': close,
        'volume': volume,
      };

  factory CandleBar.fromJson(Map<String, dynamic> json) => CandleBar(
        time: DateTime.tryParse(json['time'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        open: (json['open'] as num?)?.toDouble() ?? 0.0,
        high: (json['high'] as num?)?.toDouble() ?? 0.0,
        low: (json['low'] as num?)?.toDouble() ?? 0.0,
        close: (json['close'] as num?)?.toDouble() ?? 0.0,
        volume: (json['volume'] as num?)?.toInt() ?? 0,
      );
}
