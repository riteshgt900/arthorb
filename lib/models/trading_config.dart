import 'enhancement_config.dart';

class TradingConfig {
  final String apiKey;
  final String clientCode;
  final String passwordOrMpin;
  final String totpSecret;
  final bool isLiveTrading; // false = Paper Trading / Simulation, true = Live Angel One
  final bool isAutoTradeArmed; // Master Auto-Trade switch (Live or Autopilot)
  final bool isAutoPaperTrading; // Autonomous Paper Autopilot (09:15 - 15:30)
  final bool keepScreenAwake; // Keep screen on during trading session
  final int maxConcurrentTrades; // Default 1 (concurrency guard limit)
  final double maxDailyLoss; // Circuit breaker limit (e.g. 1500)
  final int maxTradesPerDay; // Max daily trades limit (e.g. 2)
  final double defaultRiskReward; // Default 2.0R
  final bool trailingSlEnabled;
  final double trailingJump;
  final String squareOffCutoff; // Default "15:15"
  final bool autoBreakevenEnabled; // Auto move SL to entry at +1.0R
  final bool partialScaleOutEnabled; // Bank 50% lots at +1.5R (Simulation equities)
  final bool slippageFilterEnabled; // Reject if drifted past maxDriftPct
  final double maxDriftPct; // Max allowed breakout drift (e.g. 0.45%)
  final double minRvol; // Minimum Relative Volume required (e.g. 1.0x)
  final bool dualRegimeEnabled; // Trade both Trend Breakout + Range Fade
  final bool enableEquitiesRadar; // Show / scan NSE Equities in Radar
  final bool enableNiftyOptions; // Show / scan NIFTY 50 Options
  final bool enableBankNiftyOptions; // Show / scan BANKNIFTY Options
  final bool keepAppRunningInBackground; // Keep foreground service & wake lock active
  final bool enableVoiceCopilot; // Native voice audio trade announcements
  final bool enableHapticFeedback; // Tactile haptic feedback on trade execution/exits
  final bool profitRetentionEnabled; // Protect morning gains from afternoon drawdown
  final double profitRetentionThreshold; // Min peak profit required to activate circuit (e.g. 1500)
  final double profitRetentionPct; // Percentage of peak profit locked in safe reserve (e.g. 60%)
  final bool enableDailyProfitCap; // Lock terminal once daily net profit goal is achieved
  final double dailyProfitCap; // Target profit to lock terminal (e.g. 2500)
  final bool enableAntiTiltCooldown; // Cool-off break after N consecutive losses
  final int consecutiveLossLimit; // Number of consecutive losses before timeout (e.g. 2)
  final int antiTiltCooldownMinutes; // Cooldown duration in minutes (e.g. 45)
  final bool enableLunchDeadZoneFilter; // Pause entries during 11:30 - 13:15 IST lunch chop
  final String lunchDeadZoneStart; // "11:30"
  final String lunchDeadZoneEnd; // "13:15"
  final bool staggeredExitsEnabled; // Multi-lot scaling (+1.2R, +2.0R, trailing runner)
  final bool enableTechnicalTrailing; // Trail along 5m EMA-9 or SuperTrend
  final String technicalTrailingType; // "EMA9" | "SUPERTREND"
  final bool enableWhaleAlerts; // Institutional volume surge & VWAP flow
  final bool enableOptionSpreads; // Vertical Bull Call / Bear Put spreads
  final EnhancementConfig enhancements; // Phase 0-4 profit-enhancement gates

  TradingConfig({
    this.apiKey = '',
    this.clientCode = '',
    this.passwordOrMpin = '',
    this.totpSecret = '',
    this.isLiveTrading = false,
    this.isAutoTradeArmed = false,
    this.isAutoPaperTrading = false,
    this.keepScreenAwake = true,
    this.maxConcurrentTrades = 1,
    this.maxDailyLoss = 1500.0,
    this.maxTradesPerDay = 2,
    this.defaultRiskReward = 2.0,
    this.trailingSlEnabled = true,
    this.trailingJump = 0.85,
    this.squareOffCutoff = '15:15',
    this.autoBreakevenEnabled = true,
    this.partialScaleOutEnabled = true,
    this.slippageFilterEnabled = true,
    this.maxDriftPct = 0.45,
    this.minRvol = 1.0,
    this.dualRegimeEnabled = true,
    this.enableEquitiesRadar = true,
    this.enableNiftyOptions = true,
    this.enableBankNiftyOptions = true,
    this.keepAppRunningInBackground = true,
    this.enableVoiceCopilot = true,
    this.enableHapticFeedback = true,
    this.profitRetentionEnabled = true,
    this.profitRetentionThreshold = 1500.0,
    this.profitRetentionPct = 60.0,
    this.enableDailyProfitCap = true,
    this.dailyProfitCap = 2500.0,
    this.enableAntiTiltCooldown = true,
    this.consecutiveLossLimit = 2,
    this.antiTiltCooldownMinutes = 45,
    this.enableLunchDeadZoneFilter = true,
    this.lunchDeadZoneStart = '11:30',
    this.lunchDeadZoneEnd = '13:15',
    this.staggeredExitsEnabled = false,
    this.enableTechnicalTrailing = false,
    this.technicalTrailingType = 'EMA9',
    this.enableWhaleAlerts = true,
    this.enableOptionSpreads = false,
    this.enhancements = const EnhancementConfig(),
  });

