import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/http_freshness.dart' as freshness;
import '../utils/map_constants.dart';
import 'logging_service.dart';

/// One published catalogue file and how the app keeps it current.
class StationCatalogueConfig {
  /// The copy bundled with the build, so the catalogue works with no signal.
  /// Null for a file that is downloaded on first use instead.
  final String? assetPath;

  /// The published file, from the federation pipeline that generates it.
  final String sourceUrl;

  /// File name of the downloaded copy under the cache directory.
  final String cacheFileName;

  /// Directory under the app support directory for this source's files.
  final String cacheSubdirectory;

  /// Short tag that appears in every structured log line.
  final String sourceTag;

  /// How often the master URL is asked whether the file moved.
  final Duration checkInterval;

  /// Last-resort freshness when neither side sends a validator.
  final Duration maxAge;

  final Duration downloadTimeout;

  final Map<String, String> headers;

  /// Rejects a body before it replaces the working copy. A truncated download
  /// or an HTML error page must not empty the map.
  final bool Function(String body)? validate;

  const StationCatalogueConfig({
    required this.assetPath,
    required this.sourceUrl,
    required this.cacheFileName,
    required this.cacheSubdirectory,
    required this.sourceTag,
    this.checkInterval = MapConstants.stationCatalogueCheckInterval,
    this.maxAge = MapConstants.stationCatalogueMaxAge,
    this.downloadTimeout = const Duration(seconds: 30),
    this.headers = const {'User-Agent': 'TheParaglidingApp/1.0'},
    this.validate,
  });
}

/// Keeps one published catalogue file current, and serves it without a network.
///
/// The mechanics are shared by the Holfuy station file, the WU PWS manifest and
/// the WU PWS country files:
///
/// - [loadJson] returns the best local copy with no network at all: the
///   downloaded copy on disk wins, the bundled asset is the fallback;
/// - [ensureFresh] is the only network path: a conditional HEAD on the master
///   URL, and a download only when the validators say the file moved;
/// - writes are atomic, and the downloaded copy is validated before it
///   replaces anything;
/// - the ETag and Last-Modified validators live in [SharedPreferences], so a
///   check after a restart still answers 304.
///
/// Every failure is swallowed by [ensureFresh]: a pilot with no signal keeps
/// the copy already on disk, which is the whole point of shipping one.
class StationCatalogueStore {
  StationCatalogueStore({
    required this.config,
    http.Client? client,
    this.directoryOverrideForTest,
    this.bundledLoaderForTest,
  }) : _client = client ?? http.Client() {
    _etagKey = '${config.cacheFileName}_etag';
    _lastModifiedKey = '${config.cacheFileName}_last_modified';
    _downloadedAtKey = '${config.cacheFileName}_downloaded_at';
    _checkedAtKey = '${config.cacheFileName}_checked_at';
  }

  final StationCatalogueConfig config;
  http.Client _client;

  /// Directory the downloaded copy is written under. Tests point this at a
  /// throwaway directory so they never touch the real app documents.
  final String? directoryOverrideForTest;

  /// Loader for the bundled copy, so a test can serve a fixture instead of
  /// reaching into the asset bundle.
  final Future<String> Function()? bundledLoaderForTest;

  late final String _etagKey;
  late final String _lastModifiedKey;
  late final String _downloadedAtKey;
  late final String _checkedAtKey;

  @visibleForTesting
  set httpClientForTest(http.Client client) => _client = client;

  // --- reads -----------------------------------------------------------------

  /// The file as currently known. Never touches the network.
  ///
  /// A downloaded copy that fails [StationCatalogueConfig.validate] is treated
  /// as unreadable, so a half-written file cannot hide the bundled fallback.
  Future<String> loadJson() async {
    final local = await _localFileOrNull();
    if (local != null) {
      try {
        final text = await local.readAsString();
        if (_isValid(text)) return text;
        LoggingService.structured('STATION_CATALOGUE_LOCAL_REJECTED', {
          'source': config.sourceTag,
          'reason': 'cached copy did not validate',
        });
      } catch (error) {
        LoggingService.error(
          '${config.sourceTag} catalogue on disk was unreadable',
          error,
        );
      }
    }
    return _loadBundled();
  }

  Future<String> _loadBundled() async {
    final assetPath = config.assetPath;
    if (assetPath == null) {
      throw StateError(
        '${config.sourceTag} has no local copy and no bundled asset',
      );
    }
    final loader = bundledLoaderForTest;
    if (loader != null) return loader();
    return rootBundle.loadString(assetPath);
  }

  bool _isValid(String body) {
    if (body.trim().isEmpty) return false;
    final validate = config.validate;
    if (validate == null) return true;
    try {
      return validate(body);
    } catch (_) {
      return false;
    }
  }

  // --- refresh ---------------------------------------------------------------

  /// Ask whether a newer published file exists, and fetch it if so.
  ///
  /// Off the map path on purpose: the provider calls this at startup. Every
  /// failure is swallowed - the caller already has [loadJson]'s answer.
  Future<void> ensureFresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasLocal = await _localFileOrNull() != null;

      final checkedAt = prefs.getInt(_checkedAtKey) ?? 0;
      if (hasLocal &&
          checkedAt != 0 &&
          DateTime.now()
                  .difference(DateTime.fromMillisecondsSinceEpoch(checkedAt)) <
              config.checkInterval) {
        return;
      }

