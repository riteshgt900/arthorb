import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/candle_bar.dart';
import '../models/market.dart';
import '../models/option_candidate.dart';
import '../models/trading_config.dart';
import 'angel_api_service.dart';
import 'brokerage_calculator.dart';
import 'market_regime_service.dart';
import 'option_chain_service.dart';
import 'scrip_master_service.dart';
import 'smartapi_market_data.dart';
import 'trade_eligibility.dart';

class TradingEngine {
  static final Map<String, String> _companyNames = {
    'RELIANCE.NS': 'Reliance Industries Ltd',
    'BAJFINANCE.NS': 'Bajaj Finance Ltd',
    'BSE.NS': 'BSE Limited',
    'LT.NS': 'Larsen & Toubro Ltd',
    'MARUTI.NS': 'Maruti Suzuki India Ltd',
    'INDIGO.NS': 'InterGlobe Aviation Ltd',
    'TITAN.NS': 'Titan Company Ltd',
    'JSWSTEEL.NS': 'JSW Steel Ltd',
    'HDFCBANK.NS': 'HDFC Bank Ltd',
    'ICICIBANK.NS': 'ICICI Bank Ltd',
    'INFY.NS': 'Infosys Ltd',
    'TCS.NS': 'Tata Consultancy Services',
    'SBIN.NS': 'State Bank of India',
    'TATAMOTORS.NS': 'Tata Motors Ltd',
    'APOLLOHOSP.NS': 'Apollo Hospitals Enterprise',
    'KOTAKBANK.NS': 'Kotak Mahindra Bank',
    'AXISBANK.NS': 'Axis Bank Ltd',
    'BHARTIARTL.NS': 'Bharti Airtel Ltd',
    'HINDUNILVR.NS': 'Hindustan Unilever Ltd',
    'ITC.NS': 'ITC Limited',
    'SUNPHARMA.NS': 'Sun Pharmaceutical Industries',
    'ADANIENT.NS': 'Adani Enterprises Ltd',
    'TATASTEEL.NS': 'Tata Steel Ltd',
    'POWERGRID.NS': 'Power Grid Corporation',
    'NTPC.NS': 'NTPC Limited',
  };

  static final Map<String, List<String>> _knownSetups = {
    'RELIANCE.NS': ['Bull Flag Momentum Consolidation'],
    'BAJFINANCE.NS': ['20D High Breakout', 'Bull Flag Momentum'],
    'BSE.NS': ['20D High Breakout', 'Bull Flag Momentum'],
    'LT.NS': ['Bull Flag Momentum Consolidation'],
    'MARUTI.NS': ['Bull Flag Momentum Consolidation'],
  };

  // ── Phase-1 real-data enrichment caches ───────────────────────────────────
  // The dashboard rescans up to 25 symbols every 3 s while SmartAPI historical
  // candles are limited to ~2 requests/second. Candles are therefore cached per
  // symbol+interval (daily bars change once a day, so they are held much
  // longer), concurrent callers share ONE in-flight fetch per symbol+interval,
  // the shared index context (NIFTY trend / India VIX) is fetched once per TTL,
  // and the FULL-quote L1 spread plus the real-time LTP are cached per symbol
  // so the quote endpoint stays rate-safe too.
  static const Duration _intradayCandleTtl = Duration(seconds: 20);
  static const Duration _dailyCandleTtl = Duration(minutes: 5);
  static const Duration _indexQuoteTtl = Duration(seconds: 30);
  static const Duration _vixQuoteTtl = Duration(seconds: 60);
  static const Duration _spreadQuoteTtl = Duration(seconds: 20);
  static const Duration _ltpTtl = Duration(seconds: 8);
  static final Map<String, _CachedCandles> _candleCache =
      <String, _CachedCandles>{};
  static final Map<String, Future<List<CandleBar>>> _candleFutures =
      <String, Future<List<CandleBar>>>{};
  static final Map<String, _IndexQuote> _indexQuoteCache =
      <String, _IndexQuote>{};
  static final Map<String, _CachedSpread> _spreadCache =
      <String, _CachedSpread>{};
  static final Map<String, _CachedLtp> _ltpCache = <String, _CachedLtp>{};

  static String getName(String symbol) =>
      _companyNames[symbol] ?? symbol.replaceAll('.NS', '').replaceAll('.BO', '');

  static List<String> getSetups(
    String symbol, {
    double volumeRatio = 1.0,
    bool isTriggered = false,
    double distancePct = 0.5,
  }) {
    final base = _knownSetups[symbol] ?? ['Bull Flag Momentum Consolidation'];
    final List<String> setups = List<String>.from(base);

    if (isTriggered) {
      if (volumeRatio >= 1.25) {
        setups.insert(0, '🔥 High RVOL Trend Breakout (${volumeRatio.toStringAsFixed(1)}x)');
      } else {
        setups.insert(0, '⚡ 15m Trend Breakout Confirmed');
      }
    } else {
      if (distancePct <= 0.25 && distancePct > 0) {
        setups.insert(0, '🎯 Breakout Imminent (< 0.25%)');
      } else if (distancePct >= 1.5) {
        setups.insert(0, '🌊 Range Consolidation');
      }
    }
    return setups;
  }

  /// Calculate Trailing Stop Loss Jump Step (Angel One NSE ROBO valid tick multiples)
  static double calculateTrailingJump(double entryPrice, double stopLoss) {
    final double risk = (entryPrice - stopLoss).abs();
    if (risk <= 0) return 1.0;

    if (entryPrice > 2000) {
      final step = (risk * 0.25).clamp(1.0, 50.0);
      return (step * 2).round() / 2.0; // 0.50 tick
    } else if (entryPrice > 500) {
      final step = (risk * 0.25).clamp(0.5, 20.0);
      return (step * 4).round() / 4.0; // 0.25 tick
    } else {
      final step = (risk * 0.25).clamp(0.1, 5.0);
      return (step * 10).round() / 10.0; // 0.10 tick
    }
  }

  /// Check current live NSE India market status (IST = UTC + 5:30)
  static Map<String, dynamic> checkMarketStatus() {
    final ist = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final weekday = ist.weekday;
    final totalMinutes = ist.hour * 60 + ist.minute;

    if (weekday == DateTime.saturday || weekday == DateTime.sunday) {
      return {
        'status': 'CLOSED',
        'phase': 'closed',
        'label': 'NSE Closed (Weekend)',
        'isLive': false,
        'nextOpen': 'Monday 09:15 AM IST',
      };
    }

    if (totalMinutes >= 9 * 60 && totalMinutes < 9 * 60 + 15) {
      return {
        'status': 'PRE-OPEN',
        'phase': 'pre-open',
        'label': 'NSE Pre-Open Session',
        'isLive': false,
        'nextOpen': '09:15 AM IST (Regular Open)',
      };
    }

    if (totalMinutes >= 9 * 60 + 15 && totalMinutes < 9 * 60 + 30) {
      return {
        'status': 'FORMING',
        'phase': 'forming',
        'label': 'Opening Range Forming (15m)',
        'isLive': true,
        'nextOpen': '09:30 AM IST (Breakout Radar Arms)',
      };
    }

    if (totalMinutes >= 9 * 60 + 30 && totalMinutes <= 15 * 60 + 15) {
      return {
        'status': 'LIVE',
        'phase': 'live',
        'label': 'NSE Live Market Open',
        'isLive': true,
        'nextOpen': 'Square-off by 15:15 IST',
      };
    }

    return {
      'status': 'CLOSED',
      'phase': 'closed',
      'label': 'NSE Market Closed',
      'isLive': false,
      'nextOpen': 'Next Trading Day 09:15 AM IST',
    };
  }