  bool get hasValidCredentials =>
      apiKey.trim().isNotEmpty &&
      clientCode.trim().isNotEmpty &&
      passwordOrMpin.trim().isNotEmpty &&
      totpSecret.trim().isNotEmpty;

  bool get isLiveArmed => isLiveTrading && isAutoTradeArmed && !isAutoPaperTrading;
  bool get isPaperAutopilotActive => isAutoPaperTrading && !isLiveTrading;

  String get executionModeLabel {
    if (isLiveArmed) return 'LIVE ANGEL ONE';
    if (isLiveTrading) return 'LIVE (MANUAL)';
    if (isPaperAutopilotActive) return 'PAPER AUTOPILOT';
    if (isAutoTradeArmed) return 'PAPER ARMED';
    return 'ALERTS ONLY';
  }

  Map<String, dynamic> toJson() => {
    'apiKey': apiKey,
    'clientCode': clientCode,
    'passwordOrMpin': passwordOrMpin,
    'totpSecret': totpSecret,
    'isLiveTrading': isLiveTrading,
    'isAutoTradeArmed': isAutoTradeArmed,
    'isAutoPaperTrading': isAutoPaperTrading,
    'keepScreenAwake': keepScreenAwake,
    'maxConcurrentTrades': maxConcurrentTrades,
    'maxDailyLoss': maxDailyLoss,
    'maxTradesPerDay': maxTradesPerDay,
    'defaultRiskReward': defaultRiskReward,
    'trailingSlEnabled': trailingSlEnabled,
    'trailingJump': trailingJump,
    'squareOffCutoff': squareOffCutoff,
    'autoBreakevenEnabled': autoBreakevenEnabled,
    'partialScaleOutEnabled': partialScaleOutEnabled,
    'slippageFilterEnabled': slippageFilterEnabled,
    'maxDriftPct': maxDriftPct,
    'minRvol': minRvol,
    'dualRegimeEnabled': dualRegimeEnabled,
    'enableEquitiesRadar': enableEquitiesRadar,
    'enableNiftyOptions': enableNiftyOptions,
    'enableBankNiftyOptions': enableBankNiftyOptions,
    'keepAppRunningInBackground': keepAppRunningInBackground,
    'enableVoiceCopilot': enableVoiceCopilot,
    'enableHapticFeedback': enableHapticFeedback,
    'profitRetentionEnabled': profitRetentionEnabled,
    'profitRetentionThreshold': profitRetentionThreshold,
    'profitRetentionPct': profitRetentionPct,
    'enableDailyProfitCap': enableDailyProfitCap,
    'dailyProfitCap': dailyProfitCap,
    'enableAntiTiltCooldown': enableAntiTiltCooldown,
    'consecutiveLossLimit': consecutiveLossLimit,
    'antiTiltCooldownMinutes': antiTiltCooldownMinutes,
    'enableLunchDeadZoneFilter': enableLunchDeadZoneFilter,
    'lunchDeadZoneStart': lunchDeadZoneStart,
    'lunchDeadZoneEnd': lunchDeadZoneEnd,
    'staggeredExitsEnabled': staggeredExitsEnabled,
    'enableTechnicalTrailing': enableTechnicalTrailing,
    'technicalTrailingType': technicalTrailingType,
    'enableWhaleAlerts': enableWhaleAlerts,
    'enableOptionSpreads': enableOptionSpreads,
    'enhancements': enhancements.toJson(),
  };

