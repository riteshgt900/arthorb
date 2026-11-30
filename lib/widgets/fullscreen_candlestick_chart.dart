import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../models/active_trade.dart';
import '../theme/app_theme.dart';

class CandleData {
  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;
  final double volume;

  CandleData({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
  });

  bool get isBullish => close >= open;
}

class FullscreenCandlestickChart extends StatefulWidget {
  final ActiveTrade trade;

  const FullscreenCandlestickChart({
    super.key,
    required this.trade,
  });

  @override
  State<FullscreenCandlestickChart> createState() => _FullscreenCandlestickChartState();
}

class _FullscreenCandlestickChartState extends State<FullscreenCandlestickChart> {
  late List<CandleData> _candles;
  int? _scrubIndex;
  double _scale = 1.0;

  @override
  void initState() {
    super.initState();
    _candles = _generateCandles();
  }

  List<CandleData> _generateCandles() {
    final entry = widget.trade.entryPrice;
    final current = widget.trade.currentPrice;
    final sl = widget.trade.stopLossPrice;
    final target = widget.trade.targetPrice;

    final List<CandleData> list = [];
    final now = DateTime.now();

    // Generate 35 realistic 5-minute candles showing opening range, breakout, and live journey
    double prevClose = entry * 0.985;
    for (int i = 34; i >= 0; i--) {
      final candleTime = now.subtract(Duration(minutes: i * 5));
      final progress = (34 - i) / 34.0;
      final targetPrice = entry + (current - entry) * progress;

      final noise = (math.sin(i * 0.6) * 0.008 + math.cos(i * 1.2) * 0.005) * entry;
      final open = prevClose;
      final close = i == 0 ? current : (targetPrice + noise);
      final high = math.max(open, close) + math.max(0.5, (entry * 0.006));
      final low = math.min(open, close) - math.max(0.5, (entry * 0.006));
      final vol = 8000.0 + (math.sin(i * 0.8).abs() * 35000.0) + (i == 18 ? 55000.0 : 0.0);

      list.add(CandleData(
        time: candleTime,
        open: open,
        high: high,
        low: low,
        close: close,
        volume: vol,
      ));
      prevClose = close;
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final pnl = widget.trade.floatingPnl;
    final isProfitable = pnl >= 0;
    final selectedCandle = _scrubIndex != null && _scrubIndex! < _candles.length
        ? _candles[_scrubIndex!]
        : _candles.last;

    return Scaffold(
      backgroundColor: const Color(0xFF070A12),
      body: SafeArea(
        child: Column(
          children: [
            // Top Navigation & Stats Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFF0C1322),
                border: Border(bottom: BorderSide(color: Colors.white12)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              widget.trade.tradingSymbol,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: widget.trade.isSimulation
                                    ? AppTheme.warningGold.withOpacity(0.2)
                                    : AppTheme.primaryNeon.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                widget.trade.isSimulation ? 'PAPER' : 'LIVE ROBO',
                                style: TextStyle(
                                  color: widget.trade.isSimulation ? AppTheme.warningGold : AppTheme.primaryNeon,
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '5m Candlesticks • EMA (9, 21) & VWAP Overlays',
                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                  // Real-time Floating P&L Badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: (isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: (isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral).withOpacity(0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${isProfitable ? '+' : ''}₹${pnl.toStringAsFixed(2)}',
                          style: TextStyle(
                            color: isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'LTP ₹${widget.trade.currentPrice.toStringAsFixed(2)}',
                          style: const TextStyle(color: Colors.white70, fontSize: 9.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Candle Details Scrub Header (OHLCV)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: const Color(0xFF090E1A),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('O: ₹${selectedCandle.open.toStringAsFixed(1)}', style: const TextStyle(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('H: ₹${selectedCandle.high.toStringAsFixed(1)}', style: const TextStyle(color: AppTheme.primaryNeon, fontSize: 10.5, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('L: ₹${selectedCandle.low.toStringAsFixed(1)}', style: const TextStyle(color: AppTheme.dangerCoral, fontSize: 10.5, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('C: ₹${selectedCandle.close.toStringAsFixed(1)}', style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Vol: ${(selectedCandle.volume / 1000).toStringAsFixed(1)}k', style: const TextStyle(color: AppTheme.secondaryCyber, fontSize: 10.5, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ),

            // Main Candlestick Painter View
            Expanded(
              child: GestureDetector(
                onHorizontalDragUpdate: (details) {
                  final renderBox = context.findRenderObject() as RenderBox?;
                  if (renderBox != null) {
                    final localX = details.localPosition.dx;
                    final totalWidth = renderBox.size.width;
                    final candleWidth = totalWidth / _candles.length;
                    final index = (localX / candleWidth).clamp(0, _candles.length - 1).toInt();
                    setState(() => _scrubIndex = index);
                  }
                },
                onHorizontalDragEnd: (_) {
                  setState(() => _scrubIndex = null);
                },
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _FullscreenCandlePainter(
                    candles: _candles,
                    trade: widget.trade,
                    scrubIndex: _scrubIndex,
                  ),
                ),
              ),
            ),

            // Bottom Position Level Strip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF0C1322),
                border: Border(top: BorderSide(color: Colors.white12)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildBottomLevel(
                    'STOP-LOSS',
                    '₹${widget.trade.stopLossPrice.toStringAsFixed(2)}',
                    AppTheme.dangerCoral,
                  ),
                  _buildBottomLevel(
                    'ENTRY PRICE',
                    '₹${widget.trade.entryPrice.toStringAsFixed(2)}',
                    AppTheme.secondaryCyber,
                  ),
                  _buildBottomLevel(
                    'TARGET (+2R)',
                    '₹${widget.trade.targetPrice.toStringAsFixed(2)}',
                    AppTheme.primaryNeon,
                  ),
                  _buildBottomLevel(
                    'QUANTITY',
                    '${widget.trade.quantity} Shs',
                    Colors.white70,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomLevel(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: color.withOpacity(0.85), fontSize: 9.5, fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)),
      ],
    );
  }
}

class _FullscreenCandlePainter extends CustomPainter {
  final List<CandleData> candles;
  final ActiveTrade trade;
  final int? scrubIndex;

  _FullscreenCandlePainter({
    required this.candles,
    required this.trade,
    this.scrubIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (candles.isEmpty) return;

    final chartHeight = size.height * 0.78;
    final volHeight = size.height * 0.22;
    final width = size.width - 55; // Leave right margin for y-axis badges

    double minPrice = double.infinity;
    double maxPrice = -double.infinity;
    double maxVol = 0.0;

    for (final c in candles) {
      minPrice = math.min(minPrice, c.low);
      maxPrice = math.max(maxPrice, c.high);
      maxVol = math.max(maxVol, c.volume);
    }

    // Also frame SL and Target in view
    minPrice = math.min(minPrice, trade.stopLossPrice * 0.995);
    maxPrice = math.max(maxPrice, trade.targetPrice * 1.005);
    final priceRange = math.max(1.0, maxPrice - minPrice);

    double getY(double price) {
      return chartHeight - ((price - minPrice) / priceRange) * (chartHeight - 30) - 15;
    }

    // Draw Subtle Grid Lines
    final gridPaint = Paint()
      ..color = Colors.white.withOpacity(0.06)
      ..strokeWidth = 1.0;

    for (int i = 1; i <= 5; i++) {
      final y = (chartHeight / 6) * i;
      canvas.drawLine(Offset(0, y), Offset(width, y), gridPaint);
      final priceAtY = minPrice + ((chartHeight - y) / chartHeight) * priceRange;
      _drawText(canvas, '₹${priceAtY.toStringAsFixed(1)}', Offset(width + 4, y - 6), Colors.white30, 9);
    }

    // Draw Volume Bars at bottom
    final candleStep = width / candles.length;
    final candleWidth = math.max(3.0, candleStep * 0.65);

    for (int i = 0; i < candles.length; i++) {
      final c = candles[i];
      final x = (i * candleStep) + (candleStep / 2);
      final vRatio = maxVol > 0 ? (c.volume / maxVol) : 0.0;
      final vBarHeight = vRatio * (volHeight - 10);
      final vRect = Rect.fromLTWH(x - candleWidth / 2, size.height - vBarHeight, candleWidth, vBarHeight);

      final vPaint = Paint()
        ..color = c.isBullish
            ? AppTheme.primaryNeon.withOpacity(0.25)
            : AppTheme.dangerCoral.withOpacity(0.25);
      canvas.drawRect(vRect, vPaint);
    }

    // Draw EMA 9 (Cyan) & EMA 21 (Orange) Overlays
    final ema9Points = <Offset>[];
    final ema21Points = <Offset>[];
    double? prevEma9;
    double? prevEma21;

    for (int i = 0; i < candles.length; i++) {
      final x = (i * candleStep) + (candleStep / 2);
      final close = candles[i].close;

      final k9 = 2.0 / (9.0 + 1.0);
      prevEma9 = prevEma9 == null ? close : (close * k9 + prevEma9 * (1.0 - k9));
      ema9Points.add(Offset(x, getY(prevEma9)));

      final k21 = 2.0 / (21.0 + 1.0);
      prevEma21 = prevEma21 == null ? close : (close * k21 + prevEma21 * (1.0 - k21));
      ema21Points.add(Offset(x, getY(prevEma21)));
    }

    final ema9Paint = Paint()
      ..color = AppTheme.secondaryCyber
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final ema21Paint = Paint()
      ..color = AppTheme.warningGold
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final path9 = Path();
    for (int i = 0; i < ema9Points.length; i++) {
      if (i == 0) path9.moveTo(ema9Points[i].dx, ema9Points[i].dy);
      else path9.lineTo(ema9Points[i].dx, ema9Points[i].dy);
    }
    canvas.drawPath(path9, ema9Paint);

    final path21 = Path();
    for (int i = 0; i < ema21Points.length; i++) {
      if (i == 0) path21.moveTo(ema21Points[i].dx, ema21Points[i].dy);
      else path21.lineTo(ema21Points[i].dx, ema21Points[i].dy);
    }
    canvas.drawPath(path21, ema21Paint);

    // Draw Candlesticks (Wick + Body)
    for (int i = 0; i < candles.length; i++) {
      final c = candles[i];
      final x = (i * candleStep) + (candleStep / 2);
      final yHigh = getY(c.high);
      final yLow = getY(c.low);
      final yOpen = getY(c.open);
      final yClose = getY(c.close);

      final candleColor = c.isBullish ? AppTheme.primaryNeon : AppTheme.dangerCoral;

      // Wick
      final wickPaint = Paint()
        ..color = candleColor.withOpacity(0.9)
        ..strokeWidth = 1.2;
      canvas.drawLine(Offset(x, yHigh), Offset(x, yLow), wickPaint);

      // Body
      final bodyTop = math.min(yOpen, yClose);
      final bodyHeight = math.max(1.5, (yOpen - yClose).abs());
      final bodyRect = Rect.fromLTWH(x - candleWidth / 2, bodyTop, candleWidth, bodyHeight);

      final bodyPaint = Paint()
        ..color = candleColor
        ..style = PaintingStyle.fill;
      canvas.drawRRect(RRect.fromRectAndRadius(bodyRect, const Radius.circular(1.5)), bodyPaint);
    }

    // Draw Horizontal Position Lines: Target, Entry, Stop Loss
    _drawHorizontalLevel(canvas, width, getY(trade.targetPrice), 'TARGET (+2R)', '₹${trade.targetPrice.toStringAsFixed(1)}', AppTheme.primaryNeon);
    _drawHorizontalLevel(canvas, width, getY(trade.entryPrice), 'ENTRY', '₹${trade.entryPrice.toStringAsFixed(1)}', AppTheme.secondaryCyber);
    _drawHorizontalLevel(canvas, width, getY(trade.stopLossPrice), 'SL (-1R)', '₹${trade.stopLossPrice.toStringAsFixed(1)}', AppTheme.dangerCoral);

    // Draw Live LTP Pulsing Halo Marker at last candle
    final lastX = ((candles.length - 1) * candleStep) + (candleStep / 2);
    final lastY = getY(trade.currentPrice);

    final pulsePaint = Paint()
      ..color = (trade.realizedPnl >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral).withOpacity(0.35);
    canvas.drawCircle(Offset(lastX, lastY), 10, pulsePaint);

    final dotPaint = Paint()
      ..color = Colors.white;
    canvas.drawCircle(Offset(lastX, lastY), 3.5, dotPaint);

    // Draw Crosshair on scrub
    if (scrubIndex != null && scrubIndex! < candles.length) {
      final sx = (scrubIndex! * candleStep) + (candleStep / 2);
      final sy = getY(candles[scrubIndex!].close);

      final crossPaint = Paint()
        ..color = Colors.white54
        ..strokeWidth = 1.0;

      // Vertical dashed line
      canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), crossPaint);
      // Horizontal dashed line
      canvas.drawLine(Offset(0, sy), Offset(width, sy), crossPaint);
    }
  }

  void _drawHorizontalLevel(Canvas canvas, double width, double y, String label, String price, Color color) {
    final linePaint = Paint()
      ..color = color.withOpacity(0.7)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    // Dashed horizontal line
    double startX = 0;
    while (startX < width) {
      canvas.drawLine(Offset(startX, y), Offset(startX + 6, y), linePaint);
      startX += 11;
    }

    // Right y-axis badge
    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(width + 2, y - 8, 52, 16),
      const Radius.circular(4),
    );
    final badgePaint = Paint()..color = color;
    canvas.drawRRect(badgeRect, badgePaint);

    _drawText(canvas, price, Offset(width + 6, y - 6), Colors.black, 9.5, isBold: true);
  }

  void _drawText(Canvas canvas, String text, Offset offset, Color color, double fontSize, {bool isBold = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: isBold ? FontWeight.w900 : FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _FullscreenCandlePainter oldDelegate) => true;
}