  /// Fast cache-busted live price lookup for paper trading monitoring.
  ///
  /// When [config] is supplied and `config.enhancements.useSmartapiMarketData`
  /// is enabled, the real-time SmartAPI LTP is preferred. Any failure (missing
  /// token, empty batch, disabled toggle, thrown error) silently falls through
  /// to the existing Yahoo Finance path, so this method never regresses.
  static Future<double?> fetchLivePrice(
    String symbol, {
    TradingConfig? config,
  }) async {
    try {
      if ((symbol.startsWith('NIFTY') || symbol.startsWith('BANKNIFTY')) &&
          (symbol.endsWith('CE') || symbol.endsWith('PE'))) {
        final isBankNifty = symbol.startsWith('BANKNIFTY');
        final spotTicker = isBankNifty ? '%5ENSEBANK' : '%5ENSEI';
        final OptionIndex idx = isBankNifty ? OptionIndex.bankNifty : OptionIndex.nifty50;
        final spot = await fetchLivePrice(spotTicker);
        if (spot != null && spot > 0) {
          final isCall = symbol.endsWith('CE');
          final match = RegExp(r'(\d{4,6})(CE|PE)$').firstMatch(symbol);
          if (match != null) {
            final strike = double.tryParse(match.group(1)!) ?? spot;
            final intrinsic = isCall
                ? (spot - strike).clamp(0.0, 99999.0)
                : (strike - spot).clamp(0.0, 99999.0);
            final atmPremium = OptionChainService.estimateAtmPremium(
              spotPrice: spot,
              expiryDate: OptionChainService.getNearestExpiryDate(null, idx),
              index: idx,
            );
            final otmDistance = isCall
                ? (strike - spot).clamp(0.0, 99999.0)
                : (spot - strike).clamp(0.0, 99999.0);
            final decay = (1.0 - (otmDistance / (isBankNifty ? 1200.0 : 600.0))).clamp(0.15, 1.0);
            final premium = intrinsic + (atmPremium * decay);
            return (premium * 2).round() / 2.0;
          }
        }
      }

      // Phase-1 real-data path: broker LTP first (falls back to Yahoo below).
      if (config != null &&
          config.enhancements.useSmartapiMarketData &&
          config.hasValidCredentials &&
          _isSmartApiEligibleSymbol(symbol)) {
        final double? smartApiPrice = await _fetchSmartApiLtp(symbol, config);
        if (smartApiPrice != null && smartApiPrice > 0) {
          return smartApiPrice;
        }
      }

      final ts = DateTime.now().millisecondsSinceEpoch;
      final url = Uri.parse(
          'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=1d&interval=5m&_cb=$ts');
      final resp = await http.get(url, headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        'Cache-Control': 'no-cache, no-store, must-revalidate',
      }).timeout(const Duration(seconds: 5));

      if (resp.statusCode == 200) {
        final data = json.decode(resp.body);
        final result = data['chart']?['result']?[0];
        final meta = result?['meta'];
        if (meta != null && meta['regularMarketPrice'] != null) {
          final double price = (meta['regularMarketPrice'] as num).toDouble();
          if (price > 0) return price;
        }
        final List? closes = result?['indicators']?['quote']?[0]?['close'] as List?;
        if (closes != null) {
          for (int i = closes.length - 1; i >= 0; i--) {
            if (closes[i] != null) {
              final p = (closes[i] as num).toDouble();
              if (p > 0) return p;
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Fetch live quote and candle data from Yahoo Finance and run exact India
  /// NSE ORB logic.
  ///
  /// Phase-1 real-data mode: pass [tradingConfig] (callers should pass
  /// `TradeSlotManager.config`, e.g. from the dashboard scan loop). When it is
  /// non-null AND `tradingConfig.enhancements.useSmartapiMarketData` is true,
  /// the engine fetches SmartAPI 5-minute / 1-day candles, replaces the Yahoo
  /// quote series with the real broker bars, runs the exact same ORB trigger /
  /// entry / stop / target / EMA / VWAP math on that real series, and then
  /// populates the Phase-1 analytics fields and eligibility gates on the
  /// returned [StockCandidate]. The returned `currentPrice` / `changePct` use
  /// the real-time SmartAPI LTP (cached 8 s) so the displayed price and the
  /// slot manager's drift guard never lag a completed 5-minute bar close.
  ///
  /// SmartAPI is strictly optional: with a null [tradingConfig], a disabled
  /// toggle, missing credentials, or ANY broker failure the method behaves
  /// exactly like the legacy Yahoo-only scanner and the new analytics fields
  /// keep their neutral defaults (Yahoo remains the guaranteed fallback).
  static Future<StockCandidate> fetchCandidate(
    String symbol,
    MarketConfig config, {
    bool simulateTrigger = false,
    double rewardRisk = 2.0,
    TradingConfig? tradingConfig,
  }) async {
    try {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final url = Uri.parse(
          'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=1d&interval=5m&_cb=$ts');
      final resp = await http.get(url, headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        'Cache-Control': 'no-cache',
      }).timeout(const Duration(seconds: 6));

      if (resp.statusCode == 200) {
        final data = json.decode(resp.body);
        final result = data['chart']['result'][0];
        final meta = result['meta'];
        final quote = result['indicators']['quote'][0];

        double livePrice = (meta['regularMarketPrice'] ?? 0.0).toDouble();
        final double prevClose = (meta['chartPreviousClose'] ?? livePrice).toDouble();
        double changePct = prevClose > 0 ? ((livePrice - prevClose) / prevClose) * 100 : 0.0;

        final List timestamps = result['timestamp'] as List? ?? [];
        final List highs = quote['high'] as List? ?? [];
        final List lows = quote['low'] as List? ?? [];
        final List closes = quote['close'] as List? ?? [];
        final List volumes = quote['volume'] as List? ?? [];

        List<Map<String, dynamic>> parsedBars = [];
        const Duration tzOffset = Duration(hours: 5, minutes: 30);

        for (int i = 0; i < timestamps.length; i++) {
          final t = timestamps[i];
          if (t == null) continue;
          final int unixSec = (t as num).toInt();
          if (unixSec % 300 != 0) continue; // Completed 5m grid bars only

          final h = highs.length > i && highs[i] != null ? (highs[i] as num).toDouble() : null;
          final l = lows.length > i && lows[i] != null ? (lows[i] as num).toDouble() : null;
          final c = closes.length > i && closes[i] != null ? (closes[i] as num).toDouble() : null;
          final v = volumes.length > i && volumes[i] != null ? (volumes[i] as num).toInt() : 0;

          if (h == null || l == null || c == null) continue;

          final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000, isUtc: true).add(tzOffset);
          final hh = dt.hour.toString().padLeft(2, '0');
          final mm = dt.minute.toString().padLeft(2, '0');

          parsedBars.add({
            'time': '$hh:$mm',
            'high': h,
            'low': l,
            'close': c,
            'volume': v,
          });
        }

        final istNow = DateTime.now().toUtc().add(tzOffset);
        final int istMinutes = istNow.hour * 60 + istNow.minute;
        final bool isFormingTime = istMinutes >= (9 * 60 + 15) && istMinutes < (9 * 60 + 30);

        // ── Phase-1 real-data overlay (SmartAPI, optional) ───────────────────
        // When SmartAPI candles are available they REPLACE the Yahoo bar series
        // so every downstream computation (opening range, breakout trigger,
        // entry/SL/target, sparkline, volume ratio, VWAP, EMA-9, volume) runs
        // on live broker data. Any failure leaves the Yahoo series untouched,
        // so the Yahoo path remains the guaranteed fallback.
        final TradingConfig? realDataConfig = tradingConfig;
        _SmartApiEnrichment? enrichment;
        if (realDataConfig != null &&
            realDataConfig.enhancements.useSmartapiMarketData &&
            realDataConfig.hasValidCredentials) {
          enrichment = await _loadSmartApiEnrichment(
            symbol: symbol,
            config: realDataConfig,
            istNow: istNow,
          );
          if (enrichment != null && enrichment.intradayBars.isNotEmpty) {
            parsedBars = _toParsedBars(enrichment.intradayBars);
            // The ORB trigger / entry / SL / target math keeps using the last
            // completed bar close (bar-series price) exactly as before.
            if (enrichment.lastBarClose > 0) {
              livePrice = enrichment.lastBarClose;
            }
          }
        }
        // Displayed / live price: prefer the real SmartAPI LTP (kept fresh by
        // an 8 s quote cache) so scanner currentPrice and the drift filter see
        // the actual traded price instead of a bar close up to 5 minutes old.
        // Falls back to the bar-series/Yahoo price when the LTP is unavailable.
        final double displayPrice = (enrichment != null && enrichment.ltp > 0)
            ? enrichment.ltp
            : livePrice;
        if (enrichment != null && prevClose > 0) {
          changePct = ((displayPrice - prevClose) / prevClose) * 100.0;
        }
        final MarketRegime? regime = enrichment?.regime;

        // Identify India 15m Opening Range Bars (09:15, 09:20, 09:25 IST)
        final List<Map<String, dynamic>> orBars = [];
        final List<Map<String, dynamic>> postOrBars = [];

        for (final b in parsedBars) {
          final String tm = b['time'] as String;
          if (tm == '09:15' || tm == '09:20' || tm == '09:25') {
            orBars.add(b);
          } else if (tm.compareTo('09:30') >= 0) {
            postOrBars.add(b);
          }
        }

        double orHigh = livePrice * 1.005;
        double orLow = livePrice * 0.995;

        if (orBars.isNotEmpty) {
          orHigh = orBars.map((b) => b['high'] as double).reduce((a, b) => a > b ? a : b);
          orLow = orBars.map((b) => b['low'] as double).reduce((a, b) => a < b ? a : b);
        }

        orHigh = ScripMasterService.roundToTick(orHigh);
        orLow = ScripMasterService.roundToTick(orLow);
        final double orMid = ScripMasterService.roundToTick((orHigh + orLow) / 2.0);

        // Confirmed Breakout Rule (Matches Live & Paper Trading Parity):
        // 1. Range must be locked (after 09:30 IST) and post-OR candle closed above orHigh.
        // 2. Live spot MUST STILL be holding above Stop-Loss (orMid) and near/above orHigh
        //    so stale morning spikes that already reversed cannot trigger dead entries!
        Map<String, dynamic>? latestBreakoutBar;
        if (!isFormingTime && postOrBars.isNotEmpty) {
          for (int i = postOrBars.length - 1; i >= 0; i--) {
            if ((postOrBars[i]['close'] as double) > orHigh) {
              latestBreakoutBar = postOrBars[i];
              break;
            }
          }
        }

        final bool hasActiveBreakout =
            !isFormingTime &&
            latestBreakoutBar != null &&
            livePrice > orMid &&
            livePrice >= orHigh * 0.999;

        final bool isTriggered = simulateTrigger || hasActiveBreakout;

        // Tick-safe actionable Entry, Stop-Loss, Target
        final double rawEntry = isTriggered
            ? (simulateTrigger
                ? (orHigh + 1.50)
                : (livePrice > orHigh ? livePrice : (latestBreakoutBar!['close'] as double)))
            : orHigh;
        final double entryPrice = ScripMasterService.roundToTick(rawEntry);
        final double stopLoss = orMid;
        final double risk = (entryPrice - stopLoss).abs().clamp(0.10, 99999.0);
        final double targetPrice = ScripMasterService.roundToTick(entryPrice + (rewardRisk * risk));
        final double trailingJump = calculateTrailingJump(entryPrice, stopLoss);

        final List<double> sparklinePoints =
            parsedBars.map((b) => (b['close'] as num).toDouble()).toList();

        double volRatio = 1.65;
        double totalPv = 0.0;
        int totalVol = 0;
        if (parsedBars.isNotEmpty) {
          final vols = parsedBars.map((b) => (b['volume'] as num).toDouble()).toList();
          final double avgV = vols.reduce((a, b) => a + b) / vols.length;
          final double lastV = vols.last;
          if (avgV > 0) {
            volRatio = (lastV / avgV).clamp(0.5, 5.0);
          }
          for (final b in parsedBars) {
            final h = (b['high'] as num).toDouble();
            final l = (b['low'] as num).toDouble();
            final c = (b['close'] as num).toDouble();
            final v = (b['volume'] as num).toInt();
            totalPv += ((h + l + c) / 3.0) * v;
            totalVol += v;
          }
        }
        final double vwap =
            totalVol > 0 ? ScripMasterService.roundToTick(totalPv / totalVol) : livePrice;

        // 5-minute EMA-9 calculation
        double ema9 = livePrice;
        if (parsedBars.isNotEmpty) {
          const k = 2.0 / (9.0 + 1.0);
          ema9 = (parsedBars.first['close'] as num).toDouble();
          for (final b in parsedBars) {
            final c = (b['close'] as num).toDouble();
            ema9 = (c * k) + (ema9 * (1.0 - k));
          }
          ema9 = ScripMasterService.roundToTick(ema9);
        }

        // Institutional Whale Flow
        String? whaleTag;
        if (volRatio >= 2.5) {
          whaleTag = livePrice >= vwap ? 'WHALE ACCUMULATION' : 'WHALE DISTRIBUTION';
        }

        final double diff = orHigh - livePrice;
        final double diffPct = livePrice > 0 ? (diff / livePrice) * 100 : 0.0;

        final String statusStr = isTriggered
            ? 'triggered'
            : (isFormingTime ? 'forming' : 'waiting');

        final String reason = isTriggered
            ? '⚡ Breakout confirmed above range high ₹${orHigh.toStringAsFixed(2)}'
            : isFormingTime
                ? '⏳ Locking 15m Opening Range (09:15 - 09:30 IST)...'
                : (diff > 0
                    ? 'Needs +₹${diff.toStringAsFixed(2)} (+${diffPct.toStringAsFixed(2)}%) to close above ₹${orHigh.toStringAsFixed(2)}'
                    : 'Monitoring live support near OR High ₹${orHigh.toStringAsFixed(2)}');

        // ── Phase-1 eligibility gates (real-data path only) ──────────────────
        // Without SmartAPI candles the gate inputs would be fabricated, so the
        // legacy Yahoo candidate keeps the neutral score / empty blockers.
        int eligibilityScore = 10;
        List<String> blockedGateReasons = const <String>[];
        if (enrichment != null && realDataConfig != null) {
          try {
            final MarketRegime regimeData = enrichment.regime;
            final bool isLong = livePrice >= orHigh;
            // 5-minute close confirmation comes from the real candle series.
            final bool closeConfirmed =
                simulateTrigger || enrichment.closeConfirmed;
            final double stopDistance = (livePrice - stopLoss).abs();
            final double targetDistance = (targetPrice - livePrice).abs();
            // Scanner-mode capital assumption (the dashboard sizes the actual
            // order later); ₹6,000 matches MarketConfig.india.defaultBudget.
            final double capitalBudget =
                config.defaultBudget > 0 ? config.defaultBudget : 6000.0;
            final double leverage = config.leverage > 0 ? config.leverage : 5.0;
            int estimatedQty = 1;
            if (livePrice > 0) {
              estimatedQty =
                  ((capitalBudget * 0.90 * leverage) / livePrice).floor();
              if (estimatedQty < 1) {
                estimatedQty = 1;
              } else if (estimatedQty > 100000) {
                estimatedQty = 100000;
              }
            }
            final double totalRoundTripCharges = BrokerageCalculator.calculate(
              buyPrice: livePrice,
              sellPrice: targetPrice,
              quantity: estimatedQty,
            ).totalCharges;
            // TradeEligibility compares roundTripCost against the PER-SHARE
            // stopDistance / targetDistance, so pass per-share charges, not the
            // whole-position charges (estimatedQty is always >= 1).
            final double roundTripCost = totalRoundTripCharges / estimatedQty;
            final double turnoverLakhs = totalPv / 100000.0;
            final GateResult gate = TradeEligibility.evaluate(
              GateInput(
                symbol: symbol,
                isLong: isLong,
                istNow: istNow,
                price: livePrice,
                stopDistance: stopDistance,
                targetDistance: targetDistance,
                atr14d: regimeData.atr14d,
                gapPct: regimeData.gapPct,
                orAtrRatio: regimeData.orAtrRatio,
                breakoutVolumeRatio: regimeData.breakoutVolumeRatio,
                rvolProjected: regimeData.rvolProjected,
                vwapSigma: regimeData.vwapSigma,
                cprWidthPct: regimeData.cprWidthPct,
                indiaVix: regimeData.indiaVix,
                turnoverLakhs: turnoverLakhs,
                // L1 spread from the broker FULL quote depth; 0.0 means the
                // depth was unavailable ("unknown, do not block").
                spreadPct: enrichment.spreadPct,
                closeConfirmed: closeConfirmed,
                indexAligned: regimeData.indexAligned,
                breadthPositive: regimeData.breadthPositive,
                capitalBudget: capitalBudget,
                roundTripCost: roundTripCost,
                // The ledger is not reachable from the scanner; 0 keeps the
                // forward-risk guard scoped to this trade's own risk.
                dailyRealizedPnl: 0.0,
                maxDailyLoss: 1500.0, // legacy TradingConfig default cap
              ),
              realDataConfig.enhancements,
            );
            eligibilityScore = gate.score;
            blockedGateReasons = List<String>.unmodifiable(gate.blockers);
          } catch (_) {
            // Gate evaluation must never break the scan: keep neutral values.
          }
        }

        // Real SmartAPI bar volume when the overlay succeeded; otherwise the
        // legacy Yahoo regularMarketVolume (byte-identical fallback behaviour).
        final int displayVolume = (enrichment != null && totalVol > 0)
            ? totalVol
            : (meta['regularMarketVolume'] ?? 1250000).toInt();

        return StockCandidate(
          symbol: symbol,
          name: getName(symbol),
          currentPrice: displayPrice,
          changePct: changePct,
          rsi: 70.8,
          volume: displayVolume,
          setups: getSetups(
            symbol,
            volumeRatio: volRatio,
            isTriggered: isTriggered,
            distancePct: diffPct > 0 ? diffPct : 0.0,
          ),
          openingRangeHigh: orHigh,
          openingRangeLow: orLow,
          entryPrice: entryPrice,
          stopLoss: stopLoss,
          targetPrice: targetPrice,
          trailingSlJump: trailingJump,
          rewardRisk: rewardRisk,
          status: statusStr,
          reason: reason,
          distanceToBreakout: diff > 0 ? diff : 0.0,
          distanceToBreakoutPct: diffPct > 0 ? diffPct : 0.0,
          sparkline: sparklinePoints.isNotEmpty ? sparklinePoints : [orLow, orMid, livePrice],
          volumeRatio: volRatio,
          vwap: vwap,
          ema9: ema9,
          whaleFlow: whaleTag,
          atr14d: regime?.atr14d ?? 0.0,
          gapPct: regime?.gapPct ?? 0.0,
          orAtrRatio: regime?.orAtrRatio ?? 0.0,
          breakoutVolumeRatio: regime?.breakoutVolumeRatio ?? 1.0,
          rvolProjected: regime?.rvolProjected ?? 1.0,
          vwapSigma: regime?.vwapSigma ?? 0.0,
          cprWidthPct: regime?.cprWidthPct ?? 0.0,
          prevDayHigh: regime?.prevDayHigh ?? 0.0,
          prevDayLow: regime?.prevDayLow ?? 0.0,
          prevDayClose: regime?.prevDayClose ?? 0.0,
          indexAligned: regime?.indexAligned ?? true,
          breadthPositive: regime?.breadthPositive ?? true,
          indiaVix: regime?.indiaVix ?? 13.5,
          eligibilityScore: eligibilityScore,
          blockedGateReasons: blockedGateReasons,
        );
      }
    } catch (_) {}

    return _buildFallback(symbol, simulateTrigger, rewardRisk);
  }

  // ── Phase-1 SmartAPI real-data helpers ─────────────────────────────────────

  /// Resolve one NSE equity token and fetch its real-time SmartAPI LTP.
  ///
  /// Returns null on any failure (unknown token, empty payload, thrown error)
  /// so [fetchLivePrice] can transparently keep using the Yahoo path.
  static Future<double?> _fetchSmartApiLtp(
    String symbol,
    TradingConfig config,
  ) async {
    try {
      final String token =
          await ScripMasterService.getSymbolToken(symbol, config: config);
      if (token.isEmpty || token == '0') {
        return null;
      }
      final String tradingSymbol = ScripMasterService.formatAngelSymbol(symbol);
      final Map<String, double> quotes =
          await SmartApiMarketDataService.fetchLtpBatch(
        config: config,
        instruments: <Map<String, String>>[
          <String, String>{
            'exchange': 'NSE',
            'tradingsymbol': tradingSymbol,
            'symbolToken': token,
            'symboltoken': token,
          },
        ],
      );
      if (quotes.isEmpty) {
        return null;
      }
      // The batch service may key its result by token or trading symbol.
      final double? direct =
          quotes[token] ?? quotes[tradingSymbol] ?? quotes[symbol];
      if (direct != null && direct > 0) {
        return direct;
      }
      if (quotes.length == 1) {
        final double only = quotes.values.first;
        if (only > 0) {
          return only;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Fetch and cache NSE historical candles through SmartAPI.
  ///
  /// Three layers protect the ~2 candle requests/second broker quota:
  ///  1. a per-symbol+interval TTL cache (empty/failed responses are cached
  ///     too, so an unavailable broker is not hammered),
  ///  2. an in-flight dedupe map so concurrent scans share ONE request per
  ///     symbol+interval instead of fanning out 25 sequential candle calls, and
  ///  3. a much longer TTL for `ONE_DAY` bars (daily data changes once a day).
  static Future<List<CandleBar>> _fetchCandlesCached({
    required TradingConfig config,
    required String symbol,
    required String symbolToken,
    required String interval,
    required DateTime from,
    required DateTime to,
  }) async {
    final String cacheKey = '$symbol:$interval';
    final Duration ttl =
        interval == 'ONE_DAY' ? _dailyCandleTtl : _intradayCandleTtl;
    final _CachedCandles? cached = _candleCache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.fetchedAt) < ttl) {
      return cached.bars;
    }
    final Future<List<CandleBar>>? inFlight = _candleFutures[cacheKey];
    if (inFlight != null) {
      // A concurrent scan already requested this series: share its result
      // instead of enqueueing a second broker call for the same data.
      return inFlight;
    }
    final Future<List<CandleBar>> future = _fetchCandlesAndCache(
      cacheKey: cacheKey,
      config: config,
      symbolToken: symbolToken,
      interval: interval,
      from: from,
      to: to,
    );
    _candleFutures[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_candleFutures[cacheKey], future)) {
        _candleFutures.remove(cacheKey);
      }
    }
  }

  /// Worker for [_fetchCandlesCached]: performs the broker call, writes the TTL
  /// cache entry and never throws.
  static Future<List<CandleBar>> _fetchCandlesAndCache({
    required String cacheKey,
    required TradingConfig config,
    required String symbolToken,
    required String interval,
    required DateTime from,
    required DateTime to,
  }) async {
    List<CandleBar> bars = const <CandleBar>[];
    try {
      bars = await SmartApiMarketDataService.fetchCandles(
        config: config,
        exchange: 'NSE',
        symbolToken: symbolToken,
        interval: interval,
        from: from,
        to: to,
      );
    } catch (_) {
      bars = const <CandleBar>[];
    }
    _candleCache[cacheKey] = _CachedCandles(
      bars: bars,
      fetchedAt: DateTime.now(),
    );
    return bars;
  }

  /// Yahoo chart metadata (last price + previous close) with a shared cache.
  ///
  /// Used for the index-alignment and India-VIX regimes so those two quotes are
  /// fetched once per TTL for the whole scan, not once per symbol.
  static Future<_IndexQuote> _fetchYahooQuoteCached(
    String ticker,
    Duration ttl,
  ) async {
    final DateTime now = DateTime.now();
    final _IndexQuote? cached = _indexQuoteCache[ticker];
    if (cached != null && now.difference(cached.fetchedAt) < ttl) {
      return cached;
    }
    double price = 0.0;
    double prevClose = 0.0;
    try {
      final int ts = now.millisecondsSinceEpoch;
      final Uri url = Uri.parse(
          'https://query1.finance.yahoo.com/v8/finance/chart/$ticker?range=1d&interval=5m&_cb=$ts');
      final http.Response resp = await http.get(url, headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        'Cache-Control': 'no-cache',
      }).timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final dynamic decoded = json.decode(resp.body);
        if (decoded is Map) {
          final dynamic chart = decoded['chart'];
          if (chart is Map) {
            final dynamic results = chart['result'];
            if (results is List && results.isNotEmpty) {
              final dynamic result = results[0];
              if (result is Map) {
                final dynamic meta = result['meta'];
                if (meta is Map) {
                  price = (meta['regularMarketPrice'] as num?)?.toDouble() ?? 0.0;
                  prevClose =
                      (meta['chartPreviousClose'] as num?)?.toDouble() ?? 0.0;
                }
              }
            }
          }
        }
      }
    } catch (_) {}
    final _IndexQuote quote = _IndexQuote(
      price: price,
      prevClose: prevClose,
      fetchedAt: now,
    );
    _indexQuoteCache[ticker] = quote;
    return quote;
  }

  /// India VIX via the existing Yahoo ticker, cached for [_vixQuoteTtl] so one
  /// quote serves every symbol in a scan. Returns 0.0 when unavailable.
  static Future<double> _fetchIndiaVixCached() async {
    final DateTime now = DateTime.now();
    final _IndexQuote? cached = _indexQuoteCache['%5INDIAVIX'];
    if (cached != null && now.difference(cached.fetchedAt) < _vixQuoteTtl) {
      return cached.price;
    }
    double price = 0.0;
    final double? vix = await fetchLivePrice('%5INDIAVIX');
    if (vix != null && vix > 0) {
      price = vix;
    }
    _indexQuoteCache['%5INDIAVIX'] = _IndexQuote(
      price: price,
      prevClose: 0.0,
      fetchedAt: now,
    );
    return price;
  }

  /// Real-time LTP for one symbol via the SmartAPI LTP batch endpoint, cached
  /// for [_ltpTtl] so a 3 s refresh storm spends at most one quote call per
  /// symbol per 8 s. Returns 0.0 when the quote is unavailable.
  static Future<double> _fetchLtpCached({
    required String symbol,
    required String symbolToken,
    required TradingConfig config,
  }) async {
    final DateTime now = DateTime.now();
    final _CachedLtp? cached = _ltpCache[symbol];
    if (cached != null && now.difference(cached.fetchedAt) < _ltpTtl) {
      return cached.price;
    }
    double price = 0.0;
    try {
      if (symbolToken.isNotEmpty && symbolToken != '0') {
        final Map<String, double> quotes =
            await SmartApiMarketDataService.fetchLtpBatch(
          config: config,
          instruments: <Map<String, String>>[
            <String, String>{
              'exchange': 'NSE',
              'symbolToken': symbolToken,
              'symboltoken': symbolToken,
            },
          ],
        );
        // The batch service keys its result by broker symbol token.
        final double? direct = quotes[symbolToken];
        if (direct != null && direct > 0) {
          price = direct;
        } else if (quotes.length == 1 && quotes.values.first > 0) {
          price = quotes.values.first;
        }
      }
    } catch (_) {}
    _ltpCache[symbol] = _CachedLtp(price: price, fetchedAt: now);
    return price;
  }

  /// Fetch the real SmartAPI bar series + regime analytics for one symbol.
  ///
  /// The returned [CandleBar] series replaces the Yahoo series for the ORB
  /// trigger / entry / EMA / VWAP math. Returns null — never throws — when the
  /// session is closed, the token cannot be resolved, the opening range is not
  /// yet fully formed, the broker returns no/partial candles, or any step
  /// fails, so the caller always keeps a valid Yahoo-derived candidate.
  static Future<_SmartApiEnrichment?> _loadSmartApiEnrichment({
    required String symbol,
    required TradingConfig config,
    required DateTime istNow,
  }) async {
    try {
      final int minutesNow = istNow.hour * 60 + istNow.minute;
      final bool isWeekend = istNow.weekday == DateTime.saturday ||
          istNow.weekday == DateTime.sunday;
      if (isWeekend ||
          minutesNow < 9 * 60 + 15 ||
          minutesNow > 15 * 60 + 30) {
        // Outside the NSE regular session there is no live regime to overlay.
        return null;
      }

      final String token =
          await ScripMasterService.getSymbolToken(symbol, config: config);
      if (token.isEmpty || token == '0') {
        return null;
      }

      // The historical endpoint consumes timezone-naive IST wall-clock strings.
      // Build the bounds from the IST components so the window is correct even
      // when the device timezone is not IST (CI / emulator).
      final DateTime sessionStart = DateTime(
        istNow.year,
        istNow.month,
        istNow.day,
        9,
        15,
      );
      final DateTime sessionNow = DateTime(
        istNow.year,
        istNow.month,
        istNow.day,
        istNow.hour,
        istNow.minute,
      );
      // Start-of-day 30 days back: guarantees enough completed daily bars for
      // ATR(14) even after a long holiday stretch.
      final DateTime dailyFrom = DateTime(
        istNow.year,
        istNow.month,
        istNow.day,
      ).subtract(const Duration(days: 30));
      final List<CandleBar> intradayBars = await _fetchCandlesCached(
        config: config,
        symbol: symbol,
        symbolToken: token,
        interval: 'FIVE_MINUTE',
        from: sessionStart,
        to: sessionNow,
      );
      if (intradayBars.isEmpty) {
        return null;
      }
      final List<CandleBar> orderedBars = List<CandleBar>.of(intradayBars)
        ..sort((CandleBar a, CandleBar b) => a.time.compareTo(b.time));

      // The 15-minute opening range must actually be formed before any
      // analytics are published: fewer than three completed 5-minute bars
      // (09:15 / 09:20 / 09:25 IST) means partial data, so keep the neutral
      // defaults instead of deriving an OR from a still-forming range.
      final List<CandleBar> orBars =
          orderedBars.where(_isOpeningRangeBar).toList();
      if (orBars.length < 3) {
        return null;
      }

      // Previous day OHLC + ATR(14) come from completed daily bars only: the
      // broker may already include today's (still forming) daily candle.
      final List<CandleBar> rawDailyBars = await _fetchCandlesCached(
        config: config,
        symbol: symbol,
        symbolToken: token,
        interval: 'ONE_DAY',
        from: dailyFrom,
        to: sessionNow,
      );
      final DateTime todayIst = DateTime(istNow.year, istNow.month, istNow.day);
      final List<CandleBar> dailyBars = rawDailyBars
          .where((CandleBar bar) =>
              bar.high > 0 &&
              bar.low > 0 &&
              bar.close > 0 &&
              DateTime(bar.time.year, bar.time.month, bar.time.day)
                  .isBefore(todayIst))
          .toList()
        ..sort((CandleBar a, CandleBar b) => a.time.compareTo(b.time));
      if (dailyBars.isEmpty) {
        // No completed prior session: CPR / ATR would have to be fabricated
        // from zero levels, so keep the neutral defaults instead.
        return null;
      }

      final CandleBar prevDay = dailyBars.last;
      final double prevDayHigh = prevDay.high;
      final double prevDayLow = prevDay.low;
      final double prevDayClose = prevDay.close;

      // Opening range from the three completed 09:15 / 09:20 / 09:25 bars.
      double orHigh = 0.0;
      double orLow = 0.0;
      for (final CandleBar bar in orBars) {
        if (bar.high <= 0 || bar.low <= 0) {
          continue;
        }
        if (orHigh <= 0 || bar.high > orHigh) {
          orHigh = bar.high;
        }
        if (orLow <= 0 || bar.low < orLow) {
          orLow = bar.low;
        }
      }
      orHigh = ScripMasterService.roundToTick(orHigh);
      orLow = ScripMasterService.roundToTick(orLow);

      int todayVolume = 0;
      for (final CandleBar bar in orderedBars) {
        todayVolume += bar.volume;
      }

      final double livePrice = orderedBars.last.close;
      final double dayOpen = orderedBars.first.open > 0
          ? orderedBars.first.open
          : orderedBars.first.close;

      // Index alignment: simplest robust rule — index up = aligned for longs.
      // Unknown context never blocks (defaults to aligned).
      final _IndexQuote nifty =
          await _fetchYahooQuoteCached('%5ENSEI', _indexQuoteTtl);
      final bool indexAligned = nifty.price > 0 && nifty.prevClose > 0
          ? nifty.price >= nifty.prevClose
          : true;

      // India VIX via the existing Yahoo ticker (cached for the whole scan);
      // 13.5 (long-run NIFTY mean) when unavailable so the VIX ceiling never
      // spuriously blocks a valid setup.
      final double vixQuote = await _fetchIndiaVixCached();
      final double indiaVix = vixQuote > 0 ? vixQuote : 13.5;

      // No advance/decline feed exists yet: neutral-positive by design (the
      // eligibility engine does not hard-block on breadth). Documented proxy
      // would require per-constituent changes and is intentionally not faked.
      const bool breadthPositive = true;

      // Time-of-day projected RVOL from completed daily bars (today's forming
      // bar is already excluded above). A normal NSE session is 375 minutes
      // (09:15–15:30), so the volume a typical day would have printed by now
      // is avgDailyVolume × elapsed/375. With fewer than five completed daily
      // bars there is no honest baseline, so the regime service keeps the
      // neutral 1.0x "unknown" factor instead.
      final List<int> rvolHistory;
      if (dailyBars.length >= 5) {
        final int rvolSampleSize =
            dailyBars.length < 20 ? dailyBars.length : 20;
        double volumeSum = 0.0;
        for (int i = dailyBars.length - rvolSampleSize;
            i < dailyBars.length;
            i++) {
          volumeSum += dailyBars[i].volume;
        }
        final double avgDailyVolume = volumeSum / rvolSampleSize;
        final int minutesSinceOpen =
            istNow.hour * 60 + istNow.minute - (9 * 60 + 15);
        final int elapsedMinutes = minutesSinceOpen < 1
            ? 1
            : (minutesSinceOpen > 375 ? 375 : minutesSinceOpen);
        final double expectedVolumeSoFar =
            avgDailyVolume * elapsedMinutes / 375.0;
        if (avgDailyVolume > 0) {
          // max(1, expected) matches the "divide by at least one share" rule.
          final int expectedRounded = expectedVolumeSoFar.round();
          rvolHistory = <int>[expectedRounded < 1 ? 1 : expectedRounded];
        } else {
          rvolHistory = const <int>[];
        }
      } else {
        rvolHistory = const <int>[];
      }

      // Breakout bar index for the breakout-volume ratio: last completed bar
      // closing beyond the opening range. -1 = no confirmed breakout yet.
      final bool isLongCandidate = orHigh > 0 && livePrice >= orHigh;
      int breakoutIndex = -1;
      if (orHigh > 0 && orLow > 0) {
        for (int i = 0; i < orderedBars.length; i++) {
          final double close = orderedBars[i].close;
          final bool brokeOut = isLongCandidate ? close > orHigh : close < orLow;
          if (brokeOut) {
            breakoutIndex = i;
          }
        }
      }

      // 5-minute close confirmation: the last completed bar must have closed
      // beyond the opening range in the candidate's direction.
      final double lastClose = orderedBars.last.close;
      final bool closeConfirmed =
          isLongCandidate ? lastClose > orHigh : lastClose < orLow;

      final MarketRegime regime = MarketRegimeService.build(
        intradayBars: orderedBars,
        dailyBars: dailyBars,
        prevDayHigh: prevDayHigh,
        prevDayLow: prevDayLow,
        prevDayClose: prevDayClose,
        dayOpen: dayOpen,
        indexAligned: indexAligned,
        breadthPositive: breadthPositive,
        indiaVix: indiaVix,
        cumulativeVolumeToday: todayVolume,
        // A single projected baseline gives today/expected = time-of-day RVOL;
        // empty history keeps the regime service's neutral 1.0x factor.
        cumulativeVolumeHistorySameMinute: rvolHistory,
        breakoutIndex: breakoutIndex,
        config: config.enhancements,
      );

      // L1 spread from the broker FULL quote depth (top bid/ask); 0.0 when the
      // depth is unavailable so the liquidity gate treats it as "unknown".
      final double spreadPct = await _fetchSpreadPctCached(
        symbol: symbol,
        symbolToken: token,
        config: config,
      );

      // Real-time LTP for the displayed / drift price; the bar series above
      // still drives the ORB trigger math. 0.0 when the quote is unavailable.
      final double ltp = await _fetchLtpCached(
        symbol: symbol,
        symbolToken: token,
        config: config,
      );

      return _SmartApiEnrichment(
        intradayBars: orderedBars,
        regime: regime,
        lastBarClose: livePrice,
        ltp: ltp,
        closeConfirmed: closeConfirmed,
        spreadPct: spreadPct,
      );
    } catch (_) {
      return null;
    }
  }

  /// True for plain NSE trading symbols; Yahoo pseudo-tickers ('%5ENSEI',
  /// '^INDIAVIX') and NFO option symbols are never sent to the token resolver.
  static bool _isSmartApiEligibleSymbol(String symbol) {
    final String upper = symbol.trim().toUpperCase();
    if (upper.isEmpty || upper.startsWith('%') || upper.startsWith('^')) {
      return false;
    }
    if (RegExp(r'\d{4,6}(CE|PE)$').hasMatch(upper)) {
      return false;
    }
    return RegExp(r'^[A-Z0-9&.\-]+$').hasMatch(upper);
  }

  /// True for the three 5-minute bars that form the 09:15–09:30 IST opening
  /// range (CandleBar.time is IST wall-clock, per [MarketRegimeService]).
  static bool _isOpeningRangeBar(CandleBar bar) {
    final int minuteOfDay = bar.time.hour * 60 + bar.time.minute;
    return minuteOfDay >= 9 * 60 + 15 && minuteOfDay < 9 * 60 + 30;
  }

  /// Map SmartAPI [CandleBar]s onto the internal Yahoo-style bar records so the
  /// existing ORB trigger / entry / EMA / VWAP math can consume real data
  /// unchanged (same `{'time','high','low','close','volume'}` shape).
  static List<Map<String, dynamic>> _toParsedBars(List<CandleBar> bars) {
    final List<Map<String, dynamic>> result = <Map<String, dynamic>>[];
    for (final CandleBar bar in bars) {
      final String hh = bar.time.hour.toString().padLeft(2, '0');
      final String mm = bar.time.minute.toString().padLeft(2, '0');
      result.add(<String, dynamic>{
        'time': '$hh:$mm',
        'high': bar.high,
        'low': bar.low,
        'close': bar.close,
        'volume': bar.volume,
      });
    }
    return result;
  }

  /// Fetch the L1 bid/ask spread (percent of mid) for one NSE symbol from the
  /// broker FULL quote depth, cached for [_spreadQuoteTtl]. Returns 0.0 when
  /// the depth is unavailable (callers treat 0.0 as "unknown, do not block").
  static Future<double> _fetchSpreadPctCached({
    required String symbol,
    required String symbolToken,
    required TradingConfig config,
  }) async {
    final DateTime now = DateTime.now();
    final _CachedSpread? cached = _spreadCache[symbol];
    if (cached != null && now.difference(cached.fetchedAt) < _spreadQuoteTtl) {
      return cached.spreadPct;
    }
    double spreadPct = 0.0;
    try {
      // Only use the FULL quote endpoint on an authenticated session: the
      // candle path above already handles login/backoff, so the scanner never
      // triggers a TOTP login storm through this auxiliary call.
      if (AngelApiService.isAuthenticated) {
        final Map<String, Map<String, dynamic>> quotes =
            await AngelApiService.getQuoteBatch(
          config: config,
          instruments: <Map<String, String>>[
            <String, String>{'exchange': 'NSE', 'symbolToken': symbolToken},
          ],
        );
        final Map<String, dynamic>? row = quotes[symbolToken];
        if (row != null) {
          spreadPct = _spreadPctFromDepth(row['depth']);
        }
      }
    } catch (_) {}
    _spreadCache[symbol] = _CachedSpread(spreadPct: spreadPct, fetchedAt: now);
    return spreadPct;
  }

  /// `(bestAsk - bestBid) / mid × 100` from a SmartAPI FULL-quote depth map.
  static double _spreadPctFromDepth(dynamic depth) {
    if (depth is! Map) {
      return 0.0;
    }
    final dynamic buyLevels = depth['buy'];
    final dynamic sellLevels = depth['sell'];
    if (buyLevels is! List || buyLevels.isEmpty) {
      return 0.0;
    }
    if (sellLevels is! List || sellLevels.isEmpty) {
      return 0.0;
    }
    final double? bid = _depthPrice(buyLevels[0]);
    final double? ask = _depthPrice(sellLevels[0]);
    if (bid == null || ask == null || bid <= 0 || ask <= 0 || ask < bid) {
      return 0.0;
    }
    final double mid = (bid + ask) / 2.0;
    return mid > 0 ? (ask - bid) / mid * 100.0 : 0.0;
  }

  /// SmartAPI depth levels carry prices as numbers or numeric strings.
  static double? _depthPrice(dynamic level) {
    if (level is! Map) {
      return null;
    }
    final dynamic raw = level['price'];
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.replaceAll(',', '').trim());
    return null;
  }

