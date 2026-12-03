import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'trade_slot_manager.dart';

/// Angel One SmartStream live market-tick WebSocket plus a separate order
/// update socket, hardened for production intraday use.
///
/// The pre-existing public API is unchanged: [connect], [subscribeTokens],
/// [disconnect], [isConnected] and the tick hand-off to
/// [TradeSlotManager.updateLiveTick].
///
/// Hardening added on top:
///  * Heartbeat ping every 25s and automatic reconnect with exponential
///    backoff (max 5 attempts per outage) using the last known credentials.
///    Only the first socket is ever created; re-entrant connects are ignored.
///  * [lastTickAt] / [isTickStale] so the execution layer can detect a silent
///    (connected but frozen) feed and fall back to REST LTP polling.
///  * [subscribeQuoteMode] for QUOTE-mode (mode 2) subscriptions; the default
///    [subscribeTokens] path stays in LTP mode (mode 1).
///  * An isolated order-update socket ([connectOrderFeed], [onOrderUpdate])
///    that never interferes with the market tick socket.
class SmartStreamService {
  SmartStreamService._();

  static const String _marketStreamUrl =
      'wss://smartapisocket.angelone.in/smart-stream';
  static const String _orderStreamUrl =
      'wss://tns.angelone.in/smart-order-update';
  static const int _maxReconnectAttempts = 5;
  static const int _maxBackoffSeconds = 30;
  static const int _pingIntervalSeconds = 25;
  static const int _orderPingIntervalSeconds = 30;
  static const Duration _connectTimeout = Duration(seconds: 8);

  static WebSocket? _socket;
  static Timer? _pingTimer;
  static Timer? _reconnectTimer;
  static bool _isConnected = false;
  static bool _isConnecting = false;
  static bool _manualDisconnect = true;
  static int _reconnectAttempts = 0;
  static String _lastClientCode = '';
  static String _lastFeedToken = '';
  static String _lastApiKey = '';

  static WebSocket? _orderSocket;
  static Timer? _orderPingTimer;
  static bool _isOrderFeedConnecting = false;

  /// True while the isolated order-update socket is live (starts false).
  static bool isOrderFeedConnected = false;

  static final Map<int, _SubscriptionState> _subscriptions = {};

  /// Timestamp of the last valid market tick parsed from SmartStream.
  ///
  /// Null until the first tick arrives; a healthy feed keeps refreshing it so
  /// [isTickStale] can flag a silently frozen socket.
  static DateTime? lastTickAt;

  /// Invoked for every JSON message received on the order-update socket.
  static void Function(Map<String, dynamic>)? onOrderUpdate;

  static bool get isConnected => _isConnected;

  /// True only when a tick has been seen and it is older than [stalenessMs].
  ///
  /// A null [lastTickAt] (feed has not delivered a tick yet) is NOT stale, so a
  /// not-yet-connected or disconnected feed does not permanently flag staleness
  /// before the first tick of the session.
  static bool isTickStale(int stalenessMs) {
    final last = lastTickAt;
    if (last == null) return false;
    return DateTime.now().difference(last).inMilliseconds > stalenessMs;
  }

  /// Exponential reconnect backoff in seconds: 1, 2, 4, 8, 16, then 30 capped.
  static int backoffSeconds(int attempt) {
    if (attempt < 1) return 1;
    final exponent = attempt > 6 ? 6 : attempt;
    final seconds = 1 << (exponent - 1);
    if (seconds > _maxBackoffSeconds) return _maxBackoffSeconds;
    return seconds;
  }

  /// Connect to the Angel One SmartStream market WebSocket.
  ///
  /// Stores the credentials for later automatic reconnects. Safe to call
  /// repeatedly: an in-flight or live socket is never duplicated.
  static Future<void> connect({
    required String clientCode,
    required String feedToken,
    required String apiKey,
  }) async {
    _lastClientCode = clientCode.trim();
    _lastFeedToken = feedToken.trim();
    _lastApiKey = apiKey.trim();
    _manualDisconnect = false;
    _reconnectAttempts = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    if (_isConnected || _isConnecting) return;
    if (_lastClientCode.isEmpty ||
        _lastFeedToken.isEmpty ||
        _lastApiKey.isEmpty) {
      debugPrint('[SmartStream] Connect skipped: empty feed credentials');
      return;
    }
    await _openMarketSocket();
  }

