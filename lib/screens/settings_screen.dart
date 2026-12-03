import 'dart:async';
import 'package:flutter/material.dart';
import '../models/enhancement_config.dart';
import '../models/trading_config.dart';
import '../services/alert_service.dart';
import '../services/angel_api_service.dart';
import '../services/totp_service.dart';
import '../services/trade_slot_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/enhancement_settings_panel.dart';

enum ExecutionModeOption { alertsOnly, paperAutopilot, liveAngelOne }

/// Modular Angel One, Autopilot, Notifications & Risk Control Center.
/// Used both as the dedicated Engine tab and standalone SettingsScreen route.
class EngineSettingsView extends StatefulWidget {
  final bool isEmbedded;

  const EngineSettingsView({super.key, this.isEmbedded = true});

  @override
  State<EngineSettingsView> createState() => _EngineSettingsViewState();
}

class _EngineSettingsViewState extends State<EngineSettingsView> {
  late TextEditingController _apiKeyController;
  late TextEditingController _clientCodeController;
  late TextEditingController _mpinController;
  late TextEditingController _totpSecretController;
  late TextEditingController _maxDailyLossController;
  late TextEditingController _squareOffCutoffController;
  late TextEditingController _maxConcurrentTradesController;
  late TextEditingController _maxTradesPerDayController;

  late ExecutionModeOption _execMode;
  late bool _isLiveArmed;
  late bool _keepScreenAwake;
  late bool _trailingSlEnabled;
  late bool _autoBreakevenEnabled;
  late bool _partialScaleOutEnabled;
  late bool _slippageFilterEnabled;
  late bool _dualRegimeEnabled;
  late bool _enableEquitiesRadar;
  late bool _enableNiftyOptions;
  late bool _enableBankNiftyOptions;
  late bool _keepAppRunningInBackground;
  late bool _enableVoiceCopilot;
  late bool _enableHapticFeedback;
  late bool _profitRetentionEnabled;
  late TextEditingController _profitRetentionThresholdController;
  late TextEditingController _profitRetentionPctController;
  late bool _enableDailyProfitCap;
  late TextEditingController _dailyProfitCapController;
  late bool _enableAntiTiltCooldown;
  late TextEditingController _consecutiveLossLimitController;
  late TextEditingController _antiTiltCooldownMinutesController;
  late bool _enableLunchDeadZoneFilter;
  late bool _staggeredExitsEnabled;
  late bool _enableSoundboard;
  late bool _enableOpeningBell;
  late bool _enableCashRegister;
  late bool _enableRiskAlarm;
  late String _voicePersonality;
  late bool _enableTechnicalTrailing;
  late String _technicalTrailingType;
  late bool _enableWhaleAlerts;
  late bool _enableOptionSpreads;
  late EnhancementConfig _enhancements;

  bool _obscureMpin = true;
  bool _obscureTotp = true;
  bool _isTestingConnection = false;
  String? _testConnectionStatus;
  bool _testConnectionSuccess = false;
  Timer? _totpTicker;

