import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:http/http.dart' as http;

import '../../data/models/wind_data.dart';
import '../../utils/map_constants.dart';
import '../logging_service.dart';

/// Reads current wind for a WU PWS station from its public dashboard page.
///
/// The page is keyless and server-renders the reading as data attributes on a
/// `<wind-widget-view>` element:
///
///   data-status="connected" data-unit="m"
///   data-wind-speed="6.4" data-wind-gust="6.8" data-wind-dir="45"
///
/// and the observation time on the conditions element:
///
///   data-obs-time-utc="Tue Dec 08 2026 22:34:18 GMT+0000 (...)"
///
/// The page is not an API. A markup change fails closed: no reading is better
/// than a wrong one, so every parse miss returns null and is logged.
class PwsPageReader {
  PwsPageReader({http.Client? client}) : _client = client ?? http.Client();

  static const String _pageTemplate =
      'https://www.wunderground.com/dashboard/pws/{id}';
  static String pageUrl(String stationId) =>
      _pageTemplate.replaceFirst('{id}', stationId);

  /// Pages fetched in one [readings] call, so a wide viewport cannot turn into
  /// a hundred requests.
  static const int maxPerCall = 10;

  http.Client _client;
  final Map<String, _CachedReading> _cache = {};
  final Map<String, Future<WindData?>> _inFlight = {};

  /// A fresh cached reading, or null when it is missing or past the TTL.
  WindData? cached(String stationId) {
    final entry = _cache[stationId];
    if (entry == null) return null;
    final age = DateTime.now().difference(entry.fetchedAt);
    if (age > MapConstants.wuMeasurementsCacheTTL) return null;
    return entry.wind;
  }

  /// Read up to [maxPerCall] stations in small concurrent batches.
  ///
  /// Pages are independent, so three at a time is safe and turns a serial
  /// 1.5 s-per-station wait into about a second for a viewport. [onReading]
  /// fires as each page lands, which is what lets the map draw each barb
  /// instead of waiting for the slowest station.
  Future<Map<String, WindData>> readings(
    Iterable<String> stationIds, {
    int concurrency = 3,
    Duration gap = const Duration(milliseconds: 300),
    void Function(String stationId, WindData wind)? onReading,
  }) async {
    final wanted = <String>[];
    for (final id in stationIds) {
      if (cached(id) == null && !wanted.contains(id)) wanted.add(id);
    }
    final limited = wanted.take(maxPerCall).toList();
    final result = <String, WindData>{};
    for (var start = 0; start < limited.length; start += concurrency) {
      final batch = limited.skip(start).take(concurrency).toList();
      await Future.wait(batch.map((id) async {
        final wind = await reading(id);
        if (wind != null) {
          result[id] = wind;
          onReading?.call(id, wind);
        }
      }));
      if (start + concurrency < limited.length) await Future<void>.delayed(gap);
    }
    // Cached readings were excluded above; include them so the caller gets a
    // complete map without a second pass.
    for (final id in stationIds) {
      final wind = cached(id);
      if (wind != null) result[id] = wind;
    }
    return result;
  }

  Future<WindData?> reading(String stationId) {
    final fresh = cached(stationId);
    if (fresh != null) return Future.value(fresh);
    // Two callers asking for the same station share one request: the screen's
    // fetch and the provider's progressive pass both walk the same list.
    return _inFlight[stationId] ??= _fetch(stationId).whenComplete(() {
      // Block body, and it must not return the removed future: whenComplete
      // awaits a returned Future, and returning this very entry deadlocks it.
      _inFlight.remove(stationId);
    });
  }

  Future<WindData?> _fetch(String stationId) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _client
          .get(Uri.parse(pageUrl(stationId)))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        LoggingService.structured('WU_PWS_PAGE_HTTP_ERROR', {
          'station': stationId,
          'status': response.statusCode,
        });
        return null;
      }
      final wind = parsePage(response.body);
      if (wind == null) {
        LoggingService.structured('WU_PWS_PAGE_NO_READING', {
          'station': stationId,
          'bytes': response.body.length,
        });
        return null;
      }
      _cache[stationId] = _CachedReading(wind, DateTime.now());
      LoggingService.structured('WU_PWS_PAGE_READING', {
        'station': stationId,
        'speed_kmh': wind.speedKmh,
        'direction': wind.directionDegrees,
        'duration_ms': stopwatch.elapsedMilliseconds,
      });
      return wind;
    } catch (error) {
      LoggingService.error('WU_PWS_PAGE_FETCH_FAILED $stationId', error);
      return null;
    }
  }

  void clear() {
    _cache.clear();
    _inFlight.clear();
  }

  /// Parse one station page into a reading, or null when the page does not
  /// carry a usable connected wind observation.
  static WindData? parsePage(String html, {DateTime? now}) {
    // Scope the attributes to the wind widget: the page has several
    // data-unit values (Imperial, Metric, ...), and the first one is not the
    // reading's unit.
    final widget =
        RegExp(r'<wind-widget-view[^>]*>', caseSensitive: false).firstMatch(html);
    if (widget == null) return null;
    final tag = widget.group(0)!;

    final status = _attr(tag, 'data-status');
    if (status != null && status != 'connected') return null;

    final speed = double.tryParse(_attr(tag, 'data-wind-speed') ?? '');
    final direction = double.tryParse(_attr(tag, 'data-wind-dir') ?? '');
    if (speed == null || direction == null) return null;

    var speedKmh = speed;
    var gustKmh = double.tryParse(_attr(tag, 'data-wind-gust') ?? '');
    final unit = _attr(tag, 'data-unit');
    if (unit == 'e' || unit == 'Imperial' || unit == 'Hybrid') {
      const mphToKmh = 1.609344;
      speedKmh *= mphToKmh;
      if (gustKmh != null) gustKmh *= mphToKmh;
    }

    final observed = _parseObsTime(_attr(html, 'data-obs-time-utc')) ??
        now ??
        DateTime.now();
    return WindData(
      speedKmh: speedKmh,
      directionDegrees: direction,
      gustsKmh: gustKmh,
      timestamp: observed,
    );
  }

  static String? _attr(String source, String name) {
    final match =
        RegExp('$name="([^"]*)"', caseSensitive: false).firstMatch(source);
    return match?.group(1);
  }

  /// "Tue Dec 08 2026 22:34:18 GMT+0000 (Coordinated Universal Time)"
  static DateTime? _parseObsTime(String? raw) {
    if (raw == null) return null;
    final match = RegExp(
      r'([A-Z][a-z]{2}) ([A-Z][a-z]{2}) (\d{1,2}) (\d{4}) (\d{2}):(\d{2}):(\d{2})',
    ).firstMatch(raw);
    if (match == null) return null;
    const months = {
      'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6,
      'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
    };
    final month = months[match.group(2)];
    if (month == null) return null;
    return DateTime.utc(
      int.parse(match.group(4)!),
      month,
      int.parse(match.group(3)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6)!),
      int.parse(match.group(7)!),
    );
  }

  @visibleForTesting
  void setClientForTest(http.Client client) => _client = client;
}

class _CachedReading {
  final WindData wind;
  final DateTime fetchedAt;
  const _CachedReading(this.wind, this.fetchedAt);
}
