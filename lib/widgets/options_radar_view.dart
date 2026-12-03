import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/option_candidate.dart';
import '../services/option_chain_service.dart';
import '../services/trade_slot_manager.dart';
import '../theme/app_theme.dart';
import 'open_interest_heatmap_widget.dart';

/// Modular NFO Index Options UI Section (NIFTY 50 & BANK NIFTY)
/// Includes Multi-Index toggle, ITM/ATM/OTM strike selector, PCR sentiment,
/// 5-Strike Option Chain Ladder, and Real-Time Greeks Ticket.
class OptionsRadarView extends StatelessWidget {
  final NiftyOptionCandidate? candidate;
  final OptionIndex selectedIndex;
  final OptionMoneyness selectedMoneyness;
  final bool isCallSelected;
  final bool isChainExpanded;
  final double rewardRisk;
  final ValueChanged<OptionIndex> onSelectIndex;
  final ValueChanged<OptionMoneyness> onSelectMoneyness;
  final ValueChanged<bool> onSelectCallPut;
  final VoidCallback onToggleChain;
  final Widget rewardRiskSelector;
  final ValueChanged<OptionContract> onCopyTicket;

  const OptionsRadarView({
    super.key,
    required this.candidate,
    required this.selectedIndex,
    required this.selectedMoneyness,
    required this.isCallSelected,
    required this.isChainExpanded,
    required this.rewardRisk,
    required this.onSelectIndex,
    required this.onSelectMoneyness,
    required this.onSelectCallPut,
    required this.onToggleChain,
    required this.rewardRiskSelector,
    required this.onCopyTicket,
  });

