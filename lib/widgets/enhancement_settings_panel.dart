import 'package:flutter/material.dart';

import '../models/enhancement_config.dart';
import '../theme/app_theme.dart';

/// Compact editor for the Phase 0–4 [EnhancementConfig] profit-enhancement gates.
///
/// Pure props widget: it never persists or reads platform state. Every edit is
/// reported through [onChanged] so the parent screen owns the single Save flow
/// (no per-keystroke auto-save). Numeric and text inputs commit on submit and
/// ignore unparsable/garbage input, keeping the engine config valid at all times.
///
/// The parent supplies the scroll view; this panel is a plain [Column] of four
/// dense sections (selectivity, risk, execution, options).
class EnhancementSettingsPanel extends StatefulWidget {
  final EnhancementConfig config;
  final ValueChanged<EnhancementConfig> onChanged;

  const EnhancementSettingsPanel({
    super.key,
    required this.config,
    required this.onChanged,
  });

  @override
  State<EnhancementSettingsPanel> createState() =>
      _EnhancementSettingsPanelState();
}

class _EnhancementSettingsPanelState extends State<EnhancementSettingsPanel> {
  /// One controller per numeric field, keyed by [EnhancementConfig] field name.
  late final Map<String, TextEditingController> _numbers;
  late final Map<String, TextEditingController> _texts;

  /// One focus node per field key so external config syncs never rewrite the
  /// field the user is actively editing.
  late final Map<String, FocusNode> _focusNodes;
  final Set<String> _focusedKeys = <String>{};

  /// Re-entrancy guard for programmatic controller writes: text applied from
  /// code must never be re-committed as if the user had typed it.
  bool _suppressTextCommit = false;

  /// Last config instance handed to [EnhancementSettingsPanel.onChanged].
  ///
  /// Lets [didUpdateWidget] distinguish our own edit round-trips (which must
  /// never rewrite controller text mid-typing) from genuine external config
  /// changes (which should refresh the fields).
  EnhancementConfig? _lastSubmitted;

