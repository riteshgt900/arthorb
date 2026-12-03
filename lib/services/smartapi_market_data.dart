import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/candle_bar.dart';
import '../models/trading_config.dart';
import 'angel_api_service.dart';

/// Broker-grade SmartAPI market-data layer: batched LTP quotes and windowed
/// historical candles that replace the Yahoo Finance hot path.
///
/// Production rules encoded here:
///  * Every public method is defensive: failures return empty results and never
///    throw into the trading engine.
///  * Quotes are batched under the SmartAPI 50-token request cap.
///  * Candle requests are split into conservative windows, issued sequentially
///    and throttled to [maxCandleCallsPerSecond] so the historical endpoint
///    quota is never exceeded.
///  * Candle windows are cached per (exchange, token, interval, window date)
///    for 60s (5 minutes for `ONE_DAY` bars) so repeated radar scans during
///    market hours do not burn the historical quota.
///
/// Transport: the shared `AngelApiService.authedPostJson` helper returns the
/// decoded top-level SmartAPI envelope. The quote endpoint nests a map under
/// `data`, while the historical endpoint nests a **list** under `data`, so this
/// service extracts candle rows defensively. If a helper payload is unusable
/// anyway, the service caches a fallback to one direct authenticated POST with
/// identical SmartAPI headers (Bearer JWT, `X-PrivateKey`, IP headers) so the
/// candle path keeps working regardless of helper envelope handling.
class SmartApiMarketDataService {
  SmartApiMarketDataService._();

  /// SmartAPI quote endpoint cap: maximum symbol tokens per request.
  static const int maxSymbolsPerQuoteRequest = 50;

  /// SmartAPI historical endpoint cap: maximum candle requests per second.
  static const int maxCandleCallsPerSecond = 2;

  static const String _quotePath =
      '/rest/secure/angelbroking/market/v1/quote';
  static const String _candlePath =
      '/rest/secure/angelbroking/historical/v1/getCandleData';

  static const Duration _httpTimeout = Duration(seconds: 10);
  static const Duration _rateLimitCooldown = Duration(seconds: 5);
  static const Duration _candleRateWindow = Duration(seconds: 1);
  static const Duration _minCandleWait = Duration(milliseconds: 10);
  static const Duration _maxCandleWait = Duration(seconds: 2);
  static const Duration _intradayCacheTtl = Duration(seconds: 60);
  static const Duration _dailyCacheTtl = Duration(minutes: 5);
  static const Duration _authBackoffDuration = Duration(seconds: 30);
  static const Duration _istOffset = Duration(hours: 5, minutes: 30);
  static const int _maxCandleWindows = 600;
  static const int _epochMillisThreshold = 100000000000;

  static final Map<String, _CandleCacheEntry> _candleCache = {};
  static final List<DateTime> _candleCallTimestamps = <DateTime>[];
  static final RegExp _timezoneSuffix = RegExp(r'(?:Z|z|[+-]\d{2}:?\d{2})$');

  static DateTime? _lastSuccessAt;
  static DateTime? _rateLimitedUntil;
  static DateTime? _authBackoffUntil;
  static bool _quoteDirectPreferred = false;
  static bool _candleDirectPreferred = false;

