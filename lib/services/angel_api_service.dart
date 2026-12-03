import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/trading_config.dart';
import 'scrip_master_service.dart';
import 'totp_service.dart';

class AngelAuthSession {
  final bool success;
  final String message;
  final String? jwtToken;
  final String? refreshToken;
  final String? feedToken;
  final String? clientName;

  AngelAuthSession({
    required this.success,
    required this.message,
    this.jwtToken,
    this.refreshToken,
    this.feedToken,
    this.clientName,
  });
}

class AngelProfileResult {
  final bool success;
  final String message;
  final String name;
  final String clientCode;
  final double availableCash;

  AngelProfileResult({
    required this.success,
    required this.message,
    this.name = '',
    this.clientCode = '',
    this.availableCash = 0.0,
  });
}

class AngelOrderResult {
  final bool success;
  final String message;
  final String? orderId;
  final String? uniqueOrderId;
  final String? script;

  AngelOrderResult({
    required this.success,
    required this.message,
    this.orderId,
    this.uniqueOrderId,
    this.script,
  });
}

class AngelApiService {
  static const String baseUrl = 'https://apiconnect.angelbroking.com';

  static AngelAuthSession? _currentSession;
  static String _currentPublicIp = '103.144.65.16';

  /// Auth circuit-breaker state: consecutive failed login attempts, the
  /// instant before which no new login may be attempted, and a cheap hash of
  /// the credential tuple that tripped the circuit.
  static int _authFailureStreak = 0;
  static DateTime? _authBackoffUntil;
  static String _lastCredentialFingerprint = '';

  static bool get isAuthenticated => _currentSession?.jwtToken != null;
  static String? get jwtToken => _currentSession?.jwtToken;
  static String? get feedToken => _currentSession?.feedToken;
  static String? get clientName => _currentSession?.clientName;
  static String get publicIp => _currentPublicIp;

  /// Auto-detect public IPv4 address to match Angel One SmartAPI whitelisting
  static Future<void> detectPublicIp() async {
    try {
      final res = await http.get(Uri.parse('https://api.ipify.org')).timeout(const Duration(seconds: 2));
      if (res.statusCode == 200 && res.body.trim().isNotEmpty) {
        _currentPublicIp = res.body.trim();
      }
    } catch (_) {}
  }

  static void clearSession() {
    _currentSession = null;
  }

  static Map<String, String> _buildHeaders(String apiKey, [String? token]) {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-UserType': 'USER',
      'X-SourceID': 'WEB',
      'X-ClientLocalIP': '192.168.1.10',
      'X-ClientPublicIP': _currentPublicIp,
      'X-MACAddress': 'fe80::1',
      'X-PrivateKey': apiKey.trim(),
    };
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static bool _isTokenExpiredResponse(http.Response res, Map<String, dynamic>? decoded) {
    if (res.statusCode == 401) return true;
    final errCode = decoded?['errorcode']?.toString().toUpperCase() ?? '';
    final msg = decoded?['message']?.toString().toLowerCase() ?? '';
    return errCode == 'AB1000' ||
        errCode == 'AB1010' ||
        errCode == 'AG8001' ||
        errCode == 'AG8002' ||
        msg.contains('invalid token') ||
        msg.contains('token expired');
  }

  /// Ensure an active authenticated session; auto-logins if missing.
  ///
  /// Failed credential logins are gated by a circuit breaker: consecutive
  /// failures back off (15 s -> 900 s) so a bad MPIN / TOTP secret or a clock
  /// drift cannot hammer the SmartAPI login endpoint every data/scanner call
  /// and get the client throttled or locked out. The circuit is bound to the
  /// current credential fingerprint: changing any credential clears it
  /// immediately. Transient data-API failures never touch this state; only a
  /// successful login resets the streak/backoff.
  static Future<AngelAuthSession> ensureSession(TradingConfig config) async {
    if (_currentSession?.jwtToken != null) {
      return _currentSession!;
    }

    final fingerprint = _credentialFingerprint(config);
    if (fingerprint != _lastCredentialFingerprint) {
      _lastCredentialFingerprint = fingerprint;
      _authFailureStreak = 0;
      _authBackoffUntil = null;
    }

    final backoffUntil = _authBackoffUntil;
    final now = DateTime.now();
    if (backoffUntil != null && backoffUntil.isAfter(now)) {
      var seconds = (backoffUntil.difference(now).inMilliseconds + 999) ~/ 1000;
      if (seconds < 1) seconds = 1;
      return AngelAuthSession(
        success: false,
        message: 'Auth circuit open; retry in ${seconds}s',
      );
    }

    final session = await login(config);
    if (session.success && session.jwtToken != null) {
      _authFailureStreak = 0;
      _authBackoffUntil = null;
      return session;
    }

    _authFailureStreak += 1;
    _authBackoffUntil = DateTime.now().add(
      Duration(seconds: authBackoffSeconds(_authFailureStreak)),
    );
    return session;
  }

  /// Backoff ladder (seconds) for consecutive failed login attempts.
  ///
  /// Attempts 1..5 => 15 / 30 / 60 / 120 / 300 s; attempt 6 and beyond => the
  /// 900 s hard cap. Returns 0 when [failures] is not positive (no backoff).
  static int authBackoffSeconds(int failures) {
    if (failures <= 0) return 0;
    const ladder = <int>[15, 30, 60, 120, 300];
    if (failures <= ladder.length) return ladder[failures - 1];
    return 900;
  }

