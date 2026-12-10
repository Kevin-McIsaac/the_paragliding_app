import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../utils/map_constants.dart';
import 'logging_service.dart';
import 'station_catalogue_store.dart';

/// One WU PWS station from the published catalogue.
class PwsCatalogueStation {
  final String id;
  final double latitude;
  final double longitude;
  final int? qc;
  final String? url;

  const PwsCatalogueStation({
    required this.id,
    required this.latitude,
    required this.longitude,
    this.qc,
    this.url,
  });
}

/// Serves the published WU PWS catalogue.
///
/// The federation repo builds one file per country:
///
///   app/pws/manifest.json
///   app/pws/`<cc>`.json
///
/// A country file holds every station within
/// [MapConstants.wuCatalogueRadiusKm] of a launch in that country, plus the
/// distance and tier for each site. The map only needs the station positions,
/// so this service keeps the stations and ignores the site links.
///
/// [StationCatalogueStore] owns the file mechanics for both the manifest and
/// every country file: the bundled copy for Australia, a conditional download
/// for other countries, validators in preferences, and atomic writes. The
/// manifest stays here because it drives bbox selection.
class PwsCatalogueService {
  PwsCatalogueService._();

  static final PwsCatalogueService instance = PwsCatalogueService._();

  static const String _owner = 'https://raw.githubusercontent.com/'
      'Kevin-McIsaac/paragliding_site_federation/main/app/pws';
  static const String manifestUrl = '$_owner/manifest.json';
  static String countryUrl(String cc) => '$_owner/$cc.json';

  static const String manifestAsset = 'assets/data/pws/manifest.json';
  static String countryAsset(String cc) => 'assets/data/pws/$cc.json';

  /// How often the manifest is re-checked. The catalogue is rebuilt on demand,
  /// not weekly, so this only bounds how stale the *file list* can be.
  static const Duration manifestTTL = Duration(days: 7);
  static const Duration requestTimeout = Duration(seconds: 30);

  http.Client? _client;
  http.Client get _http => _client ??= http.Client();

  @visibleForTesting
  set clientForTest(http.Client client) => _client = client;

  /// Test seam: the legacy point-based discovery tests need the catalogue path
  /// out of the way. Production never sets this.
  @visibleForTesting
  bool forceUnavailableForTest = false;

  Map<String, dynamic>? _manifest;
  final Map<String, List<PwsCatalogueStation>> _stations = {};
  final Map<String, Future<void>> _countryLoads = {};

  /// True when a manifest is available, from disk or the bundled asset.
  ///
  /// Never throws: unit tests have no path_provider plugin, and a missing
  /// cache directory there must read as "catalogue unavailable", not as a
  /// failure of the provider that happened to ask.
  Future<bool> isAvailable() async {
    if (forceUnavailableForTest) return false;
    try {
      await _ensureManifest();
    } catch (_) {
      return false;
    }
    return _manifest != null;
  }