  static const TextStyle _valueStyle = TextStyle(
    fontSize: 12,
    color: Colors.white,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle _stringValueStyle = TextStyle(
    fontSize: 11.5,
    color: Colors.white,
  );

  static const InputDecoration _fieldDecoration = InputDecoration(
    isDense: true,
    filled: true,
    fillColor: AppTheme.background,
    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 9),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(8)),
      borderSide: BorderSide(color: AppTheme.surfaceBorder),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(8)),
      borderSide: BorderSide(color: AppTheme.surfaceBorder),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(8)),
      borderSide: BorderSide(color: AppTheme.primaryNeon),
    ),
  );

  @override
  void initState() {
    super.initState();
    final EnhancementConfig cfg = widget.config;
    _numbers = <String, TextEditingController>{
      'breakoutVolumeMult': TextEditingController(
        text: _numText(cfg.breakoutVolumeMult),
      ),
      'minProjectedRvol': TextEditingController(
        text: _numText(cfg.minProjectedRvol),
      ),
      'orWidthMinAtrPct': TextEditingController(
        text: _numText(cfg.orWidthMinAtrPct),
      ),
      'orWidthMaxAtrPct': TextEditingController(
        text: _numText(cfg.orWidthMaxAtrPct),
      ),
      'maxAbsGapPct': TextEditingController(text: _numText(cfg.maxAbsGapPct)),
      'noLongGapDownPct': TextEditingController(
        text: _numText(cfg.noLongGapDownPct),
      ),
      'vwapSigmaMax': TextEditingController(text: _numText(cfg.vwapSigmaMax)),
      'cprNarrowPct': TextEditingController(text: _numText(cfg.cprNarrowPct)),
      'cprWidePct': TextEditingController(text: _numText(cfg.cprWidePct)),
      'vixMaxForLong': TextEditingController(text: _numText(cfg.vixMaxForLong)),
      'minTurnoverLakhs': TextEditingController(
        text: _numText(cfg.minTurnoverLakhs),
      ),
      'maxSpreadPct': TextEditingController(text: _numText(cfg.maxSpreadPct)),
      'minStockPrice': TextEditingController(text: _numText(cfg.minStockPrice)),
      'maxCostToRiskRatio': TextEditingController(
        text: _numText(cfg.maxCostToRiskRatio),
      ),
      'minStopPct': TextEditingController(text: _numText(cfg.minStopPct)),
      'minTargetToCostMult': TextEditingController(
        text: _numText(cfg.minTargetToCostMult),
      ),
      'riskPerTradePct': TextEditingController(
        text: _numText(cfg.riskPerTradePct),
      ),
      'minExpectancyR': TextEditingController(
        text: _numText(cfg.minExpectancyR),
      ),
      'minProfitFactor': TextEditingController(
        text: _numText(cfg.minProfitFactor),
      ),
      'maxDrawdownPct': TextEditingController(
        text: _numText(cfg.maxDrawdownPct),
      ),
      'kellyFraction': TextEditingController(text: _numText(cfg.kellyFraction)),
      'limitOffsetPct': TextEditingController(
        text: _numText(cfg.limitOffsetPct),
      ),
      'ivpMaxForLong': TextEditingController(text: _numText(cfg.ivpMaxForLong)),
      'optionMinPremium': TextEditingController(
        text: _numText(cfg.optionMinPremium),
      ),
      'optionDeltaMin': TextEditingController(
        text: _numText(cfg.optionDeltaMin),
      ),
      'optionDeltaMax': TextEditingController(
        text: _numText(cfg.optionDeltaMax),
      ),
      'spreadMaxDebitPctOfWidth': TextEditingController(
        text: _numText(cfg.spreadMaxDebitPctOfWidth),
      ),
      'minPaperTradesForLive': TextEditingController(
        text: cfg.minPaperTradesForLive.toString(),
      ),
      'niftyFreezeQty': TextEditingController(
        text: cfg.niftyFreezeQty.toString(),
      ),
      'bankNiftyFreezeQty': TextEditingController(
        text: cfg.bankNiftyFreezeQty.toString(),
      ),
      'tickStalenessMs': TextEditingController(
        text: cfg.tickStalenessMs.toString(),
      ),
      'spreadMinWidthPointsNifty': TextEditingController(
        text: cfg.spreadMinWidthPointsNifty.toString(),
      ),
      'spreadMinWidthPointsBankNifty': TextEditingController(
        text: cfg.spreadMinWidthPointsBankNifty.toString(),
      ),
    };
    _texts = <String, TextEditingController>{
      'entryWindows': TextEditingController(text: cfg.entryWindows),
      'lastEntryTime': TextEditingController(text: cfg.lastEntryTime),
      'forceExitTime': TextEditingController(text: cfg.forceExitTime),
      'eventBlackoutCsv': TextEditingController(text: cfg.eventBlackoutCsv),
      'fnoBanCsv': TextEditingController(text: cfg.fnoBanCsv),
      'selfSquareOffTime': TextEditingController(text: cfg.selfSquareOffTime),
      'optionExpiryCutoffTime': TextEditingController(
        text: cfg.optionExpiryCutoffTime,
      ),
      'optionLongExitTime': TextEditingController(text: cfg.optionLongExitTime),
    };
    _focusNodes = <String, FocusNode>{
      for (final String key in _numbers.keys) key: _createFocusNode(key),
      for (final String key in _texts.keys) key: _createFocusNode(key),
    };
  }

  FocusNode _createFocusNode(String key) {
    final FocusNode node = FocusNode(debugLabel: 'enhancement_$key');
    node.addListener(() {
      if (node.hasFocus) {
        _focusedKeys.add(key);
      } else {
        _focusedKeys.remove(key);
      }
    });
    return node;
  }

  @override
  void dispose() {
    for (final FocusNode node in _focusNodes.values) {
      node.dispose();
    }
    for (final TextEditingController controller in _numbers.values) {
      controller.dispose();
    }
    for (final TextEditingController controller in _texts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Renders `45.0` as `45` and `1.50` as `1.5` (editable, no lost precision).
  static String _numText(double value) {
    final String raw = value.toString();
    return raw.endsWith('.0') ? raw.substring(0, raw.length - 2) : raw;
  }

  /// Pushes a committed config up to the parent (every toggle/field edit).
  void _commit(EnhancementConfig next) {
    _lastSubmitted = next;
    widget.onChanged(next);
  }

  @override
  void didUpdateWidget(covariant EnhancementSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.config, widget.config)) return;
    // Skip our own edit round-trips: rewriting the text mid-typing would reset
    // the caret/selection. Only genuinely external config changes refresh.
    if (identical(widget.config, _lastSubmitted)) return;
    // Controller writes notify their TextFormField listeners, which call
    // setState; doing that inside didUpdateWidget (build phase) is illegal, so
    // refresh after the current frame instead.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncControllersFromConfig();
    });
  }

  /// Current textual value of every controller-backed field.
  Map<String, String> _configTexts(EnhancementConfig cfg) => <String, String>{
        'breakoutVolumeMult': _numText(cfg.breakoutVolumeMult),
        'minProjectedRvol': _numText(cfg.minProjectedRvol),
        'orWidthMinAtrPct': _numText(cfg.orWidthMinAtrPct),
        'orWidthMaxAtrPct': _numText(cfg.orWidthMaxAtrPct),
        'maxAbsGapPct': _numText(cfg.maxAbsGapPct),
        'noLongGapDownPct': _numText(cfg.noLongGapDownPct),
        'vwapSigmaMax': _numText(cfg.vwapSigmaMax),
        'cprNarrowPct': _numText(cfg.cprNarrowPct),
        'cprWidePct': _numText(cfg.cprWidePct),
        'vixMaxForLong': _numText(cfg.vixMaxForLong),
        'minTurnoverLakhs': _numText(cfg.minTurnoverLakhs),
        'maxSpreadPct': _numText(cfg.maxSpreadPct),
        'minStockPrice': _numText(cfg.minStockPrice),
        'maxCostToRiskRatio': _numText(cfg.maxCostToRiskRatio),
        'minStopPct': _numText(cfg.minStopPct),
        'minTargetToCostMult': _numText(cfg.minTargetToCostMult),
        'riskPerTradePct': _numText(cfg.riskPerTradePct),
        'minExpectancyR': _numText(cfg.minExpectancyR),
        'minProfitFactor': _numText(cfg.minProfitFactor),
        'maxDrawdownPct': _numText(cfg.maxDrawdownPct),
        'kellyFraction': _numText(cfg.kellyFraction),
        'limitOffsetPct': _numText(cfg.limitOffsetPct),
        'ivpMaxForLong': _numText(cfg.ivpMaxForLong),
        'optionMinPremium': _numText(cfg.optionMinPremium),
        'optionDeltaMin': _numText(cfg.optionDeltaMin),
        'optionDeltaMax': _numText(cfg.optionDeltaMax),
        'spreadMaxDebitPctOfWidth': _numText(cfg.spreadMaxDebitPctOfWidth),
        'minPaperTradesForLive': cfg.minPaperTradesForLive.toString(),
        'niftyFreezeQty': cfg.niftyFreezeQty.toString(),
        'bankNiftyFreezeQty': cfg.bankNiftyFreezeQty.toString(),
        'tickStalenessMs': cfg.tickStalenessMs.toString(),
        'spreadMinWidthPointsNifty': cfg.spreadMinWidthPointsNifty.toString(),
        'spreadMinWidthPointsBankNifty':
            cfg.spreadMinWidthPointsBankNifty.toString(),
        'entryWindows': cfg.entryWindows,
        'lastEntryTime': cfg.lastEntryTime,
        'forceExitTime': cfg.forceExitTime,
        'eventBlackoutCsv': cfg.eventBlackoutCsv,
        'fnoBanCsv': cfg.fnoBanCsv,
        'selfSquareOffTime': cfg.selfSquareOffTime,
        'optionExpiryCutoffTime': cfg.optionExpiryCutoffTime,
        'optionLongExitTime': cfg.optionLongExitTime,
      };

  /// Refreshes every unfocused controller from [widget.config].
  void _syncControllersFromConfig() {
    final Map<String, String> texts = _configTexts(widget.config);
    _suppressTextCommit = true;
    try {
      for (final MapEntry<String, String> entry in texts.entries) {
        if (_focusedKeys.contains(entry.key)) continue;
        final TextEditingController? controller =
            _numbers[entry.key] ?? _texts[entry.key];
        if (controller == null) continue;
        if (controller.text == entry.value) continue;
        controller.text = entry.value;
      }
    } finally {
      _suppressTextCommit = false;
    }
  }

  // ─────────────────────────────── build ───────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _selectivitySection(),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
        _riskSection(),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
        _executionSection(),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
        _optionsSection(),
      ],
    );
  }

  Widget _section({
    required IconData icon,
    required String title,
    required Color color,
    required List<Widget> children,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: color,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ...children,
      ],
    );
  }

  Widget _toggle(
    String title,
    bool value,
    EnhancementConfig Function(EnhancementConfig, bool) apply,
  ) {
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        visualDensity: const VisualDensity(vertical: -3),
        title: Text(
          title,
          style: const TextStyle(
            fontSize: 12,
            color: Colors.white70,
            height: 1.2,
          ),
        ),
        value: value,
        activeThumbColor: AppTheme.primaryNeon,
        onChanged: (bool next) => _commit(apply(widget.config, next)),
      ),
    );
  }

  Widget _wrap(List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 4),
      child: Wrap(spacing: 8, runSpacing: 4, children: children),
    );
  }

  Widget _fieldLabel(String label) {
    return SizedBox(
      height: 21,
      child: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 9,
          height: 1.12,
          color: AppTheme.textMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _numberField(
    String label,
    String key,
    EnhancementConfig Function(EnhancementConfig, double) apply,
  ) {
    void commit(String raw) {
      if (_suppressTextCommit) return;
      final double? parsed = double.tryParse(raw.trim());
      if (parsed == null) return;
      _commit(apply(widget.config, parsed));
    }

    return SizedBox(
      width: 92,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label),
          const SizedBox(height: 3),
          TextFormField(
            controller: _numbers[key],
            focusNode: _focusNodes[key],
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            textInputAction: TextInputAction.done,
            style: _valueStyle,
            cursorColor: AppTheme.primaryNeon,
            decoration: _fieldDecoration,
            onChanged: commit,
            onFieldSubmitted: commit,
          ),
        ],
      ),
    );
  }

  Widget _intField(
    String label,
    String key,
    EnhancementConfig Function(EnhancementConfig, int) apply,
  ) {
    void commit(String raw) {
      if (_suppressTextCommit) return;
      final int? parsed = int.tryParse(raw.trim());
      if (parsed == null) return;
      _commit(apply(widget.config, parsed));
    }

    return SizedBox(
      width: 92,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label),
          const SizedBox(height: 3),
          TextFormField(
            controller: _numbers[key],
            focusNode: _focusNodes[key],
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            style: _valueStyle,
            cursorColor: AppTheme.primaryNeon,
            decoration: _fieldDecoration,
            onChanged: commit,
            onFieldSubmitted: commit,
          ),
        ],
      ),
    );
  }

  Widget _stringField(
    String label,
    String key,
    EnhancementConfig Function(EnhancementConfig, String) apply, {
    double width = 92,
  }) {
    void commit(String raw) {
      if (_suppressTextCommit) return;
      final String next = raw.trim();
      if (next.isEmpty) return;
      _commit(apply(widget.config, next));
    }

    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label),
          const SizedBox(height: 3),
          TextFormField(
            controller: _texts[key],
            focusNode: _focusNodes[key],
            textInputAction: TextInputAction.done,
            style: _stringValueStyle,
            cursorColor: AppTheme.primaryNeon,
            decoration: _fieldDecoration,
            onChanged: commit,
            onFieldSubmitted: commit,
          ),
        ],
      ),
    );
  }

  // ─────────────────────────── sections ───────────────────────────

  Widget _selectivitySection() {
    final EnhancementConfig cfg = widget.config;
    return _section(
      icon: Icons.filter_alt_outlined,
      title: 'SELECTIVITY GATES',
      color: AppTheme.secondaryCyber,
      children: [
        _toggle(
          'SmartAPI Real-Time Market Data',
          cfg.useSmartapiMarketData,
          (c, v) => c.copyWith(useSmartapiMarketData: v),
        ),
        _toggle(
          '5-Min Candle Close-Confirm Gate',
          cfg.enableCloseConfirmGate,
          (c, v) => c.copyWith(enableCloseConfirmGate: v),
        ),
        _toggle(
          'Breakout Volume Confirmation',
          cfg.enableVolumeConfirmGate,
          (c, v) => c.copyWith(enableVolumeConfirmGate: v),
        ),
        if (cfg.enableVolumeConfirmGate)
          _wrap([
            _numberField(
              'BREAKOUT VOL ×',
              'breakoutVolumeMult',
              (c, v) => c.copyWith(breakoutVolumeMult: v),
            ),
          ]),
        _toggle(
          'Time-Matched RVOL Gate',
          cfg.enableRvolGate,
          (c, v) => c.copyWith(enableRvolGate: v),
        ),
        if (cfg.enableRvolGate)
          _wrap([
            _numberField(
              'MIN PROJECTED RVOL ×',
              'minProjectedRvol',
              (c, v) => c.copyWith(minProjectedRvol: v),
            ),
          ]),
        _toggle(
          'NIFTY / BANKNIFTY Alignment Gate',
          cfg.enableIndexAlignmentGate,
          (c, v) => c.copyWith(enableIndexAlignmentGate: v),
        ),
        _toggle(
          'Opening-Range Width vs ATR(14) Band',
          cfg.enableOrWidthFilter,
          (c, v) => c.copyWith(enableOrWidthFilter: v),
        ),
        if (cfg.enableOrWidthFilter)
          _wrap([
            _numberField(
              'OR WIDTH MIN % ATR',
              'orWidthMinAtrPct',
              (c, v) => c.copyWith(orWidthMinAtrPct: v),
            ),
            _numberField(
              'OR WIDTH MAX % ATR',
              'orWidthMaxAtrPct',
              (c, v) => c.copyWith(orWidthMaxAtrPct: v),
            ),
          ]),
        _toggle(
          'Gap Bucket Filter',
          cfg.enableGapFilter,
          (c, v) => c.copyWith(enableGapFilter: v),
        ),
        if (cfg.enableGapFilter)
          _wrap([
            _numberField(
              'MAX ABS GAP %',
              'maxAbsGapPct',
              (c, v) => c.copyWith(maxAbsGapPct: v),
            ),
            _numberField(
              'NO-LONG GAP-DOWN %',
              'noLongGapDownPct',
              (c, v) => c.copyWith(noLongGapDownPct: v),
            ),
          ]),
        _toggle(
          'VWAP Standard-Deviation Guard',
          cfg.enableVwapSigmaGate,
          (c, v) => c.copyWith(enableVwapSigmaGate: v),
        ),
        if (cfg.enableVwapSigmaGate)
          _wrap([
            _numberField(
              'VWAP σ MAX',
              'vwapSigmaMax',
              (c, v) => c.copyWith(vwapSigmaMax: v),
            ),
          ]),
        _toggle(
          'CPR Width Regime Filter',
          cfg.enableCprRegimeFilter,
          (c, v) => c.copyWith(enableCprRegimeFilter: v),
        ),
        if (cfg.enableCprRegimeFilter)
          _wrap([
            _numberField(
              'CPR NARROW %',
              'cprNarrowPct',
              (c, v) => c.copyWith(cprNarrowPct: v),
            ),
            _numberField(
              'CPR WIDE %',
              'cprWidePct',
              (c, v) => c.copyWith(cprWidePct: v),
            ),
          ]),
        _toggle(
          'Entry Time Windows',
          cfg.enableTimeWindows,
          (c, v) => c.copyWith(enableTimeWindows: v),
        ),
        if (cfg.enableTimeWindows) ...[
          _wrap([
            _stringField(
              'ENTRY WINDOWS (HH:mm-HH:mm, csv)',
              'entryWindows',
              (c, v) => c.copyWith(entryWindows: v),
              width: double.infinity,
            ),
          ]),
          _wrap([
            _stringField(
              'LAST ENTRY HH:mm',
              'lastEntryTime',
              (c, v) => c.copyWith(lastEntryTime: v),
            ),
            _stringField(
              'FORCE EXIT HH:mm',
              'forceExitTime',
              (c, v) => c.copyWith(forceExitTime: v),
            ),
          ]),
        ],
        _toggle(
          'India VIX Regime Guard',
          cfg.enableVixRegimeFilter,
          (c, v) => c.copyWith(enableVixRegimeFilter: v),
        ),
        if (cfg.enableVixRegimeFilter)
          _wrap([
            _numberField(
              'VIX MAX (LONG)',
              'vixMaxForLong',
              (c, v) => c.copyWith(vixMaxForLong: v),
            ),
          ]),
        _toggle(
          'Event Blackout Dates',
          cfg.enableEventBlackout,
          (c, v) => c.copyWith(enableEventBlackout: v),
        ),
        if (cfg.enableEventBlackout)
          _wrap([
            _stringField(
              'BLACKOUT DATES (yyyy-MM-dd, csv)',
              'eventBlackoutCsv',
              (c, v) => c.copyWith(eventBlackoutCsv: v),
              width: double.infinity,
            ),
          ]),
        _toggle(
          'F&O Ban List Veto',
          cfg.enableFnoBanFilter,
          (c, v) => c.copyWith(enableFnoBanFilter: v),
        ),
        if (cfg.enableFnoBanFilter)
          _wrap([
            _stringField(
              'F&O BAN SYMBOLS (csv)',
              'fnoBanCsv',
              (c, v) => c.copyWith(fnoBanCsv: v),
              width: double.infinity,
            ),
          ]),
        _toggle(
          'Liquidity Gate',
          cfg.enableLiquidityFilter,
          (c, v) => c.copyWith(enableLiquidityFilter: v),
        ),
        if (cfg.enableLiquidityFilter)
          _wrap([
            _numberField(
              'MIN TURNOVER ₹L',
              'minTurnoverLakhs',
              (c, v) => c.copyWith(minTurnoverLakhs: v),
            ),
            _numberField(
              'MAX SPREAD %',
              'maxSpreadPct',
              (c, v) => c.copyWith(maxSpreadPct: v),
            ),
            _numberField(
              'MIN STOCK PRICE ₹',
              'minStockPrice',
              (c, v) => c.copyWith(minStockPrice: v),
            ),
          ]),
        _toggle(
          'Cost Gate (Charges vs Risk)',
          cfg.enableCostGate,
          (c, v) => c.copyWith(enableCostGate: v),
        ),
        if (cfg.enableCostGate)
          _wrap([
            _numberField(
              'MAX COST / 1R',
              'maxCostToRiskRatio',
              (c, v) => c.copyWith(maxCostToRiskRatio: v),
            ),
            _numberField(
              'MIN STOP %',
              'minStopPct',
              (c, v) => c.copyWith(minStopPct: v),
            ),
            _numberField(
              'TARGET / COST ×',
              'minTargetToCostMult',
              (c, v) => c.copyWith(minTargetToCostMult: v),
            ),
          ]),
      ],
    );
  }

  Widget _riskSection() {
    final EnhancementConfig cfg = widget.config;
    return _section(
      icon: Icons.shield_outlined,
      title: 'RISK & DISCIPLINE',
      color: AppTheme.primaryNeon,
      children: [
        _toggle(
          'Forward Risk Guard (Daily-Loss Buffer)',
          cfg.enableForwardRiskGuard,
          (c, v) => c.copyWith(enableForwardRiskGuard: v),
        ),
        _wrap([
          _numberField(
            'RISK PER TRADE %',
            'riskPerTradePct',
            (c, v) => c.copyWith(riskPerTradePct: v),
          ),
          _stringField(
            'SQUARE-OFF HH:mm',
            'selfSquareOffTime',
            (c, v) => c.copyWith(selfSquareOffTime: v),
          ),
        ]),
        _toggle(
          'Advisory Profit Cap (No Terminal Lock)',
          cfg.advisoryProfitCap,
          (c, v) => c.copyWith(advisoryProfitCap: v),
        ),
        _toggle(
          'MFE / MAE Excursion Tracking',
          cfg.enableMfeMaeTracking,
          (c, v) => c.copyWith(enableMfeMaeTracking: v),
        ),
        _toggle(
          'Forward-Test Expectancy Gate',
          cfg.enableExpectancyGate,
          (c, v) => c.copyWith(enableExpectancyGate: v),
        ),
        if (cfg.enableExpectancyGate)
          _wrap([
            _numberField(
              'MIN EXPECTANCY R',
              'minExpectancyR',
              (c, v) => c.copyWith(minExpectancyR: v),
            ),
            _numberField(
              'MIN PROFIT FACTOR',
              'minProfitFactor',
              (c, v) => c.copyWith(minProfitFactor: v),
            ),
            _numberField(
              'MAX DRAWDOWN %',
              'maxDrawdownPct',
              (c, v) => c.copyWith(maxDrawdownPct: v),
            ),
            _intField(
              'MIN PAPER TRADES',
              'minPaperTradesForLive',
              (c, v) => c.copyWith(minPaperTradesForLive: v),
            ),
          ]),
        _toggle(
          'Kelly-Capped Position Sizing',
          cfg.enableKellyCap,
          (c, v) => c.copyWith(enableKellyCap: v),
        ),
        if (cfg.enableKellyCap)
          _wrap([
            _numberField(
              'KELLY FRACTION',
              'kellyFraction',
              (c, v) => c.copyWith(kellyFraction: v),
            ),
          ]),
      ],
    );
  }

  Widget _executionSection() {
    final EnhancementConfig cfg = widget.config;
    return _section(
      icon: Icons.bolt_outlined,
      title: 'EXECUTION',
      color: AppTheme.warningGold,
      children: [
        _toggle(
          'Limit Orders Only (No Market)',
          cfg.useLimitOrdersOnly,
          (c, v) => c.copyWith(useLimitOrdersOnly: v),
        ),
        if (cfg.useLimitOrdersOnly)
          _wrap([
            _numberField(
              'LIMIT OFFSET %',
              'limitOffsetPct',
              (c, v) => c.copyWith(limitOffsetPct: v),
            ),
          ]),
        _toggle(
          'Broker-Side Protective Stop (SL-M)',
          cfg.enableProtectiveStop,
          (c, v) => c.copyWith(enableProtectiveStop: v),
        ),
        _toggle(
          'Order Reconciliation (Verify-Before-Retry)',
          cfg.enableOrderReconciliation,
          (c, v) => c.copyWith(enableOrderReconciliation: v),
        ),
        _toggle(
          'Freeze-Limit Order Slicing',
          cfg.enableFreezeSlicing,
          (c, v) => c.copyWith(enableFreezeSlicing: v),
        ),
        if (cfg.enableFreezeSlicing)
          _wrap([
            _intField(
              'NIFTY FREEZE QTY',
              'niftyFreezeQty',
              (c, v) => c.copyWith(niftyFreezeQty: v),
            ),
            _intField(
              'BNF FREEZE QTY',
              'bankNiftyFreezeQty',
              (c, v) => c.copyWith(bankNiftyFreezeQty: v),
            ),
          ]),
        _toggle(
          'Pre-Trade Margin / RMS Precheck',
          cfg.enableMarginPrecheck,
          (c, v) => c.copyWith(enableMarginPrecheck: v),
        ),
        _toggle(
          'Session / TOTP / Clock Watchdog',
          cfg.enableSessionWatchdog,
          (c, v) => c.copyWith(enableSessionWatchdog: v),
        ),
        if (cfg.enableSessionWatchdog)
          _wrap([
            _intField(
              'STALE TICK (MS)',
              'tickStalenessMs',
              (c, v) => c.copyWith(tickStalenessMs: v),
            ),
          ]),
        _toggle(
          'SmartStream Auto-Reconnect',
          cfg.enableSmartStreamReconnect,
          (c, v) => c.copyWith(enableSmartStreamReconnect: v),
        ),
      ],
    );
  }

  Widget _optionsSection() {
    final EnhancementConfig cfg = widget.config;
    return _section(
      icon: Icons.candlestick_chart_outlined,
      title: 'OPTIONS PRO',
      color: AppTheme.purpleGlow,
      children: [
        _toggle(
          'IV Percentile Gate (Long Premium)',
          cfg.enableOptionIvGate,
          (c, v) => c.copyWith(enableOptionIvGate: v),
        ),
        if (cfg.enableOptionIvGate)
          _wrap([
            _numberField(
              'IVP MAX (LONG)',
              'ivpMaxForLong',
              (c, v) => c.copyWith(ivpMaxForLong: v),
            ),
          ]),
        _toggle(
          'Theta Clock (Expiry Cutoff & Long Exit)',
          cfg.enableOptionThetaClock,
          (c, v) => c.copyWith(enableOptionThetaClock: v),
        ),
        if (cfg.enableOptionThetaClock)
          _wrap([
            _stringField(
              'EXPIRY CUTOFF HH:mm',
              'optionExpiryCutoffTime',
              (c, v) => c.copyWith(optionExpiryCutoffTime: v),
            ),
            _stringField(
              'LONG EXIT HH:mm',
              'optionLongExitTime',
              (c, v) => c.copyWith(optionLongExitTime: v),
            ),
          ]),
        _wrap([
          _numberField(
            'MIN PREMIUM ₹',
            'optionMinPremium',
            (c, v) => c.copyWith(optionMinPremium: v),
          ),
          _numberField(
            'DELTA MIN',
            'optionDeltaMin',
            (c, v) => c.copyWith(optionDeltaMin: v),
          ),
          _numberField(
            'DELTA MAX',
            'optionDeltaMax',
            (c, v) => c.copyWith(optionDeltaMax: v),
          ),
        ]),
        _toggle(
          'Spread Structure Rules (Width & Debit)',
          cfg.enableSpreadStructureRules,
          (c, v) => c.copyWith(enableSpreadStructureRules: v),
        ),
        if (cfg.enableSpreadStructureRules)
          _wrap([
            _numberField(
              'MAX DEBIT % WIDTH',
              'spreadMaxDebitPctOfWidth',
              (c, v) => c.copyWith(spreadMaxDebitPctOfWidth: v),
            ),
            _intField(
              'NIFTY MIN WIDTH PT',
              'spreadMinWidthPointsNifty',
              (c, v) => c.copyWith(spreadMinWidthPointsNifty: v),
            ),
            _intField(
              'BNF MIN WIDTH PT',
              'spreadMinWidthPointsBankNifty',
              (c, v) => c.copyWith(spreadMinWidthPointsBankNifty: v),
            ),
          ]),
        _toggle(
          'OI-Wall Target / Stop References',
          cfg.enableOiWallTargets,
          (c, v) => c.copyWith(enableOiWallTargets: v),
        ),
      ],
    );
  }
}