  /// Current consecutive failed-login count (0 when the circuit is closed).
  @visibleForTesting
  static int get authFailureStreak => _authFailureStreak;

  /// Clears all auth circuit-breaker state (test / manual recovery helper).
  ///
  /// Does not clear the cached session; call [clearSession] for that.
  @visibleForTesting
  static void resetAuthCircuit() {
    _authFailureStreak = 0;
    _authBackoffUntil = null;
    _lastCredentialFingerprint = '';
  }

  /// Cheap non-cryptographic fingerprint of the credential tuple (FNV-1a).
  ///
  /// Only the 32-bit hash is retained - the raw API key / MPIN / TOTP secret is
  /// never stored here or logged. Used solely to detect credential rotation.
  static String _credentialFingerprint(TradingConfig config) {
    final raw = '${config.apiKey.trim()}|'
        '${config.clientCode.trim().toUpperCase()}|'
        '${config.passwordOrMpin.trim()}|'
        '${config.totpSecret.trim()}';
    var hash = 0x811C9DC5;
    for (var i = 0; i < raw.length; i++) {
      hash ^= raw.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16);
  }

  /// Authenticate with Angel One SmartAPI using MPIN + TOTP RFC 6238
  static Future<AngelAuthSession> login(TradingConfig config) async {
    if (!config.hasValidCredentials) {
      return AngelAuthSession(
        success: false,
        message: 'Credentials incomplete. Configure API Key, Client Code, MPIN, and TOTP Secret.',
      );
    }

    try {
      await detectPublicIp();
      final totpCode = TotpService.generateTotp(config.totpSecret);
      if (totpCode.isEmpty) {
        return AngelAuthSession(
          success: false,
          message: 'Invalid TOTP Secret Key. Failed to generate 6-digit code.',
        );
      }

      final url = Uri.parse('$baseUrl/rest/auth/angelbroking/user/v1/loginByPassword');
      final body = jsonEncode({
        'clientcode': config.clientCode.trim().toUpperCase(),
        'password': config.passwordOrMpin.trim(),
        'totp': totpCode,
      });

      final res = await http.post(
        url,
        headers: _buildHeaders(config.apiKey),
        body: body,
      ).timeout(const Duration(seconds: 8));

      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final status = json['status'] == true;
      final message = json['message']?.toString() ?? 'Unknown response';

      if (status && json['data'] != null) {
        final data = json['data'] as Map<String, dynamic>;
        _currentSession = AngelAuthSession(
          success: true,
          message: message,
          jwtToken: data['jwtToken'],
          refreshToken: data['refreshToken'],
          feedToken: data['feedToken'],
          clientName: data['name'] ?? config.clientCode,
        );
        return _currentSession!;
      } else {
        return AngelAuthSession(
          success: false,
          message: message.isNotEmpty ? message : 'Authentication failed (${json['errorcode'] ?? res.statusCode})',
        );
      }
    } catch (e) {
      return AngelAuthSession(
        success: false,
        message: 'Network / Connection error: $e',
      );
    }
  }