  /// True while SmartAPI is believed to be rejecting requests (HTTP 403/429 or
  /// an explicit rate-limit message). Clears automatically after a short
  /// cooldown, so callers can back off without permanent poisoning.
  static bool get isRateLimited {
    final until = _rateLimitedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// Last time any quote or candle call succeeded (null before the first one).
  static DateTime? get lastSuccessAt => _lastSuccessAt;

  /// Clears the candle cache, throttle bookkeeping and transport preference.
  static void clearCache() {
    _candleCache.clear();
    _candleCallTimestamps.clear();
    _rateLimitedUntil = null;
    _authBackoffUntil = null;
    resetTransportCache();
  }

  /// Clears the cached "shared helper vs direct HTTP" transport decision so the
  /// next call re-probes `AngelApiService.authedPostJson`. Used by tests,
  /// account switches and app restarts; [clearCache] also calls this.
  ///
  /// Returns a completed future so test harnesses can `await` it safely.
  static Future<void> resetTransportCache() {
    _quoteDirectPreferred = false;
    _candleDirectPreferred = false;
    return Future<void>.value();
  }

  /// Fetches last-traded prices for many instruments using the SmartAPI batch
  /// quote endpoint (LTP mode).
  ///
  /// Each instrument is `{'exchange': 'NSE' | 'NFO', 'symbolToken': '2885'}`.
  /// Returns a `symbolToken -> ltp` map containing only positive prices; any
  /// token the broker did not return is simply absent.
  static Future<Map<String, double>> fetchLtpBatch({
    required TradingConfig config,
    required List<Map<String, String>> instruments,
  }) async {
    final ltpByToken = <String, double>{};
    // Paper/alerts-only configurations have no broker credentials: never touch
    // the network (or attempt a login) for them, so the scanner cannot cause a
    // TOTP login storm. A failed session also short-circuits for a cooldown.
    if (!config.hasValidCredentials || _isAuthUnavailable()) {
      return ltpByToken;
    }
    try {
      final tokensByExchange = <String, List<String>>{};
      final seen = <String>{};
      for (final instrument in instruments) {
        if (instrument.isEmpty) continue;
        final exchange = (instrument['exchange'] ?? '').trim().toUpperCase();
        final token =
            (instrument['symbolToken'] ?? instrument['symboltoken'] ?? '')
                .trim();
        if (exchange.isEmpty || token.isEmpty || token == '0') continue;
        if (!seen.add('$exchange|$token')) continue;
        tokensByExchange.putIfAbsent(exchange, () => <String>[]).add(token);
      }
      for (final exchangeEntry in tokensByExchange.entries) {
        final chunks = chunkTokens(exchangeEntry.value);
        for (final chunk in chunks) {
          final payload = await _fetchQuotePayload(
            config,
            <String, dynamic>{
              'mode': 'LTP',
              'exchangeTokens': <String, List<String>>{
                exchangeEntry.key: chunk,
              },
            },
          );
          for (final item in _extractFetchedRows(payload)) {
            if (item is! Map) continue;
            final rawToken = item['symbolToken'] ??
                item['symboltoken'] ??
                item['token'] ??
                '';
            final token = rawToken.toString().trim();
            final ltp = _toDouble(item['ltp']);
            if (token.isEmpty || ltp == null || ltp <= 0) continue;
            ltpByToken[token] = ltp;
          }
        }
      }
    } catch (error) {
      debugPrint('[SmartApiMarketData] LTP batch degraded: $error');
    }
    return ltpByToken;
  }

  /// Fetches historical OHLCV candles from SmartAPI, splitting the range into
  /// endpoint-safe windows and serving recently fetched windows from cache.
  ///
  /// [interval] is a SmartAPI enum string (`ONE_MINUTE`, `FIVE_MINUTE`,
  /// `FIFTEEN_MINUTE`, `ONE_DAY`, ...). [from] / [to] are treated as IST
  /// wall-clock times (the SmartAPI historical API works in IST). Returns bars
  /// sorted ascending by time; empty on any failure.
  static Future<List<CandleBar>> fetchCandles({
    required TradingConfig config,
    required String exchange,
    required String symbolToken,
    required String interval,
    required DateTime from,
    required DateTime to,
  }) async {
    final merged = <DateTime, CandleBar>{};
    final normalizedExchange = exchange.trim().toUpperCase();
    final normalizedToken = symbolToken.trim();
    final normalizedInterval = interval.trim().toUpperCase();
    if (!config.hasValidCredentials || _isAuthUnavailable()) {
      return const <CandleBar>[];
    }
    try {
      if (normalizedExchange.isEmpty ||
          normalizedToken.isEmpty ||
          normalizedToken == '0' ||
          normalizedInterval.isEmpty ||
          !to.isAfter(from)) {
        return const <CandleBar>[];
      }
      final windows = splitCandleWindows(
        from: from,
        to: to,
        interval: normalizedInterval,
      );
      for (final window in windows) {
        final windowFrom = window['from'];
        final windowTo = window['to'];
        if (windowFrom == null ||
            windowTo == null ||
            !windowTo.isAfter(windowFrom)) {
          continue;
        }
        final cacheKey = _candleCacheKey(
          normalizedExchange,
          normalizedToken,
          normalizedInterval,
          windowFrom,
        );
        final cachedBars = _readCache(cacheKey);
        if (cachedBars != null) {
          for (final bar in cachedBars) {
            merged[bar.time] = bar;
          }
          continue;
        }
        if (isRateLimited) break;
        final rows = await _fetchCandleRows(
          config,
          <String, dynamic>{
            'exchange': normalizedExchange,
            'symboltoken': normalizedToken,
            'interval': normalizedInterval,
            'fromdate': _formatCandleTimestamp(windowFrom),
            'todate': _formatCandleTimestamp(windowTo),
          },
        );
        if (rows == null) continue;
        final bars = parseCandles(rows);
        _writeCache(cacheKey, bars, _cacheTtlForInterval(normalizedInterval));
        for (final bar in bars) {
          merged[bar.time] = bar;
        }
      }
    } catch (error) {
      debugPrint('[SmartApiMarketData] Candle fetch degraded: $error');
    }
    final result = merged.values
        .where((bar) => _isWithinRange(bar, from, to, normalizedInterval))
        .toList();
    result.sort((a, b) => a.time.compareTo(b.time));
    return result;
  }

  /// Splits a flat token list into SmartAPI quote-sized chunks (max 50 by
  /// default). Returns the chunks themselves so callers can count or iterate
  /// batches; an empty token list yields no chunks.
  static List<List<String>> chunkTokens(
    List<String> tokens, [
    int size = 50,
  ]) {
    if (tokens.isEmpty) return const <List<String>>[];
    final chunkSize = size < 1 ? 1 : size;
    final chunks = <List<String>>[];
    for (var start = 0; start < tokens.length; start += chunkSize) {
      final end = start + chunkSize < tokens.length
          ? start + chunkSize
          : tokens.length;
      chunks.add(tokens.sublist(start, end));
    }
    return chunks;
  }

  /// Splits a candle range into windows that respect SmartAPI's per-call
  /// historical limits. Intraday windows are deliberately conservative
  /// (`ONE_MINUTE` uses 25 days, not the raw 30-day cap) and each returned map
  /// carries `{'from': DateTime, 'to': DateTime}`.
  static List<Map<String, DateTime>> splitCandleWindows({
    required DateTime from,
    required DateTime to,
    required String interval,
  }) {
    final windows = <Map<String, DateTime>>[];
    if (!to.isAfter(from)) return windows;
    final maxWindowDays = _maxWindowDays(interval.trim().toUpperCase());
    var cursor = from;
    var guard = 0;
    while (cursor.isBefore(to) && guard < _maxCandleWindows) {
      guard++;
      var end = cursor.add(Duration(days: maxWindowDays));
      if (end.isAfter(to)) end = to;
      if (!end.isAfter(cursor)) break;
      windows.add(<String, DateTime>{'from': cursor, 'to': end});
      cursor = end;
    }
    return windows;
  }

  /// Parses SmartAPI historical rows shaped
  /// `[timestamp, open, high, low, close, volume]` into [CandleBar]s.
  ///
  /// Defensive by design: null/garbage rows, malformed timestamps, non-numeric
  /// or non-positive OHLC values and inverted high/low ranges are skipped.
  /// Numeric-string prices are coerced, unparseable volume becomes 0, epochs
  /// are accepted as seconds or milliseconds, and every bar time is normalised
  /// to IST wall clock regardless of device timezone. Output is time-ordered.
  static List<CandleBar> parseCandles(List<dynamic>? raw) {
    if (raw == null || raw.isEmpty) return const <CandleBar>[];
    final bars = <CandleBar>[];
    for (final row in raw) {
      if (row is! List || row.length < 6) continue;
      final time = _parseCandleTime(row[0]);
      if (time == null) continue;
      final open = _toDouble(row[1]);
      final high = _toDouble(row[2]);
      final low = _toDouble(row[3]);
      final close = _toDouble(row[4]);
      if (open == null || high == null || low == null || close == null) {
        continue;
      }
      if (open <= 0 || high <= 0 || low <= 0 || close <= 0 || high < low) {
        continue;
      }
      bars.add(
        CandleBar(
          time: time,
          open: open,
          high: high,
          low: low,
          close: close,
          volume: _toInt(row[5]) ?? 0,
        ),
      );
    }
    bars.sort((a, b) => a.time.compareTo(b.time));
    return bars;
  }

  // ---------------------------------------------------------------------------
  // Transport layer (shared helper first, direct authenticated POST fallback).
  // ---------------------------------------------------------------------------

  static Future<Map<String, dynamic>?> _fetchQuotePayload(
    TradingConfig config,
    Map<String, dynamic> body,
  ) async {
    if (!_quoteDirectPreferred) {
      try {
        final envelope =
            await AngelApiService.authedPostJson(config, _quotePath, body);
        if (envelope != null) {
          _markSuccess();
          return envelope;
        }
      } catch (error) {
        debugPrint('[SmartApiMarketData] Shared quote transport failed: $error');
      }
      _quoteDirectPreferred = true;
      debugPrint('[SmartApiMarketData] Using direct quote transport');
    }
    final payload = await _directAuthedPost(config, _quotePath, body);
    if (payload != null) _markSuccess();
    return payload;
  }

  static Future<List<dynamic>?> _fetchCandleRows(
    TradingConfig config,
    Map<String, dynamic> body,
  ) async {
    if (!_candleDirectPreferred) {
      await _awaitCandleSlot();
      Map<String, dynamic>? envelope;
      try {
        envelope =
            await AngelApiService.authedPostJson(config, _candlePath, body);
      } catch (error) {
        debugPrint(
          '[SmartApiMarketData] Shared candle transport failed: $error',
        );
      }
      final rows = _extractCandleRows(envelope);
      if (rows != null) {
        _markSuccess();
        return rows;
      }
      _candleDirectPreferred = true;
      debugPrint('[SmartApiMarketData] Using direct candle transport');
    }
    await _awaitCandleSlot();
    final payload = await _directAuthedPost(
      config,
      _candlePath,
      body,
      beforeRetry: _awaitCandleSlot,
    );
    final rows = _extractCandleRows(payload);
    if (rows != null) _markSuccess();
    return rows;
  }

  static Future<Map<String, dynamic>?> _directAuthedPost(
    TradingConfig config,
    String path,
    Map<String, dynamic> body, {
    Future<void> Function()? beforeRetry,
  }) async {
    try {
      if (_isAuthUnavailable()) return null;
      var session = await AngelApiService.ensureSession(config);
      if (!session.success || session.jwtToken == null) {
        _markAuthFailure();
        return null;
      }
      _authBackoffUntil = null;
      var response = await _postOnce(config, path, body, session.jwtToken!);
      var decoded = _decodeBody(response.body);
      if (_isTokenExpiredResponse(response.statusCode, decoded)) {
        AngelApiService.clearSession();
        session = await AngelApiService.ensureSession(config);
        if (!session.success || session.jwtToken == null) {
          _markAuthFailure();
          return null;
        }
        if (beforeRetry != null) await beforeRetry();
        response = await _postOnce(config, path, body, session.jwtToken!);
        decoded = _decodeBody(response.body);
      }
      if (_isRateLimitFailure(response.statusCode, decoded)) {
        _markRateLimited();
        return null;
      }
      if (response.statusCode != 200 || decoded == null) {
        debugPrint(
          '[SmartApiMarketData] $path failed with HTTP ${response.statusCode}',
        );
        return null;
      }
      if (decoded['status'] == false) return null;
      final data = decoded['data'];
      if (data is List) return <String, dynamic>{'data': data};
      if (data is Map) return Map<String, dynamic>.from(data);
      return null;
    } catch (error) {
      debugPrint('[SmartApiMarketData] Direct SmartAPI call failed: $error');
      return null;
    }
  }

  static Future<http.Response> _postOnce(
    TradingConfig config,
    String path,
    Map<String, dynamic> body,
    String jwtToken,
  ) {
    return http
        .post(
          Uri.parse('${AngelApiService.baseUrl}$path'),
          headers: _requestHeaders(config, jwtToken),
          body: jsonEncode(body),
        )
        .timeout(_httpTimeout);
  }

  static Map<String, String> _requestHeaders(
    TradingConfig config,
    String jwtToken,
  ) {
    return <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-UserType': 'USER',
      'X-SourceID': 'WEB',
      'X-ClientLocalIP': '192.168.1.10',
      'X-ClientPublicIP': AngelApiService.publicIp,
      'X-MACAddress': 'fe80::1',
      'X-PrivateKey': config.apiKey.trim(),
      'Authorization': 'Bearer $jwtToken',
    };
  }

