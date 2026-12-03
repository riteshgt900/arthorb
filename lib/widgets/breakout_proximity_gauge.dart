import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class BreakoutProximityGauge extends StatelessWidget {
  final double orHigh;
  final double orLow;
  final double livePrice;
  final double distance;
  final double distancePct;
  final bool isTriggered;
  final String currency;

  const BreakoutProximityGauge({
    super.key,
    required this.orHigh,
    required this.orLow,
    required this.livePrice,
    required this.distance,
    required this.distancePct,
    required this.isTriggered,
    this.currency = '₹',
  });

  @override
  Widget build(BuildContext context) {
    final double rangeSpan = (orHigh - orLow).abs();
    double progress = 0.0;
    if (rangeSpan > 0) {
      progress = ((livePrice - orLow) / rangeSpan).clamp(0.0, 1.0);
    }
    if (isTriggered) {
      progress = 1.0;
    }

    final bool isStrikeZone = !isTriggered && distancePct <= 0.35 && distancePct > 0;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isTriggered
              ? AppTheme.primaryNeon.withValues(alpha: 0.5)
              : isStrikeZone
                  ? AppTheme.warningGold.withValues(alpha: 0.5)
                  : AppTheme.surfaceBorder,
          width: isStrikeZone || isTriggered ? 1.2 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    isTriggered
                        ? Icons.local_fire_department
                        : isStrikeZone
                            ? Icons.radar
                            : Icons.speed,
                    size: 14,
                    color: isTriggered
                        ? AppTheme.primaryNeon
                        : isStrikeZone
                            ? AppTheme.warningGold
                            : AppTheme.secondaryCyber,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isTriggered
                        ? 'BREAKOUT TARGET REACHED'
                        : isStrikeZone
                            ? 'STRIKE ZONE RADAR'
                            : 'BREAKOUT PROXIMITY',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                      color: isTriggered
                          ? AppTheme.primaryNeon
                          : isStrikeZone
                              ? AppTheme.warningGold
                              : AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isTriggered
                      ? AppTheme.primaryNeon.withValues(alpha: 0.2)
                      : isStrikeZone
                          ? AppTheme.warningGold.withValues(alpha: 0.2)
                          : Colors.white10,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  isTriggered
                      ? '100% TRIGGERED'
                      : '${(progress * 100).toStringAsFixed(1)}% TO CEILING',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: isTriggered
                        ? AppTheme.primaryNeon
                        : isStrikeZone
                            ? AppTheme.warningGold
                            : Colors.white70,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),

          // Visual Progress Bar
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 8,
              width: double.infinity,
              color: Colors.black45,
              child: Stack(
                children: [
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: isTriggered
                              ? [AppTheme.primaryNeon, const Color(0xFFB9F6CA)]
                              : isStrikeZone
                                  ? [AppTheme.secondaryCyber, AppTheme.warningGold]
                                  : [AppTheme.secondaryCyber, AppTheme.primaryNeon],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (isTriggered
                                    ? AppTheme.primaryNeon
                                    : AppTheme.secondaryCyber)
                                .withValues(alpha: 0.5),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 7),

          // Subtitle / Distance Details
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Low: $currency${orLow.toStringAsFixed(1)}',
                style: const TextStyle(
                  fontSize: 10,
                  color: AppTheme.dangerCoral,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                isTriggered
                    ? 'Breakout active above $currency${orHigh.toStringAsFixed(1)}'
                    : 'Needs +$currency${distance.toStringAsFixed(2)} (+${distancePct.toStringAsFixed(2)}%)',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: isTriggered
                      ? AppTheme.primaryNeon
                      : isStrikeZone
                          ? AppTheme.warningGold
                          : Colors.white70,
                ),
              ),
              Text(
                'Ceiling: $currency${orHigh.toStringAsFixed(1)}',
                style: const TextStyle(
                  fontSize: 10,
                  color: AppTheme.primaryNeon,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
