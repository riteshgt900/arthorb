import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/trading_config.dart';

class NfoScripResolution {
  final String token;
  final int? lotSize;
  final bool isVerified;

  const NfoScripResolution({
    required this.token,
    this.lotSize,
    required this.isVerified,
  });
}

/// Resolves Angel One symbol tokens for both NSE Equities and NFO Index Options,
/// and enforces strict 0.05 NSE/NFO tick precision.
class ScripMasterService {
  static const String scripMasterUrl =
      'https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json';
  static const String _baseUrl = 'https://apiconnect.angelbroking.com';

  /// Round any order / SL / target price to the valid NSE/NFO 0.05 tick size
  static double roundToTick(double price) {
    if (price <= 0) return 0.0;
    return (price * 20).round() / 20.0;
  }

  // Fast-path instant token map for Nifty 50 and high volume intraday leaders
  static final Map<String, String> _fastTokenMap = {
    'RELIANCE-EQ': '2885',
    'RELIANCE.NS': '2885',
    'BAJFINANCE-EQ': '317',
    'BAJFINANCE.NS': '317',
    'BSE-EQ': '19585',
    'BSE.NS': '19585',
    'LT-EQ': '11483',
    'LT.NS': '11483',
    'MARUTI-EQ': '10999',
    'MARUTI.NS': '10999',
    'HDFCBANK-EQ': '1333',
    'HDFCBANK.NS': '1333',
    'ICICIBANK-EQ': '4963',
    'ICICIBANK.NS': '4963',
    'INFY-EQ': '1594',
    'INFY.NS': '1594',
    'TCS-EQ': '11536',
    'TCS.NS': '11536',
    'SBIN-EQ': '3045',
    'SBIN.NS': '3045',
    'TATAMOTORS-EQ': '3456',
    'TATAMOTORS.NS': '3456',
    'TITAN-EQ': '3506',
    'TITAN.NS': '3506',
    'AXISBANK-EQ': '5900',
    'AXISBANK.NS': '5900',
    'KOTAKBANK-EQ': '1922',
    'KOTAKBANK.NS': '1922',
    'BHARTIARTL-EQ': '10604',
    'BHARTIARTL.NS': '10604',
    'ITC-EQ': '1660',
    'ITC.NS': '1660',
    'HINDUNILVR-EQ': '1394',
    'HINDUNILVR.NS': '1394',
    'M&M-EQ': '2031',
    'M&M.NS': '2031',
    'SUNPHARMA-EQ': '3351',
    'SUNPHARMA.NS': '3351',
    'ASIANPAINT-EQ': '236',
    'ASIANPAINT.NS': '236',
    'WIPRO-EQ': '3787',
    'WIPRO.NS': '3787',
    'POWERGRID-EQ': '14977',
    'POWERGRID.NS': '14977',
    'NTPC-EQ': '11630',
    'NTPC.NS': '11630',
    'TATASTEEL-EQ': '3499',
    'TATASTEEL.NS': '3499',
    'JSWSTEEL-EQ': '11723',
    'JSWSTEEL.NS': '11723',
    'ADANIENT-EQ': '25',
    'ADANIENT.NS': '25',
    'ADANIPORTS-EQ': '15083',
    'ADANIPORTS.NS': '15083',
    'COALINDIA-EQ': '20374',
    'COALINDIA.NS': '20374',
    'ONGC-EQ': '2475',
    'ONGC.NS': '2475',
    'ZOMATO-EQ': '5097',
    'ZOMATO.NS': '5097',
    'INDIGO-EQ': '11195',
    'INDIGO.NS': '11195',
    'APOLLOHOSP-EQ': '157',
    'APOLLOHOSP.NS': '157',
  };

  static final Map<String, String> _nfoTokenCache = {};
  static final Map<String, int> _nfoLotSizeCache = {};
  static bool _masterDownloadedThisSession = false;

  /// Clean symbol to standard Angel format: RELIANCE.NS -> RELIANCE-EQ
  static String formatAngelSymbol(String ticker) {
    var symbol = ticker.toUpperCase().trim();
    if (symbol.endsWith('.NS')) {
      symbol = symbol.substring(0, symbol.length - 3);
    } else if (symbol.endsWith('.BO')) {
      symbol = symbol.substring(0, symbol.length - 3);
    }
    final isOptionContract = RegExp(r'\d+(CE|PE)$').hasMatch(symbol);
    if (!symbol.endsWith('-EQ') && !isOptionContract) {
      symbol = '$symbol-EQ';
    }
    return symbol;
  }

