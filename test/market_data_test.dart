import 'package:flutter_test/flutter_test.dart';

import 'package:day_trader_mobile/models/trading_config.dart';
import 'package:day_trader_mobile/services/smart_stream_service.dart';
import 'package:day_trader_mobile/services/smartapi_market_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(SmartApiMarketDataService.clearCache);

  group('SmartApiMarketDataService.chunkTokens', () {
    test('keeps 48 tokens in a single chunk', () {
      final tokens = List<String>.generate(48, (index) => '${index + 1}');

      final chunks = SmartApiMarketDataService.chunkTokens(tokens);

      expect(SmartApiMarketDataService.maxSymbolsPerQuoteRequest, 50);
      expect(chunks, hasLength(1));
      expect(chunks.single, hasLength(48));
      expect(chunks.single.first, '1');
      expect(chunks.single.last, '48');
    });

    test('splits 51 tokens into two chunks', () {
      final tokens = List<String>.generate(51, (index) => '${index + 1}');

      final chunks = SmartApiMarketDataService.chunkTokens(tokens);

      expect(chunks, hasLength(2));
      expect(chunks.first, hasLength(50));
      expect(chunks.first.last, '50');
      expect(chunks.last, hasLength(1));
      expect(chunks.last.single, '51');
    });

    test('returns no chunks for an empty token list', () {
      expect(
        SmartApiMarketDataService.chunkTokens(const <String>[]),
        isEmpty,
      );
    });
  });

  group('SmartApiMarketDataService.splitCandleWindows', () {
    test('splits a 60-day ONE_MINUTE span into >= 3 conservative windows', () {
      final from = DateTime(2026, 1, 1);
      final to = DateTime(2026, 3, 2); // Exactly 60 calendar days.

      final windows = SmartApiMarketDataService.splitCandleWindows(
        from: from,
        to: to,
        interval: 'ONE_MINUTE',
      );

      expect(windows.length, greaterThanOrEqualTo(3));
      expect(windows.first['from'], from);
      expect(windows.last['to'], to);
      var cursor = from;
      for (final window in windows) {
        final windowFrom = window['from']!;
        final windowTo = window['to']!;
        expect(windowFrom, cursor);
        expect(windowTo.isAfter(windowFrom), isTrue);
        expect(windowTo.difference(windowFrom).inDays, lessThanOrEqualTo(30));
        cursor = windowTo;
      }
      expect(cursor, to);
    });

    test('covers a 3000-day ONE_DAY span in two windows', () {
      final from = DateTime(2017, 1, 1);
      final to = from.add(const Duration(days: 3000));

      final windows = SmartApiMarketDataService.splitCandleWindows(
        from: from,
        to: to,
        interval: 'ONE_DAY',
      );

      expect(windows, hasLength(2));
      expect(windows.first['from'], from);
      expect(windows.last['to'], to);
      for (final window in windows) {
        final windowFrom = window['from']!;
        final windowTo = window['to']!;
        expect(windowTo.isAfter(windowFrom), isTrue);
        expect(windowTo.difference(windowFrom).inDays, lessThanOrEqualTo(2000));
      }
    });

    test('applies the conservative FIVE_MINUTE window cap', () {
      final from = DateTime(2026, 1, 1);
      final windows = SmartApiMarketDataService.splitCandleWindows(
        from: from,
        to: from.add(const Duration(days: 300)),
        interval: 'FIVE_MINUTE',
      );

      expect(windows.length, greaterThanOrEqualTo(4));
      for (final window in windows) {
        expect(
          window['to']!.difference(window['from']!).inDays,
          lessThanOrEqualTo(90),
        );
      }
    });

    test('returns no windows for an inverted or empty range', () {
      expect(
        SmartApiMarketDataService.splitCandleWindows(
          from: DateTime(2026, 1, 2),
          to: DateTime(2026, 1, 1),
          interval: 'FIVE_MINUTE',
        ),
        isEmpty,
      );
      expect(
        SmartApiMarketDataService.splitCandleWindows(
          from: DateTime(2026, 1, 1),
          to: DateTime(2026, 1, 1),
          interval: 'ONE_DAY',
        ),
        isEmpty,
      );
    });
  });

  group('SmartApiMarketDataService.parseCandles', () {
    test('parses valid rows and skips nulls, garbage and bad candles', () {
      final rows = <dynamic>[
        <dynamic>['2026-12-01T09:15:00+05:30', 100.0, 105.0, 99.5, 104.0, 1200],
        <dynamic>['2026-12-01T09:20:00+05:30', '101.5', '105.5', '100.0', '103.0', '900'],
        <dynamic>[null, 102.0, 103.0, 101.0, 102.5, 10],
        <dynamic>['not-a-timestamp', 1.0, 2.0, 0.5, 1.5, 5],
        <dynamic>['2026-12-01T09:30:00+05:30', null, 106.0, 100.0, 105.0, 500],
        <dynamic>['2026-12-01T09:35:00+05:30', 100.0, 101.0, 102.0],
        <dynamic>[1796097600, 110.0, 112.0, 108.0, 111.0, 700],
        <dynamic>['2026-12-01T09:45:00+05:30', 10.0, 11.0, 9.0, 10.5, 'n/a'],
        'not-a-row',
        <dynamic>['2026-12-01T09:50:00+05:30', -5.0, 11.0, 9.0, 10.5, 100],
        <dynamic>['2026-12-01T09:55:00+05:30', 10.0, 9.0, 10.0, 10.0, 100],
      ];

      final bars = SmartApiMarketDataService.parseCandles(rows);

      expect(bars, hasLength(4));
      // Valid row keeps every OHLCV value; time is IST wall clock (09:15).
      expect(bars.first.time.hour, 9);
      expect(bars.first.time.minute, 15);
      expect(bars.first.open, 100.0);
      expect(bars.first.high, 105.0);
      expect(bars.first.low, 99.5);
      expect(bars.first.close, 104.0);
      expect(bars.first.volume, 1200);
      // Numeric strings are coerced.
      expect(bars[1].open, 101.5);
      expect(bars[1].volume, 900);
      // Epoch seconds are converted to IST wall clock (09:30 IST).
      final epochBar = bars.firstWhere((bar) => bar.close == 111.0);
      expect(epochBar.time.hour, 9);
      expect(epochBar.time.minute, 30);
      // Unparseable volume degrades to 0 instead of dropping the candle.
      final thinVolumeBar = bars.firstWhere((bar) => bar.close == 10.5);
      expect(thinVolumeBar.volume, 0);
      // Output is ascending regardless of input order.
      for (var index = 1; index < bars.length; index++) {
        expect(bars[index].time.isBefore(bars[index - 1].time), isFalse);
      }
    });

    test('returns no bars for null or empty payloads', () {
      expect(SmartApiMarketDataService.parseCandles(null), isEmpty);
      expect(SmartApiMarketDataService.parseCandles(<dynamic>[]), isEmpty);
    });
  });

  group('SmartApiMarketDataService without broker credentials', () {
    test('fetchLtpBatch returns an empty map and never hits the network',
        () async {
      final result = await SmartApiMarketDataService.fetchLtpBatch(
        config: TradingConfig(),
        instruments: <Map<String, String>>[
          <String, String>{'exchange': 'NSE', 'symbolToken': '2885'},
        ],
      );

      expect(result, isEmpty);
    });

    test('fetchCandles returns an empty list instead of throwing', () async {
      final candles = await SmartApiMarketDataService.fetchCandles(
        config: TradingConfig(),
        exchange: 'NSE',
        symbolToken: '2885',
        interval: 'FIVE_MINUTE',
        from: DateTime(2026, 11, 1),
        to: DateTime(2026, 11, 2),
      );

      expect(candles, isEmpty);
    });
  });

  group('SmartApiMarketDataService state getters', () {
    test('starts un-rate-limited and resets transport cache cleanly', () async {
      expect(SmartApiMarketDataService.isRateLimited, isFalse);
      expect(SmartApiMarketDataService.lastSuccessAt, isNull);

      await SmartApiMarketDataService.resetTransportCache();
      SmartApiMarketDataService.clearCache();

      expect(SmartApiMarketDataService.isRateLimited, isFalse);
    });
  });

  group('SmartStreamService.backoffSeconds', () {
    test('doubles per attempt and caps at 30 seconds', () {
      final delays = <int>[
        for (var attempt = 1; attempt <= 8; attempt++)
          SmartStreamService.backoffSeconds(attempt),
      ];

      expect(delays, <int>[1, 2, 4, 8, 16, 30, 30, 30]);
      expect(SmartStreamService.backoffSeconds(0), 1);
      expect(SmartStreamService.backoffSeconds(-3), 1);
      expect(SmartStreamService.backoffSeconds(100), 30);
    });
  });

  group('SmartStreamService.isTickStale', () {
    tearDown(() => SmartStreamService.lastTickAt = null);

    test('is never stale before the first tick arrives', () {
      SmartStreamService.lastTickAt = null;
      expect(SmartStreamService.isTickStale(5000), isFalse);
      expect(SmartStreamService.isTickStale(0), isFalse);
    });

    test('flags a previously ticking but now frozen feed', () {
      SmartStreamService.lastTickAt = DateTime.now();
      expect(SmartStreamService.isTickStale(5000), isFalse);

      SmartStreamService.lastTickAt = DateTime.now().subtract(
        const Duration(seconds: 10),
      );
      expect(SmartStreamService.isTickStale(5000), isTrue);
      expect(SmartStreamService.isTickStale(60000), isFalse);
    });
  });
}
