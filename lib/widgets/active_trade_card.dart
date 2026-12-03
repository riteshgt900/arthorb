import 'package:flutter/material.dart';
import '../models/active_trade.dart';
import '../services/trade_slot_manager.dart';
import '../theme/app_theme.dart';
import 'trading_view_position_chart.dart';

class ActiveTradeCard extends StatelessWidget {
  final ActiveTrade trade;
  final EdgeInsetsGeometry margin;

  const ActiveTradeCard({
    super.key,
    required this.trade,
    this.margin = const EdgeInsets.symmetric(vertical: 6),
  });

  @override
  Widget build(BuildContext context) {
    final pnl = trade.floatingPnl;
    final grossPnl = trade.floatingGrossPnl;
    final isProfitable = pnl >= 0;
    final pnlColor = isProfitable ? AppColors.accentGreen : AppColors.accentRed;
    final isBreakeven = trade.stopLossPrice >= trade.entryPrice - 0.01 &&
        (trade.stopLossPrice - trade.entryPrice).abs() < 0.25;
    final isProfitLocked = trade.stopLossPrice > trade.entryPrice + 0.25;
    final canMoveToBreakeven = pnl > 0 && trade.stopLossPrice < trade.entryPrice;

    // NIFTY lot = 65 from Jan-2026 contracts (NSE FAOP70616); BANKNIFTY = 30.
  final int lotDivisor = trade.tradingSymbol.startsWith('BANKNIFTY') ? 30 : 65;
    final int lotsCount = trade.quantity >= lotDivisor ? (trade.quantity ~/ lotDivisor) : 1;

    double targetProgress = 0.0;
    final targetSpan = trade.targetPrice - trade.entryPrice;
    if (targetSpan > 0 && trade.currentPrice > trade.entryPrice) {
      targetProgress = ((trade.currentPrice - trade.entryPrice) / targetSpan).clamp(0.0, 1.0);
    }

    return Container(
      margin: margin,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: trade.isSimulation
              ? AppTheme.warningGold.withValues(alpha: 0.5)
              : AppTheme.primaryNeon.withValues(alpha: 0.6),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: (isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Header Row
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: trade.isSimulation
                          ? AppTheme.warningGold.withValues(alpha: 0.18)
                          : AppTheme.primaryNeon.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          trade.isSimulation ? Icons.science_outlined : Icons.bolt,
                          color: trade.isSimulation ? AppTheme.warningGold : AppTheme.primaryNeon,
                          size: 13,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          trade.isSimulation ? 'PAPER' : 'LIVE ANGEL',
                          style: TextStyle(
                            color: trade.isSimulation ? AppTheme.warningGold : AppTheme.primaryNeon,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    decoration: BoxDecoration(
                      color: trade.isOptionTrade
                          ? AppTheme.purpleGlow.withValues(alpha: 0.18)
                          : AppTheme.secondaryCyber.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      trade.isOptionTrade
                          ? '${trade.action} $lotsCount LOT (${trade.quantity} NFO)'
                          : '${trade.action} ${trade.quantity} SHS${trade.partialScaledOut ? ' • RUNNER' : ''}',
                      style: TextStyle(
                        color: trade.isOptionTrade ? AppTheme.purpleGlow : AppTheme.secondaryCyber,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              if (trade.partialScaledOut)
                _statusBadge('50% BANKED', AppTheme.primaryNeon, Icons.check_circle)
              else if (isProfitLocked)
                _statusBadge('PROFIT LOCKED', AppTheme.primaryNeon, Icons.lock)
              else if (isBreakeven)
                _statusBadge('BREAKEVEN', AppTheme.warningGold, Icons.shield)
              else
                _statusBadge(trade.status, Colors.white70, Icons.radio_button_checked),
            ],
          ),

          const SizedBox(height: 12),

          // Symbol & Floating Net MTM P&L Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trade.tradingSymbol,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Entry ₹${trade.entryPrice.toStringAsFixed(2)}  •  LTP ₹${trade.currentPrice.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 10.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (trade.isOptionTrade && trade.entrySpot > 0)
                      Text(
                        'Index Spot @ Entry: ₹${trade.entrySpot.toStringAsFixed(1)}',
                        style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 9.5,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      '${isProfitable ? '+' : ''}₹${pnl.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: pnlColor,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      'Gross ${grossPnl >= 0 ? '+' : ''}₹${grossPnl.toStringAsFixed(0)} (${trade.floatingPnlPercent.toStringAsFixed(1)}%)',
                      style: TextStyle(
                        color: pnlColor.withValues(alpha: 0.85),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Live TradingView Position Chart
          TradingViewPositionChart(trade: trade, height: 165),

          const SizedBox(height: 12),

          // Target Progress Bar
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: targetProgress,
              backgroundColor: Colors.white10,
              valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.primaryNeon),
              minHeight: 5,
            ),
          ),

          const SizedBox(height: 12),

          // Bracket Order Legs (SL and Target)
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (isProfitLocked || isBreakeven)
                        ? AppTheme.primaryNeon.withValues(alpha: 0.08)
                        : AppTheme.dangerCoral.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (isProfitLocked || isBreakeven)
                          ? AppTheme.primaryNeon.withValues(alpha: 0.35)
                          : AppTheme.dangerCoral.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isProfitLocked
                            ? 'TRAILING LOCK SL'
                            : (isBreakeven ? 'SL (BREAKEVEN)' : 'STOP-LOSS'),
                        style: TextStyle(
                          color: (isProfitLocked || isBreakeven)
                              ? AppTheme.primaryNeon
                              : AppTheme.dangerCoral,
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '₹${trade.stopLossPrice.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        isProfitLocked
                            ? 'Locked: +₹${((trade.stopLossPrice - trade.entryPrice) * trade.quantity).toStringAsFixed(0)}'
                            : (isBreakeven
                                ? 'Risk: ₹0 (Protected)'
                                : 'Max Risk: -₹${((trade.entryPrice - trade.stopLossPrice) * trade.quantity).abs().toStringAsFixed(0)}'),
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 9.5),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryNeon.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.25)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        trade.partialScaledOut ? 'TARGET (3R RUNNER)' : 'TARGET',
                        style: const TextStyle(
                          color: AppTheme.primaryNeon,
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '₹${trade.targetPrice.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        'Reward: +₹${((trade.targetPrice - trade.entryPrice) * trade.quantity).toStringAsFixed(0)}',
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 9.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          if (canMoveToBreakeven) ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => TradeSlotManager.moveStopLossToBreakeven(trade),
                icon: const Icon(Icons.shield, size: 15),
                label: const Text('LOCK BREAKEVEN (MOVE SL TO ENTRY)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryNeon,
                  side: BorderSide(color: AppTheme.primaryNeon.withValues(alpha: 0.5)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _confirmSquareOff(context, trade),
              icon: const Icon(Icons.power_settings_new, size: 16),
              label: const Text('EMERGENCY SQUARE-OFF (1-TAP EXIT)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerCoral.withValues(alpha: 0.18),
                foregroundColor: AppTheme.dangerCoral,
                elevation: 0,
                side: BorderSide(color: AppTheme.dangerCoral.withValues(alpha: 0.5)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(String text, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(color: color, fontSize: 9.5, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  void _confirmSquareOff(BuildContext context, ActiveTrade trade) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Confirm Square-Off', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          trade.isSimulation
              ? 'Close simulated paper trade on ${trade.tradingSymbol} (${trade.quantity} qty) at ₹${trade.currentPrice.toStringAsFixed(2)}?'
              : 'Send LIVE MARKET SELL exit to Angel One for ${trade.tradingSymbol} (${trade.quantity} qty) immediately?',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              TradeSlotManager.emergencySquareOff(trade);
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerCoral, foregroundColor: Colors.white),
            child: const Text('Square-Off Now'),
          ),
        ],
      ),
    );
  }
}
