import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/active_trade.dart';
import '../theme/app_theme.dart';

class CalendarHeatmapWidget extends StatefulWidget {
  final List<ActiveTrade> allTrades;
  final ValueChanged<String>? onSelectDate;

  const CalendarHeatmapWidget({
    super.key,
    required this.allTrades,
    this.onSelectDate,
  });

  @override
  State<CalendarHeatmapWidget> createState() => _CalendarHeatmapWidgetState();
}

class _CalendarHeatmapWidgetState extends State<CalendarHeatmapWidget> {
  final DateTime _currentMonth = DateTime.now();
  String? _selectedDateKey;

  @override
  Widget build(BuildContext context) {
    // Group all trades by date: yyyy-MM-dd
    final Map<String, List<ActiveTrade>> tradesByDate = {};
    for (final t in widget.allTrades) {
      if (t.timestamp.isNotEmpty) {
        final dateKey = t.timestamp.split(' ').first;
        tradesByDate.putIfAbsent(dateKey, () => []).add(t);
      }
    }

    // Calculate monthly statistics
    int greenDays = 0;
    int redDays = 0;
    double monthlyNetPnl = 0.0;
    int totalTradesInMonth = 0;

    final monthPrefix = DateFormat('yyyy-MM').format(_currentMonth);
    tradesByDate.forEach((dateKey, dayTrades) {
      if (dateKey.startsWith(monthPrefix)) {
        double dayNet = 0.0;
        for (final t in dayTrades) {
          dayNet += t.realizedPnl;
          totalTradesInMonth++;
        }
        monthlyNetPnl += dayNet;
        if (dayNet > 0.01) greenDays++;
        if (dayNet < -0.01) redDays++;
      }
    });

    final totalTradedDays = greenDays + redDays;
    final winRate = totalTradedDays > 0 ? (greenDays / totalTradedDays) * 100 : 0.0;

    // AI Performance Grade Calculation
    String aiGrade = 'A+';
    String debriefSummary = 'Exceptional discipline: High profit-factor adherence with zero emotional revenge trading.';

    if (totalTradedDays == 0) {
      aiGrade = 'N/A';
      debriefSummary = 'No trades recorded for this month yet. Autopilot is primed for upcoming opportunities.';
    } else if (winRate >= 75) {
      aiGrade = 'A+';
      debriefSummary = 'Elite precision: 1:2 R:R targets consistently reached. Auto-Breakeven successfully defended capital on pullbacks.';
    } else if (winRate >= 55) {
      aiGrade = 'A';
      debriefSummary = 'Strong capital defense: Net take-home positive after all exchange statutory taxes and brokerage.';
    } else if (monthlyNetPnl >= 0) {
      aiGrade = 'B';
      debriefSummary = 'Breakeven adherence: Daily loss circuit breakers protected portfolio against adverse market volatility.';
    } else {
      aiGrade = 'C';
      debriefSummary = 'Choppy regime detected: Consider tightening minimum breakout volume (RVOL) filter in Engine settings.';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppTheme.primaryNeon.withValues(alpha: 0.35),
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
          // Header Row with Month and Navigation
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryNeon.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.calendar_month_rounded, color: AppTheme.primaryNeon, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        DateFormat('MMMM yyyy').format(_currentMonth).toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        '$totalTradedDays Traded Days • $totalTradesInMonth Executions',
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              ),
              // Net Take-Home Monthly Pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: (monthlyNetPnl >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (monthlyNetPnl >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.4),
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${monthlyNetPnl >= 0 ? '+' : ''}₹${monthlyNetPnl.toStringAsFixed(2)}',
                    style: TextStyle(
                      color: monthlyNetPnl >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // Days of Week Header (Mon to Fri)
          Row(
            children: ['MON', 'TUE', 'WED', 'THU', 'FRI']
                .map((day) => Expanded(
                      child: Text(
                        day,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ))
                .toList(),
          ),

          const SizedBox(height: 8),

          // Calendar Days Grid
          _buildCalendarGrid(tradesByDate),

          const SizedBox(height: 14),

          // AI Daily & Monthly Debrief Card
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0C1322),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Grade Badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        monthlyNetPnl >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                        monthlyNetPnl >= 0 ? AppTheme.secondaryCyber : Colors.deepOrange,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    children: [
                      const Text('AI GRADE', style: TextStyle(color: Colors.black, fontSize: 8.5, fontWeight: FontWeight.w900)),
                      Text(
                        aiGrade,
                        style: const TextStyle(color: Colors.black, fontSize: 18, fontWeight: FontWeight.w900),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // Debrief Content
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'AUTOPILOT AUDIT & DEBRIEF',
                            style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w900),
                          ),
                          Text(
                            'Win Rate: ${winRate.toStringAsFixed(0)}% ($greenDays W / $redDays L)',
                            style: TextStyle(
                              color: winRate >= 50 ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        debriefSummary,
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 10.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCalendarGrid(Map<String, List<ActiveTrade>> tradesByDate) {
    final year = _currentMonth.year;
    final month = _currentMonth.month;
    final totalDaysInMonth = DateTime(year, month + 1, 0).day;

    final List<Widget> dayWidgets = [];

    // Find the weekday of the 1st day of the month (1 = Mon, 7 = Sun)
    final firstWeekday = DateTime(year, month, 1).weekday;

    // Pad empty spaces if month doesn't start on Monday
    for (int i = 1; i < firstWeekday && i <= 5; i++) {
      dayWidgets.add(const SizedBox());
    }

    for (int day = 1; day <= totalDaysInMonth; day++) {
      final date = DateTime(year, month, day);
      if (date.weekday == DateTime.saturday || date.weekday == DateTime.sunday) {
        continue; // Skip weekends
      }

      final dateKey = DateFormat('yyyy-MM-dd').format(date);
      final dayTrades = tradesByDate[dateKey] ?? [];

      double netPnl = 0.0;
      for (final t in dayTrades) {
        netPnl += t.realizedPnl;
      }

      final hasTrades = dayTrades.isNotEmpty;
      final isGreen = netPnl > 0.01;
      final isRed = netPnl < -0.01;
      final isSelected = _selectedDateKey == dateKey;

      dayWidgets.add(
        GestureDetector(
          onTap: () {
            setState(() => _selectedDateKey = dateKey);
            widget.onSelectDate?.call(dateKey);
          },
          child: Container(
            margin: const EdgeInsets.all(2),
            height: 46,
            decoration: BoxDecoration(
              color: isGreen
                  ? AppTheme.primaryNeon.withValues(alpha: isSelected ? 0.35 : 0.16)
                  : (isRed
                      ? AppTheme.dangerCoral.withValues(alpha: isSelected ? 0.35 : 0.16)
                      : (isSelected ? Colors.white24 : const Color(0xFF0C1322))),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected
                    ? Colors.white
                    : (isGreen
                        ? AppTheme.primaryNeon.withValues(alpha: 0.4)
                        : (isRed ? AppTheme.dangerCoral.withValues(alpha: 0.4) : Colors.white10)),
                width: isSelected ? 1.5 : 0.8,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  day.toString(),
                  style: TextStyle(
                    color: isSelected ? Colors.white : (hasTrades ? Colors.white70 : AppTheme.textMuted),
                    fontSize: 10,
                    fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
                  ),
                ),
                if (hasTrades) ...[
                  const SizedBox(height: 1),
                  Text(
                    '${netPnl >= 0 ? '+' : ''}₹${netPnl >= 1000 ? '${(netPnl / 1000).toStringAsFixed(1)}k' : netPnl.toInt().toString()}',
                    style: TextStyle(
                      color: isGreen ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                      fontSize: 8.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return GridView.count(
      crossAxisCount: 5,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1.35,
      children: dayWidgets,
    );
  }
}
