import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'logging_service.dart';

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

/// Downloads and serves the published WU PWS catalogue.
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
/// Discovery is therefore offline and keyless. Live wind still needs a
/// reading source; that is [PwsPageReader]'s job.
class PwsCatalogueService {
  PwsCatalogueService._();

  static final PwsCatalogueService instance = PwsCatalogueService._();

  static const String _owner = 'https://raw.githubusercontent.com/'
      'Kevin-McIsaac/paragliding_site_federation/main/app/pws';
  static const String manifestUrl = '$_owner/manifest.json';
  static String countryUrl(String cc) => '$_owner/$cc.json';

  /// How often the manifest is re-checked. The catalogue is rebuilt on demand,
  /// not weekly, so this only bounds how stale the *file list* can be.
  static const Duration manifestTTL = Duration(days: 7);
  static const Duration requestTimeout = Duration(seconds: 30);

  http.Client _client = http.Client();

  @visibleForTesting
  set clientForTest(http.Client client) => _client = client;

  Directory? _dir;
  Map<String, dynamic>? _manifest;
  DateTime? _manifestAt;
  final Map<String, List<PwsCatalogueStation>> _stations = {};
  final Map<String, Future<void>> _countryLoads = {};

  /// True when a manifest is available, from disk or the network.
  ///
  /// Never throws: unit tests have no path_provider plugin, and a missing
  /// cache directory there must read as "catalogue unavailable", not as a
  /// failure of the provider that happened to ask.
  Future<bool> isAvailable() async {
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
    try {
      await _ensureManifest();
    } catch (_) {
      return const [];
    }
    final manifest = _manifest;
    if (manifest == null) return const [];

    final countries = (manifest['countries'] as Map?)?.cast<String, dynamic>() ??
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

  @visibleForTesting
  void clearMemoryForTest() {
    _manifest = null;
    _manifestAt = null;
    _stations.clear();
    _countryLoads.clear();
    _dir = null;
  }

  Future<void> _ensureManifest() async {
    if (_manifest != null) return;
    final file = await _manifestFile();
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          _manifest = decoded;
          _manifestAt = await file.lastModified();
        }
      } catch (error) {
        LoggingService.error('PWS catalogue: bad local manifest', error);
      }
    }
    final stale = _manifestAt == null ||
        DateTime.now().difference(_manifestAt!) > manifestTTL;
    if (!stale) return;

    final downloaded = await _getJson(manifestUrl);
    if (downloaded is Map<String, dynamic>) {
      _manifest = downloaded;
      _manifestAt = DateTime.now();
      await _writeAtomically(file, jsonEncode(downloaded));
      LoggingService.structured('PWS_CATALOGUE_MANIFEST', {
        'countries': (downloaded['countries'] as Map?)?.length ?? 0,
        'source': 'network',
      });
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
    final file = await _countryFile(cc);
    Map<String, dynamic>? payload;
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) payload = decoded;
      } catch (error) {
        LoggingService.error('PWS catalogue: bad local $cc file', error);
      }
    }
    if (payload == null) {
      final downloaded = await _getJson(countryUrl(cc));
      if (downloaded is Map<String, dynamic>) {
        payload = downloaded;
        await _writeAtomically(file, jsonEncode(downloaded));
      }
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

  Future<Object?> _getJson(String url) async {
    try {
      final response = await _client.get(Uri.parse(url)).timeout(requestTimeout);
      if (response.statusCode != 200) {
        LoggingService.structured('PWS_CATALOGUE_HTTP_ERROR', {
          'url': url,
          'status': response.statusCode,
        });
        return null;
      }
      return jsonDecode(response.body);
    } catch (error) {
      LoggingService.error('PWS catalogue: download failed $url', error);
      return null;
    }
  }

  Future<void> _writeAtomically(File file, String body) async {
    try {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(body, flush: true);
      await temp.rename(file.path);
    } catch (error) {
      LoggingService.error('PWS catalogue: cache write failed', error);
    }
  }

  Future<File> _manifestFile() async =>
      File(p.join((await _cacheDir()).path, 'manifest.json'));

  Future<File> _countryFile(String cc) async =>
      File(p.join((await _cacheDir()).path, '$cc.json'));

  Future<Directory> _cacheDir() async {
    final existing = _dir;
    if (existing != null) return existing;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'pws_catalogue', 'v1'));
    if (!await dir.exists()) await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }
}
