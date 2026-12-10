import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:the_paragliding_app/data/models/station_reading.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/services/station_page_reader.dart';

/// Unit tests for the shared catalogue-only page reader: single-flight, pacing,
/// cache TTL and the offline contract. No network - the client is injected.
void main() {
  WindData wind() => WindData(
        speedKmh: 19,
        gustsKmh: 25,
        directionDegrees: 275,
        timestamp: DateTime.utc(2026, 9, 12, 12),
      );

  StationPageConfig config({
    Duration minInterval = Duration.zero,
    Duration cacheTtl = const Duration(minutes: 5),
    StationReading Function(String html)? parse,
    Map<String, String>? headers,
  }) =>
      StationPageConfig(
        sourceTag: 'TEST',
        pageUrl: (id) => 'https://example.test/page/$id',
        parseUrl: (id) => 'https://example.test/read/$id',
        parse: parse ?? (_) => StationReading.ok(wind()),
        minInterval: minInterval,
        cacheTtl: cacheTtl,
        headers: headers ?? const {'Accept': 'text/html'},
      );

  test('returns the page URL for the dialog', () {
    final reader = StationPageReader(config: config());

    expect(reader.pageUrl('142'), 'https://example.test/page/142');
  });

  test('shares one request between concurrent taps, then caches', () async {
    var requests = 0;
    Uri? seen;
    final reader = StationPageReader(
      config: config(headers: const {'X-Test': 'yes'}),
      client: MockClient((request) async {
        requests++;
        seen = request.url;
        return http.Response('<html>ok</html>', 200);
      }),
    );

    final results = await Future.wait([
      reader.requestReading('142'),
      reader.requestReading('142'),
    ]);

    expect(results.every((r) => r.status == StationReadingStatus.ok), isTrue);
    expect(results.first.wind!.speedKmh, 19);
    expect(requests, 1);
    expect(seen!.path, '/read/142');

    await reader.requestReading('142');
    expect(requests, 1, reason: 'the second read is answered from the cache');
    expect(reader.cachedReading('142')!.directionDegrees, 275);
  });

  test('paces different stations at least the configured interval apart',
      () async {
    var requests = 0;
    final reader = StationPageReader(
      config: config(minInterval: const Duration(milliseconds: 200)),
      client: MockClient((request) async {
        requests++;
        return http.Response('<html>ok</html>', 200);
      }),
    );

    final stopwatch = Stopwatch()..start();
    await reader.requestReading('142');
    await reader.requestReading('351');
    stopwatch.stop();

    expect(requests, 2);
    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(180));
  });

  test('re-fetches once a cached reading is past its TTL', () async {
    var requests = 0;
    final reader = StationPageReader(
      // A negative TTL makes every cached reading look stale.
      config: config(cacheTtl: const Duration(milliseconds: -1)),
      client: MockClient((request) async {
        requests++;
        return http.Response('<html>ok</html>', 200);
      }),
    );

    await reader.requestReading('142');
    await reader.requestReading('142');

    expect(requests, 2);
  });

  test('an offline station keeps its own reason and is never cached', () async {
    var requests = 0;
    final reader = StationPageReader(
      config: config(
        parse: (_) => const StationReading.offline(
          reason: 'Battery is empty! Waiting for Sun...',
          lastUpdate: '2026-Sep-10 13:55:53 AEST',
        ),
      ),
      client: MockClient((request) async {
        requests++;
        return http.Response('<html>flat</html>', 200);
      }),
    );

    final reading = await reader.requestReading('156');

    expect(reading.status, StationReadingStatus.offline);
    expect(reading.hasWind, isFalse);
    expect(reading.offlineReason, contains('Battery is empty!'));
    expect(reading.lastUpdate, '2026-Sep-10 13:55:53 AEST');

    await reader.requestReading('156');
    expect(requests, 2, reason: 'an offline result is not worth remembering');
  });

  test('an HTTP failure is unavailable, not an exception', () async {
    final reader = StationPageReader(
      config: config(),
      client: MockClient((request) async => http.Response('bad gateway', 502)),
    );

    final reading = await reader.requestReading('142');

    expect(reading.status, StationReadingStatus.unavailable);
    expect(reading.hasWind, isFalse);
  });

  test('clear drops cached readings', () async {
    var requests = 0;
    final reader = StationPageReader(
      config: config(),
      client: MockClient((request) async {
        requests++;
        return http.Response('<html>ok</html>', 200);
      }),
    );

    await reader.requestReading('142');
    expect(reader.cachedReading('142'), isNotNull);

    reader.clear();
    expect(reader.cachedReading('142'), isNull);

    await reader.requestReading('142');
    expect(requests, 2);
  });
}