  static Map<String, dynamic>? _decodeBody(String responseBody) {
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (error) {
      debugPrint('[SmartApiMarketData] Non-JSON SmartAPI response: $error');
    }
    return null;
  }

  static bool _isTokenExpiredResponse(
    int statusCode,
    Map<String, dynamic>? decoded,
  ) {
    if (statusCode == 401) return true;
    final errorCode = decoded?['errorcode']?.toString().toUpperCase() ?? '';
    final message = decoded?['message']?.toString().toLowerCase() ?? '';
    return errorCode == 'AB1000' ||
        errorCode == 'AB1010' ||
        errorCode == 'AG8001' ||
        errorCode == 'AG8002' ||
        message.contains('invalid token') ||
        message.contains('token expired');
  }

  static bool _isRateLimitFailure(
    int statusCode,
    Map<String, dynamic>? decoded,
  ) {
    if (statusCode == 403 || statusCode == 429) return true;
    final errorCode = decoded?['errorcode']?.toString().toUpperCase() ?? '';
    final message = decoded?['message']?.toString().toLowerCase() ?? '';
    return errorCode == 'AG8003' ||
        message.contains('rate limit') ||
        message.contains('too many requests') ||
        message.contains('access denied');
  }

  static void _markSuccess() {
    _lastSuccessAt = DateTime.now();
    _rateLimitedUntil = null;
    _authBackoffUntil = null;
  }