  static StockCandidate _buildFallback(
    String symbol,
    bool simulateTrigger,
    double rewardRisk,
  ) {
    double basePrice = 1339.70;
    if (symbol.contains('RELIANCE')) basePrice = 1339.70;
    if (symbol.contains('BAJFINANCE')) basePrice = 1117.00;
    if (symbol.contains('BSE')) basePrice = 3937.70;
    if (symbol.contains('LT')) basePrice = 4143.80;
    if (symbol.contains('MARUTI')) basePrice = 12854.00;

    final double orHigh = ScripMasterService.roundToTick(basePrice * 1.006);
    final double orLow = ScripMasterService.roundToTick(basePrice * 0.994);
    final double orMid = ScripMasterService.roundToTick((orHigh + orLow) / 2);

    final double entry = ScripMasterService.roundToTick(simulateTrigger ? (orHigh + 2.0) : orHigh);
    final double stop = orMid;
    final double risk = (entry - stop).abs();
    final double target = ScripMasterService.roundToTick(entry + (rewardRisk * risk));
    final double trailingJump = calculateTrailingJump(entry, stop);

    return StockCandidate(
      symbol: symbol,
      name: getName(symbol),
      currentPrice: basePrice,
      changePct: 1.50,
      rsi: 70.8,
      volume: 13756247,
      setups: getSetups(symbol, isTriggered: simulateTrigger),
      openingRangeHigh: orHigh,
      openingRangeLow: orLow,
      entryPrice: entry,
      stopLoss: stop,
      targetPrice: target,
      trailingSlJump: trailingJump,
      rewardRisk: rewardRisk,
      status: simulateTrigger ? 'triggered' : 'waiting',
      reason: simulateTrigger
          ? '⚡ Simulated Breakout Confirmed above ₹${orHigh.toStringAsFixed(2)}'
          : 'Needs to close above ₹${orHigh.toStringAsFixed(2)}',
      distanceToBreakout: orHigh - basePrice,
      distanceToBreakoutPct: 0.60,
      vwap: ScripMasterService.roundToTick(basePrice * 0.998),
      ema9: ScripMasterService.roundToTick(basePrice * 0.995),
    );
  }

