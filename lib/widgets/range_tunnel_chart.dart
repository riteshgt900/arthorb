import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class RangeTunnelChart extends StatelessWidget {
  final double orHigh;
  final double orLow;
  final double orMid;
  final double livePrice;
  final List<double> sparkline;
  final bool isTriggered;
  final String currency;

  const RangeTunnelChart({
    super.key,
    required this.orHigh,
    required this.orLow,
    required this.orMid,
    required this.livePrice,
    required this.sparkline,
    required this.isTriggered,
    this.currency = '₹',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 145,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF0D131F),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isTriggered
              ? AppTheme.primaryNeon.withValues(alpha: 0.4)
              : AppTheme.surfaceBorder,
          width: 1.2,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Stack(
          children: [
            // Custom Painter Canvas
            CustomPaint(
              size: const Size(double.infinity, 145),
              painter: _RangeTunnelPainter(
                orHigh: orHigh,
                orLow: orLow,
                orMid: orMid,
                livePrice: livePrice,
                sparkline: sparkline,
                isTriggered: isTriggered,
                currency: currency,
              ),
            ),

            // Top Status Label
            Positioned(
              top: 8,
              left: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isTriggered
                      ? AppTheme.primaryNeon.withValues(alpha: 0.18)
                      : Colors.black45,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: isTriggered
                        ? AppTheme.primaryNeon
                        : Colors.white12,
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isTriggered ? Icons.bolt : Icons.tune,
                      size: 11,
                      color: isTriggered
                          ? AppTheme.primaryNeon
                          : AppTheme.warningGold,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isTriggered
                          ? 'BREAKOUT CONFIRMED'
                          : '15-MIN RANGE TUNNEL',
                      style: TextStyle(
                        color: isTriggered
                            ? AppTheme.primaryNeon
                            : Colors.white70,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RangeTunnelPainter extends CustomPainter {
  final double orHigh;
  final double orLow;
  final double orMid;
  final double livePrice;
  final List<double> sparkline;
  final bool isTriggered;
  final String currency;

  _RangeTunnelPainter({
    required this.orHigh,
    required this.orLow,
    required this.orMid,
    required this.livePrice,
    required this.sparkline,
    required this.isTriggered,
    required this.currency,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // Gather all price values to compute dynamic scale
    final allValues = <double>[orHigh, orLow, orMid, livePrice];
    if (sparkline.isNotEmpty) {
      allValues.addAll(sparkline);
    }

    double minY = allValues.reduce(math.min);
    double maxY = allValues.reduce(math.max);

    // Padding around bounds (top/bottom)
    final double spread = (maxY - minY).clamp(1.0, 100000.0);
    minY -= spread * 0.15;
    maxY += spread * 0.18;

    double toCanvasY(double price) {
      final norm = (price - minY) / (maxY - minY);
      return size.height - (norm * (size.height - 20) + 10);
    }

    final double yHigh = toCanvasY(orHigh);
    final double yLow = toCanvasY(orLow);
    final double yMid = toCanvasY(orMid);

    // 1. Shaded Opening Range Tunnel Zone
    final Rect tunnelRect = Rect.fromLTRB(
      0,
      math.min(yHigh, yLow),
      size.width - 70,
      math.max(yHigh, yLow),
    );
    final Paint tunnelPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          AppTheme.primaryNeon.withValues(alpha: 0.08),
          AppTheme.surfaceElevated.withValues(alpha: 0.04),
        ],
      ).createShader(tunnelRect);
    canvas.drawRect(tunnelRect, tunnelPaint);

    // 2. Dashed Horizontal Level Lines
    void drawDashedLine(double y, Color color, double width, {bool solid = false}) {
      final Paint p = Paint()
        ..color = color
        ..strokeWidth = width
        ..style = PaintingStyle.stroke;

      if (solid) {
        canvas.drawLine(Offset(0, y), Offset(size.width - 72, y), p);
      } else {
        const double dashWidth = 5.0;
        const double dashSpace = 4.0;
        double startX = 0;
        while (startX < size.width - 72) {
          canvas.drawLine(
            Offset(startX, y),
            Offset(startX + dashWidth, y),
            p,
          );
          startX += dashWidth + dashSpace;
        }
      }
    }

    // High Line (Emerald)
    drawDashedLine(yHigh, AppTheme.primaryNeon.withValues(alpha: 0.85), 1.2, solid: isTriggered);

    // Mid Line (Gold)
    drawDashedLine(yMid, AppTheme.warningGold.withValues(alpha: 0.55), 0.9);

    // Low Line (Coral Red)
    drawDashedLine(yLow, AppTheme.dangerCoral.withValues(alpha: 0.70), 1.0);

    // 3. Draw Level Badges on Right Margin
    void drawBadge(double y, String text, Color textColor, Color bgColor) {
      final TextSpan span = TextSpan(
        text: text,
        style: TextStyle(
          color: textColor,
          fontSize: 8.5,
          fontWeight: FontWeight.bold,
        ),
      );
      final TextPainter tp = TextPainter(
        text: span,
        textDirection: TextDirection.ltr,
      )..layout();

      final badgeRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width - 68, y - (tp.height / 2) - 2, 65, tp.height + 4),
        const Radius.circular(4),
      );
      final bgPaint = Paint()..color = bgColor;
      canvas.drawRRect(badgeRect, bgPaint);

      tp.paint(canvas, Offset(size.width - 65, y - (tp.height / 2)));
    }

    drawBadge(yHigh, 'OR High $currency${orHigh.toStringAsFixed(1)}', AppTheme.primaryNeon, const Color(0xFF06331C));
    drawBadge(yMid, 'SL Mid $currency${orMid.toStringAsFixed(1)}', AppTheme.warningGold, const Color(0xFF2E2405));
    drawBadge(yLow, 'OR Low $currency${orLow.toStringAsFixed(1)}', AppTheme.dangerCoral, const Color(0xFF3B1010));

    // 4. Sparkline Path & Area Fill
    final List<double> pts = sparkline.isNotEmpty
        ? sparkline
        : [orLow, (orLow + orMid) / 2, orMid, (orMid + orHigh) / 2, livePrice];

    if (pts.length >= 2) {
      final double stepX = (size.width - 80) / (pts.length - 1);
      final Path linePath = Path();
      final Path fillPath = Path();

      linePath.moveTo(0, toCanvasY(pts[0]));
      fillPath.moveTo(0, size.height);
      fillPath.lineTo(0, toCanvasY(pts[0]));

      for (int i = 1; i < pts.length; i++) {
        final prevX = (i - 1) * stepX;
        final prevY = toCanvasY(pts[i - 1]);
        final curX = i * stepX;
        final curY = toCanvasY(pts[i]);

        // Smooth cubic Bézier interpolation
        final midX = (prevX + curX) / 2;
        linePath.cubicTo(midX, prevY, midX, curY, curX, curY);
        fillPath.cubicTo(midX, prevY, midX, curY, curX, curY);
      }

      fillPath.lineTo((pts.length - 1) * stepX, size.height);
      fillPath.close();

      // Shaded Area under Curve
      final Paint fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            (isTriggered ? AppTheme.primaryNeon : AppTheme.secondaryCyber)
                .withValues(alpha: 0.22),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
      canvas.drawPath(fillPath, fillPaint);

      // Stroke Path with Cyber Gradient
      final Paint strokePaint = Paint()
        ..shader = LinearGradient(
          colors: [
            AppTheme.secondaryCyber,
            isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold,
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(linePath, strokePaint);

      // 5. Pulsing Current Price Beacon
      final double lastX = (pts.length - 1) * stepX;
      final double lastY = toCanvasY(pts.last);

      // Outer Glow Ring
      canvas.drawCircle(
        Offset(lastX, lastY),
        6.5,
        Paint()
          ..color = (isTriggered ? AppTheme.primaryNeon : AppTheme.secondaryCyber)
              .withValues(alpha: 0.35)
          ..style = PaintingStyle.fill,
      );

      // Inner Solid Core
      canvas.drawCircle(
        Offset(lastX, lastY),
        3.5,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.fill,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RangeTunnelPainter old) {
    return old.livePrice != livePrice ||
        old.orHigh != orHigh ||
        old.orLow != orLow ||
        old.isTriggered != isTriggered ||
        old.sparkline != sparkline;
  }
}