  factory TradingConfig.fromJson(Map<String, dynamic> json) => TradingConfig(
    apiKey: json['apiKey'] ?? '',
    clientCode: json['clientCode'] ?? '',
    passwordOrMpin: json['passwordOrMpin'] ?? '',
    totpSecret: json['totpSecret'] ?? '',
    isLiveTrading: json['isLiveTrading'] ?? false,
    isAutoTradeArmed: json['isAutoTradeArmed'] ?? false,
    isAutoPaperTrading: json['isAutoPaperTrading'] ?? false,
    keepScreenAwake: json['keepScreenAwake'] ?? true,
    maxConcurrentTrades: json['maxConcurrentTrades'] ?? 1,
    maxDailyLoss: (json['maxDailyLoss'] as num?)?.toDouble() ?? 1500.0,
    maxTradesPerDay: json['maxTradesPerDay'] ?? 2,
    defaultRiskReward: (json['defaultRiskReward'] as num?)?.toDouble() ?? 2.0,
    trailingSlEnabled: json['trailingSlEnabled'] ?? true,
    trailingJump: (json['trailingJump'] as num?)?.toDouble() ?? 0.85,
    squareOffCutoff: json['squareOffCutoff'] ?? '15:15',
    autoBreakevenEnabled: json['autoBreakevenEnabled'] ?? true,
    partialScaleOutEnabled: json['partialScaleOutEnabled'] ?? true,
    slippageFilterEnabled: json['slippageFilterEnabled'] ?? true,
    maxDriftPct: (json['maxDriftPct'] as num?)?.toDouble() ?? 0.45,
    minRvol: (json['minRvol'] as num?)?.toDouble() ?? 1.0,
    dualRegimeEnabled: json['dualRegimeEnabled'] ?? true,
    enableEquitiesRadar: json['enableEquitiesRadar'] ?? true,
    enableNiftyOptions: json['enableNiftyOptions'] ?? true,
    enableBankNiftyOptions: json['enableBankNiftyOptions'] ?? true,
    keepAppRunningInBackground: json['keepAppRunningInBackground'] ?? true,
    enableVoiceCopilot: json['enableVoiceCopilot'] ?? true,
    enableHapticFeedback: json['enableHapticFeedback'] ?? true,
    profitRetentionEnabled: json['profitRetentionEnabled'] ?? true,
    profitRetentionThreshold: (json['profitRetentionThreshold'] as num?)?.toDouble() ?? 1500.0,
    profitRetentionPct: (json['profitRetentionPct'] as num?)?.toDouble() ?? 60.0,
    enableDailyProfitCap: json['enableDailyProfitCap'] ?? true,
    dailyProfitCap: (json['dailyProfitCap'] as num?)?.toDouble() ?? 2500.0,
    enableAntiTiltCooldown: json['enableAntiTiltCooldown'] ?? true,
    consecutiveLossLimit: json['consecutiveLossLimit'] ?? 2,
    antiTiltCooldownMinutes: json['antiTiltCooldownMinutes'] ?? 45,
    enableLunchDeadZoneFilter: json['enableLunchDeadZoneFilter'] ?? true,
    lunchDeadZoneStart: json['lunchDeadZoneStart'] ?? '11:30',
    lunchDeadZoneEnd: json['lunchDeadZoneEnd'] ?? '13:15',
    staggeredExitsEnabled: json['staggeredExitsEnabled'] ?? false,
    enableTechnicalTrailing: json['enableTechnicalTrailing'] ?? false,
    technicalTrailingType: json['technicalTrailingType'] ?? 'EMA9',
    enableWhaleAlerts: json['enableWhaleAlerts'] ?? true,
    enableOptionSpreads: json['enableOptionSpreads'] ?? false,
    enhancements: json['enhancements'] is Map
        ? EnhancementConfig.fromJson(Map<String, dynamic>.from(json['enhancements'] as Map))
        : const EnhancementConfig(),
  );