  /// Size trade according to account budget, 5x MIS leverage, and daily risk circuit limit
  static Map<String, dynamic> calculateSizing({
    required double budget,
    required double entryPrice,
    required double stopLoss,
    required double targetPrice,
    required double leverage,
    required double trailingSlJump,
    double maxRiskCap = 1500.0,
  }) {
    if (entryPrice <= 0) {
      return {
        'sharesMis': 1,
        'sharesCash': 1,
        'marginUsed': 0.0,
        'cashBuffer': budget,
        'maxRisk': 0.0,
        'targetProfit': 0.0,
        'roiPct': 0.0,
        'sharesString': '1',
        'entryString': '0.00',
        'stopString': '0.00',
        'targetString': '0.00',
        'trailingJumpString': '1.00',
      };
    }

    final double marginPerShare = entryPrice / leverage;
    final double riskPerShare = (entryPrice - stopLoss).abs().clamp(0.05, 99999.0);
    final double gainPerShare = (targetPrice - entryPrice).abs();

    // Keep 10% safety buffer AND prevent single-trade risk from breaching daily loss limit
    final int byMargin = ((budget * 0.90) / marginPerShare).floor();
    final int byRisk = maxRiskCap > 0 ? (maxRiskCap / riskPerShare).floor() : byMargin;
    final int sharesMis = (byMargin < byRisk ? byMargin : byRisk).clamp(1, 100000);
    final int sharesCash = ((budget * 0.90) / entryPrice).floor().clamp(1, 100000);

    final double marginUsed = sharesMis * marginPerShare;
    final double cashBuffer = budget - marginUsed;

    final double maxRisk = sharesMis * riskPerShare;
    final double targetProfit = sharesMis * gainPerShare;
    final double roiPct = marginUsed > 0 ? (targetProfit / marginUsed) * 100 : 0.0;

    return {
      'sharesMis': sharesMis,
      'sharesCash': sharesCash,
      'marginUsed': marginUsed,
      'cashBuffer': cashBuffer,
      'maxRisk': maxRisk,
      'targetProfit': targetProfit,
      'roiPct': roiPct,
      'sharesString': sharesMis.toString(),
      'entryString': entryPrice.toStringAsFixed(2),
      'stopString': stopLoss.toStringAsFixed(2),
      'targetString': targetPrice.toStringAsFixed(2),
      'trailingJumpString': trailingSlJump.toStringAsFixed(2),
    };
  }

