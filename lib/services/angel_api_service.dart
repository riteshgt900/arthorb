import 'dart:convert';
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

  /// Ensure active authenticated session; auto-logins if missing
  static Future<AngelAuthSession> ensureSession(TradingConfig config) async {
    if (_currentSession?.jwtToken != null) {
      return _currentSession!;
    }
    return login(config);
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
}
