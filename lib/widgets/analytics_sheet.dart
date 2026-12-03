import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/active_trade.dart';
import '../services/analytics_service.dart';
import '../services/trade_slot_manager.dart';
import '../theme/app_theme.dart';
import 'calendar_heatmap_widget.dart';

enum LedgerTimeFrame {
  today,
  thisWeek,
  thisMonth,
  thisYear,
  allTime,
}

enum LedgerModeFilter {
  all,
  paper,
  live,
}

/// Super-enhanced Trading Ledger with Timeframe Filtering (Day/Week/Month/Year/All),
/// Paper vs Live separation, tax calculations, and persistent history.
class JournalLedgerView extends StatefulWidget {
  final bool isModal;

  const JournalLedgerView({super.key, this.isModal = false});

  @override
  State<JournalLedgerView> createState() => _JournalLedgerViewState();
}

class _JournalLedgerViewState extends State<JournalLedgerView> {
  LedgerTimeFrame _selectedTimeFrame = LedgerTimeFrame.allTime;
  LedgerModeFilter _selectedModeFilter = LedgerModeFilter.all;
  final NumberFormat _currencyFormat = NumberFormat('#,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    TradeSlotManager.addListener(_onSlotManagerChanged);
  }

  @override
  void dispose() {
    TradeSlotManager.removeListener(_onSlotManagerChanged);
    super.dispose();
  }

  void _onSlotManagerChanged() {
    if (mounted) setState(() {});
  }

