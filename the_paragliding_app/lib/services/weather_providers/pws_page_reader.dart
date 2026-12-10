import '../../data/models/station_reading.dart';
import '../../data/models/wind_data.dart';

/// Parses current wind for a WU PWS station from its public dashboard page.
///
/// Transport, caching and pacing moved to the shared `StationPageReader`; this
/// class is only the page contract.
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
/// than a wrong one, so every parse miss returns null.
class PwsPageReader {
  static const String _pageTemplate =
      'https://www.wunderground.com/dashboard/pws/{id}';

  static String pageUrl(String stationId) =>
      _pageTemplate.replaceFirst('{id}', stationId);

  /// One station page as the shared result: ok, offline, no data, or a
  /// contract mismatch. [parsePage] stays the wind-only shortcut.
  static StationReading parseReading(String html, {DateTime? now}) {
    final wind = parsePage(html, now: now);
    if (wind != null) return StationReading.ok(wind);

    final widget = RegExp(r'<wind-widget-view[^>]*>', caseSensitive: false)
        .firstMatch(html)
        ?.group(0);
    if (widget == null) return const StationReading.unavailable();
    final status = _attr(widget, 'data-status');
    final lastUpdate = _attr(html, 'data-obs-time-utc');
    if (status != null && status != 'connected') {
      return StationReading.offline(
        reason: 'station reports $status',
        lastUpdate: lastUpdate,
      );
    }
    return StationReading.noData(lastUpdate: lastUpdate);
  }

  /// Parse one station page into a reading, or null when the page does not
  /// carry a usable connected wind observation.
  static WindData? parsePage(String html, {DateTime? now}) {
    // Scope the attributes to the wind widget: the page has several
    // data-unit values (Imperial, Metric, ...), and the first one is not the
    // reading's unit.
    final widget = RegExp(r'<wind-widget-view[^>]*>', caseSensitive: false)
        .firstMatch(html);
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

    final observed =
        _parseObsTime(_attr(html, 'data-obs-time-utc')) ?? now ?? DateTime.now();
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
      'Jan': 1,
      'Feb': 2,
      'Mar': 3,
      'Apr': 4,
      'May': 5,
      'Jun': 6,
      'Jul': 7,
      'Aug': 8,
      'Sep': 9,
      'Oct': 10,
      'Nov': 11,
      'Dec': 12,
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
}