  /// Catalogue stations inside [bounds]. Never throws: a failed download
  /// degrades to an empty list.
  Future<List<PwsCatalogueStation>> stationsInBounds(
      LatLngBounds bounds) async {
    if (forceUnavailableForTest) return const [];
    try {
      await _ensureManifest();
    } catch (_) {
      return const [];
    }
    final manifest = _manifest;
    if (manifest == null) return const [];

    final countries =
        (manifest['countries'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
    final wanted = <String>[];
    for (final entry in countries.entries) {
      final value = entry.value;
      final bbox = value is Map ? value['bbox'] : null;
      // A country with no bbox is treated as global: the manifest published
      // before the bbox change still works, just without the pre-filter.
      if (bbox is Map && !_intersects(bounds, bbox)) continue;
      wanted.add(entry.key);
    }
    for (final cc in wanted) {
      await _ensureCountry(cc);
    }

    final result = <PwsCatalogueStation>[];
    for (final cc in wanted) {
      for (final station in _stations[cc] ?? const <PwsCatalogueStation>[]) {
        if (bounds.contains(LatLng(station.latitude, station.longitude))) {
          result.add(station);
        }
      }
    }
    LoggingService.structured('PWS_CATALOGUE_LOOKUP', {
      'countries': wanted,
      'stations_in_bounds': result.length,
    });
    return result;
  }

  /// Total stations currently held in memory (for cache stats).
  int get loadedStationCount =>
      _stations.values.fold(0, (sum, list) => sum + list.length);

  /// Refresh the manifest and the bundled country file off the map path.
  ///
  /// The provider calls this once at startup. Every failure is swallowed: the
  /// bundled asset is the fallback for a pilot with no signal.
  Future<void> warmCache() async {
    try {
      await _manifestStore().ensureFresh();
    } catch (error) {
      LoggingService.error('PWS catalogue manifest refresh failed', error);
    }
    try {
      await _countryStore('au').ensureFresh();
    } catch (error) {
      LoggingService.error('PWS catalogue country refresh failed', error);
    }
    _manifest = null;
    _stations.clear();
  }

  /// Drop the in-memory copies; the files on disk are untouched.
  void clearMemory() {
    _manifest = null;
    _stations.clear();
    _countryLoads.clear();
  }

  @visibleForTesting
  void clearMemoryForTest() => clearMemory();

  /// Test seam: make the catalogue look available without a file or network.
  @visibleForTesting
  void setManifestForTest(Map<String, dynamic>? manifest) {
    _manifest = manifest;
  }

  StationCatalogueStore _manifestStore() => StationCatalogueStore(
        config: const StationCatalogueConfig(
          assetPath: manifestAsset,
          sourceUrl: manifestUrl,
          cacheFileName: 'manifest.json',
          cacheSubdirectory: 'pws_catalogue/v1',
          sourceTag: 'PWS_MANIFEST',
          checkInterval: manifestTTL,
          maxAge: MapConstants.stationCatalogueMaxAge,
          downloadTimeout: requestTimeout,
          validate: _isJsonObject,
        ),
        client: _http,
      );

  StationCatalogueStore _countryStore(String cc) => StationCatalogueStore(
        config: StationCatalogueConfig(
          // Only the home country is bundled; the rest download on first use
          // and are cached from then on.
          assetPath: cc == 'au' ? countryAsset(cc) : null,
          sourceUrl: countryUrl(cc),
          cacheFileName: '$cc.json',
          cacheSubdirectory: 'pws_catalogue/v1',
          sourceTag: 'PWS_COUNTRY_${cc.toUpperCase()}',
          checkInterval: MapConstants.stationCatalogueCheckInterval,
          maxAge: MapConstants.stationCatalogueMaxAge,
          downloadTimeout: requestTimeout,
          validate: _isJsonObject,
        ),
        client: _http,
      );

  Future<void> _ensureManifest() async {
    if (_manifest != null) return;
    try {
      final text = await _manifestStore().loadJson();
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        _manifest = decoded;
        LoggingService.structured('PWS_CATALOGUE_MANIFEST', {
          'countries': (decoded['countries'] as Map?)?.length ?? 0,
          'source': 'local',
        });
      }
    } catch (error) {
      LoggingService.error('PWS catalogue: manifest unavailable', error);
    }
  }

  Future<void> _ensureCountry(String cc) async {
    if (_stations.containsKey(cc)) return;
    final inFlight = _countryLoads[cc];
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final load = _loadCountry(cc);
    _countryLoads[cc] = load;
    try {
      await load;
    } finally {
      _countryLoads.remove(cc);
    }
  }

  Future<void> _loadCountry(String cc) async {
    final store = _countryStore(cc);
    // A bundled country file needs no network on the map path; the startup
    // warm-up refreshes it. A download-only country is fetched here on first
    // use, then served from its cached copy.
    if (store.config.assetPath == null) {
      try {
        await store.ensureFresh();
      } catch (error) {
        LoggingService.error('PWS catalogue: $cc download failed', error);
      }
    }

    Map<String, dynamic>? payload;
    try {
      final text = await store.loadJson();
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } catch (error) {
      LoggingService.error('PWS catalogue: $cc file unavailable', error);
    }

    if (payload == null) {
      _stations[cc] = const [];
      return;
    }
    final stations = parseStations(payload);
    _stations[cc] = stations;
    LoggingService.structured('PWS_CATALOGUE_COUNTRY_LOADED', {
      'country': cc,
      'stations': stations.length,
    });
  }

  static bool _isJsonObject(String body) {
    try {
      return jsonDecode(body) is Map<String, dynamic>;
    } catch (_) {
      return false;
    }
  }

  /// The `stations` map of a country file, as station objects.
  @visibleForTesting
  static List<PwsCatalogueStation> parseStations(Map<String, dynamic> payload) {
    final raw = payload['stations'];
    if (raw is! Map) return const [];
    final result = <PwsCatalogueStation>[];
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      final latRaw = value['lat'];
      final lonRaw = value['lon'];
      final lat = latRaw is num ? latRaw.toDouble() : null;
      final lon = lonRaw is num ? lonRaw.toDouble() : null;
      if (lat == null || lon == null) continue;
      result.add(PwsCatalogueStation(
        id: entry.key.toString(),
        latitude: lat,
        longitude: lon,
        qc: (value['qc'] as num?)?.toInt(),
        url: value['url'] as String?,
      ));
    }
    return result;
  }

  @visibleForTesting
  static bool intersectsForTest(LatLngBounds bounds, Map bbox) =>
      _intersects(bounds, bbox);

  static bool _intersects(LatLngBounds bounds, Map bbox) {
    final minLat = (bbox['min_lat'] as num?)?.toDouble();
    final maxLat = (bbox['max_lat'] as num?)?.toDouble();
    final minLon = (bbox['min_lon'] as num?)?.toDouble();
    final maxLon = (bbox['max_lon'] as num?)?.toDouble();
    if (minLat == null || maxLat == null || minLon == null || maxLon == null) {
      return true;
    }
    return bounds.south <= maxLat &&
        bounds.north >= minLat &&
        bounds.west <= maxLon &&
        bounds.east >= minLon;
  }
}
