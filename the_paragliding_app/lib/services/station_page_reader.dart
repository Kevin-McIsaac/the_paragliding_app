import 'dart:async';

import 'package:http/http.dart' as http;

import '../data/models/station_reading.dart';
import '../data/models/wind_data.dart';
import 'logging_service.dart';

/// One catalogue-only HTML station source's page contract.
///
/// A source supplies what differs: the page a pilot may open, the URL the
/// parser actually fetches, how to turn the HTML into a [StationReading], and
/// how often it allows requests. Everything about fetching, single-flight,
/// serialization, pacing and caching is [StationPageReader]'s job and is
/// identical for every source.
class StationPageConfig {
  /// The human-facing station page, opened by the "View More..." action.
  final String Function(String stationId) pageUrl;

  /// The endpoint the reading is parsed from. It differs from [pageUrl] when a
  /// source's display page is not the page that server-renders the reading.
  final String Function(String stationId) parseUrl;

  /// Turn one page body into a reading, an offline state, or a failure.
  final StationReading Function(String html) parse;

  /// Minimum spacing between requests to this source.
  final Duration minInterval;

  /// How long a successful reading stays usable without a new request.
  final Duration cacheTtl;

  /// Short tag that appears in every structured log line.
  final String sourceTag;

  /// Headers sent with the page request.
  final Map<String, String> headers;

  const StationPageConfig({
    required this.pageUrl,
    required this.parseUrl,
    required this.parse,
    required this.minInterval,
    required this.cacheTtl,
    required this.sourceTag,
    this.headers = const {
      'Accept': 'text/html',
      'User-Agent': 'TheParaglidingApp/1.0',
    },
  });
}

/// Reads one station's current wind from its public HTML page, on demand.
///
/// Catalogue-only sources publish no reading API the app may call. The shared
/// behaviour that keeps that polite - and that both Holfuy and Weather
/// Underground PWS need identically - lives here:
///
/// - [requestReading] is single-flight per station, so a double tap is one
///   request;
/// - different stations are serialized behind one queue, so pacing holds
///   across stations and not just within one;
/// - a successful reading is cached for [StationPageConfig.cacheTtl];
/// - a failed or offline read is not cached, so tapping again retries.
class StationPageReader {
  StationPageReader({required this.config, http.Client? client})
      : _client = client ?? http.Client();

  static const Duration requestTimeout = Duration(seconds: 20);

  final StationPageConfig config;
  http.Client _client;

  /// Readings fetched this session, by station id, and when.
  final Map<String, WindData> _readings = {};
  final Map<String, DateTime> _readingFetchedAt = {};

  /// One in-flight request per station.
  final Map<String, Future<StationReading>> _pending = {};

  /// The serialization point: requests chain here so pacing holds across
  /// stations, not just within one.
  Future<void>? _queue;
  DateTime _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Swap in a client with canned responses. Used by tests and by the
  /// providers that forward their own test seam, so it cannot be
  /// `@visibleForTesting` without warning on that forwarding.
  set httpClientForTest(http.Client client) => _client = client;

  /// The page opened by the dialog's "View More..." action.
  String pageUrl(String stationId) => config.pageUrl(stationId);

  /// The cached reading for [stationId], or null when missing or past its TTL.
  WindData? cachedReading(String stationId) {
    final wind = _readings[stationId];
    final at = _readingFetchedAt[stationId];
    if (wind == null || at == null) return null;
    if (DateTime.now().difference(at) > config.cacheTtl) return null;
    return wind;
  }

  /// Fetch one station's current reading, on demand.
  Future<StationReading> requestReading(String stationId) {
    final cached = cachedReading(stationId);
    if (cached != null) return Future.value(StationReading.ok(cached));

    final pending = _pending[stationId];
    if (pending != null) return pending;

    final future = _enqueue(stationId);
    _pending[stationId] = future;
    unawaited(future.whenComplete(() {
      if (identical(_pending[stationId], future)) _pending.remove(stationId);
    }));
    return future;
  }

  Future<StationReading> _enqueue(String stationId) {
    final previous = _queue ?? Future<void>.value();
    final task = previous.catchError((_) {}).then((_) async {
      // Re-check inside the queue: another tap may have filled the cache while
      // this one waited its turn.
      final cached = cachedReading(stationId);
      if (cached != null) return StationReading.ok(cached);
      await _throttle();
      return _fetch(stationId);
    });
    _queue = task.then((_) {}, onError: (_) {});
    return task;
  }

  Future<StationReading> _fetch(String stationId) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _client.get(
        Uri.parse(config.parseUrl(stationId)),
        headers: config.headers,
      ).timeout(requestTimeout);

      if (response.statusCode != 200) {
        LoggingService.structured('STATION_PAGE_HTTP_ERROR', {
          'source': config.sourceTag,
          'station_id': stationId,
          'status_code': response.statusCode,
        });
        return const StationReading.unavailable();
      }

      final reading = config.parse(response.body);
      final wind = reading.wind;

      if (wind != null) {
        _readings[stationId] = wind;
        _readingFetchedAt[stationId] = DateTime.now();
        LoggingService.structured('STATION_PAGE_READING_OK', {
          'source': config.sourceTag,
          'station_id': stationId,
          'speed_kmh': wind.speedKmh,
          'direction_deg': wind.directionDegrees,
          'duration_ms': stopwatch.elapsedMilliseconds,
        });
      } else {
        // Deliberately not cached: a station that is flat today may be back
        // tomorrow, and tapping again is how a pilot finds out. Only a real
        // reading is worth remembering.
        final tag = reading.status == StationReadingStatus.offline
            ? 'STATION_PAGE_READING_OFFLINE'
            : reading.status == StationReadingStatus.noData
                ? 'STATION_PAGE_READING_NO_DATA'
                : 'STATION_PAGE_READING_UNAVAILABLE';
        LoggingService.structured(
          tag,
          {
            'source': config.sourceTag,
            'station_id': stationId,
            'reason': reading.offlineReason,
            'last_update': reading.lastUpdate,
            'duration_ms': stopwatch.elapsedMilliseconds,
          },
        );
      }

      return reading;
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to read ${config.sourceTag} station $stationId',
        error,
        stackTrace,
      );
      return const StationReading.unavailable();
    }
  }

  Future<void> _throttle() async {
    final elapsed = DateTime.now().difference(_lastRequestAt);
    if (elapsed < config.minInterval) {
      await Future.delayed(config.minInterval - elapsed);
    }
    _lastRequestAt = DateTime.now();
  }

  /// Drop readings, keep nothing else - a user refresh re-fetches on tap.
  void clear() {
    final dropped = _readings.length;
    _readings.clear();
    _readingFetchedAt.clear();
    LoggingService.structured('STATION_PAGE_READINGS_CLEARED', {
      'source': config.sourceTag,
      'readings': dropped,
    });
  }

  /// Reset all session state. Used by providers' test seams.
  void clearForTest() {
    _readings.clear();
    _readingFetchedAt.clear();
    _pending.clear();
    _queue = null;
    _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// Cache counters for a provider's debug stats.
  Map<String, dynamic> get cacheStats => {
        'readings_cached': _readings.length,
        'requests_in_flight': _pending.length,
      };
}