  List<ActiveTrade> _getFilteredTrades() {
    // Prefer all-time permanent ledger; fallback to today's tradeHistory if ledger is initializing
    final sourceList = TradeSlotManager.allTradeLedger.isNotEmpty
        ? TradeSlotManager.allTradeLedger
        : TradeSlotManager.tradeHistory;

    final now = DateTime.now();

    return sourceList.where((t) {
      // 1. Filter by Mode (Paper vs Live)
      if (_selectedModeFilter == LedgerModeFilter.paper && !t.isSimulation) return false;
      if (_selectedModeFilter == LedgerModeFilter.live && t.isSimulation) return false;

      // 2. Filter by Timeframe
      if (_selectedTimeFrame == LedgerTimeFrame.allTime) return true;

      DateTime? tradeDate;
      try {
        final raw = t.timestamp.replaceAll(' ', 'T');
        tradeDate = DateTime.tryParse(raw);
      } catch (_) {}

      if (tradeDate == null) return true; // Keep if unparseable

      switch (_selectedTimeFrame) {
        case LedgerTimeFrame.today:
          return tradeDate.year == now.year &&
              tradeDate.month == now.month &&
              tradeDate.day == now.day;
        case LedgerTimeFrame.thisWeek:
          final diffDays = now.difference(tradeDate).inDays;
          return diffDays >= 0 && diffDays <= 7;
        case LedgerTimeFrame.thisMonth:
          return tradeDate.year == now.year && tradeDate.month == now.month;
        case LedgerTimeFrame.thisYear:
          return tradeDate.year == now.year;
        case LedgerTimeFrame.allTime:
          return true;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filteredTrades = _getFilteredTrades();
    final TradeStats stats = AnalyticsService.compute(filteredTrades);

    // The forward-test verdict must mirror the engine live-trading gate, which
    // always evaluates the permanent ledger — never the timeframe/mode-filtered
    // view shown by this card.
    final TradeStats ledgerStats =
        AnalyticsService.compute(TradeSlotManager.allTradeLedger);
    final int paperTradeCount =
        TradeSlotManager.allTradeLedger.where((t) => t.isSimulation).length;
    final bool forwardTestPass = AnalyticsService.passesForwardTestGate(
      ledgerStats,
      TradeSlotManager.config.enhancements,
      paperTradeCount: paperTradeCount,
    );

    // Calculate aggregated metrics
    double netPnl = 0.0;
    double grossPnl = 0.0;
    double totalCharges = 0.0;
    int winCount = 0;

    // Paper vs Live breakdowns
    double paperNet = 0.0;
    double paperCharges = 0.0;
    int paperWins = 0;
    int paperTotal = 0;

    double liveNet = 0.0;
    double liveCharges = 0.0;
    int liveWins = 0;
    int liveTotal = 0;

    for (final t in filteredTrades) {
      netPnl += t.realizedPnl;
      grossPnl += t.grossPnl;
      totalCharges += t.estimatedCharges;
      if (t.realizedPnl > 0) winCount++;

      if (t.isSimulation) {
        paperNet += t.realizedPnl;
        paperCharges += t.estimatedCharges;
        paperTotal++;
        if (t.realizedPnl > 0) paperWins++;
      } else {
        liveNet += t.realizedPnl;
        liveCharges += t.estimatedCharges;
        liveTotal++;
        if (t.realizedPnl > 0) liveWins++;
      }
    }

    final totalTrades = filteredTrades.length;
    final double winRate = totalTrades > 0 ? (winCount / totalTrades) * 100 : 0.0;
    final double paperWinRate = paperTotal > 0 ? (paperWins / paperTotal) * 100 : 0.0;
    final double liveWinRate = liveTotal > 0 ? (liveWins / liveTotal) * 100 : 0.0;

    final isProfitable = netPnl >= 0;

    return ListView(
      shrinkWrap: widget.isModal,
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: widget.isModal ? 12 : 12,
      ),
      children: [
        // Title Bar
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.account_balance_wallet_outlined, color: AppTheme.primaryNeon, size: 20),
                SizedBox(width: 8),
                Text(
                  'MASTER TRADING LEDGER',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: () => _exportTaxPnlCsv(context, filteredTrades),
                  icon: const Icon(Icons.download, size: 15, color: AppTheme.secondaryCyber),
                  label: const Text('Export Tax CSV', style: TextStyle(fontSize: 11, color: AppTheme.secondaryCyber, fontWeight: FontWeight.bold)),
                ),
                TextButton.icon(
                  onPressed: () => _confirmReset(context),
                  icon: const Icon(Icons.restart_alt, size: 15, color: AppTheme.dangerCoral),
                  label: const Text('Reset Today', style: TextStyle(fontSize: 11, color: AppTheme.dangerCoral, fontWeight: FontWeight.bold)),
                ),
                if (widget.isModal)
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Time Horizon Filter Selector (Day, Week, Month, Year, All)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildTimeChip('Today', LedgerTimeFrame.today),
              _buildTimeChip('This Week', LedgerTimeFrame.thisWeek),
              _buildTimeChip('This Month', LedgerTimeFrame.thisMonth),
              _buildTimeChip('This Year', LedgerTimeFrame.thisYear),
              _buildTimeChip('All Time', LedgerTimeFrame.allTime),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Mode Filter (All, Paper, Live)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildModePill('All Trades (${filteredTrades.length})', LedgerModeFilter.all),
              const SizedBox(width: 6),
              _buildModePill('Paper ($paperTotal)', LedgerModeFilter.paper, AppTheme.warningGold),
              const SizedBox(width: 6),
              _buildModePill('Live ($liveTotal)', LedgerModeFilter.live, AppTheme.primaryNeon),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Hero Combined P&L Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppTheme.surface,
                (isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.12),
              ],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isProfitable
                  ? AppTheme.primaryNeon.withValues(alpha: 0.5)
                  : AppTheme.dangerCoral.withValues(alpha: 0.5),
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'TOTAL NET TAKE-HOME ($_timeFrameLabel)',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Win Rate: ${winRate.toStringAsFixed(0)}% ($winCount/$totalTrades)',
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white70),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${isProfitable ? '+' : ''}₹${_currencyFormat.format(netPnl)}',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          color: isProfitable ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Gross: ${grossPnl >= 0 ? '+' : ''}₹${_currencyFormat.format(grossPnl)}',
                      style: const TextStyle(fontSize: 12, color: Colors.white70, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Total Brokerage & Statutory Taxes: -₹${_currencyFormat.format(totalCharges)}',
                style: const TextStyle(fontSize: 11, color: AppTheme.warningGold, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),
        _buildPerformanceEdgeCard(stats, forwardTestPass, paperTradeCount),
        const SizedBox(height: 12),

        // Paper vs Live Performance Split Cards
        Row(
          children: [
            // Paper Trading Ledger Card
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.warningGold.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.science_outlined, size: 14, color: AppTheme.warningGold),
                        SizedBox(width: 4),
                        Text(
                          'PAPER TRADING',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppTheme.warningGold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${paperNet >= 0 ? '+' : ''}₹${_currencyFormat.format(paperNet)}',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: paperNet >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$paperTotal trades • ${paperWinRate.toStringAsFixed(0)}% win',
                      style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                    ),
                    Text(
                      'Taxes: -₹${_currencyFormat.format(paperCharges)}',
                      style: const TextStyle(fontSize: 9.5, color: AppTheme.warningGold),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),

            // Live Angel One Ledger Card
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.bolt, size: 14, color: AppTheme.primaryNeon),
                        SizedBox(width: 4),
                        Text(
                          'LIVE ANGEL ONE',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppTheme.primaryNeon),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${liveNet >= 0 ? '+' : ''}₹${_currencyFormat.format(liveNet)}',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: liveNet >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$liveTotal trades • ${liveWinRate.toStringAsFixed(0)}% win',
                      style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                    ),
                    Text(
                      'Taxes: -₹${_currencyFormat.format(liveCharges)}',
                      style: const TextStyle(fontSize: 9.5, color: AppTheme.warningGold),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // Interactive Monthly Calendar P&L Heatmap & AI Performance Debrief
        CalendarHeatmapWidget(
          allTrades: TradeSlotManager.allTradeLedger,
        ),

        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'EXECUTED TRADE LEDGER (${filteredTrades.length})',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
                letterSpacing: 0.6,
              ),
            ),
            Text(
              _timeFrameLabel,
              style: const TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (filteredTrades.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.surfaceBorder),
            ),
            child: Column(
              children: [
                const Icon(Icons.history_toggle_off, color: AppTheme.textMuted, size: 38),
                const SizedBox(height: 10),
                Text(
                  'No trades recorded for $_timeFrameLabel',
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Autopilot and Live execution orders record all P&L, statutory taxes, and entry/exit levels here. Select "All Time" to view past sessions.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11.5),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else
          ...filteredTrades.map((t) => _buildTradeItem(t)),

        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildTimeChip(String label, LedgerTimeFrame frame) {
    final isSel = _selectedTimeFrame == frame;
    return GestureDetector(
      onTap: () => setState(() => _selectedTimeFrame = frame),
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: isSel ? AppTheme.primaryNeon : AppTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSel ? AppTheme.primaryNeon : AppTheme.surfaceBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSel ? FontWeight.bold : FontWeight.w600,
            color: isSel ? Colors.black : Colors.white70,
          ),
        ),
      ),
    );
  }