  /// Subscribe tokens on NSE Cash (exchangeType: 1) or NSE F&O (exchangeType: 2)
  /// in LTP mode. Subscriptions are replayed automatically after a reconnect.
  static void subscribeTokens(List<String> tokens, {int exchangeType = 1}) {
    _subscribe(tokens, exchangeType: exchangeType, mode: 1);
  }

  /// Subscribe (or upgrade) tokens in QUOTE mode (mode 2) so callers that need
  /// traded volume / OHLC fields can receive them on the same market socket.
  static void subscribeQuoteMode(List<String> tokens, {int exchangeType = 1}) {
    _subscribe(tokens, exchangeType: exchangeType, mode: 2);
  }

  /// Closes the market socket and cancels auto-reconnect. The separate order
  /// feed is intentionally left untouched; use [disconnectOrderFeed] for it.
  static void disconnect() {
    _manualDisconnect = true;
    _isConnected = false;
    _reconnectAttempts = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _subscriptions.clear();
    final socket = _socket;
    _socket = null;
    try {
      socket?.close();
    } catch (error) {
      debugPrint('[SmartStream] Market socket close failed: $error');
    }
  }

  /// Opens the isolated order-update feed (`smart-order-update`).
  ///
  /// Server rejections or missing credentials are swallowed: the order feed is
  /// an enhancement only, order polling/reconciliation remains the source of
  /// truth. Messages are forwarded to [onOrderUpdate].
  static Future<void> connectOrderFeed({
    required String jwtToken,
    required String clientCode,
    required String apiKey,
  }) async {
    final normalizedJwt = jwtToken.trim();
    final normalizedClient = clientCode.trim();
    final normalizedKey = apiKey.trim();
    if (normalizedJwt.isEmpty ||
        normalizedClient.isEmpty ||
        normalizedKey.isEmpty) {
      debugPrint('[SmartStream] Order feed skipped: empty credentials');
      return;
    }
    if (isOrderFeedConnected || _isOrderFeedConnecting || _orderSocket != null) {
      return;
    }
    _isOrderFeedConnecting = true;
    WebSocket? socket;
    try {
      socket = await WebSocket.connect(
        _orderStreamUrl,
        headers: <String, String>{
          'Authorization': 'Bearer $normalizedJwt',
          'x-api-key': normalizedKey,
          'x-client-code': normalizedClient,
          'x-feed-token': '',
        },
      ).timeout(_connectTimeout);
    } catch (error) {
      _isOrderFeedConnecting = false;
      debugPrint('[SmartStream] Order feed connection error: $error');
      return;
    }
    _isOrderFeedConnecting = false;
    if (_orderSocket != null) {
      try {
        await socket.close();
      } catch (error) {
        debugPrint('[SmartStream] Duplicate order socket close failed: $error');
      }
      return;
    }
    _orderSocket = socket;
    isOrderFeedConnected = true;
    debugPrint('[SmartStream] Order feed connected');
    _orderPingTimer?.cancel();
    _orderPingTimer = Timer.periodic(
      const Duration(seconds: _orderPingIntervalSeconds),
      (_) {
        final activeSocket = _orderSocket;
        if (!isOrderFeedConnected || activeSocket == null) return;
        try {
          activeSocket.add('ping');
        } catch (error) {
          debugPrint('[SmartStream] Order feed ping failed: $error');
        }
      },
    );
    socket.listen(
      _handleOrderMessage,
      onError: (Object error) {
        debugPrint('[SmartStream] Order feed error: $error');
        _handleOrderFeedClosed();
      },
      onDone: () {
        debugPrint('[SmartStream] Order feed closed');
        _handleOrderFeedClosed();
      },
      cancelOnError: true,
    );
  }