  TradingConfig copyWith({
    String? apiKey,
    String? clientCode,
    String? passwordOrMpin,
    String? totpSecret,
    bool? isLiveTrading,
    bool? isAutoTradeArmed,
    bool? isAutoPaperTrading,
    bool? keepScreenAwake,
    int? maxConcurrentTrades,
    double? maxDailyLoss,
    int? maxTradesPerDay,
    double? defaultRiskReward,
    bool? trailingSlEnabled,
    double? trailingJump,
    String? squareOffCutoff,
    bool? autoBreakevenEnabled,
    bool? partialScaleOutEnabled,
    bool? slippageFilterEnabled,
    double? maxDriftPct,
    double? minRvol,
    bool? dualRegimeEnabled,
    bool? enableEquitiesRadar,
    bool? enableNiftyOptions,
    bool? enableBankNiftyOptions,
    bool? keepAppRunningInBackground,
    bool? enableVoiceCopilot,
    bool? enableHapticFeedback,
    bool? profitRetentionEnabled,
    double? profitRetentionThreshold,
    double? profitRetentionPct,
    bool? enableDailyProfitCap,
    double? dailyProfitCap,
    bool? enableAntiTiltCooldown,
    int? consecutiveLossLimit,
    int? antiTiltCooldownMinutes,
    bool? enableLunchDeadZoneFilter,
    String? lunchDeadZoneStart,
    String? lunchDeadZoneEnd,
    bool? staggeredExitsEnabled,
    bool? enableTechnicalTrailing,
    String? technicalTrailingType,
    bool? enableWhaleAlerts,
    bool? enableOptionSpreads,
    EnhancementConfig? enhancements,
  }) {
    return TradingConfig(
      apiKey: apiKey ?? this.apiKey,
      clientCode: clientCode ?? this.clientCode,
      passwordOrMpin: passwordOrMpin ?? this.passwordOrMpin,
      totpSecret: totpSecret ?? this.totpSecret,
      isLiveTrading: isLiveTrading ?? this.isLiveTrading,
      isAutoTradeArmed: isAutoTradeArmed ?? this.isAutoTradeArmed,
      isAutoPaperTrading: isAutoPaperTrading ?? this.isAutoPaperTrading,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
      maxConcurrentTrades: maxConcurrentTrades ?? this.maxConcurrentTrades,
      maxDailyLoss: maxDailyLoss ?? this.maxDailyLoss,
      maxTradesPerDay: maxTradesPerDay ?? this.maxTradesPerDay,
      defaultRiskReward: defaultRiskReward ?? this.defaultRiskReward,
      trailingSlEnabled: trailingSlEnabled ?? this.trailingSlEnabled,
      trailingJump: trailingJump ?? this.trailingJump,
      squareOffCutoff: squareOffCutoff ?? this.squareOffCutoff,
      autoBreakevenEnabled: autoBreakevenEnabled ?? this.autoBreakevenEnabled,
      partialScaleOutEnabled: partialScaleOutEnabled ?? this.partialScaleOutEnabled,
      slippageFilterEnabled: slippageFilterEnabled ?? this.slippageFilterEnabled,
      maxDriftPct: maxDriftPct ?? this.maxDriftPct,
      minRvol: minRvol ?? this.minRvol,
      dualRegimeEnabled: dualRegimeEnabled ?? this.dualRegimeEnabled,
      enableEquitiesRadar: enableEquitiesRadar ?? this.enableEquitiesRadar,
      enableNiftyOptions: enableNiftyOptions ?? this.enableNiftyOptions,
      enableBankNiftyOptions: enableBankNiftyOptions ?? this.enableBankNiftyOptions,
      keepAppRunningInBackground: keepAppRunningInBackground ?? this.keepAppRunningInBackground,
      enableVoiceCopilot: enableVoiceCopilot ?? this.enableVoiceCopilot,
      enableHapticFeedback: enableHapticFeedback ?? this.enableHapticFeedback,
      profitRetentionEnabled: profitRetentionEnabled ?? this.profitRetentionEnabled,
      profitRetentionThreshold: profitRetentionThreshold ?? this.profitRetentionThreshold,
      profitRetentionPct: profitRetentionPct ?? this.profitRetentionPct,
      enableDailyProfitCap: enableDailyProfitCap ?? this.enableDailyProfitCap,
      dailyProfitCap: dailyProfitCap ?? this.dailyProfitCap,
      enableAntiTiltCooldown: enableAntiTiltCooldown ?? this.enableAntiTiltCooldown,
      consecutiveLossLimit: consecutiveLossLimit ?? this.consecutiveLossLimit,
      antiTiltCooldownMinutes: antiTiltCooldownMinutes ?? this.antiTiltCooldownMinutes,
      enableLunchDeadZoneFilter: enableLunchDeadZoneFilter ?? this.enableLunchDeadZoneFilter,
      lunchDeadZoneStart: lunchDeadZoneStart ?? this.lunchDeadZoneStart,
      lunchDeadZoneEnd: lunchDeadZoneEnd ?? this.lunchDeadZoneEnd,
      staggeredExitsEnabled: staggeredExitsEnabled ?? this.staggeredExitsEnabled,
      enableTechnicalTrailing: enableTechnicalTrailing ?? this.enableTechnicalTrailing,
      technicalTrailingType: technicalTrailingType ?? this.technicalTrailingType,
      enableWhaleAlerts: enableWhaleAlerts ?? this.enableWhaleAlerts,
      enableOptionSpreads: enableOptionSpreads ?? this.enableOptionSpreads,
      enhancements: enhancements ?? this.enhancements,
    );
  }
}
