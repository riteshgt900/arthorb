import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';

/// India (NSE / NFO) Market Phase & IST Session Timing HUD
class MarketPhaseHud extends StatefulWidget {
  const MarketPhaseHud({super.key});

  @override
  State<MarketPhaseHud> createState() => _MarketPhaseHudState();
}

class _MarketPhaseHudState extends State<MarketPhaseHud> {
  Timer? _timer;
  late DateTime _istNow;

  @override
  void initState() {
    super.initState();
    _istNow = _getIstTime();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _istNow = _getIstTime();
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  DateTime _getIstTime() =>
      DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

  Map<String, dynamic> _computePhaseInfo() {
    final weekday = _istNow.weekday;
    if (weekday == DateTime.saturday || weekday == DateTime.sunday) {
      return {
        'phaseName': 'NSE CLOSED (WEEKEND)',
        'subText': 'Market opens Monday 09:15 AM IST',
        'color': AppTheme.textMuted,
        'icon': Icons.nightlight_round,
        'progress': 0.0,
      };
    }

    final totalMinutes = _istNow.hour * 60 + _istNow.minute;
    const openMinutes = 9 * 60 + 15;     // 09:15
    const rangeEndMinutes = 9 * 60 + 30; // 09:30
    const primeEndMinutes = 11 * 60 + 30; // 11:30
    const chopEndMinutes = 13 * 60 + 30;  // 13:30
    const cutoffMinutes = 15 * 60 + 15;   // 15:15
    const closeMinutes = 15 * 60 + 30;    // 15:30

    if (totalMinutes < openMinutes) {
      final diff = openMinutes - totalMinutes;
      final h = diff ~/ 60;
      final m = diff % 60;
      return {
        'phaseName': 'PRE-MARKET DISCOVERY',
        'subText': 'Opens in ${h > 0 ? '${h}h ' : ''}${m}m at 09:15 IST',
        'color': AppTheme.secondaryCyber,
        'icon': Icons.schedule,
        'progress': 0.0,
      };
    } else if (totalMinutes < rangeEndMinutes) {
      final remSecs = (rangeEndMinutes * 60) -
          (_istNow.hour * 3600 + _istNow.minute * 60 + _istNow.second);
      final remM = remSecs ~/ 60;
      final remS = remSecs % 60;
      return {
        'phaseName': 'RANGE FORMATION (09:15 - 09:30)',
        'subText': 'Locking 15m ORB in ${remM}m ${remS}s (Entries locked)',
        'color': AppTheme.warningGold,
        'icon': Icons.hourglass_top,
        'progress': (totalMinutes - openMinutes) / (rangeEndMinutes - openMinutes),
      };
    } else if (totalMinutes < primeEndMinutes) {
      return {
        'phaseName': 'PRIME BREAKOUT SESSION',
        'subText': 'High institutional liquidity & breakout follow-through',
        'color': AppTheme.primaryNeon,
        'icon': Icons.local_fire_department,
        'progress': (totalMinutes - openMinutes) / (closeMinutes - openMinutes),
      };
    } else if (totalMinutes < chopEndMinutes) {
      return {
        'phaseName': 'MID-DAY CONSOLIDATION',
        'subText': 'Lower intraday volume -- selective breakout triggers only',
        'color': Colors.orangeAccent,
        'icon': Icons.waves,
        'progress': (totalMinutes - openMinutes) / (closeMinutes - openMinutes),
      };
    } else if (totalMinutes < cutoffMinutes) {
      return {
        'phaseName': 'POWER HOUR MOMENTUM',
        'subText': 'Late-session directional moves (Auto cutoff 15:15 IST)',
        'color': AppTheme.secondaryCyber,
        'icon': Icons.trending_up,
        'progress': (totalMinutes - openMinutes) / (closeMinutes - openMinutes),
      };
    } else if (totalMinutes < closeMinutes) {
      return {
        'phaseName': 'MANDATORY SQUARE-OFF',
        'subText': 'Closing all open MIS & NFO intraday positions',
        'color': AppTheme.dangerCoral,
        'icon': Icons.report_problem,
        'progress': 1.0,
      };
    } else {
      return {
        'phaseName': 'NSE SESSION CLOSED',
        'subText': 'Next regular session 09:15 AM IST',
        'color': AppTheme.textMuted,
        'icon': Icons.nightlight_round,
        'progress': 1.0,
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    final phase = _computePhaseInfo();
    final timeStr = DateFormat('HH:mm:ss').format(_istNow);
    final Color accentColor = phase['color'] as Color;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.surface,
            accentColor.withValues(alpha: 0.06),
          ],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.32),
          width: 1.0,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        phase['icon'] as IconData,
                        size: 14,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            phase['phaseName'] as String,
                            style: TextStyle(
                              color: accentColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                          Text(
                            phase['subText'] as String,
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 10,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black38,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: accentColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '$timeStr IST',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: (phase['progress'] as double).clamp(0.0, 1.0),
              backgroundColor: Colors.white10,
              valueColor: AlwaysStoppedAnimation<Color>(accentColor),
              minHeight: 3,
            ),
          ),
        ],
      ),
    );
  }
}
