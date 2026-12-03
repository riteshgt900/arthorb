import 'package:flutter_test/flutter_test.dart';
import 'package:day_trader_mobile/models/trading_config.dart';
import 'package:day_trader_mobile/services/angel_api_service.dart';
import 'package:day_trader_mobile/services/order_reconciliation_service.dart';

void main() {
  // Auth circuit-breaker state is static; isolate every test from it.
  setUp(() {
    AngelApiService.resetAuthCircuit();
  });

  group('AngelApiService.sliceByFreeze (per-contract freeze slicing)', () {
    test('splits a large order into 1755 + 1755 + 200 slices', () {
      final slices = AngelApiService.sliceByFreeze(
        quantity: 3710,
        lotSize: 5,
        freezeQty: 1755,
      );

      expect(slices, <int>[1755, 1755, 200]);
      expect(slices.fold<int>(0, (sum, slice) => sum + slice), 3710);
      expect(slices.every((slice) => slice <= 1755), isTrue);
    });

    test('uses whole-lot slices when freeze quantity is not a lot multiple', () {
      final slices = AngelApiService.sliceByFreeze(
        quantity: 3600,
        lotSize: 75,
        freezeQty: 1755,
      );

      expect(slices, <int>[1725, 1725, 150]);
      expect(slices.fold<int>(0, (sum, slice) => sum + slice), 3600);
      expect(slices.every((slice) => slice % 75 == 0), isTrue);
      expect(slices.every((slice) => slice <= 1755), isTrue);
    });

    test('keeps a quantity that fits inside one freeze unit in a single slice', () {
      expect(
        AngelApiService.sliceByFreeze(quantity: 750, lotSize: 75, freezeQty: 1755),
        <int>[750],
      );
      expect(
        AngelApiService.sliceByFreeze(quantity: 75, lotSize: 75, freezeQty: 1755),
        <int>[75],
      );
      expect(
        AngelApiService.sliceByFreeze(quantity: 1755, lotSize: 1, freezeQty: 1755),
        <int>[1755],
      );
    });

    test('returns empty for a non-lot-multiple quantity', () {
      expect(
        AngelApiService.sliceByFreeze(quantity: 3711, lotSize: 5, freezeQty: 1755),
        isEmpty,
      );
    });

    test('returns empty for zero, negative and invalid inputs', () {
      expect(
        AngelApiService.sliceByFreeze(quantity: 0, lotSize: 5, freezeQty: 1755),
        isEmpty,
      );
      expect(
        AngelApiService.sliceByFreeze(quantity: -100, lotSize: 5, freezeQty: 1755),
        isEmpty,
      );
      expect(
        AngelApiService.sliceByFreeze(quantity: 100, lotSize: 0, freezeQty: 1755),
        isEmpty,
      );
      expect(
        AngelApiService.sliceByFreeze(quantity: 100, lotSize: 5, freezeQty: 0),
        isEmpty,
      );
      expect(
        AngelApiService.sliceByFreeze(quantity: 100, lotSize: -5, freezeQty: -1),
        isEmpty,
      );
    });

    test('returns empty when freeze quantity is smaller than one lot', () {
      expect(
        AngelApiService.sliceByFreeze(quantity: 300, lotSize: 75, freezeQty: 50),
        isEmpty,
      );
    });
  });

  group('OrderReconciliationService.sliceQuantity (pure mirror)', () {
    test('splits 1755 + 1755 + 200 without touching the API service', () {
      expect(
        OrderReconciliationService.sliceQuantity(3710, 5, 1755),
        <int>[1755, 1755, 200],
      );
    });

    test('matches AngelApiService.sliceByFreeze for representative inputs', () {
      const cases = <(int, int, int)>[
        (3710, 5, 1755),
        (3600, 75, 1755),
        (750, 75, 1755),
        (3711, 5, 1755),
        (0, 5, 1755),
        (100, 0, 1755),
        (100, 5, 0),
        (300, 75, 50),
      ];

      for (final (quantity, lotSize, freezeQty) in cases) {
        expect(
          OrderReconciliationService.sliceQuantity(quantity, lotSize, freezeQty),
          AngelApiService.sliceByFreeze(
            quantity: quantity,
            lotSize: lotSize,
            freezeQty: freezeQty,
          ),
          reason: 'qty=$quantity lot=$lotSize freeze=$freezeQty',
        );
      }
    });

    test('rejects non-lot quantities and non-positive inputs', () {
      expect(OrderReconciliationService.sliceQuantity(3711, 5, 1755), isEmpty);
      expect(OrderReconciliationService.sliceQuantity(0, 5, 1755), isEmpty);
      expect(OrderReconciliationService.sliceQuantity(-100, 5, 1755), isEmpty);
      expect(OrderReconciliationService.sliceQuantity(100, 0, 1755), isEmpty);
      expect(OrderReconciliationService.sliceQuantity(100, 5, 0), isEmpty);
    });
  });

  group('OrderReconciliationService.isTerminalStatus', () {
    test('treats COMPLETE / REJECTED / CANCELLED / AB codes as terminal', () {
      const terminal = <String>[
        'COMPLETE',
        'complete',
        'Complete',
        'REJECTED',
        'rejected',
        'CANCELLED',
        'cancelled',
        'AB',
        'AB01',
        'AB1000',
      ];

      for (final status in terminal) {
        expect(
          OrderReconciliationService.isTerminalStatus(status),
          isTrue,
          reason: status,
        );
      }
    });

    test('treats OPEN / PENDING / TRIGGER PENDING as non-terminal', () {
      const nonTerminal = <String>[
        'OPEN',
        'open',
        'PENDING',
        'pending',
        'TRIGGER PENDING',
        'trigger pending',
        'VALIDATION PENDING',
        'MODIFY PENDING',
        'CANCEL PENDING',
        'PUT ORDER REQ RECEIVED',
        'SOMETHING ELSE',
      ];

      for (final status in nonTerminal) {
        expect(
          OrderReconciliationService.isTerminalStatus(status),
          isFalse,
          reason: status,
        );
      }
    });

    test('treats null, empty and whitespace statuses as non-terminal', () {
      expect(OrderReconciliationService.isTerminalStatus(null), isFalse);
      expect(OrderReconciliationService.isTerminalStatus(''), isFalse);
      expect(OrderReconciliationService.isTerminalStatus('   '), isFalse);
    });
  });

  group('OrderReconciliationService.awaitTerminalStatus', () {
    test('polls through pending statuses until a terminal one arrives', () async {
      var polls = 0;

      Future<Map<String, dynamic>?> fetchOrder(String orderId) async {
        polls++;
        if (polls < 3) {
          return <String, dynamic>{'status': 'open', 'orderid': orderId};
        }
        return <String, dynamic>{'status': 'complete', 'orderid': orderId};
      }

      final result = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: 'UOID-PENDING-THEN-COMPLETE',
        timeout: const Duration(seconds: 2),
        pollInterval: const Duration(milliseconds: 1),
        fetchOrderDetails: fetchOrder,
      );

      expect(result, isNotNull);
      final details = result!;
      expect(details['status'], 'complete');
      expect(polls, 3);
    });

    test('short-circuits when the first fetch is already terminal', () async {
      var polls = 0;

      Future<Map<String, dynamic>?> fetchOrder(String orderId) async {
        polls++;
        return <String, dynamic>{'status': 'REJECTED', 'orderid': orderId};
      }

      final result = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: 'UOID-REJECTED',
        timeout: const Duration(seconds: 2),
        pollInterval: const Duration(milliseconds: 1),
        fetchOrderDetails: fetchOrder,
      );

      expect(result, isNotNull);
      expect(result!['status'], 'REJECTED');
      expect(polls, 1);
    });

    test('returns null on timeout while the status stays pending', () async {
      var polls = 0;

      Future<Map<String, dynamic>?> fetchOrder(String orderId) async {
        polls++;
        return <String, dynamic>{'status': 'PENDING'};
      }

      final result = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: 'UOID-TIMEOUT',
        timeout: const Duration(milliseconds: 40),
        pollInterval: const Duration(milliseconds: 5),
        fetchOrderDetails: fetchOrder,
      );

      expect(result, isNull);
      expect(polls, greaterThanOrEqualTo(1));
    });

    test('returns null without fetching when fetcher is missing or id is empty', () async {
      final withoutFetcher = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: 'UOID-NO-FETCHER',
        timeout: const Duration(milliseconds: 5),
      );
      expect(withoutFetcher, isNull);

      var polls = 0;
      final emptyId = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: '   ',
        timeout: const Duration(milliseconds: 5),
        fetchOrderDetails: (orderId) async {
          polls++;
          return <String, dynamic>{'status': 'complete'};
        },
      );
      expect(emptyId, isNull);
      expect(polls, 0);
    });

    test('swallows transient fetcher errors and keeps polling', () async {
      var polls = 0;

      Future<Map<String, dynamic>?> fetchOrder(String orderId) async {
        polls++;
        if (polls == 1) {
          throw StateError('simulated network blip');
        }
        return <String, dynamic>{'orderstatus': 'CANCELLED'};
      }

      final result = await OrderReconciliationService.awaitTerminalStatus(
        uniqueOrderId: 'UOID-BLIP-THEN-CANCELLED',
        timeout: const Duration(seconds: 2),
        pollInterval: const Duration(milliseconds: 1),
        fetchOrderDetails: fetchOrder,
      );

      expect(result, isNotNull);
      expect(result!['orderstatus'], 'CANCELLED');
      expect(polls, 2);
    });
  });

  group('OrderReconciliationService.placeWithSlice', () {
    test('places one order per freeze slice and reports the aggregate', () async {
      final placed = <int>[];

      Future<AngelOrderResult> placeOne(int sliceQty) async {
        placed.add(sliceQty);
        return AngelOrderResult(
          success: true,
          message: 'accepted $sliceQty',
          orderId: 'OID-$sliceQty',
        );
      }

      final result = await OrderReconciliationService.placeWithSlice(
        quantity: 3710,
        lotSize: 1,
        freezeQty: 1755,
        placeOne: placeOne,
      );

      expect(result.success, isTrue);
      expect(placed, <int>[1755, 1755, 200]);
      expect(placed.fold<int>(0, (sum, slice) => sum + slice), 3710);
      expect(result.message, contains('3 slice'));
      expect(result.message, contains('1755 + 1755 + 200'));
      expect(result.message, contains('3710 qty'));
      // The aggregate result deliberately does not aggregate per-slice ids.
      expect(result.orderId, isNull);
      expect(result.uniqueOrderId, isNull);
    });

    test('stops at the first failed slice and reports placed quantity', () async {
      final attempts = <int>[];

      Future<AngelOrderResult> placeOne(int sliceQty) async {
        attempts.add(sliceQty);
        if (attempts.length == 2) {
          return AngelOrderResult(
            success: false,
            message: 'RMS: insufficient margin',
          );
        }
        return AngelOrderResult(success: true, message: 'accepted $sliceQty');
      }

      final result = await OrderReconciliationService.placeWithSlice(
        quantity: 3600,
        lotSize: 75,
        freezeQty: 1755,
        placeOne: placeOne,
      );

      expect(result.success, isFalse);
      expect(attempts, <int>[1725, 1725]); // Third slice is never attempted.
      expect(result.message, contains('Slice 2/3'));
      expect(result.message, contains('1725/3600'));
      expect(result.message, contains('RMS: insufficient margin'));
    });

    test('converts a throwing placer into a failed result', () async {
      final result = await OrderReconciliationService.placeWithSlice(
        quantity: 100,
        lotSize: 1,
        freezeQty: 100,
        placeOne: (sliceQty) async => throw StateError('placer exploded'),
      );

      expect(result.success, isFalse);
      expect(result.message, contains('placer exploded'));
      expect(result.message, contains('Slice 1/1'));
      expect(result.message, contains('0/100'));
    });

    test('fails without calling the placer for unsliceable input', () async {
      var calls = 0;

      final result = await OrderReconciliationService.placeWithSlice(
        quantity: 3711,
        lotSize: 5,
        freezeQty: 1755,
        placeOne: (sliceQty) async {
          calls++;
          return AngelOrderResult(success: true, message: 'accepted $sliceQty');
        },
      );

      expect(result.success, isFalse);
      expect(calls, 0);
      expect(result.message, contains('No order was placed'));
    });
  });

  group('AngelApiService.limitPriceWithOffset', () {
    test('rounds a buy limit up to the 0.05 tick', () {
      final result = AngelApiService.limitPriceWithOffset(
        price: 1234.56,
        isBuy: true,
        offsetPct: 0.45,
      );

      expect(result, closeTo(1240.10, 0.0001));
      expect((result * 20).roundToDouble() / 20.0, closeTo(result, 0.0001));
    });

    test('offsets a sell limit downward', () {
      final result = AngelApiService.limitPriceWithOffset(
        price: 1234.56,
        isBuy: false,
        offsetPct: 0.45,
      );

      expect(result, closeTo(1229.00, 0.0001));
    });

    test('treats offsetPct as percent points (0.5 => 0.5%)', () {
      expect(
        AngelApiService.limitPriceWithOffset(price: 100.0, isBuy: true, offsetPct: 0.5),
        closeTo(100.50, 0.0001),
      );
      expect(
        AngelApiService.limitPriceWithOffset(price: 100.0, isBuy: false, offsetPct: 0.5),
        closeTo(99.50, 0.0001),
      );
      expect(
        AngelApiService.limitPriceWithOffset(price: 100.0, isBuy: true, offsetPct: 0.0),
        closeTo(100.00, 0.0001),
      );
    });

    test('never returns a negative price', () {
      expect(
        AngelApiService.limitPriceWithOffset(price: 100.0, isBuy: false, offsetPct: 100.0),
        0.0,
      );
      expect(
        AngelApiService.limitPriceWithOffset(price: 100.0, isBuy: false, offsetPct: 250.0),
        0.0,
      );
    });

    test('returns zero for a non-positive or non-finite price', () {
      expect(
        AngelApiService.limitPriceWithOffset(price: 0.0, isBuy: true, offsetPct: 0.5),
        0.0,
      );
      expect(
        AngelApiService.limitPriceWithOffset(price: -10.0, isBuy: true, offsetPct: 0.5),
        0.0,
      );
      expect(
        AngelApiService.limitPriceWithOffset(price: double.nan, isBuy: true, offsetPct: 0.5),
        0.0,
      );
      expect(
        AngelApiService.limitPriceWithOffset(price: double.infinity, isBuy: true, offsetPct: 0.5),
        0.0,
      );
    });
  });

  group('AngelApiService.buildOrderTag', () {
    test('stays within the 20 character SmartAPI ordertag limit', () {
      const symbols = <String>[
        'RELIANCE',
        'BANKNIFTY26DEC26000CE',
        'NIFTY26DEC24000PE',
        '',
        'M&M',
      ];

      for (final symbol in symbols) {
        final tag = AngelApiService.buildOrderTag(symbol);
        expect(tag.isNotEmpty, isTrue, reason: symbol);
        expect(tag.length, lessThanOrEqualTo(20), reason: symbol);
      }
    });

    test('uses only uppercase alphanumeric characters and hyphens', () {
      final pattern = RegExp(r'^[A-Z0-9-]+$');
      const symbols = <String>[
        'RELIANCE',
        'banknifty26dec26000ce',
        '',
        'M&M',
        'A B C',
        '---',
      ];

      for (final symbol in symbols) {
        final tag = AngelApiService.buildOrderTag(symbol);
        expect(pattern.hasMatch(tag), isTrue, reason: '$symbol -> $tag');
      }
    });

    test('embeds a sanitized symbol base', () {
      expect(
        AngelApiService.buildOrderTag('reliance-eq'),
        startsWith('AO-RELIANCEEQ'),
      );
      expect(
        AngelApiService.buildOrderTag('NIFTY26DEC24000CE'),
        startsWith('AO-NIFTY26DEC2'),
      );
      expect(AngelApiService.buildOrderTag(''), startsWith('AO-'));
    });

    test('produces a fresh tag across calls', () async {
      final first = AngelApiService.buildOrderTag('RELIANCE');
      await Future<void>.delayed(const Duration(milliseconds: 25));
      final second = AngelApiService.buildOrderTag('RELIANCE');

      expect(second, isNot(equals(first)));
    });
  });

  group('AngelApiService defensive behavior (no HTTP)', () {
    test('generic authed helpers return null when credentials are missing', () async {
      final config = TradingConfig();

      expect(
        await AngelApiService.authedGetJson(
          config,
          '/rest/secure/angelbroking/user/v1/getRMS',
        ),
        isNull,
      );
      expect(
        await AngelApiService.authedPostJson(
          config,
          '/rest/secure/angelbroking/order/v1/placeOrder',
          <String, dynamic>{'variety': 'NORMAL'},
        ),
        isNull,
      );
    });

    test('collection helpers return empty results instead of throwing', () async {
      final config = TradingConfig();

      expect(await AngelApiService.getTradeBook(config), isEmpty);
      expect(
        await AngelApiService.getMarginRequired(
          config: config,
          legs: const <Map<String, dynamic>>[],
        ),
        isNull,
      );
      expect(
        await AngelApiService.getCandles(
          config: config,
          exchange: 'NSE',
          symbolToken: '',
          interval: 'FIVE_MINUTE',
          from: DateTime(2026, 12, 1, 9, 15),
          to: DateTime(2026, 12, 1, 15, 30),
        ),
        isEmpty,
      );
      expect(
        await AngelApiService.getQuoteBatch(
          config: config,
          instruments: const <Map<String, String>>[],
        ),
        isEmpty,
      );
    });

    test('sessionHealthy is false when credentials are missing', () async {
      expect(await AngelApiService.sessionHealthy(TradingConfig()), isFalse);
    });
  });

  group('AngelApiService auth circuit breaker', () {
    test('authBackoffSeconds follows the 15/30/60/120/300/900 ladder', () {
      expect(AngelApiService.authBackoffSeconds(1), 15);
      expect(AngelApiService.authBackoffSeconds(2), 30);
      expect(AngelApiService.authBackoffSeconds(3), 60);
      expect(AngelApiService.authBackoffSeconds(4), 120);
      expect(AngelApiService.authBackoffSeconds(5), 300);
      expect(AngelApiService.authBackoffSeconds(6), 900);
      expect(AngelApiService.authBackoffSeconds(7), 900);
      expect(AngelApiService.authBackoffSeconds(50), 900);
      expect(AngelApiService.authBackoffSeconds(0), 0);
      expect(AngelApiService.authBackoffSeconds(-3), 0);
    });

    test('opens the circuit after a failed login and then fails fast', () async {
      // Incomplete credentials fail locally (no HTTP, no TOTP call).
      final config = TradingConfig();
      final first = await AngelApiService.ensureSession(config);
      expect(first.success, isFalse);
      expect(first.message, isNot(contains('Auth circuit open')));
      expect(AngelApiService.authFailureStreak, 1);

      final stopwatch = Stopwatch()..start();
      final second = await AngelApiService.ensureSession(config);
      stopwatch.stop();

      expect(second.success, isFalse);
      expect(second.message, contains('Auth circuit open'));
      expect(second.message.contains(RegExp(r'retry in \d+s')), isTrue);
      // The short circuit made no new login attempt, so the streak is unchanged.
      expect(AngelApiService.authFailureStreak, 1);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('changing credentials clears an open circuit', () async {
      final stale = TradingConfig(apiKey: 'stale-key', clientCode: 'STALECLIENT');
      await AngelApiService.ensureSession(stale);
      final blocked = await AngelApiService.ensureSession(stale);
      expect(blocked.message, contains('Auth circuit open'));
      expect(AngelApiService.authFailureStreak, 1);

      final rotated = TradingConfig(apiKey: 'rotated-key', clientCode: 'ROTATEDCLIENT');
      final retried = await AngelApiService.ensureSession(rotated);

      // A real (locally failed) login attempt ran instead of the circuit short
      // circuit, and the streak restarted from zero (one fresh failure).
      expect(retried.success, isFalse);
      expect(retried.message, isNot(contains('Auth circuit open')));
      expect(AngelApiService.authFailureStreak, 1);
    });

    test('resetAuthCircuit clears the streak and the open backoff window', () async {
      final config = TradingConfig();
      await AngelApiService.ensureSession(config);
      expect(AngelApiService.authFailureStreak, 1);

      AngelApiService.resetAuthCircuit();
      expect(AngelApiService.authFailureStreak, 0);

      final retried = await AngelApiService.ensureSession(config);
      expect(retried.message, isNot(contains('Auth circuit open')));

      final blockedAgain = await AngelApiService.ensureSession(config);
      expect(blockedAgain.message, contains('Auth circuit open'));
    });
  });
}