  @override
  void initState() {
    super.initState();
    TradeSlotManager.addListener(_onSlotManagerChanged);
    final cfg = TradeSlotManager.config;
    _apiKeyController = TextEditingController(text: cfg.apiKey);
    _clientCodeController = TextEditingController(text: cfg.clientCode);
    _mpinController = TextEditingController(text: cfg.passwordOrMpin);
    _totpSecretController = TextEditingController(text: cfg.totpSecret);
    _maxDailyLossController = TextEditingController(text: cfg.maxDailyLoss.toStringAsFixed(0));
    _squareOffCutoffController = TextEditingController(text: cfg.squareOffCutoff);
    _maxConcurrentTradesController = TextEditingController(text: cfg.maxConcurrentTrades.toString());
    _maxTradesPerDayController = TextEditingController(text: cfg.maxTradesPerDay.toString());

    if (cfg.isLiveTrading) {
      _execMode = ExecutionModeOption.liveAngelOne;
    } else if (cfg.isAutoPaperTrading) {
      _execMode = ExecutionModeOption.paperAutopilot;
    } else {
      _execMode = ExecutionModeOption.alertsOnly;
    }

    _isLiveArmed = cfg.isAutoTradeArmed && cfg.isLiveTrading;
    _keepScreenAwake = cfg.keepScreenAwake;
    _trailingSlEnabled = cfg.trailingSlEnabled;
    _autoBreakevenEnabled = cfg.autoBreakevenEnabled;
    _partialScaleOutEnabled = cfg.partialScaleOutEnabled;
    _slippageFilterEnabled = cfg.slippageFilterEnabled;
    _dualRegimeEnabled = cfg.dualRegimeEnabled;
    _enableEquitiesRadar = cfg.enableEquitiesRadar;
    _enableNiftyOptions = cfg.enableNiftyOptions;
    _enableBankNiftyOptions = cfg.enableBankNiftyOptions;
    _keepAppRunningInBackground = cfg.keepAppRunningInBackground;
    _enableVoiceCopilot = cfg.enableVoiceCopilot;
    _enableHapticFeedback = cfg.enableHapticFeedback;
    _profitRetentionEnabled = cfg.profitRetentionEnabled;
    _profitRetentionThresholdController = TextEditingController(text: cfg.profitRetentionThreshold.toInt().toString());
    _profitRetentionPctController = TextEditingController(text: cfg.profitRetentionPct.toInt().toString());
    _enableDailyProfitCap = cfg.enableDailyProfitCap;
    _dailyProfitCapController = TextEditingController(text: cfg.dailyProfitCap.toInt().toString());
    _enableAntiTiltCooldown = cfg.enableAntiTiltCooldown;
    _consecutiveLossLimitController = TextEditingController(text: cfg.consecutiveLossLimit.toString());
    _antiTiltCooldownMinutesController = TextEditingController(text: cfg.antiTiltCooldownMinutes.toString());
    _enableLunchDeadZoneFilter = cfg.enableLunchDeadZoneFilter;
    _staggeredExitsEnabled = cfg.staggeredExitsEnabled;
    _enableSoundboard = AlertService.enableSoundboard;
    _enableOpeningBell = AlertService.enableOpeningBell;
    _enableCashRegister = AlertService.enableCashRegister;
    _enableRiskAlarm = AlertService.enableRiskAlarm;
    _voicePersonality = AlertService.voicePersonality;
    _enableTechnicalTrailing = cfg.enableTechnicalTrailing;
    _technicalTrailingType = cfg.technicalTrailingType;
    _enableWhaleAlerts = cfg.enableWhaleAlerts;
    _enableOptionSpreads = cfg.enableOptionSpreads;
    _enhancements = cfg.enhancements;

    _totpTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _totpSecretController.text.trim().isNotEmpty) {
        setState(() {});
      }
    });
  }

  void _onSlotManagerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    TradeSlotManager.removeListener(_onSlotManagerChanged);
    _totpTicker?.cancel();
    _apiKeyController.dispose();
    _clientCodeController.dispose();
    _mpinController.dispose();
    _totpSecretController.dispose();
    _maxDailyLossController.dispose();
    _squareOffCutoffController.dispose();
    _maxConcurrentTradesController.dispose();
    _maxTradesPerDayController.dispose();
    _profitRetentionThresholdController.dispose();
    _profitRetentionPctController.dispose();
    _dailyProfitCapController.dispose();
    _consecutiveLossLimitController.dispose();
    _antiTiltCooldownMinutesController.dispose();
    super.dispose();
  }

  TradingConfig _buildUpdatedConfig() {
    final bool isLive = _execMode == ExecutionModeOption.liveAngelOne;
    final bool isPaper = _execMode == ExecutionModeOption.paperAutopilot;
    final int customConcurrent = int.tryParse(_maxConcurrentTradesController.text.trim()) ?? 1;
    final int customDailyTrades = int.tryParse(_maxTradesPerDayController.text.trim()) ?? 5;

    return TradeSlotManager.config.copyWith(
      apiKey: _apiKeyController.text.trim(),
      clientCode: _clientCodeController.text.trim().toUpperCase(),
      passwordOrMpin: _mpinController.text.trim(),
      totpSecret: _totpSecretController.text.trim(),
      isLiveTrading: isLive,
      isAutoPaperTrading: isPaper,
      isAutoTradeArmed: isLive ? _isLiveArmed : false,
      keepScreenAwake: _keepScreenAwake,
      maxConcurrentTrades: customConcurrent.clamp(1, 50),
      maxDailyLoss: double.tryParse(_maxDailyLossController.text.trim()) ?? 1500.0,
      maxTradesPerDay: customDailyTrades.clamp(1, 100),
      trailingSlEnabled: _trailingSlEnabled,
      autoBreakevenEnabled: _autoBreakevenEnabled,
      partialScaleOutEnabled: _partialScaleOutEnabled,
      slippageFilterEnabled: _slippageFilterEnabled,
      dualRegimeEnabled: _dualRegimeEnabled,
      enableEquitiesRadar: _enableEquitiesRadar,
      enableNiftyOptions: _enableNiftyOptions,
      enableBankNiftyOptions: _enableBankNiftyOptions,
      keepAppRunningInBackground: _keepAppRunningInBackground,
      enableVoiceCopilot: _enableVoiceCopilot,
      enableHapticFeedback: _enableHapticFeedback,
      profitRetentionEnabled: _profitRetentionEnabled,
      profitRetentionThreshold: double.tryParse(_profitRetentionThresholdController.text.trim()) ?? 1500.0,
      profitRetentionPct: double.tryParse(_profitRetentionPctController.text.trim()) ?? 60.0,
      enableDailyProfitCap: _enableDailyProfitCap,
      dailyProfitCap: double.tryParse(_dailyProfitCapController.text.trim()) ?? 2500.0,
      enableAntiTiltCooldown: _enableAntiTiltCooldown,
      consecutiveLossLimit: int.tryParse(_consecutiveLossLimitController.text.trim()) ?? 2,
      antiTiltCooldownMinutes: int.tryParse(_antiTiltCooldownMinutesController.text.trim()) ?? 45,
      enableLunchDeadZoneFilter: _enableLunchDeadZoneFilter,
      staggeredExitsEnabled: _staggeredExitsEnabled,
      enableTechnicalTrailing: _enableTechnicalTrailing,
      technicalTrailingType: _technicalTrailingType,
      enableWhaleAlerts: _enableWhaleAlerts,
      enableOptionSpreads: _enableOptionSpreads,
      squareOffCutoff: _squareOffCutoffController.text.trim().isEmpty
          ? '15:15'
          : _squareOffCutoffController.text.trim(),
      enhancements: _enhancements,
    );
  }

  Future<void> _saveAll({bool showToast = true}) async {
    final newConfig = _buildUpdatedConfig();
    await TradeSlotManager.updateConfig(newConfig);
    AlertService.voiceCopilotEnabled = _enableVoiceCopilot;
    AlertService.vibrationEnabled = _enableHapticFeedback;
    AlertService.enableSoundboard = _enableSoundboard;
    AlertService.enableOpeningBell = _enableOpeningBell;
    AlertService.enableCashRegister = _enableCashRegister;
    AlertService.enableRiskAlarm = _enableRiskAlarm;
    AlertService.voicePersonality = _voicePersonality;
    await AlertService.savePreferences();

    if (showToast && mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('ArthOrb engine settings saved!'),
          backgroundColor: AppTheme.primaryNeon,
          duration: Duration(milliseconds: 1500),
        ),
      );
    }
  }

  void _updateToggle(void Function() updateFn) {
    setState(updateFn);
    _saveAll(showToast: false);
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTestingConnection = true;
      _testConnectionStatus = null;
    });

    final tempConfig = _buildUpdatedConfig();
    final res = await AngelApiService.testConnection(tempConfig);

    if (res.success) {
      // Persist working credentials automatically so user doesn't lose them
      await TradeSlotManager.updateConfig(tempConfig);
    }

    if (mounted) {
      setState(() {
        _isTestingConnection = false;
        _testConnectionSuccess = res.success;
        _testConnectionStatus = res.success
            ? 'CONNECTED: ${res.name} (${res.clientCode}) • RMS Margin: ₹${res.availableCash.toStringAsFixed(2)} • Outbound IP: ${AngelApiService.publicIp}'
            : 'FAILED: ${res.message}';
      });
    }
  }

  void _selectExecMode(ExecutionModeOption mode) {
    if (mode == ExecutionModeOption.liveAngelOne) {
      final hasCreds = _apiKeyController.text.trim().isNotEmpty &&
          _clientCodeController.text.trim().isNotEmpty &&
          _mpinController.text.trim().isNotEmpty &&
          _totpSecretController.text.trim().isNotEmpty;
      if (!hasCreds) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter & test your Angel One SmartAPI credentials below before switching to Live mode.'),
            backgroundColor: AppTheme.warningGold,
          ),
        );
        return;
      }
    }
    setState(() {
      _execMode = mode;
      if (mode != ExecutionModeOption.liveAngelOne) {
        _isLiveArmed = false;
      }
    });
    _saveAll();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _buildExecutionModeCard(),
        const SizedBox(height: 16),
        _buildAngelCredentialsCard(),
        const SizedBox(height: 16),
        _buildRadarVisibilityCard(),
        const SizedBox(height: 16),
        _buildRiskConcurrencyCard(),
        const SizedBox(height: 16),
        _buildAlgorithmicEdgeCard(),
        const SizedBox(height: 16),
        _buildEnhancementGatesCard(),
        const SizedBox(height: 16),
        _buildProSoundboardCard(),
        const SizedBox(height: 16),
        _buildNotificationsCard(),
        const SizedBox(height: 16),
        _buildBackgroundExecutionCard(),
        const SizedBox(height: 16),
        _buildPolicyReferenceCard(),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _saveAll,
            icon: const Icon(Icons.save_outlined),
            label: const Text('SAVE ENGINE CONFIGURATION'),
          ),
        ),
      ],
    );
  }

  Widget _buildExecutionModeCard() {
    final bool isLive = _execMode == ExecutionModeOption.liveAngelOne;
    final bool isPaper = _execMode == ExecutionModeOption.paperAutopilot;
    final Color borderColor = isLive
        ? (_isLiveArmed ? AppTheme.primaryNeon : AppTheme.secondaryCyber)
        : (isPaper ? AppTheme.warningGold : AppTheme.surfaceBorder);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor.withValues(alpha: 0.6), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLive
                    ? Icons.bolt
                    : (isPaper ? Icons.smart_toy_outlined : Icons.radar),
                color: borderColor == AppTheme.surfaceBorder ? AppTheme.textSecondary : borderColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Text(
                'EXECUTION ENGINE MODE',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Unified 3-Way Segmented Picker (No duplicate switches)
          Row(
            children: [
              _buildExecModeButton(
                title: 'Alerts Only',
                subtitle: 'Manual Trade',
                selected: _execMode == ExecutionModeOption.alertsOnly,
                color: AppTheme.secondaryCyber,
                onTap: () => _selectExecMode(ExecutionModeOption.alertsOnly),
              ),
              const SizedBox(width: 8),
              _buildExecModeButton(
                title: 'Paper Auto',
                subtitle: '09:30-15:15',
                selected: _execMode == ExecutionModeOption.paperAutopilot,
                color: AppTheme.warningGold,
                onTap: () => _selectExecMode(ExecutionModeOption.paperAutopilot),
              ),
              const SizedBox(width: 8),
              _buildExecModeButton(
                title: 'Live Angel',
                subtitle: 'Real Orders',
                selected: _execMode == ExecutionModeOption.liveAngelOne,
                color: AppTheme.primaryNeon,
                onTap: () => _selectExecMode(ExecutionModeOption.liveAngelOne),
              ),
            ],
          ),

          if (isLive) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: (_isLiveArmed ? AppTheme.primaryNeon : AppTheme.secondaryCyber).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (_isLiveArmed ? AppTheme.primaryNeon : AppTheme.secondaryCyber).withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isLiveArmed ? 'LIVE AUTO-EXECUTION ARMED' : 'LIVE MANUAL MODE ONLY',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: _isLiveArmed ? AppTheme.primaryNeon : AppTheme.secondaryCyber,
                          ),
                        ),
                        Text(
                          _isLiveArmed
                              ? 'Orders auto-route to Angel One upon verified breakouts'
                              : '1-Tap Manual Execute enabled; auto-bot disarmed',
                          style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _isLiveArmed,
                    activeThumbColor: AppTheme.primaryNeon,
                    onChanged: (val) {
                      if (val) {
                        _showLiveArmConfirmation();
                      } else {
                        setState(() => _isLiveArmed = false);
                        _saveAll();
                      }
                    },
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 6),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Keep Screen Awake (09:15 - 15:30 IST)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              subtitle: const Text('Prevents sleep so 4-second live monitor runs uninterrupted', style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
              value: _keepScreenAwake,
              activeThumbColor: AppTheme.primaryNeon,
              onChanged: (val) {
                setState(() => _keepScreenAwake = val);
                _saveAll();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExecModeButton({
    required String title,
    required String subtitle,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.18) : AppTheme.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? color : AppTheme.surfaceBorder,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? color : Colors.white70,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 9.5,
                    color: selected ? color.withValues(alpha: 0.85) : AppTheme.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAngelCredentialsCard() {
    final totpLive = TotpService.generateTotp(_totpSecretController.text);
    final remaining = TotpService.getRemainingSeconds();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.vpn_key_outlined, color: AppTheme.secondaryCyber, size: 20),
              SizedBox(width: 8),
              Text(
                'ANGEL ONE SMARTAPI CONNECTION',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Encrypted locally. Required only when connecting Live Trading & real-time broker LTP.',
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
          ),
          const SizedBox(height: 14),

          _buildInputField('SmartAPI Key (X-PrivateKey)', _apiKeyController, false, 'e.g. X8yK2a9Z'),
          const SizedBox(height: 10),
          _buildInputField('Client Code', _clientCodeController, false, 'e.g. A123456'),
          const SizedBox(height: 10),
          _buildInputField(
            'Trading MPIN',
            _mpinController,
            _obscureMpin,
            '4-digit Angel One MPIN',
            suffix: IconButton(
              icon: Icon(_obscureMpin ? Icons.visibility_off : Icons.visibility, size: 18, color: AppTheme.textMuted),
              onPressed: () => setState(() => _obscureMpin = !_obscureMpin),
            ),
          ),
          const SizedBox(height: 10),
          _buildInputField(
            'TOTP Base32 Secret Key',
            _totpSecretController,
            _obscureTotp,
            'Base32 2FA Authenticator Secret',
            suffix: IconButton(
              icon: Icon(_obscureTotp ? Icons.visibility_off : Icons.visibility, size: 18, color: AppTheme.textMuted),
              onPressed: () => setState(() => _obscureTotp = !_obscureTotp),
            ),
          ),

          if (totpLive.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.primaryNeon.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.25)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Live TOTP: $totpLive',
                    style: const TextStyle(
                      color: AppTheme.primaryNeon,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    'Refreshes in ${remaining}s',
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isTestingConnection ? null : _testConnection,
              icon: _isTestingConnection
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.wifi_protected_setup, size: 17),
              label: Text(_isTestingConnection ? 'VERIFYING WITH ANGEL ONE...' : 'TEST CONNECTION & SYNC MARGIN'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.secondaryCyber,
                side: const BorderSide(color: AppTheme.secondaryCyber),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),

          if (_testConnectionStatus != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (_testConnectionSuccess ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (_testConnectionSuccess ? AppTheme.primaryNeon : AppTheme.dangerCoral).withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                _testConnectionStatus!,
                style: TextStyle(
                  color: _testConnectionSuccess ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRiskConcurrencyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.security, color: AppTheme.primaryNeon, size: 20),
              SizedBox(width: 8),
              Text(
                'RISK & POSITION GUARDRAILS',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Custom Input for Max Concurrent Orders & Max Daily Trades
          Row(
            children: [
              Expanded(
                child: _buildInputField(
                  'Max Concurrent Orders',
                  _maxConcurrentTradesController,
                  false,
                  '1',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInputField(
                  'Max Trades Per Day',
                  _maxTradesPerDayController,
                  false,
                  '5',
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Quick Preset Selection Chips
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              const Text('Presets:', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
              ...[1, 2, 3, 5, 10].map((v) => GestureDetector(
                onTap: () {
                  setState(() {
                    _maxConcurrentTradesController.text = v <= 3 ? v.toString() : '3';
                    _maxTradesPerDayController.text = v.toString();
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: AppTheme.surfaceBorder),
                  ),
                  child: Text('$v/day', style: const TextStyle(fontSize: 10, color: Colors.white70)),
                ),
              )),
            ],
          ),

          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: _buildInputField('Max Daily Loss (₹)', _maxDailyLossController, false, '1500'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInputField('Square-Off (IST)', _squareOffCutoffController, false, '15:15'),
              ),
            ],
          ),
          const SizedBox(height: 10),

          _buildCompactSwitch('Trailing SL & +1.5R Profit Lock', _trailingSlEnabled, (v) => _updateToggle(() => _trailingSlEnabled = v)),
          _buildCompactSwitch('Auto-Breakeven at +1.0R Gain', _autoBreakevenEnabled, (v) => _updateToggle(() => _autoBreakevenEnabled = v)),
          _buildCompactSwitch('50% Partial Scale-Out (Sim Equities)', _partialScaleOutEnabled, (v) => _updateToggle(() => _partialScaleOutEnabled = v)),
          _buildCompactSwitch('Multi-Lot Scale-Out (+1.2R & +2.0R)', _staggeredExitsEnabled, (v) => _updateToggle(() => _staggeredExitsEnabled = v)),
          _buildCompactSwitch('Slippage & Chasing Guard (0.45%)', _slippageFilterEnabled, (v) => _updateToggle(() => _slippageFilterEnabled = v)),
          _buildCompactSwitch('Dual-Regime Breakout Filter', _dualRegimeEnabled, (v) => _updateToggle(() => _dualRegimeEnabled = v)),
          const SizedBox(height: 6),
          const Divider(height: 1),
          const SizedBox(height: 10),

          // Daily Profit Target Circuit Breaker
          _buildCompactSwitch(
            'Daily Profit Target Circuit Breaker',
            _enableDailyProfitCap,
            (v) => _updateToggle(() => _enableDailyProfitCap = v),
          ),
          if (_enableDailyProfitCap) ...[
            const SizedBox(height: 6),
            _buildInputField('Daily Profit Goal Lock (₹)', _dailyProfitCapController, false, '2500'),
            const SizedBox(height: 6),
          ],

          // Anti-Tilt Loss Cooldown
          _buildCompactSwitch(
            'Anti-Tilt Loss Cooldown',
            _enableAntiTiltCooldown,
            (v) => _updateToggle(() => _enableAntiTiltCooldown = v),
          ),
          if (_enableAntiTiltCooldown) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _buildInputField('Loss Limit (Trades)', _consecutiveLossLimitController, false, '2'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildInputField('Cooldown (Minutes)', _antiTiltCooldownMinutesController, false, '45'),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],

          // Midday Lunch Dead-Zone
          _buildCompactSwitch(
            'Midday Lunch Dead-Zone (11:30 - 13:15 IST)',
            _enableLunchDeadZoneFilter,
            (v) => _updateToggle(() => _enableLunchDeadZoneFilter = v),
          ),
          const SizedBox(height: 6),
          const Divider(height: 1),
          const SizedBox(height: 10),

          _buildCompactSwitch(
            'Profit-Retention Circuit (Lock Morning Gains)',
            _profitRetentionEnabled,
            (v) => _updateToggle(() => _profitRetentionEnabled = v),
          ),
          if (_profitRetentionEnabled) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _buildInputField('Retain Trigger (₹)', _profitRetentionThresholdController, false, '1500'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildInputField('Locked Reserve (%)', _profitRetentionPctController, false, '60'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRadarVisibilityCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.secondaryCyber.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.tune, color: AppTheme.secondaryCyber, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'TRADING INSTRUMENTS & RADAR UNIVERSE',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Enable or disable instruments for both Autopilot execution and Radar scanning.',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 10),
          _buildCompactSwitch('Trade Equity Stocks (NSE MIS)', _enableEquitiesRadar, (v) => _updateToggle(() => _enableEquitiesRadar = v)),
          _buildCompactSwitch('Trade NIFTY 50 Options (NFO)', _enableNiftyOptions, (v) => _updateToggle(() => _enableNiftyOptions = v)),
          _buildCompactSwitch('Trade BANKNIFTY Options (NFO)', _enableBankNiftyOptions, (v) => _updateToggle(() => _enableBankNiftyOptions = v)),
        ],
      ),
    );
  }

  Widget _buildBackgroundExecutionCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.battery_charging_full_outlined, color: AppTheme.primaryNeon, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'BACKGROUND EXECUTION & BATTERY OPTIMIZATION',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Ensures trading autopilot and position exits continue running when screen turns off or app is closed.',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 10),
          _buildCompactSwitch('Keep Autopilot Active In Background', _keepAppRunningInBackground, (v) => _updateToggle(() => _keepAppRunningInBackground = v)),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                await AlertService.requestBatteryOptimizationExemption();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Battery exemption dialog opened. Select "Unrestricted" / "Don\'t optimize".'),
                      backgroundColor: AppTheme.primaryNeon,
                    ),
                  );
                }
              },
              icon: const Icon(Icons.flash_on, size: 16),
              label: const Text('ALLOW BACKGROUND BATTERY UNRESTRICTED', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold)),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.primaryNeon,
                side: const BorderSide(color: AppTheme.primaryNeon, width: 1.0),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(Icons.notifications_active_outlined, color: AppTheme.warningGold, size: 20),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'NOTIFICATIONS & RADAR ALERTS',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: AlertService.alertsEnabled,
                activeThumbColor: AppTheme.primaryNeon,
                onChanged: (val) async {
                  setState(() => AlertService.alertsEnabled = val);
                  await AlertService.savePreferences();
                  if (val) await AlertService.requestPermission();
                },
              ),
            ],
          ),
          const Text(
            'Preferences persist across restarts. Android 13+ permission is auto-requested.',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 8),
          _buildCompactSwitch(
            'Breakout Confirmed Push Alerts',
            AlertService.breakoutAlerts,
            AlertService.alertsEnabled
                ? (v) async {
                    setState(() => AlertService.breakoutAlerts = v);
                    await AlertService.savePreferences();
                  }
                : null,
          ),
          _buildCompactSwitch(
            'Proximity Radar (< 0.25% to Ceiling)',
            AlertService.proximityAlerts,
            AlertService.alertsEnabled
                ? (v) async {
                    setState(() => AlertService.proximityAlerts = v);
                    await AlertService.savePreferences();
                  }
                : null,
          ),
          _buildCompactSwitch(
            '15:00 IST Square-Off Reminder',
            AlertService.squareOffReminder,
            AlertService.alertsEnabled
                ? (v) async {
                    setState(() => AlertService.squareOffReminder = v);
                    await AlertService.savePreferences();
                  }
                : null,
          ),
          _buildCompactSwitch(
            'Tactile Haptic Vibration',
            AlertService.vibrationEnabled,
            AlertService.alertsEnabled
                ? (v) async {
                    setState(() {
                      AlertService.vibrationEnabled = v;
                      _enableHapticFeedback = v;
                    });
                    await AlertService.savePreferences();
                  }
                : null,
          ),
          _buildCompactSwitch(
            'Voice Copilot Trade Announcements',
            _enableVoiceCopilot,
            (v) async {
              setState(() {
                _enableVoiceCopilot = v;
                AlertService.voiceCopilotEnabled = v;
              });
              await AlertService.savePreferences();
            },
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.notifications_none, size: 17, color: AppTheme.primaryNeon),
              label: const Text('SEND TEST NOTIFICATION', style: TextStyle(color: AppTheme.primaryNeon, fontSize: 11.5, fontWeight: FontWeight.bold)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppTheme.primaryNeon.withValues(alpha: 0.5)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                await AlertService.requestPermission();
                await AlertService.sendNotification(
                  title: '✅ ArthOrb Alert Active',
                  message: 'Breakout notifications and haptic alerts are configured cleanly!',
                  force: true,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPolicyReferenceCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.purpleGlow.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.bolt, color: AppTheme.purpleGlow, size: 20),
              SizedBox(width: 8),
              Text(
                'NSE & NFO STRATEGY SPECIFICATION',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildPolicyRow('Equities (MIS)', '09:15-09:30 ORB • 5x Leverage • ROBO Bracket with 0.05 Tick'),
          const SizedBox(height: 6),
          _buildPolicyRow('Index Options', 'NIFTY (65 Qty / vol-scaled SL) • BANK NIFTY (30 Qty / vol-scaled SL)'),
          const SizedBox(height: 6),
          _buildPolicyRow('Live Parity', 'Live mode verifies NFO tokens via SmartAPI & uses broker LTP'),
          const SizedBox(height: 6),
          _buildPolicyRow('Theta Rollover', 'Rolls past 11:30 AM on Expiry Day (Thu/Wed) automatically'),
        ],
      ),
    );
  }

  Widget _buildPolicyRow(String title, String description) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.check_circle_outline, color: AppTheme.purpleGlow, size: 14),
        const SizedBox(width: 8),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: const TextStyle(fontSize: 11, color: Colors.white70),
              children: [
                TextSpan(text: '$title: ', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                TextSpan(text: description),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactSwitch(String label, bool val, ValueChanged<bool>? onChanged) {
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
        value: val,
        activeThumbColor: AppTheme.primaryNeon,
        onChanged: onChanged,
      ),
    );
  }

  Widget _buildInputField(
    String label,
    TextEditingController controller,
    bool obscure,
    String hint, {
    Widget? suffix,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11.5)),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          obscureText: obscure,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
            filled: true,
            fillColor: AppTheme.background,
            suffixIcon: suffix,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.surfaceBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.surfaceBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.primaryNeon),
            ),
          ),
        ),
      ],
    );
  }

  void _showLiveArmConfirmation() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppTheme.warningGold),
            SizedBox(width: 8),
            Text('Arm Live Angel One Bot?', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: const Text(
          'Live orders will execute automatically with real capital in your Angel One account upon confirmed breakouts (using verified tokens & RMS margin checks).\n\nProceed with arming Live Auto-Trading?',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(() => _isLiveArmed = true);
              _saveAll();
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryNeon, foregroundColor: Colors.black),
            child: const Text('Confirm & Arm Live'),
          ),
        ],
      ),
    );
  }

  Widget _buildAlgorithmicEdgeCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_graph, color: AppTheme.primaryNeon, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'ADVANCED ALGORITHMIC CONTROLS',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Whale accumulation surges, 5m EMA-9 technical trailing, and multi-leg option spreads.',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 10),
          _buildCompactSwitch(
            'Institutional Whale Volume Surges (RVOL >= 2.5x)',
            _enableWhaleAlerts,
            (v) => _updateToggle(() => _enableWhaleAlerts = v),
          ),
          _buildCompactSwitch(
            'Dynamic Technical Trailing Stop (5m EMA-9)',
            _enableTechnicalTrailing,
            (v) => _updateToggle(() => _enableTechnicalTrailing = v),
          ),
          _buildCompactSwitch(
            'Multi-Leg Option Spreads (Bull Call / Bear Put)',
            _enableOptionSpreads,
            (v) => _updateToggle(() => _enableOptionSpreads = v),
          ),
        ],
      ),
    );
  }

  /// Expandable Phase 0–4 gate editor.
  ///
  /// Values edit the local [_enhancements] copy only; the screen's existing
  /// Save button (or an execution-mode toggle) persists everything through
  /// `TradeSlotManager.updateConfig`, which serialises `TradingConfig.enhancements`.
  Widget _buildEnhancementGatesCard() {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.secondaryCyber.withValues(alpha: 0.4)),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          backgroundColor: Colors.transparent,
          collapsedBackgroundColor: Colors.transparent,
          shape: const Border(),
          collapsedShape: const Border(),
          iconColor: AppTheme.secondaryCyber,
          collapsedIconColor: AppTheme.textSecondary,
          leading: const Icon(
            Icons.auto_awesome,
            color: AppTheme.secondaryCyber,
            size: 20,
          ),
          title: const Text(
            'PROFIT ENHANCEMENT GATES',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
          subtitle: const Text(
            'Evidence-based selectivity, execution & analytics (Phase 0–4)',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
          ),
          children: [
            const Divider(height: 1),
            const SizedBox(height: 10),
            EnhancementSettingsPanel(
              config: _enhancements,
              onChanged: (EnhancementConfig next) =>
                  setState(() => _enhancements = next),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProSoundboardCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.warningGold.withValues(alpha: 0.4), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.volume_up_outlined, color: AppTheme.warningGold, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '🎙️ PRO TRADER SOUNDBOARD & VOICE COPILOT',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Floor acoustics, opening bell, cash register celebrations, and voice coach personalities.',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 10),
          _buildCompactSwitch(
            'Master Soundboard Audio',
            _enableSoundboard,
            (v) => _updateToggle(() => _enableSoundboard = v),
          ),
          _buildCompactSwitch(
            '🔔 09:15 Indian Market Opening Bell',
            _enableOpeningBell,
            _enableSoundboard ? (v) => _updateToggle(() => _enableOpeningBell = v) : null,
          ),
          _buildCompactSwitch(
            '💵 Cash Register Chime (+1.2R / 2.0R Target)',
            _enableCashRegister,
            _enableSoundboard ? (v) => _updateToggle(() => _enableCashRegister = v) : null,
          ),
          _buildCompactSwitch(
            '🚨 Risk Alarm (Loss Limit & Tilt Warning)',
            _enableRiskAlarm,
            _enableSoundboard ? (v) => _updateToggle(() => _enableRiskAlarm = v) : null,
          ),
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 10),
          const Text(
            'Voice Copilot Personality',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _buildPersonalityPill('strict', 'Strict Risk', Icons.security),
              const SizedBox(width: 6),
              _buildPersonalityPill('pit', 'Fast Pit', Icons.flash_on),
              const SizedBox(width: 6),
              _buildPersonalityPill('zen', 'Calm Zen', Icons.spa),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => AlertService.playRiskAlarm(durationMs: 2500),
                icon: const Icon(Icons.notifications_active, size: 15, color: AppTheme.dangerCoral),
                label: const Text('Test Alarm', style: TextStyle(fontSize: 11, color: AppTheme.dangerCoral, fontWeight: FontWeight.bold)),
              ),
              OutlinedButton.icon(
                onPressed: () => AlertService.stopAlarm(),
                icon: const Icon(Icons.volume_off, size: 15, color: Colors.white70),
                label: const Text('Silence / Stop', style: TextStyle(fontSize: 11, color: Colors.white70)),
              ),
              OutlinedButton.icon(
                onPressed: () => AlertService.playCashRegister(),
                icon: const Icon(Icons.attach_money, size: 15, color: AppTheme.primaryNeon),
                label: const Text('Test Chime', style: TextStyle(fontSize: 11, color: AppTheme.primaryNeon, fontWeight: FontWeight.bold)),
              ),
              OutlinedButton.icon(
                onPressed: () => AlertService.speakPersonality('target_hit', params: {'symbol': 'NIFTY'}),
                icon: const Icon(Icons.record_voice_over, size: 15, color: AppTheme.secondaryCyber),
                label: const Text('Test Voice', style: TextStyle(fontSize: 11, color: AppTheme.secondaryCyber, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPersonalityPill(String id, String label, IconData icon) {
    final bool isSelected = _voicePersonality == id;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => _voicePersonality = id);
          AlertService.voicePersonality = id;
          AlertService.savePreferences();
          AlertService.speakPersonality('opening_bell');
        },
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.secondaryCyber.withValues(alpha: 0.2) : AppTheme.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? AppTheme.secondaryCyber : AppTheme.surfaceBorder,
              width: isSelected ? 1.4 : 1.0,
            ),
          ),
          child: Column(
            children: [
              Icon(icon, size: 16, color: isSelected ? AppTheme.secondaryCyber : AppTheme.textMuted),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: isSelected ? Colors.white : AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Engine & Broker Settings'),
      ),
      body: const EngineSettingsView(isEmbedded: false),
    );
  }
}
