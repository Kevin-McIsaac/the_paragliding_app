import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/models/holfuy_station_catalogue.dart';
import '../utils/map_constants.dart';
import 'logging_service.dart';
import 'station_catalogue_store.dart';

/// Where the published Holfuy station file lives and how often it is checked.
class HolfuyStationsConfig {
  /// The copy bundled with the build, so Holfuy pins exist with no signal.
  static const String assetPath = 'assets/data/holfuy_stations.json';

  /// The published file, from the federation pipeline that generates it.
  ///
  /// `main` rather than a release asset, like the site catalogue: that branch
  /// only moves when a human merges the pipeline's PR, so what the app follows
  /// is a catalogue someone reviewed, and rolling back a bad one is a revert.
  static const String catalogUrl =
      'https://raw.githubusercontent.com/Kevin-McIsaac/'
      'paragliding_site_federation/main/app/holfuy_stations.json';

  static const Duration downloadTimeout = Duration(seconds: 30);
}

/// Keeps the app's copy of the Holfuy station catalogue current.
///
/// Positions only. This is a thin typed facade over [StationCatalogueStore],
/// which owns the shared mechanics (bundled fallback, conditional HEAD, atomic
/// write, validators in preferences). Nothing here talks to Holfuy - readings
/// are the provider's on-demand business.
class HolfuyStationsDownloadService {
  static final HolfuyStationsDownloadService instance =
      HolfuyStationsDownloadService._();
  HolfuyStationsDownloadService._();

  http.Client? _httpClient;

  @visibleForTesting
  set httpClientForTest(http.Client client) => _httpClient = client;

  /// Directory the downloaded copy is written under. Tests point this at a
  /// throwaway directory so they never touch the real app documents.
  ///
  /// Setting a new value drops the parsed-catalogue memo: the next read must
  /// come from the new location, not from the previous test's file.
  @visibleForTesting
  String? get directoryOverrideForTest => _directoryOverrideForTest;
  @visibleForTesting
  set directoryOverrideForTest(String? value) {
    _directoryOverrideForTest = value;
    _catalogueCache = null;
  }

  String? _directoryOverrideForTest;

  /// Loader for the bundled copy, so a test can serve a fixture instead of
  /// reaching into the asset bundle.
  @visibleForTesting
  Future<String> Function()? get bundledLoaderForTest => _bundledLoaderForTest;
  @visibleForTesting
  set bundledLoaderForTest(Future<String> Function()? value) {
    _bundledLoaderForTest = value;
    _catalogueCache = null;
  }

  Future<String> Function()? _bundledLoaderForTest;

  /// Parsing the 271 KB catalogue on every viewport fetch was pure repeated
  /// work: positions change only when the file is refreshed. Memoised until
  /// [ensureFresh] replaces the file (or a test changes the source).
  HolfuyStationCatalogue? _catalogueCache;

  StationCatalogueStore _store() => StationCatalogueStore(
        config: StationCatalogueConfig(
          assetPath: HolfuyStationsConfig.assetPath,
          sourceUrl: HolfuyStationsConfig.catalogUrl,
          cacheFileName: 'holfuy_stations.json',
          cacheSubdirectory: 'holfuy',
          sourceTag: 'HOLFUY_STATIONS',
          checkInterval: MapConstants.holfuyStationFileCheckInterval,
          maxAge: MapConstants.holfuyStationFileMaxAge,
          downloadTimeout: HolfuyStationsConfig.downloadTimeout,
          validate: (body) {
            final catalogue = HolfuyStationCatalogue.parse(body);
            return catalogue.stations.isNotEmpty;
          },
        ),
        client: _httpClient,
        directoryOverrideForTest: _directoryOverrideForTest,
        bundledLoaderForTest: _bundledLoaderForTest,
      );

  // --- reads -----------------------------------------------------------------

  /// The catalogue as currently known. Never touches the network.
  Future<HolfuyStationCatalogue> loadCatalogue() async {
    final cached = _catalogueCache;
    if (cached != null) return cached;
    final catalogue = HolfuyStationCatalogue.parse(await loadJson());
    _catalogueCache = catalogue;
    return catalogue;
  }

  /// The published file's text: the downloaded copy if one is on disk, else the
  /// bundled asset.
  Future<String> loadJson() async {
    final json = await _store().loadJson();
    LoggingService.structured('HOLFUY_STATIONS_LOADED', {
      'bytes': json.length,
    });
    return json;
  }

  // --- refresh ---------------------------------------------------------------

  /// Ask whether a newer published file exists, and fetch it if so.
  Future<void> ensureFresh() async {
    await _store().ensureFresh();
    // A successful refresh may have replaced the file on disk.
    _catalogueCache = null;
  }

  // --- test seams ------------------------------------------------------------

  @visibleForTesting
  Future<File> localFileForTest() => _store().localFileForTest();

  @visibleForTesting
  Future<void> clearForTest() => _store().clearForTest();
}