      final storedEtag = prefs.getString(_etagKey);
      final storedLastModified = prefs.getString(_lastModifiedKey);
      final headers = <String, String>{
        ...config.headers,
        'If-None-Match': ?storedEtag,
        'If-Modified-Since': ?storedLastModified,
      };

      final response = await _client
          .head(Uri.parse(config.sourceUrl), headers: headers)
          .timeout(config.downloadTimeout);

      if (response.statusCode == 304) {
        await prefs.setInt(
            _checkedAtKey, DateTime.now().millisecondsSinceEpoch);
        LoggingService.structured('STATION_CATALOGUE_CHECK', {
          'source': config.sourceTag,
          'update_available': false,
          'not_modified': true,
        });
        return;
      }

      if (response.statusCode != 200) {
        LoggingService.structured('STATION_CATALOGUE_CHECK_FAILED', {
          'source': config.sourceTag,
          'status': response.statusCode,
        });
        return;
      }

      // Stamped only on a definitive answer: a check that failed because the
      // pilot had no signal must not count as "checked", or the throttle turns
      // one failure into a week of silence.
      await prefs.setInt(
          _checkedAtKey, DateTime.now().millisecondsSinceEpoch);

      final downloadedAt = prefs.getInt(_downloadedAtKey) ?? 0;
      final ageInDays = downloadedAt == 0
          ? config.maxAge.inDays + 1
          : DateTime.now()
              .difference(DateTime.fromMillisecondsSinceEpoch(downloadedAt))
              .inDays;

      final newer = freshness.isRemoteNewer(
        storedEtag: storedEtag,
        storedLastModified: storedLastModified,
        remoteEtag: response.headers['etag'],
        remoteLastModified: response.headers['last-modified'],
        ageInDays: ageInDays,
        maxAgeInDays: config.maxAge.inDays,
      );

      LoggingService.structured('STATION_CATALOGUE_CHECK', {
        'source': config.sourceTag,
        'update_available': newer,
        'age_days': ageInDays,
      });

      // A missing local copy must be downloaded even when the validators claim
      // the remote is unchanged: there is nothing on disk to serve.
      if (!newer && hasLocal) return;

      await _download(
        prefs: prefs,
        etag: response.headers['etag'],
        lastModified: response.headers['last-modified'],
      );
    } catch (error, stackTrace) {
      LoggingService.error(
        '${config.sourceTag} catalogue refresh failed',
        error,
        stackTrace,
      );
    }
  }

  /// Fetch and validate the published file, then replace the local copy.
  ///
  /// Temp file plus rename, so a crash mid-write cannot leave a half-file that
  /// the next load would trust.
  Future<void> _download({
    required SharedPreferences prefs,
    String? etag,
    String? lastModified,
  }) async {
    final response = await _client
        .get(Uri.parse(config.sourceUrl), headers: config.headers)
        .timeout(config.downloadTimeout);

    if (response.statusCode != 200) {
      LoggingService.structured('STATION_CATALOGUE_DOWNLOAD_FAILED', {
        'source': config.sourceTag,
        'status': response.statusCode,
      });
      return;
    }

    if (!_isValid(response.body)) {
      LoggingService.structured('STATION_CATALOGUE_DOWNLOAD_REJECTED', {
        'source': config.sourceTag,
        'reason': 'downloaded file did not validate',
      });
      return;
    }

    final file = await _localFile();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(response.body, flush: true);
    await tmp.rename(file.path);

    // Only non-null validators are stored. Writing an empty string for a header
    // the server omitted would make every later check compare "" against a
    // real ETag and re-download for nothing.
    if (etag != null) await prefs.setString(_etagKey, etag);
    if (lastModified != null) {
      await prefs.setString(_lastModifiedKey, lastModified);
    }
    await prefs.setInt(
        _downloadedAtKey, DateTime.now().millisecondsSinceEpoch);

    LoggingService.structured('STATION_CATALOGUE_DOWNLOADED', {
      'source': config.sourceTag,
      'bytes': response.body.length,
      'had_etag': etag != null,
      'had_last_modified': lastModified != null,
    });
  }

  // --- test seams ------------------------------------------------------------

  /// The file the downloaded copy is written to. Used by the Holfuy facade's
  /// test seam.
  Future<File> localFileForTest() => _localFile();

  /// Forget the check throttle so the next [ensureFresh] really asks the
  /// master URL, without waiting a week.
  @visibleForTesting
  Future<void> forceCheckForTest() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_checkedAtKey);
  }

  /// Forget validators and the cached file. Used by the Holfuy facade's test
  /// seam.
  Future<void> clearForTest() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      _etagKey,
      _lastModifiedKey,
      _downloadedAtKey,
      _checkedAtKey,
    ]) {
      await prefs.remove(key);
    }
    final local = await _localFileOrNull();
    if (local != null) await local.delete();
  }

  // --- disk ------------------------------------------------------------------

  Future<File?> _localFileOrNull() async {
    try {
      final file = await _localFile();
      return await file.exists() ? file : null;
    } catch (error) {
      LoggingService.error(
        'Could not read the ${config.sourceTag} catalogue file',
        error,
      );
      return null;
    }
  }

  Future<File> _localFile() async {
    final root = directoryOverrideForTest ??
        (await getApplicationSupportDirectory()).path;
    final dir = Directory(path.join(root, config.cacheSubdirectory));
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(path.join(dir.path, config.cacheFileName));
  }
}