  /// Size Index Option trade (Fixed 1 lot: NIFTY=65, BANKNIFTY=30)
  static Map<String, dynamic> calculateOptionSizing({
    required double budget,
    required OptionContract contract,
    required double rewardRisk,
  }) {
    const int lots = 1;
    final int totalQuantity = lots * contract.lotSize;
    final double marginRequired = contract.entryPrice * totalQuantity;
    final double maxRisk = contract.stopLossPoints * totalQuantity;
    final double targetProfit = contract.targetPoints * totalQuantity;
    final double roiPct = marginRequired > 0 ? (targetProfit / marginRequired) * 100 : 0.0;

    return {
      'lots': lots,
      'lotSize': contract.lotSize,
      'quantity': totalQuantity,
      'marginRequired': marginRequired,
      'cashBuffer': budget - marginRequired,
      'maxRisk': maxRisk,
      'targetProfit': targetProfit,
      'roiPct': roiPct,
      'sharesString': '$lots Lot ($totalQuantity Qty)',
      'entryString': contract.entryPrice.toStringAsFixed(2),
      'stopString': contract.stopLossPrice.toStringAsFixed(2),
      'targetString': contract.targetPrice.toStringAsFixed(2),
      'stopLossPoints': contract.stopLossPoints,
      'targetPoints': contract.targetPoints,
    };
  }

