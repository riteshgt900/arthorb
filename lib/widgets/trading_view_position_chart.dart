import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../models/active_trade.dart';
import '../theme/app_theme.dart';
import 'fullscreen_candlestick_chart.dart';

/// TradingView-inspired Live Position Chart with real-time horizontal Entry, Stop-Loss,
/// Target levels, pulsing live price marker, and floating P&L badge.
class TradingViewPositionChart extends StatelessWidget {
  final ActiveTrade trade;
  final List<double>? priceHistory;
  final double height;

  const TradingViewPositionChart({
    super.key,
    required this.trade,
    this.priceHistory,
    this.height = 190.0,
  });

  @override
  Widget build(BuildContext context) {
    // Generate synthetic smooth trajectory if price history is sparse
    final List<double> prices = (priceHistory != null && priceHistory!.length >= 2)
        ? priceHistory!
        : _generateTrajectory();

    final isProfitable = trade.realizedPnl >= 0;

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => FullscreenCandlestickChart(trade: trade),
          ),
        );
      },
      child: Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFF090D17),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isProfitable
                ? AppTheme.primaryNeon.withValues(alpha: 0.35)
                : AppTheme.dangerCoral.withValues(alpha: 0.35),
            width: 1.2,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: Stack(
            children: [
              // Custom Painter Canvas
              CustomPaint(
                size: Size(double.infinity, height),
                painter: _TradingViewChartPainter(
                  trade: trade,
                  prices: prices,
                ),
              ),

              // Top Status Bar with Tap to Expand Indicator
              Positioned(
                top: 10,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.candlestick_chart, size: 12, color: AppTheme.secondaryCyber),
                      const SizedBox(width: 4),
                      Text(
                        '${trade.tradingSymbol}  •  ${trade.isOptionTrade ? 'NFO' : 'NSE MIS'}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.fullscreen, size: 13, color: AppTheme.secondaryCyber),
                    ],
                  ),
                ),
              ),

              // Bottom Fullscreen Hint Pill
              Positioned(
                bottom: 8,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.touch_app, size: 10, color: Colors.white70),
                      SizedBox(width: 3),
                      Text(
                        'FULLSCREEN CANDLESTICKS',
                        style: TextStyle(color: Colors.white70, fontSize: 8, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),

            // Top-Right Live P&L Pill
            Positioned(
              top: 10,
              right: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: (isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral)
                      .withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                    width: 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isProfitable ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                      color: isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                      size: 16,
                    ),
                    Text(
                      '${isProfitable ? '+' : ''}₹${trade.realizedPnl.toStringAsFixed(2)} (${trade.floatingPnlPercent >= 0 ? '+' : ''}${trade.floatingPnlPercent.toStringAsFixed(1)}%)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

  List<double> _generateTrajectory() {
    final entry = trade.entryPrice;
    final live = trade.currentPrice > 0 ? trade.currentPrice : entry;
    final pts = <double>[entry];

    // Mid point curve
    final diff = live - entry;
    pts.add(entry + diff * 0.35);
    pts.add(entry + diff * 0.70);
    pts.add(live);
    return pts;
  }
}

class _TradingViewChartPainter extends CustomPainter {
  final ActiveTrade trade;
  final List<double> prices;

  _TradingViewChartPainter({
    required this.trade,
    required this.prices,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final entry = trade.entryPrice;
    final live = trade.currentPrice > 0 ? trade.currentPrice : entry;
    final stop = trade.stopLossPrice;
    final target = trade.targetPrice;

    // Determine scale bounds
    final allValues = <double>[entry, live, stop, target, ...prices];
    double minY = allValues.reduce(math.min);
    double maxY = allValues.reduce(math.max);

    final double spread = (maxY - minY).clamp(1.0, 100000.0);
    minY -= spread * 0.18;
    maxY += spread * 0.20;

    double toCanvasY(double price) {
      final norm = (price - minY) / (maxY - minY);
      return size.height - (norm * (size.height - 40) + 20);
    }

    // 1. Draw subtle background grid lines
    final gridPaint = Paint()
      ..color = const Color(0xFF141C2E).withValues(alpha: 0.5)
      ..strokeWidth = 0.8;

    for (int i = 1; i <= 3; i++) {
      final y = size.height * (i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // 2. Target Level Line (Emerald)
    _drawLevelLine(
      canvas: canvas,
      size: size,
      y: toCanvasY(target),
      color: AppTheme.primaryNeon,
      label: 'TARGET: ₹${target.toStringAsFixed(1)}',
      isDashed: true,
    );

    // 3. Entry Price Level Line (Cyan)
    _drawLevelLine(
      canvas: canvas,
      size: size,
      y: toCanvasY(entry),
      color: AppTheme.secondaryCyber,
      label: 'ENTRY: ₹${entry.toStringAsFixed(1)}',
      isDashed: false,
    );

    // 4. Stop-Loss Level Line (Coral)
    _drawLevelLine(
      canvas: canvas,
      size: size,
      y: toCanvasY(stop),
      color: AppTheme.dangerCoral,
      label: 'SL: ₹${stop.toStringAsFixed(1)}',
      isDashed: true,
    );

    // 5. Draw Price Trajectory Line & Gradient Area
    if (prices.isNotEmpty) {
      final linePath = Path();
      final areaPath = Path();

      final double stepX = (size.width - 90) / (math.max(1, prices.length - 1));

      for (int i = 0; i < prices.length; i++) {
        final x = 16.0 + i * stepX;
        final y = toCanvasY(prices[i]);
        if (i == 0) {
          linePath.moveTo(x, y);
          areaPath.moveTo(x, size.height);
          areaPath.lineTo(x, y);
        } else {
          final prevX = 16.0 + (i - 1) * stepX;
          final prevY = toCanvasY(prices[i - 1]);
          final midX = (prevX + x) / 2;
          linePath.cubicTo(midX, prevY, midX, y, x, y);
          areaPath.cubicTo(midX, prevY, midX, y, x, y);
        }
      }

      final lastX = 16.0 + (prices.length - 1) * stepX;
      areaPath.lineTo(lastX, size.height);
      areaPath.close();

      final isWin = live >= entry;
      final areaPaint = Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, toCanvasY(maxY)),
          Offset(0, size.height),
          [
            (isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.24),
            (isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.0),
          ],
        );
      canvas.drawPath(areaPath, areaPaint);

      final linePaint = Paint()
        ..color = isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral
        ..strokeWidth = 2.4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(linePath, linePaint);

      // 6. Pulsing Live Price Marker
      final liveX = lastX;
      final liveY = toCanvasY(live);

      // Outer Glow
      canvas.drawCircle(
        Offset(liveX, liveY),
        8.0,
        Paint()..color = (isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.35),
      );
      // Inner Dot
      canvas.drawCircle(
        Offset(liveX, liveY),
        4.0,
        Paint()..color = isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral,
      );
      canvas.drawCircle(
        Offset(liveX, liveY),
        1.8,
        Paint()..color = Colors.white,
      );
    }
  }

  void _drawLevelLine({
    required Canvas canvas,
    required Size size,
    required double y,
    required Color color,
    required String label,
    required bool isDashed,
  }) {
    final linePaint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = 1.0;

    if (isDashed) {
      double curX = 10;
      final double endX = size.width - 95;
      while (curX < endX) {
        canvas.drawLine(Offset(curX, y), Offset(math.min(curX + 5, endX), y), linePaint);
        curX += 9;
      }
    } else {
      canvas.drawLine(Offset(10, y), Offset(size.width - 95, y), linePaint);
    }

    // Right-aligned Price Tag Badge
    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width - 92, y - 9, 84, 18),
      const Radius.circular(4),
    );

    canvas.drawRRect(
      badgeRect,
      Paint()..color = color.withValues(alpha: 0.18),
    );
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = color.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    final textSpan = TextSpan(
      text: label,
      style: TextStyle(
        color: color,
        fontSize: 8.5,
        fontWeight: FontWeight.bold,
      ),
    );
    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 82);

    textPainter.paint(canvas, Offset(size.width - 90, y - 6.5));
  }

  @override
  bool shouldRepaint(covariant _TradingViewChartPainter oldDelegate) {
    return oldDelegate.trade.currentPrice != trade.currentPrice ||
        oldDelegate.trade.stopLossPrice != trade.stopLossPrice ||
        oldDelegate.prices.length != prices.length;
  }
}