  static Future<http.Response> _authedPost(
    TradingConfig config,
    String path,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    var session = await ensureSession(config);
    if (!session.success || session.jwtToken == null) {
      return http.Response(
        jsonEncode({'status': false, 'message': session.message}),
        401,
      );
    }

    final url = Uri.parse('$baseUrl$path');
    final encoded = jsonEncode(payload);
    var res = await http
        .post(url, headers: _buildHeaders(config.apiKey, session.jwtToken), body: encoded)
        .timeout(timeout);

    Map<String, dynamic>? decoded;
    try {
      decoded = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {}

    if (_isTokenExpiredResponse(res, decoded)) {
      _currentSession = null;
      session = await login(config);
      if (session.success && session.jwtToken != null) {
        res = await http
            .post(url, headers: _buildHeaders(config.apiKey, session.jwtToken), body: encoded)
            .timeout(timeout);
      }
    }
    return res;
  }

  static Future<http.Response> _authedGet(
    TradingConfig config,
    String path, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    var session = await ensureSession(config);
    if (!session.success || session.jwtToken == null) {
      return http.Response(
        jsonEncode({'status': false, 'message': session.message}),
        401,
      );
    }

    final url = Uri.parse('$baseUrl$path');
    var res = await http
        .get(url, headers: _buildHeaders(config.apiKey, session.jwtToken))
        .timeout(timeout);

    Map<String, dynamic>? decoded;
    try {
      decoded = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {}

    if (_isTokenExpiredResponse(res, decoded)) {
      _currentSession = null;
      session = await login(config);
      if (session.success && session.jwtToken != null) {
        res = await http
            .get(url, headers: _buildHeaders(config.apiKey, session.jwtToken))
            .timeout(timeout);
      }
    }
    return res;
  }

  /// Fetch real-time Angel One RMS margin balance
  static Future<double?> getAvailableCash(TradingConfig config) async {
    try {
      final res = await _authedGet(config, '/rest/secure/angelbroking/user/v1/getRMS');
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        if (json['status'] == true && json['data'] is Map) {
          final data = json['data'] as Map<String, dynamic>;
          final rawCash = (data['availablecash'] ?? data['net'] ?? '0').toString().replaceAll(',', '').trim();
          return double.tryParse(rawCash);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Test connection & fetch available cash balance
  static Future<AngelProfileResult> testConnection(TradingConfig config) async {
    _currentSession = null; // Always verify fresh credentials on manual test
    final auth = await login(config);
    if (!auth.success || auth.jwtToken == null) {
      return AngelProfileResult(
        success: false,
        message: auth.message,
      );
    }

    final cash = await getAvailableCash(config);
    if (cash != null) {
      return AngelProfileResult(
        success: true,
        message: 'Connected to Angel One SmartAPI!',
        name: auth.clientName ?? config.clientCode,
        clientCode: config.clientCode,
        availableCash: cash,
      );
    }
    return AngelProfileResult(
      success: true,
      message: 'Connected! (RMS balance check timed out)',
      name: auth.clientName ?? config.clientCode,
      clientCode: config.clientCode,
      availableCash: 0.0,
    );
  }

  /// Fetch real-time broker LTP directly from Angel One SmartAPI (zero Yahoo delay!)
  static Future<double?> getLtpData({
    required TradingConfig config,
    required String exchange,
    required String tradingSymbol,
    required String symbolToken,
  }) async {
    if (symbolToken.isEmpty || symbolToken == '0') return null;
    try {
      final res = await _authedPost(
        config,
        '/rest/secure/angelbroking/order/v1/getLtpData',
        {
          'exchange': exchange,
          'tradingsymbol': tradingSymbol,
          'symboltoken': symbolToken,
        },
        timeout: const Duration(seconds: 5),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        if (json['status'] == true && json['data'] is Map) {
          final ltp = double.tryParse(json['data']['ltp']?.toString() ?? '');
          if (ltp != null && ltp > 0) return ltp;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Place institutional ROBO (Bracket Order) on Angel One NSE Equity MIS
  /// Note: stoploss and squareoff MUST be relative point differences & 0.05 tick rounded!
  static Future<AngelOrderResult> placeRoboOrder({
    required TradingConfig config,
    required String tradingSymbol,
    required String symbolToken,
    required int quantity,
    required double entryPrice,
    required double stopLossPrice,
    required double targetPrice,
    required double trailingJump,
  }) async {
    if (symbolToken.isEmpty || symbolToken == '0') {
      return AngelOrderResult(
        success: false,
        message: 'Invalid NSE symbol token for $tradingSymbol. Order aborted for safety.',
      );
    }

    final cleanEntry = ScripMasterService.roundToTick(entryPrice);
    final stopLossOffset = ScripMasterService.roundToTick((cleanEntry - stopLossPrice).abs());
    final squareOffOffset = ScripMasterService.roundToTick((targetPrice - cleanEntry).abs());
    final cleanTrailing = trailingJump > 0 ? ScripMasterService.roundToTick(trailingJump).clamp(0.05, 100.0) : 0.0;

    if (cleanEntry <= 0 || stopLossOffset <= 0 || squareOffOffset <= 0) {
      return AngelOrderResult(
        success: false,
        message: 'Invalid ROBO bracket bounds (Entry: $cleanEntry, SL dist: $stopLossOffset, TP dist: $squareOffOffset).',
      );
    }

    try {
      final payload = {
        'variety': 'ROBO',
        'tradingsymbol': tradingSymbol,
        'symboltoken': symbolToken,
        'transactiontype': 'BUY',
        'exchange': 'NSE',
        'ordertype': 'LIMIT',
        'producttype': 'BO',
        'duration': 'DAY',
        'price': cleanEntry.toStringAsFixed(2),
        'squareoff': squareOffOffset.toStringAsFixed(2),
        'stoploss': stopLossOffset.toStringAsFixed(2),
        'trailingStopLoss': cleanTrailing > 0 ? cleanTrailing.toStringAsFixed(2) : '0.00',
        'quantity': quantity.toString(),
      };

      final res = await _authedPost(config, '/rest/secure/angelbroking/order/v1/placeOrder', payload);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final status = json['status'] == true;
      final message = json['message']?.toString() ?? 'Order placement returned ${res.statusCode}';

      if (status && json['data'] != null) {
        final data = json['data'] as Map<String, dynamic>;
        return AngelOrderResult(
          success: true,
          message: 'ROBO Order placed successfully!',
          orderId: data['orderid']?.toString(),
          uniqueOrderId: data['uniqueorderid']?.toString(),
          script: data['script']?.toString() ?? tradingSymbol,
        );
      } else {
        return AngelOrderResult(
          success: false,
          message: 'Order Rejected by RMS: $message (${json['errorcode'] ?? ''})',
        );
      }
    } catch (e) {
      return AngelOrderResult(
        success: false,
        message: 'SmartAPI order execution error: $e',
      );
    }
  }

  /// Place NFO Options Order on Angel One (NORMAL variety + INTRADAY product)
  static Future<AngelOrderResult> placeOptionOrder({
    required TradingConfig config,
    required String tradingSymbol,
    required String symbolToken,
    required int quantity,
    required double price,
    String transactionType = 'BUY',
    String orderType = 'LIMIT',
  }) async {
    if (symbolToken.isEmpty || symbolToken == '0') {
      return AngelOrderResult(
        success: false,
        message: 'Could not verify live NFO token for $tradingSymbol. Order blocked to avoid mis-execution.',
      );
    }

    try {
      final cleanPrice = orderType == 'MARKET' ? 0.0 : ScripMasterService.roundToTick(price);
      final payload = {
        'variety': 'NORMAL',
        'tradingsymbol': tradingSymbol,
        'symboltoken': symbolToken,
        'transactiontype': transactionType,
        'exchange': 'NFO',
        'ordertype': orderType,
        'producttype': 'INTRADAY',
        'duration': 'DAY',
        'price': cleanPrice.toStringAsFixed(2),
        'quantity': quantity.toString(),
      };

      final res = await _authedPost(config, '/rest/secure/angelbroking/order/v1/placeOrder', payload);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final status = json['status'] == true;
      final message = json['message']?.toString() ?? 'Order placement returned ${res.statusCode}';

      if (status && json['data'] != null) {
        final data = json['data'] as Map<String, dynamic>;
        return AngelOrderResult(
          success: true,
          message: 'NFO Option Order placed successfully!',
          orderId: data['orderid']?.toString(),
          uniqueOrderId: data['uniqueorderid']?.toString(),
          script: data['script']?.toString() ?? tradingSymbol,
        );
      } else {
        return AngelOrderResult(
          success: false,
          message: 'Option Order Rejected by RMS: $message (${json['errorcode'] ?? ''})',
        );
      }
    } catch (e) {
      return AngelOrderResult(
        success: false,
        message: 'SmartAPI option execution error: $e',
      );
    }
  }

  /// Place Market Exit Order (SELL) to close an already-filled INTRADAY / BO position immediately
  static Future<AngelOrderResult> placeMarketExitOrder({
    required TradingConfig config,
    required String exchange,
    required String tradingSymbol,
    required String symbolToken,
    required int quantity,
    String productType = 'INTRADAY',
    String variety = 'NORMAL',
  }) async {
    if (symbolToken.isEmpty || symbolToken == '0') {
      return AngelOrderResult(success: false, message: 'Missing valid symbolToken for square-off.');
    }
    try {
      final payload = {
        'variety': variety,
        'tradingsymbol': tradingSymbol,
        'symboltoken': symbolToken,
        'transactiontype': 'SELL',
        'exchange': exchange,
        'ordertype': 'MARKET',
        'producttype': productType,
        'duration': 'DAY',
        'price': '0.00',
        'quantity': quantity.toString(),
      };
      final res = await _authedPost(config, '/rest/secure/angelbroking/order/v1/placeOrder', payload);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      if (json['status'] == true && json['data'] != null) {
        final data = json['data'] as Map<String, dynamic>;
        return AngelOrderResult(
          success: true,
          message: 'Market exit order placed on Angel One!',
          orderId: data['orderid']?.toString(),
          uniqueOrderId: data['uniqueorderid']?.toString(),
        );
      }
      return AngelOrderResult(
        success: false,
        message: json['message']?.toString() ?? 'Market exit rejected',
      );
    } catch (e) {
      return AngelOrderResult(success: false, message: 'Market exit error: $e');
    }
  }

  /// Cancel pending order with explicit variety ('ROBO' or 'NORMAL')
  static Future<bool> cancelOrder({
    required TradingConfig config,
    required String orderId,
    String variety = 'ROBO',
  }) async {
    if (orderId.isEmpty) return false;
    try {
      final res = await _authedPost(
        config,
        '/rest/secure/angelbroking/order/v1/cancelOrder',
        {
          'variety': variety,
          'orderid': orderId,
        },
        timeout: const Duration(seconds: 6),
      );
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      return json['status'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Poll single order status (Rate limit: 10 req/s safe)
  static Future<Map<String, dynamic>?> getOrderDetails({
    required TradingConfig config,
    required String uniqueOrderId,
  }) async {
    if (uniqueOrderId.isEmpty) return null;
    try {
      final res = await _authedGet(
        config,
        '/rest/secure/angelbroking/order/v1/details/$uniqueOrderId',
        timeout: const Duration(seconds: 5),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        if (json['status'] == true && json['data'] != null) {
          return json['data'] as Map<String, dynamic>;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Fetch Order Book to reconcile child ROBO legs / order fills
  static Future<List<Map<String, dynamic>>> getOrderBook(TradingConfig config) async {
    try {
      final res = await _authedGet(config, '/rest/secure/angelbroking/order/v1/getOrderBook');
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        if (json['status'] == true && json['data'] is List) {
          return List<Map<String, dynamic>>.from(json['data'] as List);
        }
      }
    } catch (_) {}
    return [];
  }

  /// Fetch live net positions from Angel One to reconcile fills & exits
  static Future<List<Map<String, dynamic>>> getPositions(TradingConfig config) async {
    try {
      final res = await _authedGet(config, '/rest/secure/angelbroking/order/v1/getPosition');
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        if (json['status'] == true && json['data'] is List) {
          return List<Map<String, dynamic>>.from(json['data'] as List);
        }
      }
    } catch (_) {}
    return [];
  }

  // ---------------------------------------------------------------------------
  // Execution layer additions (Dec-2026 verified SmartAPI platform rules).
  //
  // Order endpoints additionally require a whitelisted static IP relay; that
  // relay lives outside this service. Every helper below is defensive: network
  // or decode failures return null / empty lists / a failed AngelOrderResult
  // instead of throwing into the trading engine.
  //
  // Platform rules encoded here:
  //  * MARKET orders are auto-converted to MPP LIMIT by the broker, so the app
  //    always sends explicit LIMIT prices for entries and SL-M for stops.
  //  * There is no client order id; only `ordertag` (<= 20 chars) is allowed.
  //  * Freeze quantity is per-contract and never auto-split by the API, so
  //    callers must slice with sliceByFreeze() and place one order per slice.
  //  * HTTP success != fill; poll getOrderDetails()/getTradeBook() afterwards.
  // ---------------------------------------------------------------------------

  /// Authenticated GET that returns the decoded top-level JSON envelope.
  ///
  /// [query] is URL-encoded and appended to [path]. Returns null on any HTTP,
  /// authentication or decode failure (never throws).
  static Future<Map<String, dynamic>?> authedGetJson(
    TradingConfig config,
    String path, {
    Map<String, String>? query,
  }) async {
    try {
      var target = path;
      if (query != null && query.isNotEmpty) {
        final encoded = query.entries
            .map((entry) =>
                '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}')
            .join('&');
        target = path.contains('?') ? '$path&$encoded' : '$path?$encoded';
      }
      final res = await _authedGet(config, target);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// Authenticated POST that returns the decoded top-level JSON envelope.
  ///
  /// Returns null on any HTTP, authentication or decode failure (never throws).
  static Future<Map<String, dynamic>?> authedPostJson(
    TradingConfig config,
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await _authedPost(config, path, body);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// Fetch historical OHLCV candles from SmartAPI.
  ///
  /// [interval] must be a SmartAPI enum string such as `ONE_MINUTE`,
  /// `FIVE_MINUTE`, `FIFTEEN_MINUTE`, `ONE_HOUR` or `ONE_DAY`. [from] / [to] are
  /// serialised as the IST wall-clock `yyyy-MM-dd HH:mm` the endpoint expects.
  /// Returns rows shaped `{time, open, high, low, close, volume}` where time is
  /// the raw ISO timestamp string from the broker (parses with DateTime.parse).
  static Future<List<Map<String, dynamic>>> getCandles({
    required TradingConfig config,
    required String exchange,
    required String symbolToken,
    required String interval,
    required DateTime from,
    required DateTime to,
  }) async {
    final token = symbolToken.trim();
    if (token.isEmpty || token == '0' || interval.trim().isEmpty) {
      return <Map<String, dynamic>>[];
    }
    try {
      final json = await authedPostJson(
        config,
        '/rest/secure/angelbroking/historical/v1/getCandleData',
        {
          'exchange': exchange.trim().toUpperCase(),
          'symboltoken': token,
          'interval': interval.trim(),
          'fromdate': _formatApiDateTime(from),
          'todate': _formatApiDateTime(to),
        },
      );
      final data = json?['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      final rows = <Map<String, dynamic>>[];
      for (final row in data) {
        if (row is List && row.length >= 6) {
          rows.add(<String, dynamic>{
            'time': row[0]?.toString() ?? '',
            'open': _asDouble(row[1]),
            'high': _asDouble(row[2]),
            'low': _asDouble(row[3]),
            'close': _asDouble(row[4]),
            'volume': _asCandleVolume(row[5]),
          });
        } else if (row is Map) {
          final map = Map<String, dynamic>.from(row);
          rows.add(<String, dynamic>{
            'time': (map['time'] ?? map['timestamp'] ?? '').toString(),
            'open': _asDouble(map['open']),
            'high': _asDouble(map['high']),
            'low': _asDouble(map['low']),
            'close': _asDouble(map['close']),
            'volume': _asCandleVolume(map['volume']),
          });
        }
      }
      return rows;
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  /// Fetch FULL-mode quotes for many instruments, honouring the 50-symbol
  /// per-request cap by splitting into chunks per exchange.
  ///
  /// Each instrument is `{exchange: 'NSE'|'NFO', symbolToken: '<token>'}`.
  /// Returns `symbolToken -> raw fetched row` (e.g. `ltp`, `open`, `high`,
  /// `low`, `close`, `tradeVolume`, `opnInterest`, `upperCircuit`,
  /// `lowerCircuit`, `depth`, ... when present in the broker response).
  /// Missing / unfetched tokens are simply absent from the returned map.
  static Future<Map<String, Map<String, dynamic>>> getQuoteBatch({
    required TradingConfig config,
    required List<Map<String, String>> instruments,
  }) async {
    final tokensByExchange = <String, List<String>>{};
    for (final instrument in instruments) {
      final exchange = (instrument['exchange'] ?? '').trim().toUpperCase();
      final token = (instrument['symbolToken'] ?? instrument['symboltoken'] ?? '').trim();
      if (exchange.isEmpty || token.isEmpty) continue;
      final tokens = tokensByExchange.putIfAbsent(exchange, () => <String>[]);
      if (!tokens.contains(token)) tokens.add(token);
    }

    final quotes = <String, Map<String, dynamic>>{};
    for (final entry in tokensByExchange.entries) {
      final tokens = entry.value;
      for (var start = 0; start < tokens.length; start += 50) {
        final end = start + 50 < tokens.length ? start + 50 : tokens.length;
        final chunk = tokens.sublist(start, end);
        final json = await authedPostJson(
          config,
          '/rest/secure/angelbroking/market/v1/quote',
          <String, dynamic>{
            'mode': 'FULL',
            'exchangeTokens': <String, dynamic>{entry.key: chunk},
          },
        );
        final data = json?['data'];
        if (data is! Map) continue;
        final fetched = data['fetched'];
        if (fetched is! List) continue;
        for (final row in fetched) {
          if (row is! Map) continue;
          final quote = Map<String, dynamic>.from(row);
          final token = (quote['symbolToken'] ?? quote['symboltoken'] ?? '').toString().trim();
          if (token.isNotEmpty) quotes[token] = quote;
        }
      }
    }
    return quotes;
  }

  /// Place an NSE cash-equity MIS entry as NORMAL / LIMIT / INTRADAY.
  static Future<AngelOrderResult> placeEquityEntryOrder({
    required TradingConfig config,
    required String tradingSymbol,
    required String symbolToken,
    required String action,
    required int quantity,
    required double limitPrice,
    String orderTag = 'ARTHORB',
  }) {
    return _placeEntryOrder(
      config: config,
      exchange: 'NSE',
      tradingSymbol: tradingSymbol,
      symbolToken: symbolToken,
      action: action,
      quantity: quantity,
      limitPrice: limitPrice,
      orderTag: orderTag,
    );
  }

  /// Place an NFO index-option MIS entry as NORMAL / LIMIT / INTRADAY.
  static Future<AngelOrderResult> placeOptionEntryOrder({
    required TradingConfig config,
    required String tradingSymbol,
    required String symbolToken,
    required String action,
    required int quantity,
    required double limitPrice,
    String orderTag = 'ARTHORB',
  }) {
    return _placeEntryOrder(
      config: config,
      exchange: 'NFO',
      tradingSymbol: tradingSymbol,
      symbolToken: symbolToken,
      action: action,
      quantity: quantity,
      limitPrice: limitPrice,
      orderTag: orderTag,
    );
  }

  /// Place an exchange-side protective STOPLOSS order (SL-M, price 0.00).
  ///
  /// [action] must be the opposite transaction type of the entry. The exchange
  /// is inferred from [tradingSymbol] (CE/PE/FUT suffix => NFO, else NSE)
  /// because the signature intentionally carries no exchange parameter.
  static Future<AngelOrderResult> placeProtectiveStopOrder({
    required TradingConfig config,
    required String tradingSymbol,
    required String symbolToken,
    required String action,
    required int quantity,
    required double triggerPrice,
    String orderTag = 'ARTHORB-SL',
  }) async {
    final token = symbolToken.trim();
    if (token.isEmpty || token == '0') {
      return AngelOrderResult(
        success: false,
        message: 'Missing valid symbol token for $tradingSymbol. Protective stop aborted.',
      );
    }
    if (quantity <= 0) {
      return AngelOrderResult(
        success: false,
        message: 'Invalid protective stop quantity $quantity for $tradingSymbol.',
      );
    }
    final transactionType = action.trim().toUpperCase();
    if (transactionType != 'BUY' && transactionType != 'SELL') {
      return AngelOrderResult(
        success: false,
        message: 'Invalid protective stop action "$action" for $tradingSymbol.',
      );
    }
    if (!triggerPrice.isFinite || triggerPrice <= 0) {
      return AngelOrderResult(
        success: false,
        message: 'Invalid protective stop trigger $triggerPrice for $tradingSymbol.',
      );
    }
    final cleanTrigger = ScripMasterService.roundToTick(triggerPrice);
    try {
      final res = await _authedPost(
        config,
        '/rest/secure/angelbroking/order/v1/placeOrder',
        <String, dynamic>{
          'variety': 'STOPLOSS',
          'tradingsymbol': tradingSymbol,
          'symboltoken': token,
          'transactiontype': transactionType,
          'exchange': _inferExchange(tradingSymbol),
          'ordertype': 'SL-M',
          'producttype': 'INTRADAY',
          'duration': 'DAY',
          'price': '0.00',
          'triggerprice': cleanTrigger.toStringAsFixed(2),
          'quantity': quantity.toString(),
          'ordertag': _sanitizeOrderTag(orderTag),
        },
      );
      return _parseOrderPlacement(res, tradingSymbol, 'Protective stop');
    } catch (e) {
      return AngelOrderResult(success: false, message: 'SmartAPI protective stop error: $e');
    }
  }

  /// Modify a live order (price / trigger / quantity).
  ///
  /// The exchange is inferred from [tradingSymbol] (CE/PE/FUT => NFO, else NSE)
  /// and the product type is INTRADAY, matching this app's MIS-only workflow.
  /// When the order was originally tagged, [orderTag] must be echo-ed back
  /// exactly as SmartAPI requires for tagged-order modification.
  static Future<bool> modifyOrder({
    required TradingConfig config,
    required String orderId,
    required String variety,
    required String tradingSymbol,
    required String symbolToken,
    required String action,
    required int quantity,
    required String orderType,
    required double price,
    double? triggerPrice,
    String? orderTag,
  }) async {
    final cleanOrderId = orderId.trim();
    final token = symbolToken.trim();
    final cleanOrderType = orderType.trim().toUpperCase();
    final transactionType = action.trim().toUpperCase();
    if (cleanOrderId.isEmpty ||
        token.isEmpty ||
        token == '0' ||
        quantity <= 0 ||
        (transactionType != 'BUY' && transactionType != 'SELL')) {
      return false;
    }
    // MARKET / SL-M orders carry price 0.00; LIMIT / SL orders need a tick price.
    final needsPrice = cleanOrderType != 'MARKET' && cleanOrderType != 'SL-M';
    if (needsPrice && (!price.isFinite || price <= 0)) return false;
    final payload = <String, dynamic>{
      'variety': variety.trim().toUpperCase(),
      'orderid': cleanOrderId,
      'tradingsymbol': tradingSymbol,
      'symboltoken': token,
      'transactiontype': transactionType,
      'exchange': _inferExchange(tradingSymbol),
      'ordertype': cleanOrderType,
      'producttype': 'INTRADAY',
      'duration': 'DAY',
      'price': needsPrice ? ScripMasterService.roundToTick(price).toStringAsFixed(2) : '0.00',
      'quantity': quantity.toString(),
    };
    if (triggerPrice != null && triggerPrice.isFinite && triggerPrice > 0) {
      payload['triggerprice'] = ScripMasterService.roundToTick(triggerPrice).toStringAsFixed(2);
    }
    if (orderTag != null && orderTag.trim().isNotEmpty) {
      payload['ordertag'] = _sanitizeOrderTag(orderTag);
    }
    try {
      final res = await _authedPost(
        config,
        '/rest/secure/angelbroking/order/v1/modifyOrder',
        payload,
      );
      if (res.statusCode != 200) return false;
      final decoded = jsonDecode(res.body);
      return decoded is Map && decoded['status'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Fetch the fill-level trade book (source of truth after HTTP success).
  static Future<List<Map<String, dynamic>>> getTradeBook(TradingConfig config) async {
    try {
      final res = await _authedGet(config, '/rest/secure/angelbroking/order/v1/getTradeBook');
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        if (json['status'] == true && json['data'] is List) {
          return List<Map<String, dynamic>>.from(json['data'] as List);
        }
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  /// Basket margin for prospective legs; returns SmartAPI's
  /// `data.totalMarginRequired`.
  ///
  /// Legs are passed through unchanged, so callers must build the SmartAPI
  /// position shape: `{exchange, qty, price, productType, token, tradeType}`.
  static Future<double?> getMarginRequired({
    required TradingConfig config,
    required List<Map<String, dynamic>> legs,
  }) async {
    if (legs.isEmpty) return null;
    try {
      final json = await authedPostJson(
        config,
        '/rest/secure/angelbroking/margin/v1/batch',
        <String, dynamic>{'positions': legs},
      );
      final data = json?['data'];
      if (data is Map) {
        return _asNullableDouble(
          data['totalMarginRequired'] ?? data['totalmarginrequired'] ?? data['marginRequired'],
        );
      }
    } catch (_) {}
    return null;
  }

  /// Verify the current session can still reach an authenticated endpoint.
  ///
  /// Runs an RMS call; a failed RMS response triggers exactly one re-login +
  /// retry. Circuit-breaker aware: while the auth circuit is open no login is
  /// attempted, so a repeated health poll cannot hammer the TOTP endpoint.
  /// Returns false for missing credentials, auth errors and network failures.
  static Future<bool> sessionHealthy(TradingConfig config) async {
    try {
      final session = await ensureSession(config);
      if (!session.success || session.jwtToken == null) return false;
      if (await _rmsHealthy(config)) return true;
      _currentSession = null;
      final retrySession = await ensureSession(config);
      if (!retrySession.success || retrySession.jwtToken == null) return false;
      return await _rmsHealthy(config);
    } catch (_) {
      return false;
    }
  }

  /// Split [quantity] into whole-lot child orders, each no larger than the
  /// per-contract [freezeQty] (SmartAPI never auto-splits frozen quantity).
  ///
  /// Returns an empty list when the request cannot be sliced safely:
  /// non-positive inputs, a quantity that is not a whole-lot multiple, or a
  /// freeze quantity smaller than a single lot. When [quantity] is a valid lot
  /// multiple, the returned slices always sum back to [quantity].
  static List<int> sliceByFreeze({
    required int quantity,
    required int lotSize,
    required int freezeQty,
  }) {
    if (quantity <= 0 || lotSize <= 0 || freezeQty <= 0) return <int>[];
    if (quantity % lotSize != 0) return <int>[];
    final lotsPerSlice = freezeQty ~/ lotSize;
    if (lotsPerSlice <= 0) return <int>[];
    final sliceSize = lotsPerSlice * lotSize;
    final slices = <int>[];
    var remaining = quantity;
    while (remaining > 0) {
      final slice = remaining > sliceSize ? sliceSize : remaining;
      slices.add(slice);
      remaining -= slice;
    }
    return slices;
  }

  /// Tick-rounded protective limit price around [price].
  ///
  /// [offsetPct] is expressed in percent points (`0.45` == 0.45 %). Buy prices
  /// are raised by the offset, sell prices lowered. The result is rounded to
  /// the 0.05 NSE/NFO tick and never returned negative.
  static double limitPriceWithOffset({
    required double price,
    required bool isBuy,
    required double offsetPct,
  }) {
    if (!price.isFinite || price <= 0) return 0.0;
    final pct = offsetPct.isFinite ? offsetPct.abs() : 0.0;
    final factor = isBuy ? 1.0 + pct / 100.0 : 1.0 - pct / 100.0;
    final adjusted = price * factor;
    if (!adjusted.isFinite || adjusted <= 0) return 0.0;
    return ScripMasterService.roundToTick(adjusted);
  }

  /// Build a unique-ish SmartAPI `ordertag` (SmartAPI has no client order id).
  ///
  /// Result is at most 20 characters, uppercase alphanumeric plus hyphens,
  /// shaped `AO-<SYMBOL>-<base36 time>`.
  static String buildOrderTag(String symbolBase) {
    final cleaned = symbolBase.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final encoded = DateTime.now().microsecondsSinceEpoch.toRadixString(36).toUpperCase();
    final suffix = encoded.length > 5 ? encoded.substring(encoded.length - 5) : encoded;
    final maxBaseLength = 20 - 4 - suffix.length;
    final base = cleaned.length > maxBaseLength ? cleaned.substring(0, maxBaseLength) : cleaned;
    final tag = base.isEmpty ? 'AO-$suffix' : 'AO-$base-$suffix';
    return tag.length > 20 ? tag.substring(0, 20) : tag;
  }

  // --------------------------- private execution helpers --------------------

  /// Shared NORMAL / LIMIT / INTRADAY entry payload + response parsing.
  static Future<AngelOrderResult> _placeEntryOrder({
    required TradingConfig config,
    required String exchange,
    required String tradingSymbol,
    required String symbolToken,
    required String action,
    required int quantity,
    required double limitPrice,
    required String orderTag,
  }) async {
    final token = symbolToken.trim();
    if (token.isEmpty || token == '0') {
      return AngelOrderResult(
        success: false,
        message: 'Missing valid symbol token for $tradingSymbol. Order aborted for safety.',
      );
    }
    if (quantity <= 0) {
      return AngelOrderResult(
        success: false,
        message: 'Invalid quantity $quantity for $tradingSymbol.',
      );
    }
    final transactionType = action.trim().toUpperCase();
    if (transactionType != 'BUY' && transactionType != 'SELL') {
      return AngelOrderResult(
        success: false,
        message: 'Invalid transaction action "$action" for $tradingSymbol.',
      );
    }
    if (!limitPrice.isFinite || limitPrice <= 0) {
      return AngelOrderResult(
        success: false,
        message: 'Invalid LIMIT price $limitPrice for $tradingSymbol. Order aborted.',
      );
    }
    final cleanPrice = ScripMasterService.roundToTick(limitPrice);
    try {
      final res = await _authedPost(
        config,
        '/rest/secure/angelbroking/order/v1/placeOrder',
        <String, dynamic>{
          'variety': 'NORMAL',
          'tradingsymbol': tradingSymbol,
          'symboltoken': token,
          'transactiontype': transactionType,
          'exchange': exchange,
          'ordertype': 'LIMIT',
          'producttype': 'INTRADAY',
          'duration': 'DAY',
          'price': cleanPrice.toStringAsFixed(2),
          'quantity': quantity.toString(),
          'ordertag': _sanitizeOrderTag(orderTag),
        },
      );
      final label = exchange == 'NFO' ? 'NFO option order' : 'Equity order';
      return _parseOrderPlacement(res, tradingSymbol, label);
    } catch (e) {
      return AngelOrderResult(success: false, message: 'SmartAPI order execution error: $e');
    }
  }

  static AngelOrderResult _parseOrderPlacement(
    http.Response res,
    String tradingSymbol,
    String label,
  ) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) {
        return AngelOrderResult(
          success: false,
          message: 'Unreadable order response (HTTP ${res.statusCode}).',
        );
      }
      final status = decoded['status'] == true;
      final message = decoded['message']?.toString() ?? 'Order placement returned ${res.statusCode}';
      final data = decoded['data'];
      if (status && data is Map) {
        return AngelOrderResult(
          success: true,
          message: '$label placed successfully!',
          orderId: data['orderid']?.toString(),
          uniqueOrderId: data['uniqueorderid']?.toString(),
          script: data['script']?.toString() ?? tradingSymbol,
        );
      }
      return AngelOrderResult(
        success: false,
        message: '$label rejected: $message (${decoded['errorcode'] ?? res.statusCode})',
      );
    } catch (e) {
      return AngelOrderResult(success: false, message: 'Unreadable order response: $e');
    }
  }

  static Future<bool> _rmsHealthy(TradingConfig config) async {
    try {
      final res = await _authedGet(config, '/rest/secure/angelbroking/user/v1/getRMS');
      if (res.statusCode != 200) return false;
      final decoded = jsonDecode(res.body);
      return decoded is Map && decoded['status'] == true;
    } catch (_) {
      return false;
    }
  }

  /// NFO for CE / PE / FUT derivatives, NSE for everything else.
  static String _inferExchange(String tradingSymbol) {
    final symbol = tradingSymbol.trim().toUpperCase();
    return RegExp(r'\d+(CE|PE|FUT)$').hasMatch(symbol) ? 'NFO' : 'NSE';
  }

  static String _sanitizeOrderTag(String tag) {
    final cleaned = tag.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
    final resolved = cleaned.isEmpty ? 'ARTHORB' : cleaned;
    return resolved.length > 20 ? resolved.substring(0, 20) : resolved;
  }

  /// SmartAPI historical candles want a zone-naive `yyyy-MM-dd HH:mm` string.
  static String _formatApiDateTime(DateTime value) {
    final local = value.isUtc ? value.toLocal() : value;
    String two(int part) => part.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  static double? _asNullableDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value == null) return null;
    return double.tryParse(value.toString().replaceAll(',', '').trim());
  }

  static double _asDouble(dynamic value) => _asNullableDouble(value) ?? 0.0;

  static num _asCandleVolume(dynamic value) {
    if (value is num) return value;
    final parsed = int.tryParse(value?.toString().replaceAll(',', '').trim() ?? '');
    return parsed ?? 0;
  }
}
