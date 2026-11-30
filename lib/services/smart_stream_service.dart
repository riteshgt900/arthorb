import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'trade_slot_manager.dart';

class SmartStreamService {
  static WebSocket? _socket;
  static Timer? _pingTimer;
  static bool _isConnected = false;
  static final Set<String> _subscribedTokens = {};

  static bool get isConnected => _isConnected;

  /// Connect to Angel One SmartStream WebSocket
  static Future<void> connect({
    required String clientCode,
    required String feedToken,
    required String apiKey,
  }) async {
    if (_isConnected) return;
    try {
      const wsUrl = 'wss://smartapisocket.angelone.in/smart-stream';
      _socket = await WebSocket.connect(
        wsUrl,
        headers: {
          'Authorization': 'Bearer $feedToken',
          'x-api-key': apiKey,
          'x-client-code': clientCode,
          'x-feed-token': feedToken,
        },
      ).timeout(const Duration(seconds: 5));

      _isConnected = true;
      debugPrint('[SmartStream] Connected to Angel One WebSocket');

      // Heartbeat ping every 25 seconds
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_isConnected && _socket != null) {
          try {
            _socket!.add('ping');
          } catch (_) {}
        }
      });

      _socket!.listen(
        (data) {
          _handleMessage(data);
        },
        onError: (err) {
          debugPrint('[SmartStream] Error: $err');
          disconnect();
        },
        onDone: () {
          debugPrint('[SmartStream] Disconnected');
          disconnect();
        },
      );
    } catch (e) {
      debugPrint('[SmartStream] Connection error: $e (Falling back to SmartAPI/Yahoo LTP poller)');
      disconnect();
    }
  }

  /// Subscribe tokens on NSE Cash (exchangeType: 1) or NSE F&O (exchangeType: 2)
  static void subscribeTokens(List<String> tokens, {int exchangeType = 1}) {
    if (!_isConnected || _socket == null || tokens.isEmpty) return;
    try {
      final req = {
        'action': 1, // 1 = Subscribe
        'params': {
          'mode': 1, // 1 = LTP mode
          'tokenList': [
            {
              'exchangeType': exchangeType, // 1 = NSE, 2 = NFO
              'tokens': tokens,
            }
          ]
        }
      };
      _socket!.add(jsonEncode(req));
      _subscribedTokens.addAll(tokens);
    } catch (_) {}
  }

  static void _handleMessage(dynamic data) {
    try {
      if (data is String) {
        if (data == 'pong') return;
        final json = jsonDecode(data);
        if (json is Map && json['token'] != null && json['last_traded_price'] != null) {
          final String token = json['token'].toString();
          final double ltp = (json['last_traded_price'] as num).toDouble() / 100.0;
          for (final t in TradeSlotManager.activeTrades) {
            if (t.symbolToken == token && t.isActive && ltp > 0) {
              TradeSlotManager.updateLiveTick(t.ticker, ltp);
            }
          }
        }
      }
    } catch (_) {}
  }

  static void disconnect() {
    _isConnected = false;
    _pingTimer?.cancel();
    _subscribedTokens.clear();
    try {
      _socket?.close();
    } catch (_) {}
    _socket = null;
  }
}