  /// Get NSE Equity symboltoken from fast-path map or dynamic Angel lookup
  static Future<String> getSymbolToken(
    String ticker, {
    TradingConfig? config,
    String? jwtToken,
  }) async {
    final angelSymbol = formatAngelSymbol(ticker);
    if (_fastTokenMap.containsKey(angelSymbol)) {
      return _fastTokenMap[angelSymbol]!;
    }
    if (_fastTokenMap.containsKey(ticker)) {
      return _fastTokenMap[ticker]!;
    }

    // Try fast SmartAPI searchScrip if authenticated
    if (config != null && jwtToken != null && jwtToken.isNotEmpty) {
      final token = await _searchScripSmartApi(
        apiKey: config.apiKey,
        jwtToken: jwtToken,
        exchange: 'NSE',
        tradingSymbol: angelSymbol,
      );
      if (token != null) {
        _fastTokenMap[angelSymbol] = token;
        return token;
      }
    }

    // Download master once if needed
    await _downloadAndCacheMaster();
    if (_fastTokenMap.containsKey(angelSymbol)) {
      return _fastTokenMap[angelSymbol]!;
    }

    return '0';
  }

  /// Resolve verified NFO Index Option symboltoken & lotsize via SmartAPI searchScrip or ScripMaster
  static Future<NfoScripResolution> getNfoOptionResolution(
    String tradingSymbol, {
    TradingConfig? config,
    String? jwtToken,
  }) async {
    final cleanSym = tradingSymbol.trim().toUpperCase();
    if (_nfoTokenCache.containsKey(cleanSym)) {
      return NfoScripResolution(
        token: _nfoTokenCache[cleanSym]!,
        lotSize: _nfoLotSizeCache[cleanSym],
        isVerified: true,
      );
    }

    // Fast 50ms searchScrip via authenticated SmartAPI
    if (config != null && jwtToken != null && jwtToken.isNotEmpty) {
      final found = await _searchScripSmartApiFull(
        apiKey: config.apiKey,
        jwtToken: jwtToken,
        exchange: 'NFO',
        tradingSymbol: cleanSym,
      );
      if (found != null) {
        _nfoTokenCache[cleanSym] = found.token;
        if (found.lotSize != null) _nfoLotSizeCache[cleanSym] = found.lotSize!;
        return found;
      }
    }

    // Fallback to OpenAPIScripMaster.json cache
    await _downloadAndCacheMaster();
    if (_nfoTokenCache.containsKey(cleanSym)) {
      return NfoScripResolution(
        token: _nfoTokenCache[cleanSym]!,
        lotSize: _nfoLotSizeCache[cleanSym],
        isVerified: true,
      );
    }

    return const NfoScripResolution(token: '0', isVerified: false);
  }

  static Future<String?> _searchScripSmartApi({
    required String apiKey,
    required String jwtToken,
    required String exchange,
    required String tradingSymbol,
  }) async {
    final res = await _searchScripSmartApiFull(
      apiKey: apiKey,
      jwtToken: jwtToken,
      exchange: exchange,
      tradingSymbol: tradingSymbol,
    );
    return res?.token;
  }

  static Future<NfoScripResolution?> _searchScripSmartApiFull({
    required String apiKey,
    required String jwtToken,
    required String exchange,
    required String tradingSymbol,
  }) async {
    try {
      final url = Uri.parse('$_baseUrl/rest/secure/angelbroking/order/v1/searchScrip');
      final res = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'X-UserType': 'USER',
          'X-SourceID': 'WEB',
          'X-ClientLocalIP': '192.168.1.10',
          'X-ClientPublicIP': '106.193.147.98',
          'X-MACAddress': 'fe80::1',
          'X-PrivateKey': apiKey.trim(),
          'Authorization': 'Bearer $jwtToken',
        },
        body: jsonEncode({
          'exchange': exchange,
          'searchscrip': tradingSymbol,
        }),
      ).timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['status'] == true && decoded['data'] is List) {
          for (final item in decoded['data'] as List) {
            final sym = (item['tradingsymbol'] ?? item['symbol'] ?? '').toString().toUpperCase();
            if (sym == tradingSymbol) {
              final token = item['symboltoken']?.toString() ?? item['token']?.toString() ?? '0';
              if (token != '0' && token.isNotEmpty) {
                final lot = int.tryParse(item['lotsize']?.toString() ?? '');
                return NfoScripResolution(token: token, lotSize: lot, isVerified: true);
              }
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _downloadAndCacheMaster() async {
    if (_masterDownloadedThisSession) return;
    try {
      final res = await http.get(Uri.parse(scripMasterUrl)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        _masterDownloadedThisSession = true;
        final list = jsonDecode(res.body) as List<dynamic>;
        for (final item in list) {
          if (item is! Map) continue;
          final exch = item['exch_seg']?.toString();
          final sym = item['symbol']?.toString().toUpperCase() ?? '';
          final token = item['token']?.toString() ?? '';
          if (sym.isEmpty || token.isEmpty) continue;

          if (exch == 'NSE' && sym.endsWith('-EQ')) {
            _fastTokenMap[sym] = token;
          } else if (exch == 'NFO' && (sym.startsWith('NIFTY') || sym.startsWith('BANKNIFTY'))) {
            if (sym.endsWith('CE') || sym.endsWith('PE')) {
              _nfoTokenCache[sym] = token;
              final lot = int.tryParse(item['lotsize']?.toString() ?? '');
              if (lot != null && lot > 0) {
                _nfoLotSizeCache[sym] = lot;
              }
            }
          }
        }
      }
    } catch (_) {}
  }
}