  /// Closes only the order-update socket.
  static void disconnectOrderFeed() {
    isOrderFeedConnected = false;
    _isOrderFeedConnecting = false;
    _orderPingTimer?.cancel();
    _orderPingTimer = null;
    final socket = _orderSocket;
    _orderSocket = null;
    try {
      socket?.close();
    } catch (error) {
      debugPrint('[SmartStream] Order socket close failed: $error');
    }
  }

  // ---------------------------------------------------------------------------
  // Market socket lifecycle.
  // ---------------------------------------------------------------------------

  static Future<void> _openMarketSocket() async {
    if (_isConnected || _isConnecting) return;
    if (_lastClientCode.isEmpty ||
        _lastFeedToken.isEmpty ||
        _lastApiKey.isEmpty) {
      return;
    }
    _isConnecting = true;
    WebSocket? socket;
    try {
      socket = await WebSocket.connect(
        _marketStreamUrl,
        headers: <String, String>{
          'Authorization': 'Bearer $_lastFeedToken',
          'x-api-key': _lastApiKey,
          'x-client-code': _lastClientCode,
          'x-feed-token': _lastFeedToken,
        },
      ).timeout(_connectTimeout);
    } catch (error) {
      _isConnecting = false;
      debugPrint(
        '[SmartStream] Connection error: $error (REST polling remains active)',
      );
      _scheduleReconnect();
      return;
    }
    _isConnecting = false;
    // A manual disconnect may have landed while the handshake was in flight.
    if (_manualDisconnect || _socket != null) {
      try {
        await socket.close();
      } catch (error) {
        debugPrint('[SmartStream] Cancelled socket close failed: $error');
      }
      return;
    }
    _socket = socket;
    _isConnected = true;
    _reconnectAttempts = 0;
    debugPrint('[SmartStream] Connected to Angel One SmartStream');
    _startHeartbeat();
    socket.listen(
      _handleMessage,
      onError: (Object error) {
        debugPrint('[SmartStream] Socket error: $error');
        _handleUnexpectedClose();
      },
      onDone: () {
        debugPrint('[SmartStream] Socket closed');
        _handleUnexpectedClose();
      },
      cancelOnError: true,
    );
    _resubscribeAll();
  }

  static void _handleUnexpectedClose() {
    if (!_isConnected && _socket == null) return;
    _isConnected = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _socket = null;
    if (_manualDisconnect) return;
    _scheduleReconnect();
  }