  /// Fetch live Index spot data (NIFTY 50 / BANK NIFTY) and generate CE / PE Breakout setup with Live Greeks
  static Future<NiftyOptionCandidate> fetchNiftyOptionCandidate({
    bool simulateTrigger = false,
    double rewardRisk = 2.0,
    OptionIndex index = OptionIndex.nifty50,
    OptionMoneyness moneyness = OptionMoneyness.atm,
  }) async {
    try {
      final ticker = index.yahooTicker;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final url = Uri.parse(
          'https://query1.finance.yahoo.com/v8/finance/chart/$ticker?range=1d&interval=5m&_cb=$ts');
      final resp = await http.get(url, headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        'Cache-Control': 'no-cache',
      }).timeout(const Duration(seconds: 6));

      if (resp.statusCode == 200) {
        final data = json.decode(resp.body);
        final result = data['chart']['result'][0];
        final meta = result['meta'];
        final quote = result['indicators']['quote'][0];

        final double liveSpot =
            (meta['regularMarketPrice'] ?? (index == OptionIndex.bankNifty ? 52000.0 : 24200.0))
                .toDouble();
        final double prevClose = (meta['chartPreviousClose'] ?? liveSpot).toDouble();
        final double spotChangePct =
            prevClose > 0 ? ((liveSpot - prevClose) / prevClose) * 100.0 : 0.0;

        final List timestamps = result['timestamp'] as List? ?? [];
        final List highs = quote['high'] as List? ?? [];
        final List lows = quote['low'] as List? ?? [];
        final List closes = quote['close'] as List? ?? [];

        final List<Map<String, dynamic>> parsedBars = [];
        const tzOffset = Duration(hours: 5, minutes: 30);

        for (int i = 0; i < timestamps.length; i++) {
          final t = timestamps[i];
          if (t == null) continue;
          final int unixSec = (t as num).toInt();
          if (unixSec % 300 != 0) continue;

          final h = highs.length > i && highs[i] != null ? (highs[i] as num).toDouble() : null;
          final l = lows.length > i && lows[i] != null ? (lows[i] as num).toDouble() : null;
          final c = closes.length > i && closes[i] != null ? (closes[i] as num).toDouble() : null;

          if (h == null || l == null || c == null) continue;

          final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000, isUtc: true).add(tzOffset);
          final hh = dt.hour.toString().padLeft(2, '0');
          final mm = dt.minute.toString().padLeft(2, '0');

          parsedBars.add({
            'time': '$hh:$mm',
            'high': h,
            'low': l,
            'close': c,
          });
        }

        final List<Map<String, dynamic>> orBars = [];
        final List<Map<String, dynamic>> postOrBars = [];

        for (final b in parsedBars) {
          final String tm = b['time'] as String;
          if (tm == '09:15' || tm == '09:20' || tm == '09:25') {
            orBars.add(b);
          } else if (tm.compareTo('09:30') >= 0) {
            postOrBars.add(b);
          }
        }

        double orHigh = liveSpot * 1.0025;
        double orLow = liveSpot * 0.9975;

        if (orBars.isNotEmpty) {
          orHigh = orBars.map((b) => b['high'] as double).reduce((a, b) => a > b ? a : b);
          orLow = orBars.map((b) => b['low'] as double).reduce((a, b) => a < b ? a : b);
        }

        final istNow = DateTime.now().toUtc().add(tzOffset);
        final istMinutes = istNow.hour * 60 + istNow.minute;
        final bool isFormingTime = istMinutes >= (9 * 60 + 15) && istMinutes < (9 * 60 + 30);

        BreakoutDirection direction = BreakoutDirection.none;

        if (simulateTrigger) {
          direction = BreakoutDirection.bullishCall;
        } else if (!isFormingTime && orBars.isNotEmpty && postOrBars.isNotEmpty) {
          if (liveSpot > orHigh) {
            final hasBullishClose = postOrBars.any((b) => (b['close'] as double) > orHigh);
            if (hasBullishClose) {
              direction = BreakoutDirection.bullishCall;
            }
          } else if (liveSpot < orLow) {
            final hasBearishClose = postOrBars.any((b) => (b['close'] as double) < orLow);
            if (hasBearishClose) {
              direction = BreakoutDirection.bearishPut;
            }
          }
        }

        final bool isTriggered = simulateTrigger || direction != BreakoutDirection.none;
        final int atmStrike = OptionChainService.calculateAtmStrike(liveSpot, index);

        final expiryDate = OptionChainService.getNearestExpiryDate(null, index);
        final int dte = expiryDate.difference(DateTime(istNow.year, istNow.month, istNow.day)).inDays;
        final bool isExpiryDay = dte == 0;

        final double pcr =
            OptionChainService.calculatePcr(spotPrice: liveSpot, spotChangePct: spotChangePct);
        final String pcrSentiment = OptionChainService.getPcrSentiment(pcr);

        final ceContract = OptionChainService.getOptionContract(
          spotPrice: liveSpot,
          isCall: true,
          stopLossPoints: index.defaultStopLoss,
          targetPoints: index.defaultStopLoss * rewardRisk,
          index: index,
          moneyness: moneyness,
        );

        final peContract = OptionChainService.getOptionContract(
          spotPrice: liveSpot,
          isCall: false,
          stopLossPoints: index.defaultStopLoss,
          targetPoints: index.defaultStopLoss * rewardRisk,
          index: index,
          moneyness: moneyness,
        );

        final selectedContract = direction == BreakoutDirection.bearishPut ? peContract : ceContract;

        final double distCe = (orHigh - liveSpot) > 0 ? (orHigh - liveSpot) : 0.0;
        final double distPe = (liveSpot - orLow) > 0 ? (liveSpot - orLow) : 0.0;

        String reason;
        if (direction == BreakoutDirection.bullishCall) {
          reason =
              '⚡ Bullish Breakout Confirmed! Spot ₹${liveSpot.toStringAsFixed(1)} > OR High ₹${orHigh.toStringAsFixed(1)}. Triggering ${selectedContract.tradingSymbol}.';
        } else if (direction == BreakoutDirection.bearishPut) {
          reason =
              '⚡ Bearish Breakdown Confirmed! Spot ₹${liveSpot.toStringAsFixed(1)} < OR Low ₹${orLow.toStringAsFixed(1)}. Triggering ${selectedContract.tradingSymbol}.';
        } else if (isFormingTime) {
          reason =
              '⏳ Opening Range forming (09:15-09:30 IST). High ₹${orHigh.toStringAsFixed(1)} | Low ₹${orLow.toStringAsFixed(1)}.';
        } else {
          reason =
              '🌊 Spot inside 15m Range (₹${orLow.toStringAsFixed(1)} - ₹${orHigh.toStringAsFixed(1)}). CE +₹${distCe.toStringAsFixed(0)} pts | PE -₹${distPe.toStringAsFixed(0)} pts.';
        }

        final sparklinePoints = parsedBars.map((b) => (b['close'] as num).toDouble()).toList();
        final statusStr = isTriggered ? 'triggered' : (isFormingTime ? 'forming' : 'waiting');

        final chainLadder = OptionChainService.buildChainLadder(
          spotPrice: liveSpot,
          expiryDate: expiryDate,
          index: index,
        );

        return NiftyOptionCandidate(
          spotPrice: liveSpot,
          spotChangePct: spotChangePct,
          openingRangeHigh: orHigh,
          openingRangeLow: orLow,
          atmStrike: atmStrike,
          ceContract: ceContract,
          peContract: peContract,
          selectedContract: selectedContract,
          direction: direction,
          status: statusStr,
          reason: reason,
          distanceToCeBreakout: distCe,
          distanceToPeBreakdown: distPe,
          sparkline: sparklinePoints.isNotEmpty
              ? sparklinePoints
              : [orLow, (orHigh + orLow) / 2, liveSpot],
          pcr: pcr,
          pcrSentiment: pcrSentiment,
          dte: dte,
          isExpiryDay: isExpiryDay,
          chainLadder: chainLadder,
          index: index,
          moneyness: moneyness,
        );
      }
    } catch (_) {}

    return _buildNiftyOptionFallback(simulateTrigger, rewardRisk, index, moneyness);
  }

  static NiftyOptionCandidate _buildNiftyOptionFallback(
    bool simulateTrigger,
    double rewardRisk, [
    OptionIndex index = OptionIndex.nifty50,
    OptionMoneyness moneyness = OptionMoneyness.atm,
  ]) {
    final double liveSpot = index == OptionIndex.bankNifty ? 52150.00 : 24200.00;
    final double orHigh = liveSpot * 1.0025;
    final double orLow = liveSpot * 0.9975;
    final int atmStrike = OptionChainService.calculateAtmStrike(liveSpot, index);
    final expiryDate = OptionChainService.getNearestExpiryDate(null, index);

    final ceContract = OptionChainService.getOptionContract(
      spotPrice: liveSpot,
      isCall: true,
      stopLossPoints: index.defaultStopLoss,
      targetPoints: index.defaultStopLoss * rewardRisk,
      index: index,
      moneyness: moneyness,
    );

    final peContract = OptionChainService.getOptionContract(
      spotPrice: liveSpot,
      isCall: false,
      stopLossPoints: index.defaultStopLoss,
      targetPoints: index.defaultStopLoss * rewardRisk,
      index: index,
      moneyness: moneyness,
    );

    final direction = simulateTrigger ? BreakoutDirection.bullishCall : BreakoutDirection.none;
    final selectedContract = direction == BreakoutDirection.bearishPut ? peContract : ceContract;

    final chainLadder = OptionChainService.buildChainLadder(
      spotPrice: liveSpot,
      expiryDate: expiryDate,
      index: index,
    );

    return NiftyOptionCandidate(
      spotPrice: liveSpot,
      spotChangePct: 0.45,
      openingRangeHigh: orHigh,
      openingRangeLow: orLow,
      atmStrike: atmStrike,
      ceContract: ceContract,
      peContract: peContract,
      selectedContract: selectedContract,
      direction: direction,
      status: simulateTrigger ? 'triggered' : 'waiting',
      reason: simulateTrigger
          ? '⚡ Simulated Breakout Confirmed! Triggering ${selectedContract.tradingSymbol}.'
          : 'Waiting for ${index.displayName} breakout > ₹${orHigh.toStringAsFixed(1)} (CE) or < ₹${orLow.toStringAsFixed(1)} (PE).',
      distanceToCeBreakout: orHigh - liveSpot,
      distanceToPeBreakdown: liveSpot - orLow,
      sparkline: [orLow, (orHigh + orLow) / 2, liveSpot],
      pcr: 1.05,
      pcrSentiment: 'Neutral Rangebound Sentiment',
      dte: 2,
      isExpiryDay: false,
      chainLadder: chainLadder,
      index: index,
      moneyness: moneyness,
    );
  }
}

