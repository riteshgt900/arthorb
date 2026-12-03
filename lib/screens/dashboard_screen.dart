import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/market.dart';
import '../models/option_candidate.dart';
import '../services/alert_service.dart';
import '../services/angel_api_service.dart';
import '../services/option_chain_service.dart';
import '../services/storage_service.dart';
import '../services/trade_slot_manager.dart';
import '../services/trading_engine.dart';
import '../theme/app_theme.dart';
import '../widgets/active_trade_card.dart';
import '../widgets/analytics_sheet.dart';
import '../widgets/breakout_proximity_gauge.dart';
import '../widgets/market_phase_hud.dart';
import '../widgets/options_radar_view.dart';
import '../widgets/range_tunnel_chart.dart';
import 'settings_screen.dart';

enum TradingSegment { equityStocks, indexOptions }

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static const MethodChannel _platform = MethodChannel('com.arthorb.trader/channel');

  static const String _prefsBudgetKey = 'arthorb_india_budget';
  static const String _prefsRrKey = 'arthorb_reward_risk';
  static const String _prefsOptIndexKey = 'arthorb_option_index';
  static const String _prefsOptMoneynessKey = 'arthorb_option_moneyness';
  static const String _prefsPrivacyKey = 'arthorb_privacy_mode';

  final MarketConfig _config = MarketConfig.india;
  int _navIndex = 0; // 0: Radar, 1: Positions, 2: Journal, 3: Engine
  TradingSegment _segment = TradingSegment.equityStocks;
  bool _isPrivacyMode = false;

  String _mask(String val) => _isPrivacyMode ? '₹••••••' : val;

  NiftyOptionCandidate? _optionCandidate;
  bool _isOptionCallSelected = true;
  OptionIndex _selectedOptionIndex = OptionIndex.nifty50;
  OptionMoneyness _selectedOptionMoneyness = OptionMoneyness.atm;
  bool _isOptionChainExpanded = false;

  double _capitalBudget = MarketConfig.india.defaultBudget;
  double? _angelLiveCash;
  double _rewardRisk = 2.0;
  bool _isLoading = false;
  bool _isSilentRefreshing = false;
  DateTime? _lastDataFetchTime;
  final bool _simulateTrigger = false;
  StockCandidate? _topCandidate;
  List<StockCandidate> _runnersUp = [];

  String? _recentlyCopiedKey;
  Timer? _copyTimer;
  Timer? _autoRefreshTimer;

  final NumberFormat _currencyFormat = NumberFormat('#,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    TradeSlotManager.addListener(_onSlotManagerChanged);
    AlertService.addListener(_onSlotManagerChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadPersistedPreferences();
      await TradeSlotManager.initialize();
      await AlertService.requestPermission();
      await _syncLiveAngelBalanceIfEnabled();
      if (mounted) setState(() {});
    });

    _refreshMarketData();

    // Auto-refresh continuously every 3 seconds for high-frequency live data & breakout execution
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted && !_isLoading && !_isSilentRefreshing) {
        _silentRefresh();
      }
    });
  }

  Future<void> _loadPersistedPreferences() async {
    final savedBudget = await StorageService.getDouble(_prefsBudgetKey, defaultValue: 6000.0);
    final savedRr = await StorageService.getDouble(_prefsRrKey, defaultValue: 2.0);
    final savedIdx = await StorageService.getInt(_prefsOptIndexKey, defaultValue: 0);
    final savedMon = await StorageService.getInt(_prefsOptMoneynessKey, defaultValue: 1);
    final savedPrivacy = await StorageService.getBool(_prefsPrivacyKey, defaultValue: false);

    if (mounted) {
      setState(() {
        _capitalBudget = savedBudget > 0 ? savedBudget : 6000.0;
        _rewardRisk = [1.5, 2.0, 2.5, 3.0].contains(savedRr) ? savedRr : 2.0;
        _selectedOptionIndex = OptionIndex.values[savedIdx.clamp(0, OptionIndex.values.length - 1)];
        _selectedOptionMoneyness =
            OptionMoneyness.values[savedMon.clamp(0, OptionMoneyness.values.length - 1)];
        _isPrivacyMode = savedPrivacy;
      });
    }
  }

  Future<void> _syncLiveAngelBalanceIfEnabled() async {
    if (TradeSlotManager.config.isLiveTrading && TradeSlotManager.config.hasValidCredentials) {
      final cash = await AngelApiService.getAvailableCash(TradeSlotManager.config);
      if (cash != null && mounted) {
        setState(() => _angelLiveCash = cash);
      }
    }
  }

  void _onSlotManagerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    TradeSlotManager.removeListener(_onSlotManagerChanged);
    AlertService.removeListener(_onSlotManagerChanged);
    _copyTimer?.cancel();
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _silentRefresh() async {
    if (_isSilentRefreshing) return;
    _isSilentRefreshing = true;
    try {
      final primarySym = _topCandidate != null && _config.symbols.contains(_topCandidate!.symbol)
          ? _topCandidate!.symbol
          : _config.symbols.first;

      // 1. Fetch primary candidate & NIFTY/BANKNIFTY option candidate concurrently
      final topFuture = TradingEngine.fetchCandidate(
        primarySym,
        _config,
        simulateTrigger: _simulateTrigger,
        rewardRisk: _rewardRisk,
        tradingConfig: TradeSlotManager.config,
      );

      final activeIndex = (!TradeSlotManager.config.enableBankNiftyOptions && TradeSlotManager.config.enableNiftyOptions)
          ? OptionIndex.nifty50
          : ((TradeSlotManager.config.enableBankNiftyOptions && !TradeSlotManager.config.enableNiftyOptions)
              ? OptionIndex.bankNifty
              : _selectedOptionIndex);

      final optFuture = TradingEngine.fetchNiftyOptionCandidate(
        simulateTrigger: _simulateTrigger,
        rewardRisk: _rewardRisk,
        index: activeIndex,
        moneyness: _selectedOptionMoneyness,
      );

      // 2. Also refresh top 5 runner candidates concurrently so quotes and breakout conditions stay live
      final candidateSymbols = _config.symbols.where((s) => s != primarySym).take(5).toList();
      final runnersFuture = Future.wait(
        candidateSymbols.map((sym) => TradingEngine.fetchCandidate(
              sym,
              _config,
              rewardRisk: _rewardRisk,
              tradingConfig: TradeSlotManager.config,
            )),
      );

      final results = await Future.wait([topFuture, optFuture, runnersFuture]);
      final top = results[0] as StockCandidate;
      final opt = results[1] as NiftyOptionCandidate;
      final runners = List<StockCandidate>.from(results[2] as List);

      runners.sort((a, b) {
        if (a.isTriggered && !b.isTriggered) return -1;
        if (!a.isTriggered && b.isTriggered) return 1;
        return a.distanceToBreakoutPct.compareTo(b.distanceToBreakoutPct);
      });

      if (mounted) {
        setState(() {
          _topCandidate = top;
          _optionCandidate = opt;
          _runnersUp = runners;
          _lastDataFetchTime = DateTime.now();
        });

        // Continuous Autopilot Execution (unrestricted by UI view/segment)
        // 1. Evaluate NIFTY / BANKNIFTY Options Autopilot
        if (TradeSlotManager.config.enableNiftyOptions || TradeSlotManager.config.enableBankNiftyOptions) {
          _evaluateOptionAlerts(opt);
        }

        // 2. Evaluate Primary Equity Candidate Autopilot
        if (TradeSlotManager.config.enableEquitiesRadar) {
          _evaluateAlerts(top);

          // 3. Evaluate Runner-up Equity Candidates Autopilot
          if (TradeSlotManager.canTakeNewTrade) {
            for (final r in runners) {
              TradeSlotManager.updateLiveTick(r.symbol, r.currentPrice);
              if (r.isTriggered) {
                _evaluateAlerts(r);
                break;
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[ArthOrb] Silent refresh error: $e');
    } finally {
      _isSilentRefreshing = false;
    }
  }

  Future<void> _refreshMarketData() async {
    setState(() => _isLoading = true);

    final primarySym = _topCandidate != null && _config.symbols.contains(_topCandidate!.symbol)
        ? _topCandidate!.symbol
        : _config.symbols.first;

    final topFuture = TradingEngine.fetchCandidate(
      primarySym,
      _config,
      simulateTrigger: _simulateTrigger,
      rewardRisk: _rewardRisk,
      tradingConfig: TradeSlotManager.config,
    );

    final activeIndex = (!TradeSlotManager.config.enableBankNiftyOptions && TradeSlotManager.config.enableNiftyOptions)
        ? OptionIndex.nifty50
        : ((TradeSlotManager.config.enableBankNiftyOptions && !TradeSlotManager.config.enableNiftyOptions)
            ? OptionIndex.bankNifty
            : _selectedOptionIndex);

    final optFuture = TradingEngine.fetchNiftyOptionCandidate(
      simulateTrigger: _simulateTrigger,
      rewardRisk: _rewardRisk,
      index: activeIndex,
      moneyness: _selectedOptionMoneyness,
    );

    final candidateSymbols = _config.symbols.where((s) => s != primarySym).take(10).toList();
    final runnersFuture = Future.wait(
      candidateSymbols.map((sym) => TradingEngine.fetchCandidate(
            sym,
            _config,
            rewardRisk: _rewardRisk,
            tradingConfig: TradeSlotManager.config,
          )),
    );

    final results = await Future.wait([topFuture, optFuture, runnersFuture]);
    final top = results[0] as StockCandidate;
    final opt = results[1] as NiftyOptionCandidate;
    final runners = List<StockCandidate>.from(results[2] as List);

    runners.sort((a, b) {
      if (a.isTriggered && !b.isTriggered) return -1;
      if (!a.isTriggered && b.isTriggered) return 1;
      return a.distanceToBreakoutPct.compareTo(b.distanceToBreakoutPct);
    });

    if (mounted) {
      setState(() {
        _topCandidate = top;
        _runnersUp = runners;
        _optionCandidate = opt;
        _isLoading = false;
        _lastDataFetchTime = DateTime.now();
      });

      // Continuous Autopilot Execution (unrestricted by UI view/segment)
      if (TradeSlotManager.config.enableNiftyOptions || TradeSlotManager.config.enableBankNiftyOptions) {
        _evaluateOptionAlerts(opt);
      }

      if (TradeSlotManager.config.enableEquitiesRadar) {
        _evaluateAlerts(top);
        if (TradeSlotManager.canTakeNewTrade) {
          for (final r in runners) {
            TradeSlotManager.updateLiveTick(r.symbol, r.currentPrice);
            if (r.isTriggered) {
              _evaluateAlerts(r);
              break;
            }
          }
        }
      }
    }
  }

  void _evaluateOptionAlerts(NiftyOptionCandidate opt) {
    final isBankNifty = opt.index == OptionIndex.bankNifty;
    final isEnabled = isBankNifty
        ? TradeSlotManager.config.enableBankNiftyOptions
        : TradeSlotManager.config.enableNiftyOptions;
    if (!isEnabled) return;

    if (opt.isTriggered) {
      if (AlertService.alertsEnabled && AlertService.breakoutAlerts) {
        AlertService.sendNotification(
          title: '⚡ ${opt.index.displayName} BREAKOUT: ${opt.selectedContract.tradingSymbol}',
          message:
              'Spot ₹${opt.spotPrice.toStringAsFixed(1)} | 1 Lot ${opt.selectedContract.optionType} Entry ₹${opt.selectedContract.entryPrice.toStringAsFixed(2)} | SL ₹${opt.selectedContract.stopLossPrice.toStringAsFixed(2)}',
          alertKey: 'opt_breakout_${opt.selectedContract.tradingSymbol}',
        );
      }

      if (TradeSlotManager.canTakeNewTrade) {
        TradeSlotManager.attemptOptionExecute(
          contract: opt.selectedContract,
          quantity: opt.selectedContract.lotSize,
          entrySpot: opt.spotPrice,
        );
      }
    }
  }

  void _evaluateAlerts(StockCandidate c) {
    TradeSlotManager.updateLiveTick(c.symbol, c.currentPrice);

    // Hard Gate: Do not alert or auto-execute if Equity Trading is disabled in Engine settings!
    if (!TradeSlotManager.config.enableEquitiesRadar) {
      return;
    }

    if (c.isTriggered) {
      if (AlertService.alertsEnabled) {
        AlertService.triggerBreakoutAlert(
          symbol: c.cleanSymbol,
          breakoutPrice: c.entryPrice,
          stopLoss: c.stopLoss,
          targetPrice: c.targetPrice,
        );
      }

      if (TradeSlotManager.canTakeNewTrade) {
        final sizing = TradingEngine.calculateSizing(
          budget: _capitalBudget,
          entryPrice: c.entryPrice,
          stopLoss: c.stopLoss,
          targetPrice: c.targetPrice,
          leverage: _config.leverage,
          trailingSlJump: c.trailingSlJump,
          maxRiskCap: (_capitalBudget * TradeSlotManager.config.enhancements.riskPerTradePct / 100)
              .clamp(25.0, math.max(25.0, TradeSlotManager.config.maxDailyLoss))
              .toDouble(),
        );

        TradeSlotManager.attemptAutoExecute(
          candidate: c,
          capitalBudget: _capitalBudget,
          quantity: sizing['sharesMis'] ?? 1,
          entryPrice: c.entryPrice,
          stopLoss: c.stopLoss,
          targetPrice: c.targetPrice,
          trailingJump: c.trailingSlJump,
        );
      }
    }

    if (!AlertService.alertsEnabled) return;

    if (!c.isTriggered && c.distanceToBreakoutPct <= 0.25 && c.distanceToBreakout > 0) {
      AlertService.triggerProximityAlert(
        symbol: c.cleanSymbol,
        currentPrice: c.currentPrice,
        breakoutLevel: c.openingRangeHigh,
        remainingPoints: c.distanceToBreakout,
      );
    }

    final ist = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    if (ist.hour == 15 && ist.minute >= 0 && ist.minute < 15) {
      AlertService.triggerSquareOffAlert();
    }
  }

  void _setFocusCandidate(StockCandidate c) {
    AlertService.resetSession();
    setState(() {
      _topCandidate = c.copyWithRewardRisk(_rewardRisk);
    });
    _evaluateAlerts(c);
  }

  Future<void> _updateRewardRisk(double rr) async {
    await StorageService.setDouble(_prefsRrKey, rr);
    setState(() {
      _rewardRisk = rr;
      if (_topCandidate != null) {
        _topCandidate = _topCandidate!.copyWithRewardRisk(rr);
      }
      if (_optionCandidate != null) {
        _optionCandidate = _optionCandidate!.copyWithRewardRisk(rr);
      }
    });
  }

  void _copySingleField(String key, String bareValue, String fieldLabel) {
    Clipboard.setData(ClipboardData(text: bareValue));
    HapticFeedback.lightImpact();

    setState(() => _recentlyCopiedKey = key);
    _copyTimer?.cancel();
    _copyTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _recentlyCopiedKey = null);
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppTheme.primaryNeon, width: 1),
        ),
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: AppTheme.primaryNeon, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Copied $fieldLabel: $bareValue',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ],
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _copyFullTicket(StockCandidate c, Map<String, dynamic> sizing) {
    final ticketText = '''
⚡ ARTHORB -- ANGEL ONE ROBO ORDER TICKET
Stock: ${c.cleanSymbol} (NSE)
Status: ${c.isTriggered ? "CONFIRMED BREAKOUT" : "PLANNED LIMIT ORB"}
Product: ${_config.productTypeName}
Quantity: ${sizing['sharesMis']}
Limit Price: ${sizing['entryString']}
Stop-Loss: ${sizing['stopString']} (Max Risk: -₹${sizing['maxRisk'].toStringAsFixed(0)})
Target (${c.rewardRisk}R): ${sizing['targetString']} (+₹${sizing['targetProfit'].toStringAsFixed(0)})
Trailing SL Jump: ${sizing['trailingJumpString']}
Cutoff: 15:15 IST Mandatory
''';

    Clipboard.setData(ClipboardData(text: ticketText));
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: AppTheme.primaryNeon,
        content: Text(
          'Full NSE Order Ticket Copied!',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  void _copyOptionTicket(OptionContract c) {
    final ticketText = '''
⚡ ARTHORB -- ANGEL ONE NFO OPTION TICKET
Instrument: ${c.tradingSymbol} (NFO)
Underlying: ${c.underlying}
Strike: ${c.strike} ${c.optionType} (${c.moneyness.code})
Expiry: ${c.expiryString}
Quantity: ${c.lotSize} (1 Lot)
Entry Premium: ₹${c.entryPrice.toStringAsFixed(2)}
Stop-Loss: ₹${c.stopLossPrice.toStringAsFixed(2)} (-${c.stopLossPoints.toStringAsFixed(0)} pts | Max Risk: ₹${c.maxRisk.toStringAsFixed(0)})
Target: ₹${c.targetPrice.toStringAsFixed(2)} (+${c.targetPoints.toStringAsFixed(0)} pts | Reward: +₹${c.targetProfit.toStringAsFixed(0)})
Greeks: Δ ${c.greeks.deltaString} | Θ ${c.greeks.thetaString} | IV ${c.greeks.ivString}
Cutoff: 15:15 IST Mandatory
''';

    Clipboard.setData(ClipboardData(text: ticketText));
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: AppTheme.purpleGlow,
        content: Text(
          'NFO Option Ticket Copied!',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Future<void> _launchAngelOne() async {
    try {
      await _platform.invokeMethod('launchAngelOne');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please open Angel One app from your home screen.'),
            backgroundColor: AppTheme.dangerCoral,
          ),
        );
      }
    }
  }

  void _showBudgetDialog() {
    final controller = TextEditingController(text: _capitalBudget.toStringAsFixed(0));
    const presets = [3000, 6000, 15000, 30000, 50000];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Set Trading Capital (INR)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Positions size automatically to 5x MIS margin and cap single-trade risk within your daily circuit limit.',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              autofocus: true,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              decoration: InputDecoration(
                prefixText: '₹ ',
                prefixStyle: const TextStyle(fontSize: 22, color: AppTheme.primaryNeon),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: presets.map((amt) {
                return ActionChip(
                  label: Text('₹$amt'),
                  backgroundColor: AppTheme.surface,
                  onPressed: () => controller.text = amt.toString(),
                );
              }).toList(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () async {
              final val = double.tryParse(controller.text);
              if (val != null && val > 0) {
                await StorageService.setDouble(_prefsBudgetKey, val);
                setState(() => _capitalBudget = val);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save Capital'),
          ),
        ],
      ),
    );
  }

  void _showUniversePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Select NSE Stock Universe (25 Leaders)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  itemCount: _config.symbols.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, idx) {
                    final sym = _config.symbols[idx];
                    final name = TradingEngine.getName(sym);
                    final isSelected = _topCandidate?.symbol == sym;
                    return ListTile(
                      dense: true,
                      title: Text(
                        sym.replaceAll('.NS', ''),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: isSelected ? AppTheme.primaryNeon : AppTheme.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        name,
                        style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                      trailing: isSelected
                          ? const Icon(Icons.check_circle, color: AppTheme.primaryNeon)
                          : const Icon(Icons.arrow_forward_ios, size: 14, color: AppTheme.textMuted),
                      onTap: () async {
                        Navigator.pop(ctx);
                        setState(() {
                          _navIndex = 0;
                          _segment = TradingSegment.equityStocks;
                          _isLoading = true;
                        });
                        final candidate = await TradingEngine.fetchCandidate(
                          sym,
                          _config,
                          simulateTrigger: _simulateTrigger,
                          rewardRisk: _rewardRisk,
                          tradingConfig: TradeSlotManager.config,
                        );
                        if (mounted) {
                          setState(() {
                            _topCandidate = candidate;
                            _isLoading = false;
                          });
                          _evaluateAlerts(candidate);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showQuickNotificationModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.notifications_active, color: AppTheme.primaryNeon, size: 20),
                          SizedBox(width: 8),
                          Text('Quick Alert Controls', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                    ],
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Master Push Alerts', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
                    subtitle: Text(
                      AlertService.alertsEnabled ? 'Receiving breakout & exit notifications' : 'Notifications muted',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    value: AlertService.alertsEnabled,
                    activeThumbColor: AppTheme.primaryNeon,
                    onChanged: (val) async {
                      setModalState(() => AlertService.alertsEnabled = val);
                      await AlertService.savePreferences();
                      if (val) await AlertService.requestPermission();
                      setState(() {});
                    },
                  ),
                  SwitchListTile(
                    dense: true,
                    title: const Text('Breakout Confirmed', style: TextStyle(fontSize: 13)),
                    value: AlertService.breakoutAlerts,
                    activeThumbColor: AppTheme.primaryNeon,
                    onChanged: AlertService.alertsEnabled
                        ? (val) async {
                            setModalState(() => AlertService.breakoutAlerts = val);
                            await AlertService.savePreferences();
                            setState(() {});
                          }
                        : null,
                  ),
                  SwitchListTile(
                    dense: true,
                    title: const Text('Proximity (< 0.25% Warning)', style: TextStyle(fontSize: 13)),
                    value: AlertService.proximityAlerts,
                    activeThumbColor: AppTheme.secondaryCyber,
                    onChanged: AlertService.alertsEnabled
                        ? (val) async {
                            setModalState(() => AlertService.proximityAlerts = val);
                            await AlertService.savePreferences();
                            setState(() {});
                          }
                        : null,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.send, size: 16, color: AppTheme.primaryNeon),
                      label: const Text('TEST PUSH ALERT', style: TextStyle(color: AppTheme.primaryNeon, fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        await AlertService.requestPermission();
                        await AlertService.sendNotification(
                          title: '✅ ArthOrb Alert Test',
                          message: 'Notifications & haptics are verified and active!',
                          force: true,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _confirmResetToday() {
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
          'This will clear today\'s active paper positions, reset today\'s trades count to 0, and reset all P&L counters back to ₹0.00 so you can start completely fresh today.',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await TradeSlotManager.resetDailySession();
              if (mounted) {
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Today\'s session & paper positions reset to ₹0.00!'),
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

  @override
  Widget build(BuildContext context) {
    final cfg = TradeSlotManager.config;
    final Color modeColor = cfg.isLiveArmed
        ? AppTheme.primaryNeon
        : (cfg.isLiveTrading
            ? AppTheme.secondaryCyber
            : (cfg.isPaperAutopilotActive ? AppTheme.warningGold : AppTheme.textSecondary));

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 10,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/images/arthorb_logo.png',
                width: 28,
                height: 28,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(Icons.radar, color: AppTheme.primaryNeon, size: 24),
              ),
            ),
            const SizedBox(width: 8),
            const Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'ArthOrb',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: 0.3),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'NSE & NFO COPILOT',
                    style: TextStyle(fontSize: 8.5, color: AppTheme.textSecondary, letterSpacing: 0.6),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
            margin: const EdgeInsets.only(right: 3),
            decoration: BoxDecoration(
              color: AppTheme.primaryNeon.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                    color: AppTheme.primaryNeon,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  _lastDataFetchTime != null
                      ? '${_lastDataFetchTime!.hour.toString().padLeft(2, '0')}:${_lastDataFetchTime!.minute.toString().padLeft(2, '0')}:${_lastDataFetchTime!.second.toString().padLeft(2, '0')}'
                      : 'LIVE',
                  style: const TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryNeon,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            margin: const EdgeInsets.only(right: 2),
            decoration: BoxDecoration(
              color: modeColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: modeColor.withValues(alpha: 0.4)),
            ),
            child: Text(
              cfg.executionModeLabel,
              style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: modeColor),
            ),
          ),
          IconButton(
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: const EdgeInsets.all(6),
            icon: Icon(
              _isPrivacyMode ? Icons.visibility_off : Icons.visibility,
              size: 19,
              color: _isPrivacyMode ? AppTheme.warningGold : AppTheme.textSecondary,
            ),
            tooltip: _isPrivacyMode ? 'Privacy Shield: Masked (₹••••••)' : 'Privacy Shield: Visible',
            onPressed: () async {
              setState(() => _isPrivacyMode = !_isPrivacyMode);
              await StorageService.setBool(_prefsPrivacyKey, _isPrivacyMode);
            },
          ),
          if (AlertService.isAlarmSounding)
            IconButton(
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: const EdgeInsets.all(6),
              icon: const Icon(Icons.volume_off, color: AppTheme.dangerCoral, size: 20),
              tooltip: 'Silence Risk Alarm',
              onPressed: () {
                AlertService.stopAlarm();
                setState(() {});
              },
            ),
          IconButton(
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: const EdgeInsets.all(6),
            icon: _isLoading
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primaryNeon),
                  )
                : const Icon(Icons.refresh, size: 20),
            tooltip: 'Refresh Feed',
            onPressed: _refreshMarketData,
          ),
          PopupMenuButton<String>(
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: const EdgeInsets.all(6),
            icon: const Icon(Icons.more_vert, size: 20, color: AppTheme.textSecondary),
            color: AppTheme.surfaceElevated,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onSelected: (val) {
              if (val == 'reset') {
                _confirmResetToday();
              } else if (val == 'alerts') {
                _showQuickNotificationModal();
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'reset',
                child: Row(
                  children: [
                    Icon(Icons.restart_alt, size: 18, color: AppTheme.dangerCoral),
                    SizedBox(width: 10),
                    Text('Reset Today\'s Session', style: TextStyle(color: AppTheme.dangerCoral, fontWeight: FontWeight.w600, fontSize: 13)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'alerts',
                child: Row(
                  children: [
                    Icon(
                      AlertService.alertsEnabled ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
                      size: 18,
                      color: AlertService.alertsEnabled ? AppTheme.primaryNeon : AppTheme.textMuted,
                    ),
                    const SizedBox(width: 10),
                    const Text('Alert Settings', style: TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: IndexedStack(
        index: _navIndex,
        children: [
          _buildRadarTab(),
          _buildPositionsTab(),
          const JournalLedgerView(isModal: false),
          const EngineSettingsView(isEmbedded: true),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _navIndex,
        onDestinationSelected: (idx) {
          setState(() => _navIndex = idx);
          if (idx == 1) _syncLiveAngelBalanceIfEnabled();
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.radar_outlined),
            selectedIcon: Icon(Icons.radar),
            label: 'Radar',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: TradeSlotManager.activeTrades.isNotEmpty,
              label: Text('${TradeSlotManager.activeTrades.length}'),
              backgroundColor: AppTheme.primaryNeon,
              textColor: Colors.black,
              child: const Icon(Icons.account_balance_wallet_outlined),
            ),
            selectedIcon: const Icon(Icons.account_balance_wallet),
            label: 'Positions',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: TradeSlotManager.tradeHistory.isNotEmpty,
              label: Text('${TradeSlotManager.tradeHistory.length}'),
              backgroundColor: AppTheme.secondaryCyber,
              textColor: Colors.black,
              child: const Icon(Icons.receipt_long_outlined),
            ),
            selectedIcon: const Icon(Icons.receipt_long),
            label: 'Journal',
          ),
          const NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Engine',
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 1: MARKET RADAR (NSE Equities MIS + NFO Index Options)
  // ===========================================================================
  Widget _buildRadarTab() {
    final candidate = _topCandidate;
    final sizing = candidate != null
        ? TradingEngine.calculateSizing(
            budget: _capitalBudget,
            entryPrice: candidate.entryPrice,
            stopLoss: candidate.stopLoss,
            targetPrice: candidate.targetPrice,
            leverage: _config.leverage,
            trailingSlJump: candidate.trailingSlJump,
            maxRiskCap: (_capitalBudget * TradeSlotManager.config.enhancements.riskPerTradePct / 100)
              .clamp(25.0, math.max(25.0, TradeSlotManager.config.maxDailyLoss))
              .toDouble(),
          )
        : null;

    final showEquities = TradeSlotManager.config.enableEquitiesRadar;
    final showOptions = TradeSlotManager.config.enableNiftyOptions || TradeSlotManager.config.enableBankNiftyOptions;
    final effectiveSegment = (!showEquities && showOptions)
        ? TradingSegment.indexOptions
        : ((showEquities && !showOptions) ? TradingSegment.equityStocks : _segment);

    return RefreshIndicator(
      onRefresh: _refreshMarketData,
      color: AppTheme.primaryNeon,
      backgroundColor: AppTheme.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const MarketPhaseHud(),
          const SizedBox(height: 10),
          _buildCircuitStatusBanners(),

          // Active Position Alert Strip (Tap to manage in Positions tab)
          if (TradeSlotManager.activeTrades.isNotEmpty) ...[
            _buildCompactActiveBanner(),
            const SizedBox(height: 10),
          ],

          // Clean 2-Segment Switch: Equities (MIS) vs Index Options (NFO)
          if (showEquities && showOptions) ...[
            _buildSegmentSelector(),
            const SizedBox(height: 12),
          ],

          if (effectiveSegment == TradingSegment.indexOptions)
            OptionsRadarView(
              candidate: _optionCandidate,
              selectedIndex: _selectedOptionIndex,
              selectedMoneyness: _selectedOptionMoneyness,
              isCallSelected: _isOptionCallSelected,
              isChainExpanded: _isOptionChainExpanded,
              rewardRisk: _rewardRisk,
              onSelectIndex: (idx) async {
                if (_selectedOptionIndex != idx) {
                  await StorageService.setInt(_prefsOptIndexKey, idx.index);
                  setState(() => _selectedOptionIndex = idx);
                  _refreshMarketData();
                }
              },
              onSelectMoneyness: (m) async {
                if (_selectedOptionMoneyness != m) {
                  await StorageService.setInt(_prefsOptMoneynessKey, m.index);
                  setState(() => _selectedOptionMoneyness = m);
                  _refreshMarketData();
                }
              },
              onSelectCallPut: (isCall) => setState(() => _isOptionCallSelected = isCall),
              onToggleChain: () => setState(() => _isOptionChainExpanded = !_isOptionChainExpanded),
              rewardRiskSelector: _buildRewardRiskSelector(),
              onCopyTicket: _copyOptionTicket,
            )
          else ...[
            _buildRunnersUpRibbon(),
            const SizedBox(height: 12),
            if (candidate != null) _buildHeroStockCard(candidate),
            const SizedBox(height: 12),
            _buildRewardRiskSelector(),
            const SizedBox(height: 12),
            if (candidate != null && sizing != null)
              _buildEquityExecutionTicketCard(candidate, sizing),
          ],
        ],
      ),
    );
  }

  Widget _buildCircuitStatusBanners() {
    final banners = <Widget>[];

    // 0. Active Risk Alarm Sounding Banner (Prominent Silence Button with immediate stop)
    if (AlertService.isAlarmSounding) {
      banners.add(
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.dangerCoral.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.dangerCoral, width: 1.8),
          ),
          child: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: AppTheme.dangerCoral, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '🚨 RISK ALARM SOUNDING',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: AppTheme.dangerCoral),
                    ),
                    Text(
                      'Daily loss threshold or anti-tilt timeout reached.',
                      style: TextStyle(fontSize: 10, color: Colors.white70),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.dangerCoral,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.volume_off, size: 15),
                label: const Text('STOP ALARM', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                onPressed: () {
                  AlertService.stopAlarm();
                  setState(() {});
                },
              ),
            ],
          ),
        ),
      );
    }

    // 1. Daily Profit Target Cap Hit
    if (TradeSlotManager.isDailyProfitCapReached) {
      banners.add(
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.primaryNeon.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.primaryNeon, width: 1.2),
          ),
          child: Row(
            children: [
              const Icon(Icons.emoji_events, color: AppTheme.primaryNeon, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '🏆 DAILY PROFIT TARGET HIT (+₹${TradeSlotManager.dailyRealizedPnl.toStringAsFixed(2)}) • Terminal locked to secure gains',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 2. Anti-Tilt Loss Cooldown
    if (TradeSlotManager.isAntiTiltCooldownActive) {
      banners.add(
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.dangerCoral.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.dangerCoral, width: 1.2),
          ),
          child: Row(
            children: [
              const Icon(Icons.psychology_alt, color: AppTheme.dangerCoral, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '⏸️ ANTI-TILT COOLDOWN ACTIVE • ${TradeSlotManager.antiTiltMinutesRemaining}m remaining after ${TradeSlotManager.consecutiveLossesToday} losses',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 3. Midday Lunch Dead-Zone
    if (TradeSlotManager.isWithinLunchDeadZone()) {
      banners.add(
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.warningGold.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.warningGold, width: 1.2),
          ),
          child: Row(
            children: [
              const Icon(Icons.coffee, color: AppTheme.warningGold, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '☕ MIDDAY LUNCH DEAD-ZONE (${TradeSlotManager.config.lunchDeadZoneStart} - ${TradeSlotManager.config.lunchDeadZoneEnd} IST) • Auto-entries paused',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (banners.isEmpty) return const SizedBox.shrink();
    return Column(children: banners);
  }

  Widget _buildCompactActiveBanner() {
    final t = TradeSlotManager.activeTrades.first;
    final pnl = t.floatingPnl;
    final isPos = pnl >= 0;
    final color = isPos ? AppTheme.primaryNeon : AppTheme.dangerCoral;

    return InkWell(
      onTap: () => setState(() => _navIndex = 1),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Icon(Icons.sensors, size: 16, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ACTIVE: ${t.tradingSymbol}',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${t.isSimulation ? "Paper" : "Live"} • Tap to manage SL / Square-Off',
                          style: const TextStyle(fontSize: 9.5, color: AppTheme.textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  Text(
                    '${isPos ? '+' : ''}₹${pnl.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right, size: 18, color: color),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentSelector() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.surfaceBorder),
      ),
      child: Row(
        children: [
          _segmentButton(
            label: 'EQUITIES (NSE MIS)',
            icon: Icons.show_chart,
            selected: _segment == TradingSegment.equityStocks,
            color: AppTheme.primaryNeon,
            onTap: () => setState(() => _segment = TradingSegment.equityStocks),
          ),
          const SizedBox(width: 4),
          _segmentButton(
            label: 'OPTIONS (NFO)',
            icon: Icons.bolt,
            selected: _segment == TradingSegment.indexOptions,
            color: AppTheme.purpleGlow,
            onTap: () {
              setState(() => _segment = TradingSegment.indexOptions);
              if (_optionCandidate == null) _refreshMarketData();
            },
          ),
        ],
      ),
    );
  }

  Widget _segmentButton({
    required String label,
    required IconData icon,
    required bool selected,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: selected ? Border.all(color: color.withValues(alpha: 0.5)) : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: selected ? color : AppTheme.textSecondary),
              const SizedBox(width: 5),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: selected ? color : AppTheme.textSecondary,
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

  Widget _buildRunnersUpRibbon() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'NSE SCANNER LEADERS',
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppTheme.textSecondary, letterSpacing: 0.6),
            ),
            InkWell(
              onTap: _showUniversePicker,
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  children: [
                    Icon(Icons.search, size: 13, color: AppTheme.secondaryCyber),
                    SizedBox(width: 4),
                    Text('All 25 Stocks', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.secondaryCyber)),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_runnersUp.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 74,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _runnersUp.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, idx) {
                final r = _runnersUp[idx];
                final isUp = r.changePct >= 0;
                final isFocused = _topCandidate?.symbol == r.symbol;
                return InkWell(
                  onTap: () => _setFocusCandidate(r),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 122,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isFocused
                          ? AppTheme.primaryNeon.withValues(alpha: 0.12)
                          : AppTheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: r.isTriggered
                            ? AppTheme.primaryNeon.withValues(alpha: 0.6)
                            : (isFocused ? AppTheme.primaryNeon : AppTheme.surfaceBorder),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              r.isTriggered ? '🔥 LIVE' : '#${idx + 2}',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: r.isTriggered ? AppTheme.primaryNeon : AppTheme.textMuted,
                              ),
                            ),
                            Text(
                              '${isUp ? '+' : ''}${r.changePct.toStringAsFixed(1)}%',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isUp ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          r.cleanSymbol,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '₹${_currencyFormat.format(r.currentPrice)}',
                          style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  /// Compact 0–10 A+ setup-score badge: green >= 8, amber 4–7, red <= 3.
  Widget _buildEligibilityBadge(int score) {
    final Color color = score >= 8
        ? AppTheme.primaryNeon
        : (score <= 3 ? AppTheme.dangerCoral : AppTheme.warningGold);
    final String grade = score >= 9
        ? 'A+'
        : (score >= 7 ? 'A' : (score >= 5 ? 'B' : 'C'));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.verified_outlined, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            '$grade $score/10',
            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroStockCard(StockCandidate c) {
    final isTriggered = c.isTriggered;
    final isUp = c.changePct >= 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Overflow-safe badge row: wraps on narrow 360dp screens.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: AppTheme.warningGold.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.warningGold.withValues(alpha: 0.45)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star, color: AppTheme.warningGold, size: 12),
                      SizedBox(width: 4),
                      Text(
                        'FOCUS SETUP',
                        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: AppTheme.warningGold),
                      ),
                    ],
                  ),
                ),
                _buildEligibilityBadge(c.eligibilityScore),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: (isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold),
                  ),
                  child: Text(
                    isTriggered ? '🔥 BREAKOUT ACTIVE' : '⏳ AWAITING CLOSE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.cleanSymbol,
                        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, letterSpacing: 0.4),
                      ),
                      Text(c.name, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '₹${_currencyFormat.format(c.currentPrice)}',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Row(
                      children: [
                        Icon(
                          isUp ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                          color: isUp ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                          size: 18,
                        ),
                        Text(
                          '${isUp ? '+' : ''}${c.changePct.toStringAsFixed(2)}%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: isUp ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: (isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold).withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    isTriggered ? Icons.check_circle : Icons.radar,
                    color: isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      c.reason,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (c.blockedGateReasons.isNotEmpty) ...[
              const SizedBox(height: 8),
              // Compact, overflow-safe gate verdicts so the user can see WHY a
              // setup was skipped by the autonomous engine.
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ...c.blockedGateReasons.take(4).map(
                        (String reason) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.dangerCoral.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.dangerCoral.withValues(alpha: 0.45)),
                          ),
                          child: Text(
                            reason,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.dangerCoral,
                            ),
                          ),
                        ),
                      ),
                  if (c.blockedGateReasons.length > 4)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.surfaceBorder),
                      ),
                      child: Text(
                        '+${c.blockedGateReasons.length - 4} more',
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ...c.setups.map((s) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.surfaceBorder),
                    ),
                    child: Text(s, style: const TextStyle(fontSize: 10, color: AppTheme.secondaryCyber)),
                  );
                }),
                if (TradeSlotManager.config.enableWhaleAlerts && c.isWhaleActive)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryNeon.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.primaryNeon, width: 1.2),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('🐋 ', style: TextStyle(fontSize: 10)),
                        Text(
                          c.whaleFlow!,
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: AppTheme.primaryNeon),
                        ),
                      ],
                    ),
                  ),
                if (c.vwap > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.secondaryCyber.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.secondaryCyber.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      'VWAP ₹${c.vwap.toStringAsFixed(1)} (${c.vwapDistancePct >= 0 ? "+" : ""}${c.vwapDistancePct.toStringAsFixed(2)}%)',
                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: AppTheme.secondaryCyber),
                    ),
                  ),
                if (c.ema9 > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.warningGold.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.warningGold.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      '5m EMA-9 ₹${c.ema9.toStringAsFixed(1)}',
                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: AppTheme.warningGold),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            RangeTunnelChart(
              orHigh: c.openingRangeHigh,
              orLow: c.openingRangeLow,
              orMid: (c.openingRangeHigh + c.openingRangeLow) / 2.0,
              livePrice: c.currentPrice,
              sparkline: c.sparkline,
              isTriggered: isTriggered,
              currency: '₹',
            ),
            const SizedBox(height: 12),
            BreakoutProximityGauge(
              orHigh: c.openingRangeHigh,
              orLow: c.openingRangeLow,
              livePrice: c.currentPrice,
              distance: c.distanceToBreakout,
              distancePct: c.distanceToBreakoutPct,
              isTriggered: isTriggered,
              currency: '₹',
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('OR Low', style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text('₹${_currencyFormat.format(c.openingRangeLow)}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      const Text('SL (Midpoint)', style: TextStyle(fontSize: 10, color: AppTheme.dangerCoral)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('₹${_currencyFormat.format(c.stopLoss)}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.dangerCoral)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text('OR High (Trigger)', style: TextStyle(fontSize: 10, color: AppTheme.primaryNeon)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text('₹${_currencyFormat.format(c.openingRangeHigh)}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.primaryNeon)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRewardRiskSelector() {
    const ratios = [1.5, 2.0, 2.5, 3.0];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.surfaceBorder),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          const Text(
            'Target Reward Multiplier:',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.textSecondary),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: ratios.map((rr) {
              final isSelected = _rewardRisk == rr;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: InkWell(
                  onTap: () => _updateRewardRisk(rr),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: isSelected ? AppTheme.primaryNeon : AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: isSelected ? AppTheme.primaryNeon : AppTheme.surfaceBorder),
                    ),
                    child: Text(
                      '${rr.toStringAsFixed(1)}R',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: isSelected ? Colors.black : Colors.white,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildEquityExecutionTicketCard(StockCandidate c, Map<String, dynamic> sizing) {
    final isTriggered = c.isTriggered;
    final bool isLive = TradeSlotManager.config.isLiveTrading;
    final Color borderColor = isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor.withValues(alpha: 0.55), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(isTriggered ? Icons.flash_on : Icons.pending_actions, color: borderColor, size: 19),
                  const SizedBox(width: 6),
                  Text(
                    'ANGEL ONE MIS ROBO TICKET',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: borderColor, letterSpacing: 0.4),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: borderColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${c.rewardRisk}R TARGET',
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: borderColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.surfaceBorder),
            ),
            child: Column(
              children: [
                _buildCopyableRow(
                  label: 'Quantity (5x MIS • Risk Capped)',
                  displayValue: '${sizing['sharesMis']} Shs (Margin: ₹${sizing['marginUsed'].toStringAsFixed(0)})',
                  copyValue: sizing['sharesString'],
                  copyKey: 'qty',
                  toastName: 'Quantity',
                ),
                const Divider(height: 12),
                _buildCopyableRow(
                  label: isTriggered ? 'Limit Entry (Active)' : 'Breakout Limit Price',
                  displayValue: '₹${c.entryPrice.toStringAsFixed(2)}',
                  copyValue: sizing['entryString'],
                  copyKey: 'entry',
                  toastName: 'Entry Price',
                  valueColor: isTriggered ? AppTheme.primaryNeon : AppTheme.warningGold,
                ),
                const Divider(height: 12),
                _buildCopyableRow(
                  label: 'Stop-Loss (Midpoint)',
                  displayValue: '₹${c.stopLoss.toStringAsFixed(2)} (-₹${sizing['maxRisk'].toStringAsFixed(0)})',
                  copyValue: sizing['stopString'],
                  copyKey: 'stop',
                  toastName: 'Stop-Loss',
                  valueColor: AppTheme.dangerCoral,
                ),
                const Divider(height: 12),
                _buildCopyableRow(
                  label: 'Target (${c.rewardRisk}R)',
                  displayValue: '₹${c.targetPrice.toStringAsFixed(2)} (+₹${sizing['targetProfit'].toStringAsFixed(0)})',
                  copyValue: sizing['targetString'],
                  copyKey: 'target',
                  toastName: 'Target Price',
                  valueColor: AppTheme.primaryNeon,
                ),
                const Divider(height: 12),
                _buildCopyableRow(
                  label: 'Trailing SL Jump',
                  displayValue: '₹${c.trailingSlJump.toStringAsFixed(2)} step',
                  copyValue: sizing['trailingJumpString'],
                  copyKey: 'trail',
                  toastName: 'Trailing Step',
                  valueColor: AppTheme.secondaryCyber,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Automated Autopilot Status Card (Zero manual intervention)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isLive ? AppTheme.primaryNeon.withValues(alpha: 0.12) : AppTheme.warningGold.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isLive ? AppTheme.primaryNeon : AppTheme.warningGold,
                width: 1.0,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isLive ? Icons.bolt : Icons.smart_toy_outlined,
                  color: isLive ? AppTheme.primaryNeon : AppTheme.warningGold,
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
                          color: isLive ? AppTheme.primaryNeon : AppTheme.warningGold,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.isTriggered
                            ? '⚡ 15m Breakout confirmed! Auto-executing ${sizing['sharesMis']} shares on available slot.'
                            : 'Zero manual intervention. Auto-enters on 15m breakout > ₹${c.openingRangeHigh.toStringAsFixed(2)}.',
                        style: const TextStyle(fontSize: 10, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primaryNeon,
                    side: BorderSide(color: AppTheme.primaryNeon.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('OPEN ANGEL ONE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                  onPressed: _launchAngelOne,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: AppTheme.surfaceBorder),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  icon: const Icon(Icons.copy_all, size: 16),
                  label: const Text('COPY TICKET', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                  onPressed: () => _copyFullTicket(c, sizing),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCopyableRow({
    required String label,
    required String displayValue,
    required String copyValue,
    required String copyKey,
    required String toastName,
    Color? valueColor,
  }) {
    final isCopied = _recentlyCopiedKey == copyKey;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
              const SizedBox(height: 2),
              Text(
                displayValue,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: valueColor ?? Colors.white,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: () => _copySingleField(copyKey, copyValue, toastName),
          borderRadius: BorderRadius.circular(7),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: isCopied ? AppTheme.primaryNeon : AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: isCopied ? AppTheme.primaryNeon : AppTheme.surfaceBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(isCopied ? Icons.check : Icons.copy, size: 12, color: isCopied ? Colors.black : AppTheme.primaryNeon),
                const SizedBox(width: 4),
                Text(
                  isCopied ? 'Copied' : copyValue,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isCopied ? Colors.black : Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // TAB 2: POSITIONS & AUTOPILOT ACCOUNT HUB
  // ===========================================================================
  Widget _buildPositionsTab() {
    final cfg = TradeSlotManager.config;
    final double buyingPower = _capitalBudget * _config.leverage;

    double activeNetPnl = 0.0;
    double activeGrossPnl = 0.0;
    double activeCharges = 0.0;
    for (final t in TradeSlotManager.activeTrades) {
      if (t.isActive) {
        activeNetPnl += t.floatingNetPnl;
        activeGrossPnl += t.floatingGrossPnl;
        activeCharges += t.floatingEstimatedCharges;
      }
    }
    final totalNet = TradeSlotManager.dailyRealizedPnl + activeNetPnl;
    final totalGross = TradeSlotManager.dailyGrossPnl + activeGrossPnl;
    final totalTaxes = TradeSlotManager.dailyTotalCharges + activeCharges;
    final isProfit = totalNet >= 0;

    final bool isLive = cfg.isLiveTrading;
    final bool isAutopilotOn = cfg.isAutoPaperTrading || cfg.isLiveArmed;
    final Color heroColor = isLive
        ? (cfg.isLiveArmed ? AppTheme.primaryNeon : AppTheme.secondaryCyber)
        : (cfg.isAutoPaperTrading ? AppTheme.warningGold : AppTheme.surfaceBorder);

    return RefreshIndicator(
      onRefresh: () async {
        await _syncLiveAngelBalanceIfEnabled();
        await _refreshMarketData();
      },
      color: AppTheme.primaryNeon,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _buildCircuitStatusBanners(),
          // 1. Unified Autopilot & Today's P&L Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppTheme.surface,
                  heroColor.withValues(alpha: 0.10),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: heroColor.withValues(alpha: 0.55), width: 1.4),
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
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: heroColor.withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              isLive ? Icons.bolt : Icons.smart_toy_outlined,
                              size: 19,
                              color: heroColor == AppTheme.surfaceBorder ? Colors.white60 : heroColor,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isLive
                                      ? (cfg.isLiveArmed ? 'LIVE ANGEL ONE ARMED' : 'LIVE BROKER (MANUAL)')
                                      : (cfg.isAutoPaperTrading ? 'PAPER AUTOPILOT ARMED' : 'PAPER SIMULATION OFF'),
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                                Text(
                                  isAutopilotOn
                                      ? 'Auto-executes 09:30-15:00 • Squares off at ${cfg.squareOffCutoff} IST'
                                      : 'Enable Autopilot below or execute trades manually from Radar',
                                  style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!isLive)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.restart_alt, size: 20, color: AppTheme.dangerCoral),
                            tooltip: 'Reset Today\'s Session',
                            onPressed: _confirmResetToday,
                          ),
                          Switch(
                            value: cfg.isAutoPaperTrading,
                            activeThumbColor: AppTheme.warningGold,
                            onChanged: (val) async {
                              await TradeSlotManager.updateConfig(
                                cfg.copyWith(isAutoPaperTrading: val, isLiveTrading: false),
                              );
                              setState(() {});
                            },
                          ),
                        ],
                      )
                    else
                      TextButton(
                        onPressed: () => setState(() => _navIndex = 3),
                        child: const Text('Engine', style: TextStyle(color: AppTheme.primaryNeon, fontWeight: FontWeight.bold)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Net P&L (After Tax)', style: TextStyle(fontSize: 10, color: AppTheme.textSecondary), maxLines: 1),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _mask('${isProfit ? '+' : ''}₹${totalNet.toStringAsFixed(2)}'),
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: isProfit ? AppTheme.primaryNeon : AppTheme.dangerCoral,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Column(
                        children: [
                          const Text('Gross P&L', style: TextStyle(fontSize: 10, color: AppTheme.textSecondary), maxLines: 1),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _mask('${totalGross >= 0 ? '+' : ''}₹${totalGross.toStringAsFixed(2)}'),
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('Brokerage & Tax', style: TextStyle(fontSize: 10, color: AppTheme.warningGold), maxLines: 1),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              _mask('-₹${totalTaxes.toStringAsFixed(2)}'),
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppTheme.warningGold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // 2. Persisted Capital & 5x MIS Buying Power Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('NSE TRADING CAPITAL', style: TextStyle(fontSize: 10, color: AppTheme.textMuted, letterSpacing: 0.5)),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      _mask('₹${_currencyFormat.format(_capitalBudget)}'),
                                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  padding: const EdgeInsets.all(4),
                                  constraints: const BoxConstraints(),
                                  icon: const Icon(Icons.edit, size: 15, color: AppTheme.secondaryCyber),
                                  onPressed: _showBudgetDialog,
                                  tooltip: 'Edit Capital Budget',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Container(height: 38, width: 1, color: AppTheme.surfaceBorder, margin: const EdgeInsets.symmetric(horizontal: 8)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.secondaryCyber.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '5x MIS BUYING POWER',
                                  style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: AppTheme.secondaryCyber),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                _mask('₹${_currencyFormat.format(buyingPower)}'),
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppTheme.secondaryCyber),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_angelLiveCash != null) ...[
                    const Divider(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Live Angel One RMS Margin:', style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                        Text(
                          _mask('₹${_currencyFormat.format(_angelLiveCash)}'),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.primaryNeon),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 3. Risk & Slot Counters Strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.surfaceBorder),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text(
                  'Slots: ${TradeSlotManager.activeTrades.length}/${cfg.maxConcurrentTrades}  •  Trades: ${TradeSlotManager.dailyTradesCount}/${cfg.maxTradesPerDay}  •  Loss Cap: ₹${cfg.maxDailyLoss.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: AppTheme.primaryNeon.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.circle, size: 6, color: AppTheme.primaryNeon),
                      const SizedBox(width: 4),
                      Text(
                        cfg.executionModeLabel,
                        style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.primaryNeon),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'OPEN INTRADAY POSITIONS',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.textSecondary, letterSpacing: 0.6),
              ),
              InkWell(
                onTap: _confirmResetToday,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.restart_alt, size: 13, color: AppTheme.dangerCoral),
                      SizedBox(width: 4),
                      Text(
                        'Reset Today',
                        style: TextStyle(fontSize: 11, color: AppTheme.dangerCoral, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          if (TradeSlotManager.activeTrades.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.surfaceBorder),
              ),
              child: const Column(
                children: [
                  Icon(Icons.sensors_off, color: AppTheme.textMuted, size: 36),
                  SizedBox(height: 10),
                  Text('Slot Free -- No Open Positions', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                  SizedBox(height: 5),
                  Text(
                    'Radar is scanning 25 NSE leaders & NFO Index Options. You can arm Autopilot or execute manually from the Radar tab.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            )
          else
            ...TradeSlotManager.activeTrades.map((trade) => ActiveTradeCard(trade: trade)),
        ],
      ),
    );
  }
}
