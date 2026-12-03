import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/models/active_trade.dart';
import 'package:day_trader_mobile/models/trading_config.dart';
import 'package:day_trader_mobile/services/alert_service.dart';
import 'package:day_trader_mobile/services/trade_slot_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    TradeSlotManager.config = TradingConfig(
      enableDailyProfitCap: true,
      dailyProfitCap: 2500.0,
      enableAntiTiltCooldown: true,
      consecutiveLossLimit: 2,
      antiTiltCooldownMinutes: 45,
      enableLunchDeadZoneFilter: true,
      lunchDeadZoneStart: '11:30',
      lunchDeadZoneEnd: '13:15',
      staggeredExitsEnabled: true,
      isAutoPaperTrading: true,
    );
    await TradeSlotManager.resetDailySession();
  });

  tearDown(() async {
    await TradeSlotManager.resetDailySession();
  });

  group('Behavioral Discipline & Risk Circuits', () {
    test('Daily profit cap circuit auto-locks terminal when net profit hits goal', () {
      TradeSlotManager.config = TradeSlotManager.config.copyWith(enableLunchDeadZoneFilter: false);
      expect(TradeSlotManager.isDailyProfitCapReached, isFalse);
      expect(TradeSlotManager.canTakeNewTrade, isTrue);

      TradeSlotManager.dailyRealizedPnl = 2500.0;
      expect(TradeSlotManager.isDailyProfitCapReached, isTrue);
      expect(TradeSlotManager.canTakeNewTrade, isFalse);

      TradeSlotManager.dailyRealizedPnl = 3100.0;
      expect(TradeSlotManager.isDailyProfitCapReached, isTrue);
      expect(TradeSlotManager.canTakeNewTrade, isFalse);
    });

    test('Anti-tilt cooldown pauses trading terminal after consecutive losses', () {
      expect(TradeSlotManager.isAntiTiltCooldownActive, isFalse);
      expect(TradeSlotManager.antiTiltMinutesRemaining, 0);

      TradeSlotManager.consecutiveLossesToday = 2;
      TradeSlotManager.antiTiltCooldownUntil = DateTime.now().add(const Duration(minutes: 45));

      expect(TradeSlotManager.isAntiTiltCooldownActive, isTrue);
      expect(TradeSlotManager.antiTiltMinutesRemaining, greaterThanOrEqualTo(44));
      expect(TradeSlotManager.canTakeNewTrade, isFalse);
    });

    test('Lunch dead-zone filter correctly identifies 11:30 to 13:15 IST chop window', () {
      // 12:00 PM IST is within dead-zone
      final noonIst = DateTime.utc(2026, 11, 27, 6, 30); // 06:30 UTC = 12:00 IST
      expect(TradeSlotManager.isWithinLunchDeadZone(noonIst), isTrue);

      // 10:00 AM IST is outside dead-zone
      final morningIst = DateTime.utc(2026, 11, 27, 4, 30); // 04:30 UTC = 10:00 IST
      expect(TradeSlotManager.isWithinLunchDeadZone(morningIst), isFalse);

      // 14:00 PM IST is outside dead-zone
      final afternoonIst = DateTime.utc(2026, 11, 27, 8, 30); // 08:30 UTC = 14:00 IST
      expect(TradeSlotManager.isWithinLunchDeadZone(afternoonIst), isFalse);
    });

    test('ActiveTrade staggerStage serializes and updates properly', () {
      final trade = ActiveTrade(
        orderId: 'SIM_1',
        uniqueOrderId: 'SIM_1',
        ticker: 'RELIANCE.NS',
        tradingSymbol: 'RELIANCE-EQ',
        symbolToken: '2885',
        action: 'BUY',
        quantity: 10,
        entryPrice: 2500.0,
        stopLossPrice: 2475.0,
        targetPrice: 2550.0,
        trailingJump: 1.0,
        status: 'OPEN',
        timestamp: '2026-11-27 10:00:00',
        staggerStage: 1,
      );

      expect(trade.staggerStage, 1);
      final json = trade.toJson();
      expect(json['staggerStage'], 1);

      final fromJson = ActiveTrade.fromJson(json);
      expect(fromJson.staggerStage, 1);

      final updated = fromJson.copyWith(staggerStage: 2);
      expect(updated.staggerStage, 2);
    });

    test('Soundboard & Risk Alarm allows silencing and toggling audio controls', () async {
      expect(AlertService.enableSoundboard, isTrue);
      expect(AlertService.enableRiskAlarm, isTrue);

      // Simulate risk alarm sounding
      AlertService.isAlarmSounding = true;
      expect(AlertService.isAlarmSounding, isTrue);

      // User taps "STOP ALARM / SILENCE" button
      await AlertService.stopAlarm();
      expect(AlertService.isAlarmSounding, isFalse);

      // Verify personality switching
      AlertService.voicePersonality = 'pit';
      expect(AlertService.voicePersonality, 'pit');
      AlertService.voicePersonality = 'zen';
      expect(AlertService.voicePersonality, 'zen');
      AlertService.voicePersonality = 'strict';
      expect(AlertService.voicePersonality, 'strict');
    });

    test('TradingConfig supports Technical Trailing, Whale Alerts, and Option Spreads', () {
      final config = TradingConfig(
        enableTechnicalTrailing: true,
        technicalTrailingType: 'EMA9',
        enableWhaleAlerts: true,
        enableOptionSpreads: true,
      );

      expect(config.enableTechnicalTrailing, isTrue);
      expect(config.technicalTrailingType, 'EMA9');
      expect(config.enableWhaleAlerts, isTrue);
      expect(config.enableOptionSpreads, isTrue);

      final json = config.toJson();
      expect(json['enableTechnicalTrailing'], isTrue);
      expect(json['enableWhaleAlerts'], isTrue);
      expect(json['enableOptionSpreads'], isTrue);

      final fromJson = TradingConfig.fromJson(json);
      expect(fromJson.enableTechnicalTrailing, isTrue);
      expect(fromJson.enableWhaleAlerts, isTrue);
      expect(fromJson.enableOptionSpreads, isTrue);
    });

    test('Existing open trade still gets Auto-Breakeven during Lunch Dead-Zone', () async {
      TradeSlotManager.config = TradeSlotManager.config.copyWith(
        enableLunchDeadZoneFilter: true,
        autoBreakevenEnabled: true,
        trailingSlEnabled: true,
      );

      final openTrade = ActiveTrade(
        orderId: 'SIM_LUNCH',
        uniqueOrderId: 'SIM_LUNCH',
        ticker: 'INFY.NS',
        tradingSymbol: 'INFY-EQ',
        symbolToken: '1594',
        action: 'BUY',
        quantity: 10,
        entryPrice: 1500.0,
        stopLossPrice: 1490.0, // 1R = 10.0
        targetPrice: 1520.0,   // 2R = 20.0
        trailingJump: 0.5,
        status: 'OPEN',
        timestamp: '2026-12-01 11:25:00',
        isSimulation: true,
      );
      TradeSlotManager.activeTrades.add(openTrade);

      // Price surges to +1.0R (1510.0)
      await TradeSlotManager.updateLiveTick('INFY.NS', 1510.0);
      expect(TradeSlotManager.activeTrades.first.stopLossPrice, greaterThanOrEqualTo(1500.0));
    });

    test('Freshly placed NFO option trade does NOT trigger 45m Theta-Bleed Timeout immediately', () async {
      final istUtc = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
      String pad(int n) => n.toString().padLeft(2, '0');
      final nowIstStr =
          '${istUtc.year}-${pad(istUtc.month)}-${pad(istUtc.day)} ${pad(istUtc.hour)}:${pad(istUtc.minute)}:${pad(istUtc.second)}';

      final freshOption = ActiveTrade(
        orderId: 'OPT_SIM_FRESH',
        uniqueOrderId: 'OPT_SIM_FRESH',
        ticker: '^NSEI',
        tradingSymbol: 'NIFTY08DEC2625600PE',
        symbolToken: '12345',
        action: 'BUY',
        quantity: 75,
        entryPrice: 192.0,
        stopLossPrice: 170.0,
        targetPrice: 236.0,
        trailingJump: 1.0,
        status: 'OPEN',
        timestamp: nowIstStr,
        isSimulation: true,
        segment: 'NFO',
      );
      TradeSlotManager.activeTrades.add(freshOption);

      await TradeSlotManager.updateLiveTick('^NSEI', 191.60);
      expect(TradeSlotManager.activeTrades.length, 1);
      expect(TradeSlotManager.activeTrades.first.uniqueOrderId, 'OPT_SIM_FRESH');
    });
  });
}