/// TTL cache entry for one SmartAPI historical-candle series
/// (`'<symbol>:FIVE_MINUTE'` / `'<symbol>:ONE_DAY'`).
class _CachedCandles {
  final List<CandleBar> bars;
  final DateTime fetchedAt;

  const _CachedCandles({required this.bars, required this.fetchedAt});
}

/// Cached Yahoo index/VIX quote used for the index-alignment and VIX regimes.
class _IndexQuote {
  final double price;
  final double prevClose;
  final DateTime fetchedAt;

  const _IndexQuote({
    required this.price,
    required this.prevClose,
    required this.fetchedAt,
  });
}

/// Real-data overlay computed once per symbol refresh. [intradayBars] replaces
/// the Yahoo bar series for the ORB math, [regime] carries ATR / CPR / VWAP /
/// RVOL analytics, [lastBarClose] is the bar-series close used by the trigger
/// math, [ltp] is the real-time last-traded price used for the displayed price
/// and drift filter, and the remaining fields feed the eligibility gates.
class _SmartApiEnrichment {
  final List<CandleBar> intradayBars;
  final MarketRegime regime;
  final double lastBarClose;
  final double ltp;
  final bool closeConfirmed;
  final double spreadPct;

  const _SmartApiEnrichment({
    required this.intradayBars,
    required this.regime,
    required this.lastBarClose,
    required this.ltp,
    required this.closeConfirmed,
    required this.spreadPct,
  });
}

/// Cached L1 spread snapshot (percent of mid) from the FULL quote depth.
class _CachedSpread {
  final double spreadPct;
  final DateTime fetchedAt;

  const _CachedSpread({required this.spreadPct, required this.fetchedAt});
}

/// Cached real-time LTP snapshot used for the displayed price / drift filter.
class _CachedLtp {
  final double price;
  final DateTime fetchedAt;

  const _CachedLtp({required this.price, required this.fetchedAt});
}