  /// True when a previous authenticated call failed AND the shared session is
  /// still unauthenticated, so the next attempt is short-circuited instead of
  /// hammering TOTP login on every radar scan.
  static bool _isAuthUnavailable() {
    if (AngelApiService.isAuthenticated) {
      _authBackoffUntil = null;
      return false;
    }
    final until = _authBackoffUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  static void _markAuthFailure() {
    _authBackoffUntil = DateTime.now().add(_authBackoffDuration);
    debugPrint('[SmartApiMarketData] SmartAPI session unavailable, backing off');
  }

  static void _markRateLimited() {
    _rateLimitedUntil = DateTime.now().add(_rateLimitCooldown);
    debugPrint('[SmartApiMarketData] SmartAPI rate limit detected, cooling down');
  }

  /// Sequential 2-calls-per-second candle throttle (timestamp queue).
  static Future<void> _awaitCandleSlot() async {
    while (true) {
      final now = DateTime.now();
      _candleCallTimestamps
          .removeWhere((stamp) => now.difference(stamp) >= _candleRateWindow);
      if (_candleCallTimestamps.length < maxCandleCallsPerSecond) {
        _candleCallTimestamps.add(now);
        return;
      }
      final oldest = _candleCallTimestamps.first;
      final wait = _candleRateWindow - now.difference(oldest) + _minCandleWait;
      final bounded = wait.isNegative || wait > _maxCandleWait ? _minCandleWait : wait;
      await Future.delayed(
        bounded > Duration.zero ? bounded : _minCandleWait,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Parsing helpers.
  // ---------------------------------------------------------------------------

  static List<dynamic> _extractFetchedRows(Map<String, dynamic>? envelope) {
    if (envelope == null) return const <dynamic>[];
    final data = envelope['data'];
    if (data is Map) {
      final fetched = data['fetched'];
      if (fetched is List) return fetched;
    }
    final fetched = envelope['fetched'];
    if (fetched is List) return fetched;
    return const <dynamic>[];
  }

  static List<dynamic>? _extractCandleRows(Map<String, dynamic>? envelope) {
    if (envelope == null) return null;
    final data = envelope['data'];
    if (data is List) return data;
    final candles = envelope['candles'];
    if (candles is List) return candles;
    return null;
  }

  static DateTime? _parseCandleTime(dynamic raw) {
    try {
      if (raw is num) {
        if (!raw.isFinite) return null;
        final value = raw.toInt();
        if (value <= 0) return null;
        final milliseconds =
            value > _epochMillisThreshold ? value : value * 1000;
        return _toIstWallClock(
          DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true),
        );
      }
      if (raw is String) {
        final text = raw.trim();
        if (text.isEmpty) return null;
        final parsed = DateTime.tryParse(text);
        if (parsed == null) return null;
        if (_timezoneSuffix.hasMatch(text)) {
          return _toIstWallClock(parsed);
        }
        // No timezone information: the broker timestamp is already IST.
        return DateTime(
          parsed.year,
          parsed.month,
          parsed.day,
          parsed.hour,
          parsed.minute,
          parsed.second,
          parsed.millisecond,
          parsed.microsecond,
        );
      }
    } catch (error) {
      debugPrint('[SmartApiMarketData] Bad candle timestamp "$raw": $error');
    }
    return null;
  }

  /// Converts a parsed broker instant to an IST wall-clock [DateTime].
  ///
  /// The result is a timezone-naive local DateTime whose `.hour`/`.minute`
  /// fields are IST (e.g. 09:15 opens read as 555 minutes). Downstream code
  /// must read the fields directly and never apply another conversion.
  static DateTime _toIstWallClock(DateTime instant) {
    final ist = instant.toUtc().add(_istOffset);
    return DateTime(
      ist.year,
      ist.month,
      ist.day,
      ist.hour,
      ist.minute,
      ist.second,
      ist.millisecond,
      ist.microsecond,
    );
  }

  static double? _toDouble(dynamic value) {
    if (value is num) {
      final parsed = value.toDouble();
      return parsed.isFinite ? parsed : null;
    }
    if (value is String) {
      final parsed = double.tryParse(value.trim());
      return parsed != null && parsed.isFinite ? parsed : null;
    }
    return null;
  }

  static int? _toInt(dynamic value) {
    if (value is num) {
      if (!value.isFinite) return null;
      return value.toInt();
    }
    if (value is String) {
      final text = value.trim();
      final parsed = int.tryParse(text);
      if (parsed != null) return parsed;
      final parsedDouble = double.tryParse(text);
      if (parsedDouble != null && parsedDouble.isFinite) {
        return parsedDouble.toInt();
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Window / cache / range helpers.
  // ---------------------------------------------------------------------------

  static int _maxWindowDays(String interval) {
    switch (interval) {
      case 'ONE_MINUTE':
        return 25; // conservative vs the 30-day SmartAPI cap
      case 'THREE_MINUTE':
        return 100;
      case 'FIVE_MINUTE':
        return 90; // conservative vs the 100-day cap
      case 'TEN_MINUTE':
        return 100;
      case 'FIFTEEN_MINUTE':
        return 90; // conservative vs the 100-day cap
      case 'THIRTY_MINUTE':
        return 90;
      case 'ONE_HOUR':
        return 365;
      case 'ONE_DAY':
        return 1800; // conservative vs the 2000-day cap
      default:
        return 25;
    }
  }

  static Duration _cacheTtlForInterval(String interval) {
    return interval == 'ONE_DAY' ? _dailyCacheTtl : _intradayCacheTtl;
  }

  static String _candleCacheKey(
    String exchange,
    String token,
    String interval,
    DateTime windowFrom,
  ) {
    return '$exchange|$token|$interval|${_formatCacheDate(windowFrom)}';
  }

  static List<CandleBar>? _readCache(String cacheKey) {
    final entry = _candleCache[cacheKey];
    if (entry == null) return null;
    if (DateTime.now().isAfter(entry.expiresAt)) {
      _candleCache.remove(cacheKey);
      return null;
    }
    return entry.bars;
  }

  static void _writeCache(String cacheKey, List<CandleBar> bars, Duration ttl) {
    _candleCache[cacheKey] = _CandleCacheEntry(
      bars,
      DateTime.now().add(ttl),
    );
  }

  /// IST wall-clock `yyyy-MM-dd HH:mm` string required by the historical API.
  static String _formatCandleTimestamp(DateTime value) {
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    final hour = value.hour.toString().padLeft(2, '0');
    final minute = value.minute.toString().padLeft(2, '0');
    return '${value.year}-$month-$day $hour:$minute';
  }

  static String _formatCacheDate(DateTime value) {
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '${value.year}-$month-$day';
  }

  /// Compares wall-clock fields so mixed UTC/local DateTime flags cannot shift
  /// an IST bar out of its requested range (daily bars sit at 00:00 IST).
  static DateTime _wallClock(DateTime value) {
    return DateTime(
      value.year,
      value.month,
      value.day,
      value.hour,
      value.minute,
      value.second,
    );
  }

  static bool _isWithinRange(
    CandleBar bar,
    DateTime from,
    DateTime to,
    String interval,
  ) {
    final barWallClock = _wallClock(bar.time);
    if (interval == 'ONE_DAY') {
      final barDay = DateTime(
        barWallClock.year,
        barWallClock.month,
        barWallClock.day,
      );
      final fromDay = DateTime(from.year, from.month, from.day);
      final toDay = DateTime(to.year, to.month, to.day);
      return !barDay.isBefore(fromDay) && !barDay.isAfter(toDay);
    }
    return !barWallClock.isBefore(_wallClock(from)) &&
        !barWallClock.isAfter(_wallClock(to));
  }
}

class _CandleCacheEntry {
  const _CandleCacheEntry(this.bars, this.expiresAt);

  final List<CandleBar> bars;
  final DateTime expiresAt;
}