  static void _scheduleReconnect() {
    if (_manualDisconnect) return;
    if (_reconnectTimer != null) return;
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      debugPrint(
        '[SmartStream] Reconnect limit reached '
        '($_maxReconnectAttempts attempts); REST polling remains active',
      );
      return;
    }
    _reconnectAttempts++;
    final delay = backoffSeconds(_reconnectAttempts);
    debugPrint(
      '[SmartStream] Reconnect attempt '
      '$_reconnectAttempts/$_maxReconnectAttempts in ${delay}s',
    );
    _reconnectTimer = Timer(Duration(seconds: delay), () {
      _reconnectTimer = null;
      if (_manualDisconnect || _isConnected) return;
      unawaited(_openMarketSocket());
    });
  }

  static void _startHeartbeat() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(
      const Duration(seconds: _pingIntervalSeconds),
      (_) {
        final socket = _socket;
        if (!_isConnected || socket == null) return;
        try {
          socket.add('ping');
        } catch (error) {
          debugPrint('[SmartStream] Heartbeat ping failed: $error');
        }
      },
    );
  }

  static void _subscribe(
    List<String> tokens, {
    required int exchangeType,
    required int mode,
  }) {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final token in tokens) {
      final trimmed = token.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      cleaned.add(trimmed);
    }
    if (cleaned.isEmpty) return;
    final state = _subscriptions.putIfAbsent(
      exchangeType,
      () => _SubscriptionState(),
    );
    final tokensToSend = <String>[];
    for (final token in cleaned) {
      final subscribedMode = state.tokenModes[token];
      // New token, or an LTP -> QUOTE (mode 2) upgrade.
      if (subscribedMode == null || mode > subscribedMode) {
        state.tokenModes[token] = mode;
        tokensToSend.add(token);
      }
    }
    _sendSubscription(
      tokensToSend,
      exchangeType: exchangeType,
      mode: mode,
    );
  }

  static void _sendSubscription(
    List<String> tokens, {
    required int exchangeType,
    required int mode,
  }) {
    if (tokens.isEmpty) return;
    final socket = _socket;
    if (!_isConnected || socket == null) return;
    try {
      socket.add(
        jsonEncode(_subscriptionPayload(tokens, exchangeType, mode)),
      );
    } catch (error) {
      debugPrint('[SmartStream] Subscribe failed: $error');
    }
  }

  static void _resubscribeAll() {
    for (final exchangeEntry in _subscriptions.entries) {
      final tokensByMode = <int, List<String>>{};
      for (final tokenEntry in exchangeEntry.value.tokenModes.entries) {
        tokensByMode
            .putIfAbsent(tokenEntry.value, () => <String>[])
            .add(tokenEntry.key);
      }
      for (final modeEntry in tokensByMode.entries) {
        _sendSubscription(
          modeEntry.value,
          exchangeType: exchangeEntry.key,
          mode: modeEntry.key,
        );
      }
    }
  }

  static Map<String, dynamic> _subscriptionPayload(
    List<String> tokens,
    int exchangeType,
    int mode,
  ) {
    return <String, dynamic>{
      'action': 1, // 1 = Subscribe
      'params': <String, dynamic>{
        'mode': mode,
        'tokenList': <Map<String, dynamic>>[
          <String, dynamic>{
            'exchangeType': exchangeType,
            'tokens': tokens,
          },
        ],
      },
    };
  }

  // ---------------------------------------------------------------------------
  // Message parsing.
  // ---------------------------------------------------------------------------

  static void _handleMessage(dynamic data) {
    try {
      if (data is! String) return;
      if (data == 'pong' || data == 'ping') return;
      final decoded = jsonDecode(data);
      if (decoded is! Map) return;
      final rawToken = decoded['token'];
      final rawLtp = decoded['last_traded_price'];
      if (rawToken == null || rawLtp is! num) return;
      final token = rawToken.toString().trim();
      if (token.isEmpty) return;
      // Any syntactically valid LTP tick refreshes feed liveness, even for a
      // token that no longer has an active trade.
      lastTickAt = DateTime.now();
      final ltp = rawLtp.toDouble() / 100.0;
      if (ltp <= 0) return;
      for (final trade in TradeSlotManager.activeTrades) {
        if (trade.symbolToken == token && trade.isActive) {
          TradeSlotManager.updateLiveTick(trade.ticker, ltp);
        }
      }
    } catch (error) {
      debugPrint('[SmartStream] Tick parse error: $error');
    }
  }

  static void _handleOrderMessage(dynamic data) {
    try {
      if (data is! String) return;
      if (data == 'pong' || data == 'ping') return;
      final decoded = jsonDecode(data);
      if (decoded is Map) {
        onOrderUpdate?.call(Map<String, dynamic>.from(decoded));
        return;
      }
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            onOrderUpdate?.call(Map<String, dynamic>.from(item));
          }
        }
      }
    } catch (error) {
      debugPrint('[SmartStream] Order message parse error: $error');
    }
  }

  static void _handleOrderFeedClosed() {
    if (!isOrderFeedConnected && _orderSocket == null) return;
    isOrderFeedConnected = false;
    _orderPingTimer?.cancel();
    _orderPingTimer = null;
    _orderSocket = null;
  }
}

class _SubscriptionState {
  /// token -> SmartStream subscription mode (1 = LTP, 2 = QUOTE).
  final Map<String, int> tokenModes = <String, int>{};
}