  @override
  Widget build(BuildContext context) {
    final opt = candidate;
    if (opt == null) {
      return Container(
        padding: const EdgeInsets.all(36),
        alignment: Alignment.center,
        child: const Column(
          children: [
            CircularProgressIndicator(color: AppTheme.purpleGlow),
            SizedBox(height: 12),
            Text(
              'Loading Live Index Spot & Option Chain...',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }

    final activeContract = isCallSelected ? opt.ceContract : opt.peContract;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildIndexAndMoneynessSelectors(),
        const SizedBox(height: 12),
        _buildSpotHeroCard(opt),
        const SizedBox(height: 12),
        OpenInterestHeatmapWidget(
          currentNiftySpot: selectedIndex == OptionIndex.nifty50 ? opt.spotPrice : 25820.0,
          currentBankNiftySpot: selectedIndex == OptionIndex.bankNifty ? opt.spotPrice : 53450.0,
        ),
        const SizedBox(height: 12),
        _buildOptionTypeSelector(opt),
        const SizedBox(height: 12),
        _buildChainLadderCard(opt),
        const SizedBox(height: 12),
        if (TradeSlotManager.config.enableOptionSpreads) ...[
          _buildSpreadBuilderCard(context, opt),
          const SizedBox(height: 12),
        ],
        rewardRiskSelector,
        const SizedBox(height: 12),
        _buildExecutionTicketCard(context, opt, activeContract),
      ],
    );
  }

  Widget _buildIndexAndMoneynessSelectors() {
    final showNifty = TradeSlotManager.config.enableNiftyOptions;
    final showBankNifty = TradeSlotManager.config.enableBankNiftyOptions;

    return Column(
      children: [
        if (showNifty && showBankNifty)
          Row(
            children: [
              _indexPill(
                label: 'NIFTY 50 (${OptionChainService.lotSizeFor(OptionIndex.nifty50)} Qty)',
                icon: Icons.trending_up,
                selected: selectedIndex == OptionIndex.nifty50,
                onTap: () => onSelectIndex(OptionIndex.nifty50),
              ),
              const SizedBox(width: 8),
              _indexPill(
                label: 'BANK NIFTY (30 Qty)',
                icon: Icons.account_balance,
                selected: selectedIndex == OptionIndex.bankNifty,
                onTap: () => onSelectIndex(OptionIndex.bankNifty),
              ),
            ],
          )
        else if (showNifty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.purpleGlow.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.purpleGlow.withValues(alpha: 0.4)),
            ),
            alignment: Alignment.center,
            child: Text(
              'NIFTY 50 OPTIONS (${OptionChainService.lotSizeFor(OptionIndex.nifty50)} QTY / LOT)',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.purpleGlow),
            ),
          )
        else if (showBankNifty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.purpleGlow.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.purpleGlow.withValues(alpha: 0.4)),
            ),
            alignment: Alignment.center,
            child: const Text(
              'BANK NIFTY OPTIONS (30 QTY / LOT)',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.purpleGlow),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Text(
              'STRIKE:',
              style: TextStyle(fontSize: 10, color: AppTheme.textMuted, fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: OptionMoneyness.values.map((m) {
                    final isSel = selectedMoneyness == m;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () => onSelectMoneyness(m),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: isSel ? AppTheme.purpleGlow.withValues(alpha: 0.2) : AppTheme.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSel ? AppTheme.purpleGlow : AppTheme.surfaceBorder,
                            ),
                          ),
                          child: Text(
                            m.label,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                              color: isSel ? AppTheme.purpleGlow : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _indexPill({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? AppTheme.purpleGlow.withValues(alpha: 0.18) : AppTheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? AppTheme.purpleGlow : AppTheme.surfaceBorder),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: selected ? AppTheme.purpleGlow : AppTheme.textSecondary),
              const SizedBox(width: 5),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppTheme.purpleGlow : AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpotHeroCard(NiftyOptionCandidate opt) {
    final isBullish = opt.direction == BreakoutDirection.bullishCall;
    final isBearish = opt.direction == BreakoutDirection.bearishPut;
    final bannerColor = isBullish
        ? AppTheme.primaryNeon
        : (isBearish ? AppTheme.dangerCoral : AppTheme.secondaryCyber);

    final double rangeSpan = opt.openingRangeHigh - opt.openingRangeLow;
    double progress = 0.5;
    if (rangeSpan > 0) {
      progress = ((opt.spotPrice - opt.openingRangeLow) / rangeSpan).clamp(0.0, 1.0);
    }

    final pcrColor = opt.pcr >= 1.15
        ? AppTheme.primaryNeon
        : (opt.pcr <= 0.85 ? AppTheme.dangerCoral : AppTheme.secondaryCyber);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: bannerColor.withValues(alpha: 0.45), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: bannerColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.analytics, color: bannerColor, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${opt.index.displayName} INDEX',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 0.4),
                      ),
                      const Text(
                        '15m Opening Range (09:15 - 09:30 IST)',
                        style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.purpleGlow.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.purpleGlow.withValues(alpha: 0.4)),
                ),
                child: Text(
                  'EXP: ${opt.selectedContract.expiryString}',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.purpleGlow,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '₹${opt.spotPrice.toStringAsFixed(1)}',
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (opt.spotChangePct >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral)
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${opt.spotChangePct >= 0 ? '+' : ''}${opt.spotChangePct.toStringAsFixed(2)}%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: opt.spotChangePct >= 0 ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: bannerColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: bannerColor.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Icon(
                  isBullish ? Icons.trending_up : (isBearish ? Icons.trending_down : Icons.waves),
                  size: 15,
                  color: bannerColor,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    opt.reason,
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: bannerColor),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: pcrColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: pcrColor.withValues(alpha: 0.28)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      opt.pcr >= 1.15 ? Icons.speed : (opt.pcr <= 0.85 ? Icons.warning_amber : Icons.balance),
                      size: 13,
                      color: pcrColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'PCR ${opt.pcr.toStringAsFixed(2)}',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: pcrColor),
                    ),
                  ],
                ),
                Text(
                  opt.pcrSentiment,
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Colors.white70),
                ),
                if (opt.isExpiryDay)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: AppTheme.dangerCoral,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      '0-DTE',
                      style: TextStyle(fontSize: 8.5, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'OR Low: ₹${opt.openingRangeLow.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 10, color: AppTheme.dangerCoral, fontWeight: FontWeight.bold),
              ),
              Text(
                'Mid: ₹${opt.orMid.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 10, color: AppTheme.textMuted),
              ),
              Text(
                'OR High: ₹${opt.openingRangeHigh.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 10, color: AppTheme.primaryNeon, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: AppTheme.background,
              valueColor: AlwaysStoppedAnimation<Color>(bannerColor),
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOptionTypeSelector(NiftyOptionCandidate opt) {
    return Row(
      children: [
        _cePeCard(
          title: '${opt.ceContract.strike} CE (CALL)',
          triggerLabel: 'Breakout > ₹${opt.openingRangeHigh.toStringAsFixed(1)}',
          premium: opt.ceContract.estimatedPremium,
          isSelected: isCallSelected,
          isArmed: opt.direction == BreakoutDirection.bullishCall,
          accentColor: AppTheme.primaryNeon,
          onTap: () => onSelectCallPut(true),
        ),
        const SizedBox(width: 10),
        _cePeCard(
          title: '${opt.peContract.strike} PE (PUT)',
          triggerLabel: 'Breakdown < ₹${opt.openingRangeLow.toStringAsFixed(1)}',
          premium: opt.peContract.estimatedPremium,
          isSelected: !isCallSelected,
          isArmed: opt.direction == BreakoutDirection.bearishPut,
          accentColor: AppTheme.dangerCoral,
          onTap: () => onSelectCallPut(false),
        ),
      ],
    );
  }

  Widget _cePeCard({
    required String title,
    required String triggerLabel,
    required double premium,
    required bool isSelected,
    required bool isArmed,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: isSelected ? accentColor.withValues(alpha: 0.16) : AppTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? accentColor : AppTheme.surfaceBorder,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: isSelected ? accentColor : Colors.white,
                    ),
                  ),
                  if (isArmed)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(color: accentColor, borderRadius: BorderRadius.circular(4)),
                      child: const Text('ARMED', style: TextStyle(fontSize: 8.5, color: Colors.black, fontWeight: FontWeight.bold)),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(triggerLabel, style: const TextStyle(fontSize: 9.5, color: AppTheme.textSecondary)),
              const SizedBox(height: 4),
              Text(
                'Est: ₹${premium.toStringAsFixed(1)}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: isSelected ? accentColor : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChainLadderCard(NiftyOptionCandidate opt) {
    if (opt.chainLadder.isEmpty) return const SizedBox.shrink();

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.surfaceBorder),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onToggleChain,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.table_chart, size: 15, color: AppTheme.purpleGlow),
                      const SizedBox(width: 8),
                      Text(
                        '5-Strike Option Chain (${opt.index.displayName})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text(
                        isChainExpanded ? 'Hide' : 'View',
                        style: const TextStyle(fontSize: 11, color: AppTheme.purpleGlow, fontWeight: FontWeight.bold),
                      ),
                      Icon(
                        isChainExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                        size: 18,
                        color: AppTheme.purpleGlow,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (isChainExpanded) ...[
            const Divider(height: 1),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: Colors.black26,
              child: const Row(
                children: [
                  Expanded(flex: 2, child: Text('CALL', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: AppTheme.primaryNeon))),
                  Expanded(flex: 1, child: Text('Δ', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, color: AppTheme.textMuted))),
                  Expanded(flex: 2, child: Text('STRIKE', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Colors.white70))),
                  Expanded(flex: 1, child: Text('Δ', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, color: AppTheme.textMuted))),
                  Expanded(flex: 2, child: Text('PUT', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: AppTheme.dangerCoral))),
                ],
              ),
            ),
            ...opt.chainLadder.map((row) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: row.isAtm ? AppTheme.purpleGlow.withValues(alpha: 0.12) : Colors.transparent,
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: Text(
                        '₹${row.cePremium.toStringAsFixed(1)}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: row.isAtm ? FontWeight.bold : FontWeight.w500,
                          color: AppTheme.primaryNeon,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 1,
                      child: Text(
                        '${row.ceDelta >= 0 ? '+' : ''}${row.ceDelta.toStringAsFixed(2)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 9.5, color: AppTheme.textMuted),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        decoration: row.isAtm
                            ? BoxDecoration(color: AppTheme.purpleGlow.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(5))
                            : null,
                        child: Text(
                          '${row.strike}${row.isAtm ? ' ★' : ''}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: row.isAtm ? AppTheme.purpleGlow : Colors.white,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 1,
                      child: Text(
                        row.peDelta.toStringAsFixed(2),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 9.5, color: AppTheme.textMuted),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        '₹${row.pePremium.toStringAsFixed(1)}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: row.isAtm ? FontWeight.bold : FontWeight.w500,
                          color: AppTheme.dangerCoral,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  Widget _buildExecutionTicketCard(
    BuildContext context,
    NiftyOptionCandidate opt,
    OptionContract contract,
  ) {
    const double estBrokerageCharges = 70.0;
    final double netProfit = contract.targetProfit - estBrokerageCharges;
    final double frictionPct = contract.targetProfit > 0
        ? (estBrokerageCharges / contract.targetProfit) * 100.0
        : 0.0;
    final bool isLive = TradeSlotManager.config.isLiveTrading;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.purpleGlow.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contract.tradingSymbol,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: Colors.white),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '1 Lot = ${contract.lotSize} Qty  •  NFO Intraday',
                      style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (isLive ? AppTheme.primaryNeon : AppTheme.purpleGlow).withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isLive ? 'LIVE BROKER' : 'PAPER READY',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    color: isLive ? AppTheme.primaryNeon : AppTheme.purpleGlow,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _metricTile('ENTRY PREMIUM', '₹${contract.entryPrice.toStringAsFixed(2)}', null, Colors.white)),
              const SizedBox(width: 8),
              Expanded(
                child: _metricTile(
                  'STOP-LOSS (-${contract.stopLossPoints.toStringAsFixed(0)} pts)',
                  '₹${contract.stopLossPrice.toStringAsFixed(2)}',
                  'Max Risk: -₹${contract.maxRisk.toStringAsFixed(0)}',
                  AppTheme.dangerCoral,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _metricTile(
                  'TARGET (${rewardRisk}R / +${contract.targetPoints.toStringAsFixed(0)} pts)',
                  '₹${contract.targetPrice.toStringAsFixed(2)}',
                  'Gross: +₹${contract.targetProfit.toStringAsFixed(0)}',
                  AppTheme.primaryNeon,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metricTile(
                  'CAPITAL REQUIRED',
                  '₹${contract.totalMarginRequired.toStringAsFixed(0)}',
                  '1 Lot Option Value',
                  AppTheme.secondaryCyber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.surfaceBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _greekItem('DELTA (Δ)', contract.greeks.deltaString, AppTheme.primaryNeon),
                _greekItem('THETA (Θ)', contract.greeks.thetaString, AppTheme.dangerCoral),
                _greekItem('GAMMA (Γ)', contract.greeks.gammaString, AppTheme.secondaryCyber),
                _greekItem('IV', contract.greeks.ivString, AppTheme.warningGold),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Flat ₹40 Brok + STT + GST (~${frictionPct.toStringAsFixed(1)}%)',
                  style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                ),
                Text(
                  'Net: +₹${netProfit.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.primaryNeon),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isLive
                  ? AppTheme.primaryNeon.withValues(alpha: 0.12)
                  : AppTheme.purpleGlow.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isLive ? AppTheme.primaryNeon : AppTheme.purpleGlow,
                width: 1.0,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isLive ? Icons.bolt : Icons.smart_toy_outlined,
                  color: isLive ? AppTheme.primaryNeon : AppTheme.purpleGlow,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isLive ? 'LIVE AUTONOMOUS RADAR ARMED' : 'PAPER AUTOPILOT ACTIVE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: isLive ? AppTheme.primaryNeon : AppTheme.purpleGlow,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        opt.isTriggered
                            ? '⚡ Spot breakout confirmed! Auto-executing 1 lot ${contract.tradingSymbol} on free slot.'
                            : 'Zero manual intervention. Auto-enters ${contract.optionType} on 15m spot ceiling confirmation.',
                        style: const TextStyle(fontSize: 10, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => onCopyTicket(contract),
                  icon: const Icon(Icons.copy, size: 18, color: Colors.white70),
                  tooltip: 'Copy contract symbol',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricTile(String label, String value, String? sub, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.surfaceBorder.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 9.5, color: AppTheme.textSecondary)),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(fontSize: 9, color: color.withValues(alpha: 0.85))),
          ],
        ],
      ),
    );
  }

  Widget _greekItem(String label, String value, Color color) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 8.5, color: AppTheme.textMuted)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildSpreadBuilderCard(BuildContext context, NiftyOptionCandidate opt) {
    final int step = selectedIndex == OptionIndex.nifty50 ? 50 : 100;
    final int lotSize = OptionChainService.lotSizeFor(selectedIndex);
    final int atmStrike = opt.atmStrike;
    final int hedgeStrike = isCallSelected ? (atmStrike + step) : (atmStrike - step);

    // Look up or estimate hedge premium
    double buyPremium = isCallSelected ? opt.ceContract.estimatedPremium : opt.peContract.estimatedPremium;
    double sellPremium = buyPremium * 0.58; // Realistic OTM hedge delta decay
    if (opt.chainLadder.isNotEmpty) {
      final hedgeRow = opt.chainLadder.firstWhere(
        (r) => r.strike == hedgeStrike,
        orElse: () => opt.chainLadder.first,
      );
      if (hedgeRow.strike == hedgeStrike) {
        sellPremium = isCallSelected ? hedgeRow.cePremium : hedgeRow.pePremium;
      }
    }

    final double netDebit = (buyPremium - sellPremium).clamp(1.0, buyPremium);
    final double maxLoss = netDebit * lotSize;
    final double maxProfit = ((step - netDebit) * lotSize).clamp(0.0, step * lotSize.toDouble());

    // Phase-3 spread structure gate: minimum width + max debit as % of width.
    final enhancements = TradeSlotManager.config.enhancements;
    final SpreadValidation spreadCheck = OptionChainService.validateVerticalSpread(
      spec: OptionSpreadSpec(
        longStrike: atmStrike,
        shortStrike: hedgeStrike,
        isCall: isCallSelected,
        longPremium: buyPremium,
        shortPremium: sellPremium,
      ),
      index: selectedIndex,
      spreadMaxDebitPctOfWidth: enhancements.spreadMaxDebitPctOfWidth,
      minWidthPoints: selectedIndex == OptionIndex.nifty50
          ? enhancements.spreadMinWidthPointsNifty
          : enhancements.spreadMinWidthPointsBankNifty,
    );

    final String spreadName = isCallSelected ? 'BULL CALL VERTICAL SPREAD' : 'BEAR PUT VERTICAL SPREAD';
    final String buyType = isCallSelected ? 'CE' : 'PE';
    final String sellType = isCallSelected ? 'CE' : 'PE';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.purpleGlow.withValues(alpha: 0.55), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.shield_outlined, color: AppTheme.purpleGlow, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    spreadName,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.3),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.primaryNeon.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '~65% MARGIN CUT',
                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: AppTheme.primaryNeon),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.surfaceBorder),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Leg 1: BUY $atmStrike $buyType', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
                    Text('Premium: ₹${buyPremium.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, color: AppTheme.primaryNeon, fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Leg 2: SELL $hedgeStrike $sellType (Hedge)', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary)),
                    Text('Premium: ₹${sellPremium.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, color: AppTheme.warningGold, fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _metricTile('NET DEBIT', '₹${netDebit.toStringAsFixed(2)}', '/share', AppTheme.secondaryCyber),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metricTile('HEDGED MAX RISK', '-₹${maxLoss.toStringAsFixed(0)}', 'Capped Loss', AppTheme.dangerCoral),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metricTile('MAX PROFIT', '+₹${maxProfit.toStringAsFixed(0)}', 'Defined Gain', AppTheme.primaryNeon),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (spreadCheck.valid)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_outlined,
                    size: 12,
                    color: AppTheme.secondaryCyber,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Structure OK • debit ${spreadCheck.debitPctOfWidth.toStringAsFixed(1)}% of ${spreadCheck.width.toStringAsFixed(0)}-pt width',
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: AppTheme.secondaryCyber,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                spreadCheck.violations.join(' • '),
                style: const TextStyle(
                  fontSize: 9.5,
                  color: AppTheme.dangerCoral,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.copy, size: 14, color: AppTheme.purpleGlow),
              label: const Text('COPY 2-LEG SPREAD TICKET', style: TextStyle(fontSize: 11, color: AppTheme.purpleGlow, fontWeight: FontWeight.bold)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppTheme.purpleGlow.withValues(alpha: 0.5)),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              onPressed: () {
                final ticket = '''
🛡️ ARTHORB -- 2-LEG HEDGED OPTION SPREAD
Type: $spreadName (${opt.index.name.toUpperCase()})
Leg 1 (Long): BUY $lotSize Qty $atmStrike $buyType @ ₹${buyPremium.toStringAsFixed(2)}
Leg 2 (Short): SELL $lotSize Qty $hedgeStrike $sellType @ ₹${sellPremium.toStringAsFixed(2)}
Net Debit: ₹${netDebit.toStringAsFixed(2)} (Total: ₹${maxLoss.toStringAsFixed(0)})
Max Risk: -₹${maxLoss.toStringAsFixed(0)} (Strictly Hedged)
Max Reward: +₹${maxProfit.toStringAsFixed(0)}
Margin Reduction: ~65% via SEBI Hedging Framework
''';
                Clipboard.setData(ClipboardData(text: ticket));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('2-Leg Hedged Option Spread ticket copied to clipboard!'),
                    backgroundColor: AppTheme.purpleGlow,
                    duration: Duration(seconds: 2),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
