import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:the_paragliding_app/data/models/station_reading.dart';
import 'package:the_paragliding_app/data/models/weather_station.dart';
import 'package:the_paragliding_app/data/models/weather_station_source.dart';
import 'package:the_paragliding_app/services/pws_catalogue_service.dart';
import 'package:the_paragliding_app/services/weather_providers/weather_station_provider.dart';
import 'package:the_paragliding_app/services/weather_providers/weather_station_provider_registry.dart';
import 'package:the_paragliding_app/services/weather_providers/weather_underground_pws_provider.dart';

/// Unit tests for the WU PWS provider as a catalogue-only source: registry
/// wiring and the on-tap page reading path. No network calls.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final catalogue = PwsCatalogueService.instance;

  setUp(() {
    catalogue.forceUnavailableForTest = true;
    catalogue.clearMemoryForTest();
  });
  tearDown(() {
    catalogue.forceUnavailableForTest = false;
    catalogue.clearMemoryForTest();
  });

  group('registry wiring', () {
    test('PWS source is registered', () {
      final provider = WeatherStationProviderRegistry.getProvider(
        WeatherStationSource.weatherUndergroundPws,
      );
      expect(provider, isA<WeatherUndergroundPwsProvider>());
      expect(provider.displayName, isNotEmpty);
      expect(provider.attributionUrl, contains('wunderground.com'));
      expect(provider.requiresApiKey, isFalse);
      expect(provider, isA<OnDemandStationReader>());
    });

    test('all sources resolve to a provider', () {
      for (final source in WeatherStationSource.values) {
        expect(
          () => WeatherStationProviderRegistry.getProvider(source),
          returnsNormally,
        );
      }
    });
  });

  group('on-tap page reading', () {
    const page = '''
<wind-widget-view data-pws-id="IBURGE35" data-status="connected"
  data-unit="m" data-wind-speed="6.4" data-wind-gust="6.8"
  data-wind-dir="45"></wind-widget-view>
<div data-obs-time-utc="Tue Dec 08 2026 22:34:18 GMT+0000 (Coordinated Universal Time)"></div>
''';

    WeatherStation station(String id) => WeatherStation(
          id: id,
          source: WeatherStationSource.weatherUndergroundPws,
          latitude: -31.85,
          longitude: 116.76,
        );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final provider = WeatherUndergroundPwsProvider.instance;
      provider.clearCacheForTest();
      await Future<void>.delayed(Duration.zero);
      provider.resetInMemoryCacheForTest();
      // Opt into catalogue mode for this group; the manifest is injected so no
      // file or network is needed.
      catalogue.forceUnavailableForTest = false;
      catalogue.setManifestForTest({'countries': <String, dynamic>{}});
    });

    tearDown(() => catalogue.setManifestForTest(null));

    test('the provider does not push progressive updates', () {
      expect(WeatherUndergroundPwsProvider.instance.pushesProgressively, isFalse);
    });

    test('shares one request between concurrent taps, then caches', () async {
      final provider = WeatherUndergroundPwsProvider.instance;
      var requests = 0;
      provider.httpClientForTest = MockClient((request) async {
        requests++;
        return http.Response(page, 200);
      });

      final results = await Future.wait([
        provider.requestReading('IBURGE35'),
        provider.requestReading('IBURGE35'),
      ]);

      expect(results.every((r) => r.status == StationReadingStatus.ok), isTrue);
      expect(results.first.wind?.speedKmh, 6.4);
      expect(requests, 1);

      await provider.requestReading('IBURGE35');
      expect(requests, 1, reason: 'still within the reading cache TTL');
    });

    test('fetchWeatherData never fetches pages, only cached readings', () async {
      final provider = WeatherUndergroundPwsProvider.instance;
      var requests = 0;
      provider.httpClientForTest = MockClient((request) async {
        requests++;
        return http.Response(page, 200);
      });

      final stations = [station('IBURGE35'), station('IOTHER')];
      expect(await provider.fetchWeatherData(stations), isEmpty);
      expect(requests, 0, reason: 'a cached-only pass must not scrape pages');

      await provider.requestReading('IBURGE35');
      expect(requests, 1);

      final data = await provider.fetchWeatherData(stations);
      expect(data.keys, contains('weatherUndergroundPws:IBURGE35'));
      expect(data.keys, isNot(contains('weatherUndergroundPws:IOTHER')));
      expect(requests, 1, reason: 'attaching cached readings costs no request');
    });

    test('an HTTP failure is unavailable, not an exception', () async {
      final provider = WeatherUndergroundPwsProvider.instance;
      provider.httpClientForTest =
          MockClient((request) async => http.Response('nope', 502));

      final reading = await provider.requestReading('IBURGE35');

      expect(reading.status, StationReadingStatus.unavailable);
      expect(reading.hasWind, isFalse);
    });

    test('the station page is the public dashboard page', () {
      expect(
        WeatherUndergroundPwsProvider.instance.stationPageUrl('IBURGE35'),
        'https://www.wunderground.com/dashboard/pws/IBURGE35',
      );
    });
  });
}
