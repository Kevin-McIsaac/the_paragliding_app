import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../data/models/station_reading.dart';
import '../../data/models/weather_station.dart';
import '../../data/models/weather_station_source.dart';
import '../../data/models/wind_data.dart';
import '../../utils/map_constants.dart';
import '../logging_service.dart';
import '../pws_catalogue_service.dart';
import '../station_page_reader.dart';
import 'pws_page_reader.dart';
import 'weather_station_provider.dart';

/// Weather Underground personal weather stations (PWS), as a map layer.
///
/// WU publishes no discovery API the app may use keylessly, so positions come
/// from the federation's published catalogue
/// (`app/pws/<country>.json`, see [PwsCatalogueService]). The catalogue is
/// bundled for the home country and downloaded on demand elsewhere.
///
/// Readings are the catalogue-only pattern shared with Holfuy:
///
/// - [fetchStations] is free: catalogue rows in bounds, no network;
/// - [fetchWeatherData] is cached-only: it never fans out over the viewport;
/// - [requestReading] is the live path, and it runs only when a pilot taps one
///   station. [StationPageReader] makes that single-flight, serialized,
///   paced and cached.
///
/// The station's own public dashboard page is both the parse source and the
/// page "View page" opens.
class WeatherUndergroundPwsProvider
    implements WeatherStationProvider, OnDemandStationReader {
  static final WeatherUndergroundPwsProvider instance =
      WeatherUndergroundPwsProvider._();
  WeatherUndergroundPwsProvider._();

  /// The published per-country catalogue (positions and identity).
  final PwsCatalogueService _catalogue = PwsCatalogueService.instance;

  /// Keyless live readings from each station's public page, on tap only.
  final StationPageReader _pageReader = StationPageReader(
    config: StationPageConfig(
      sourceTag: 'WU_PWS',
      pageUrl: PwsPageReader.pageUrl,
      parseUrl: PwsPageReader.pageUrl,
      parse: (html) {
        final wind = PwsPageReader.parsePage(html);
        return wind == null
            ? const StationReading.unavailable()
            : StationReading.ok(wind);
      },
      minInterval: MapConstants.wuPwsPageMinRequestInterval,
      cacheTtl: MapConstants.wuMeasurementsCacheTTL,
    ),
  );

  /// Resolved once per process: the mode must not change mid-session, and a
  /// known answer returns without touching the plugin-backed cache directory
  /// again (tests have no path_provider).
  bool? _catalogueMode;

  Future<bool> _catalogueAvailable() {
    final known = _catalogueMode;
    if (known != null) return Future.value(known);
    return _catalogue.isAvailable().then((value) {
      _catalogueMode = value;
      return value;
    });
  }

  @override
  WeatherStationSource get source => WeatherStationSource.weatherUndergroundPws;

  /// Positions come from the catalogue immediately. Wind arrives only when a
  /// pilot taps a station, so there is no background pass to push.
  @override
  bool get pushesProgressively => false;

  @override
  String get displayName => 'WU PWS';

  @override
  String get description => 'Weather Underground personal stations (global)';

  @override
  String get attributionName => 'Weather Underground';

  @override
  String get attributionUrl => 'https://www.wunderground.com/';

  @override
  Duration get cacheTTL => MapConstants.wuMeasurementsCacheTTL;

  @override
  bool get requiresApiKey => false;

  @override
  Future<bool> isConfigured() => _catalogueAvailable();

  /// Refresh the catalogue at startup: a conditional check on the manifest and
  /// the bundled country file, off the map path.
  @override
  Future<void> warmCache() => _catalogue.warmCache();

  /// Stations in [bounds] from the local catalogue, with cached readings
  /// attached. No network: an empty answer means the catalogue is unavailable
  /// or has no stations here.
  @override
  Future<List<WeatherStation>> fetchStations(
    LatLngBounds bounds, {
    Function()? onApiCallStart,
    void Function(List<WeatherStation> stations, {bool passComplete})?
        onStationsUpdated,
    LatLng? focusPoint,
    void Function(String message)? onError,
  }) async {
    if (!await _catalogueAvailable()) return const [];

    final stations = await _catalogue.stationsInBounds(bounds);
    LoggingService.structured('WU_PWS_CATALOGUE_FETCH', {
      'stations_in_bounds': stations.length,
    });
    return [
      for (final station in stations)
        WeatherStation(
          id: station.id,
          source: source,
          name: station.id,
          latitude: station.latitude,
          longitude: station.longitude,
          observationType: station.qc == 1 ? 'WU PWS (QC passed)' : 'WU PWS',
          dataUrl: station.url ?? PwsPageReader.pageUrl(station.id),
          windData: _pageReader.cachedReading(station.id),
        ),
    ];
  }

  /// Cached readings only.
  ///
  /// The service calls this with every station of this source after each
  /// viewport fetch; a pan must never scrape the public pages. Live wind
  /// arrives through [requestReading] on tap.
  @override
  Future<Map<String, WindData>> fetchWeatherData(
    List<WeatherStation> stations,
  ) async {
    if (stations.isEmpty) return {};

    final result = <String, WindData>{};
    for (final station in stations) {
      final wind = station.windData ?? _pageReader.cachedReading(station.id);
      if (wind != null) result[station.key] = wind;
    }

    LoggingService.structured('WU_PWS_CACHED_WEATHER_EXTRACTED', {
      'total_stations': stations.length,
      'stations_with_data': result.length,
    });
    return result;
  }

  /// Fetch one station's current wind, on demand.
  @override
  Future<StationReading> requestReading(String stationId) =>
      _pageReader.requestReading(stationId);

  /// The public dashboard page for [stationId], for "View page".
  @override
  String stationPageUrl(String stationId) => _pageReader.pageUrl(stationId);

  @override
  void clearCache() {
    _pageReader.clear();
  }

  @override
  Map<String, dynamic> getCacheStats() => {
        'catalogue_stations': _catalogue.loadedStationCount,
        ..._pageReader.cacheStats,
      };

  // --- test seams -----------------------------------------------------------

  /// Swap in a client with canned page responses.
  @visibleForTesting
  set httpClientForTest(http.Client client) {
    _pageReader.httpClientForTest = client;
  }

  /// Full reset of the provider's session state.
  @visibleForTesting
  void clearCacheForTest() {
    _pageReader.clearForTest();
    _catalogue.clearMemory();
    _catalogueMode = null;
  }

  /// Drop the catalogue's in-memory copy, keeping the on-disk file.
  @visibleForTesting
  void resetInMemoryCacheForTest() {
    _catalogue.clearMemory();
    _catalogueMode = null;
  }
}