  Widget _buildModePill(String label, LedgerModeFilter filter, [Color? activeColor]) {
    final isSel = _selectedModeFilter == filter;
    final color = activeColor ?? AppTheme.secondaryCyber;
    return GestureDetector(
      onTap: () => setState(() => _selectedModeFilter = filter),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSel ? color.withValues(alpha: 0.18) : AppTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isSel ? color : AppTheme.surfaceBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.bold,
            color: isSel ? color : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  /// Compact expectancy / drawdown / MFE-capture edge summary for the filtered
  /// ledger window, plus the forward-test (paper-record) live-trading verdict.
  Widget _buildPerformanceEdgeCard(
    TradeStats stats,
    bool forwardTestPass,
    int paperTradeCount,
  ) {
    final int minPaperTradesForLive =
        TradeSlotManager.config.enhancements.minPaperTradesForLive;
    final String forwardTestLabel = forwardTestPass
        ? 'PASS'
        : 'BUILDING $paperTradeCount/$minPaperTradesForLive';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppTheme.secondaryCyber.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.insights_outlined,
                size: 16,
                color: AppTheme.secondaryCyber,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'PERFORMANCE EDGE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: Colors.white,
                  ),
                ),
              ),
              Text(
                '${stats.totalTrades} CLOSED',
                style: const TextStyle(
                  fontSize: 9.5,
                  color: AppTheme.textMuted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (stats.isEmpty)
            const Text(
              'No closed trades in this timeframe',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          if (stats.totalTrades > 0) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _buildEdgeChip(
                  'EXPECTANCY',
                  '${stats.expectancyR >= 0 ? '+' : ''}${stats.expectancyR.toStringAsFixed(2)}R',
                  stats.expectancyR >= 0
                      ? AppTheme.primaryNeon
                      : AppTheme.dangerCoral,
                ),
                _buildEdgeChip(
                  'PROFIT FACTOR',
                  stats.profitFactor.toStringAsFixed(2),
                  stats.profitFactor >= 1.0
                      ? AppTheme.primaryNeon
                      : AppTheme.warningGold,
                ),
                _buildEdgeChip(
                  'WIN RATE',
                  '${stats.winRatePct.toStringAsFixed(0)}%',
                  AppTheme.secondaryCyber,
                ),
                _buildEdgeChip(
                  'AVG WIN / LOSS R',
                  '${stats.avgWinR.toStringAsFixed(1)} / ${stats.avgLossR.toStringAsFixed(1)}',
                  stats.avgWinR >= stats.avgLossR.abs()
                      ? AppTheme.primaryNeon
                      : AppTheme.warningGold,
                ),
                _buildEdgeChip(
                  'MAX DRAWDOWN',
                  '₹${_currencyFormat.format(stats.maxDrawdownInr)} / ${stats.maxDrawdownR.toStringAsFixed(1)}R',
                  AppTheme.dangerCoral,
                ),
                _buildEdgeChip(
                  'COST RATIO',
                  '${(stats.costRatio * 100).toStringAsFixed(1)}%',
                  AppTheme.warningGold,
                ),
                _buildEdgeChip(
                  'MFE CAPTURE',
                  '${(stats.mfeCapturePct * 100).toStringAsFixed(0)}%',
                  AppTheme.purpleGlow,
                ),
                _buildEdgeChip(
                  'LONGEST LOSS STREAK',
                  stats.longestLossStreak.toString(),
                  AppTheme.textSecondary,
                ),
                _buildEdgeChip(
                  'FORWARD TEST (ALL-TIME)',
                  forwardTestLabel,
                  forwardTestPass
                      ? AppTheme.primaryNeon
                      : AppTheme.warningGold,
                ),
              ],
            ),
            if (stats.totalTrades < 20) ...[
              const SizedBox(height: 8),
              const Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 12,
                    color: AppTheme.warningGold,
                  ),
                  SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Sample too small for statistical confidence',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: AppTheme.warningGold,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildEdgeChip(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 150),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 8,
                color: AppTheme.textMuted,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTradeItem(ActiveTrade t) {
    final isWin = t.realizedPnl >= 0;

    // Parse timestamp to human friendly IST date & time
    String displayDate = t.timestamp;
    try {
      final parsed = DateTime.tryParse(t.timestamp.replaceAll(' ', 'T'));
      if (parsed != null) {
        displayDate = DateFormat('EEE, dd MMM yyyy • HH:mm:ss').format(parsed);
      }
    } catch (_) {}

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isWin
              ? AppTheme.primaryNeon.withValues(alpha: 0.35)
              : AppTheme.dangerCoral.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: Symbol, Paper/Live, Segment, Net P&L
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    t.tradingSymbol,
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5, color: Colors.white),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: (t.isSimulation ? AppTheme.warningGold : AppTheme.primaryNeon).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      t.isSimulation ? 'PAPER' : 'LIVE',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: t.isSimulation ? AppTheme.warningGold : AppTheme.primaryNeon,
                      ),
                    ),
                  ),
                  if (t.isOptionTrade) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.purpleGlow.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Text(
                        'NFO',
                        style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.purpleGlow),
                      ),
                    ),
                  ],
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${isWin ? '+' : ''}₹${_currencyFormat.format(t.realizedPnl)}',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    '${isWin ? '+' : ''}${t.floatingPnlPercent.toStringAsFixed(1)}% Net',
                    style: TextStyle(
                      fontSize: 10,
                      color: isWin ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Price Journey
          Row(
            children: [
              Text(
                '${t.quantity} qty  •  Entry: ₹${t.entryPrice.toStringAsFixed(2)} ➔ Exit: ₹${t.currentPrice.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ],
          ),
          if (t.isOptionTrade && t.entrySpot > 0)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Underlying Index Spot: ₹${t.entrySpot.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 10, color: AppTheme.textMuted),
              ),
            ),
          const SizedBox(height: 4),

          // Date & Breakdown Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                displayDate,
                style: const TextStyle(fontSize: 9.5, color: AppTheme.textMuted),
              ),
              Text(
                'Gross: ₹${t.grossPnl.toStringAsFixed(1)}  |  Taxes: -₹${t.estimatedCharges.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 10, color: AppTheme.warningGold, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String get _timeFrameLabel {
    switch (_selectedTimeFrame) {
      case LedgerTimeFrame.today:
        return 'Today';
      case LedgerTimeFrame.thisWeek:
        return 'This Week';
      case LedgerTimeFrame.thisMonth:
        return 'This Month';
      case LedgerTimeFrame.thisYear:
        return 'This Year';
      case LedgerTimeFrame.allTime:
        return 'All Time';
    }
  }

  void _confirmReset(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.restart_alt, color: AppTheme.dangerCoral),
            SizedBox(width: 8),
            Text('Reset Today\'s Session?', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: const Text(
          'This resets today\'s counters, active paper trades, and daily P&L back to ₹0.00 so you can start fresh. Past historical days remain intact.',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await TradeSlotManager.resetDailySession();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Today\'s session & paper trades reset to ₹0.00!'),
                    backgroundColor: AppTheme.primaryNeon,
                    duration: Duration(seconds: 2),
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerCoral, foregroundColor: Colors.white),
            child: const Text('Reset Today'),
          ),
        ],
      ),
    );
  }

  void _exportTaxPnlCsv(BuildContext context, List<ActiveTrade> trades) {
    if (trades.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No trades in the current filtered view to export.'),
          backgroundColor: AppTheme.warningGold,
        ),
      );
      return;
    }

    final buffer = StringBuffer();
    buffer.writeln(
      'Trade ID,Timestamp,Symbol,Exchange,Segment,Type,Quantity,Entry Price (INR),Exit Price (INR),Gross PnL (INR),Brokerage & Charges (INR),Net PnL (INR),Mode,Status,Exit Reason',
    );

    for (final t in trades) {
      final entry = t.entryPrice.toStringAsFixed(2);
      final exit = t.currentPrice > 0 ? t.currentPrice.toStringAsFixed(2) : t.entryPrice.toStringAsFixed(2);
      final gross = t.grossPnl.toStringAsFixed(2);
      final charges = t.estimatedCharges.toStringAsFixed(2);
      final net = t.realizedPnl.toStringAsFixed(2);
      final mode = t.isSimulation ? 'PAPER' : 'LIVE';
      final segment = t.isOptionTrade ? 'NFO OPTIONS' : 'NSE MIS EQUITIES';
      final status = t.isActive ? 'OPEN' : t.status;
      final reason = t.status;

      buffer.writeln(
        '${t.uniqueOrderId},"${t.timestamp}","${t.tradingSymbol}",${t.isOptionTrade ? "NFO" : "NSE"},$segment,BUY,${t.quantity},$entry,$exit,$gross,$charges,$net,$mode,$status,"$reason"',
      );
    }

    final csvContent = buffer.toString();
    Clipboard.setData(ClipboardData(text: csvContent));

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppTheme.secondaryCyber, width: 1.2),
        ),
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: AppTheme.secondaryCyber, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Tax P&L CSV Exported! ${trades.length} trades copied to clipboard (ready for Excel/ITR).',
                style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }
}

class AnalyticsSheet extends StatelessWidget {
  const AnalyticsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: JournalLedgerView(isModal: true),
    );
  }
}
