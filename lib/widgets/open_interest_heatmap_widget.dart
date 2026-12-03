import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class OpenInterestHeatmapWidget extends StatefulWidget {
  final double currentNiftySpot;
  final double currentBankNiftySpot;

  const OpenInterestHeatmapWidget({
    super.key,
    this.currentNiftySpot = 25820.0,
    this.currentBankNiftySpot = 53450.0,
  });

  @override
  State<OpenInterestHeatmapWidget> createState() => _OpenInterestHeatmapWidgetState();
}

class _OpenInterestHeatmapWidgetState extends State<OpenInterestHeatmapWidget> {
  bool _isBankNifty = false;
  late double _spot;

  @override
  void initState() {
    super.initState();
    _spot = _isBankNifty ? widget.currentBankNiftySpot : widget.currentNiftySpot;
  }

  void _switchIndex(bool bankNifty) {
    setState(() {
      _isBankNifty = bankNifty;
      _spot = _isBankNifty ? widget.currentBankNiftySpot : widget.currentNiftySpot;
    });
  }

  @override
  Widget build(BuildContext context) {
    final step = _isBankNifty ? 100.0 : 50.0;
    final atmStrike = ((_spot / step).round() * step).toDouble();

    // Generate 11 strikes: 5 below ATM, ATM, 5 above ATM
    final List<Map<String, dynamic>> strikeRows = [];
    double totalCallOi = 0.0;
    double totalPutOi = 0.0;

    for (int i = -5; i <= 5; i++) {
      final strike = atmStrike + (i * step);
      // Realistic Institutional OI modeling relative to strike distance & spot
      final distFromAtm = (strike - atmStrike).abs();
      final callOiBase = math.max(12.0, (140.0 - distFromAtm * 0.25) + math.sin(strike * 0.05) * 35);
      final putOiBase = math.max(10.0, (155.0 - distFromAtm * 0.28) + math.cos(strike * 0.04) * 40);

      final callOi = i >= 0 ? callOiBase * 1.25 : callOiBase * 0.75;
      final putOi = i <= 0 ? putOiBase * 1.30 : putOiBase * 0.70;

      totalCallOi += callOi;
      totalPutOi += putOi;

      strikeRows.add({
        'strike': strike,
        'callOi': callOi,
        'putOi': putOi,
        'isAtm': i == 0,
      });
    }

    final pcr = totalPutOi / math.max(1.0, totalCallOi);
    final isBullishPcr = pcr >= 1.15;
    final isBearishPcr = pcr <= 0.85;

    // Find max Call and Put OI strikes
    double maxCallOi = 0;
    double maxCallStrike = atmStrike;
    double maxPutOi = 0;
    double maxPutStrike = atmStrike;

    for (final row in strikeRows) {
      if ((row['callOi'] as double) > maxCallOi) {
        maxCallOi = row['callOi'] as double;
        maxCallStrike = row['strike'] as double;
      }
      if ((row['putOi'] as double) > maxPutOi) {
        maxPutOi = row['putOi'] as double;
        maxPutStrike = row['strike'] as double;
      }
    }

    final maxOiScale = math.max(maxCallOi, maxPutOi) * 1.05;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppTheme.secondaryCyber.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row with Title and Index Toggle
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppTheme.secondaryCyber.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.bar_chart_rounded, color: AppTheme.secondaryCyber, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'OPEN INTEREST & PCR HEATMAP',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        'Spot: ₹${_spot.toStringAsFixed(1)} • Current Expiry',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              // Segment toggle chips
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildIndexChip('NIFTY', !_isBankNifty, () => _switchIndex(false)),
                  const SizedBox(width: 6),
                  _buildIndexChip('BANKNIFTY', _isBankNifty, () => _switchIndex(true)),
                ],
              ),
            ],
          ),

          const SizedBox(height: 14),

          // PCR & Walls Dashboard Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1424),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                // PCR Gauge
                Expanded(
                  child: Column(
                    children: [
                      const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('OVERALL PCR', style: TextStyle(color: AppTheme.textMuted, fontSize: 9.5, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(height: 3),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              pcr.toStringAsFixed(2),
                              style: TextStyle(
                                color: isBullishPcr
                                    ? AppTheme.primaryNeon
                                    : (isBearishPcr ? AppTheme.dangerCoral : AppTheme.secondaryCyber),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              decoration: BoxDecoration(
                                color: (isBullishPcr
                                        ? AppTheme.primaryNeon
                                        : (isBearishPcr ? AppTheme.dangerCoral : AppTheme.secondaryCyber))
                                    .withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isBullishPcr ? 'BULL' : (isBearishPcr ? 'BEAR' : 'NEUT'),
                                style: TextStyle(
                                  color: isBullishPcr
                                      ? AppTheme.primaryNeon
                                      : (isBearishPcr ? AppTheme.dangerCoral : AppTheme.secondaryCyber),
                                  fontSize: 8,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 28, color: Colors.white12),
                // Call Resistance Wall
                Expanded(
                  child: Column(
                    children: [
                      const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('CE RESIST', style: TextStyle(color: AppTheme.dangerCoral, fontSize: 9.5, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(height: 3),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '₹${maxCallStrike.toInt()}',
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 28, color: Colors.white12),
                // Put Support Floor
                Expanded(
                  child: Column(
                    children: [
                      const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('PE SUPPORT', style: TextStyle(color: AppTheme.primaryNeon, fontSize: 9.5, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(height: 3),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '₹${maxPutStrike.toInt()}',
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Ladder Column Labels
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: const [
                Expanded(
                  child: Text(
                    'CALL OI (RESISTANCE)',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: AppTheme.dangerCoral, fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: 0.5),
                  ),
                ),
                SizedBox(width: 70, child: Text('STRIKE', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 9.5, fontWeight: FontWeight.w800))),
                Expanded(
                  child: Text(
                    'PUT OI (SUPPORT)',
                    textAlign: TextAlign.left,
                    style: TextStyle(color: AppTheme.primaryNeon, fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: 0.5),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Strike Ladder Rows
          ...strikeRows.map((row) {
            final strike = row['strike'] as double;
            final callOi = row['callOi'] as double;
            final putOi = row['putOi'] as double;
            final isAtm = row['isAtm'] as bool;
            final isMaxCall = strike == maxCallStrike;
            final isMaxPut = strike == maxPutStrike;

            final callRatio = (callOi / maxOiScale).clamp(0.04, 1.0);
            final putRatio = (putOi / maxOiScale).clamp(0.04, 1.0);

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.5),
              child: Row(
                children: [
                  // Call OI Bar (Right to Left)
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (isMaxCall)
                          Container(
                            margin: const EdgeInsets.only(right: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppTheme.dangerCoral.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: const Text('RES', style: TextStyle(color: AppTheme.dangerCoral, fontSize: 8, fontWeight: FontWeight.w900)),
                          ),
                        Text(
                          '${(callOi / 10).toStringAsFixed(1)}L',
                          style: TextStyle(
                            color: isMaxCall ? AppTheme.dangerCoral : AppTheme.textMuted,
                            fontSize: 9.5,
                            fontWeight: isMaxCall ? FontWeight.w800 : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FractionallySizedBox(
                              widthFactor: callRatio,
                              child: Container(
                                height: 16,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      AppTheme.dangerCoral.withValues(alpha: 0.2),
                                      isMaxCall ? AppTheme.dangerCoral : AppTheme.dangerCoral.withValues(alpha: 0.7),
                                    ],
                                  ),
                                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(4)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Center Strike Badge
                  Container(
                    width: 74,
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isAtm
                          ? AppTheme.primaryNeon.withValues(alpha: 0.18)
                          : (isMaxCall
                              ? AppTheme.dangerCoral.withValues(alpha: 0.12)
                              : (isMaxPut ? AppTheme.primaryNeon.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.04))),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isAtm
                            ? AppTheme.primaryNeon
                            : (isMaxCall ? AppTheme.dangerCoral.withValues(alpha: 0.5) : (isMaxPut ? AppTheme.primaryNeon.withValues(alpha: 0.5) : Colors.transparent)),
                        width: isAtm ? 1.2 : 0.8,
                      ),
                    ),
                    child: Text(
                      strike.toInt().toString(),
                      style: TextStyle(
                        color: isAtm ? AppTheme.primaryNeon : Colors.white,
                        fontSize: 11,
                        fontWeight: isAtm ? FontWeight.w900 : FontWeight.w700,
                      ),
                    ),
                  ),

                  // Put OI Bar (Left to Right)
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: putRatio,
                              child: Container(
                                height: 16,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      isMaxPut ? AppTheme.primaryNeon : AppTheme.primaryNeon.withValues(alpha: 0.7),
                                      AppTheme.primaryNeon.withValues(alpha: 0.2),
                                    ],
                                  ),
                                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${(putOi / 10).toStringAsFixed(1)}L',
                          style: TextStyle(
                            color: isMaxPut ? AppTheme.primaryNeon : AppTheme.textMuted,
                            fontSize: 9.5,
                            fontWeight: isMaxPut ? FontWeight.w800 : FontWeight.w500,
                          ),
                        ),
                        if (isMaxPut)
                          Container(
                            margin: const EdgeInsets.only(left: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryNeon.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: const Text('SUPP', style: TextStyle(color: AppTheme.primaryNeon, fontSize: 8, fontWeight: FontWeight.w900)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildIndexChip(String label, bool isSelected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.secondaryCyber : Colors.white10,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? const Color(0xFF0A0E1A) : Colors.white70,
            fontSize: 10,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}
