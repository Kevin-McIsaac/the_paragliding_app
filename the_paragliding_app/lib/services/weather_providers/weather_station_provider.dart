import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../data/models/station_reading.dart';
import '../../data/models/weather_station.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/weather_station_source.dart';

/// A provider whose readings are fetched one station at a time, when a pilot
/// asks for them, rather than in a background pass over the viewport.
///
/// Catalogue-only HTML sources fit this shape: their station page is the only
/// reading source, so the marker dialog asks for one reading on tap and can
/// point the pilot at the page behind it.
abstract interface class OnDemandStationReader {
  /// Fetch [stationId]'s current reading.
  Future<StationReading> requestReading(String stationId);

  /// The provider's human-facing page for [stationId].
  String stationPageUrl(String stationId);
}

/// Abstract interface for weather station data providers
/// Allows multiple data sources (METAR, NOAA CDO, etc.) to be used interchangeably
abstract class WeatherStationProvider {
  /// Unique provider identifier (e.g., "metar", "noaa-cdo")
  WeatherStationSource get source;

  /// Human-readable provider name for UI display
  String get displayName;

  /// Short description for UI (e.g., filter dialog subtitles)
  String get description;

  /// Full attribution name for data source (e.g., "Aviation Weather Center")
  String get attributionName;

  /// Attribution URL for data source (e.g., "https://aviationweather.gov/")
  String get attributionUrl;

  /// Cache duration for this provider's data
  /// Weather data freshness varies by provider
  Duration get cacheTTL;

  /// Whether this provider requires an API key
  bool get requiresApiKey;

  /// Whether this provider refines its answer through [onStationsUpdated]
  /// rather than only returning a list.
  ///
  /// A push-based provider's return value is its *cache* answer, not its
  /// result: the background pass it just queued delivers the live one. The
  /// caller must therefore not treat that return as a terminal event - the
  /// provider's own final push carries [onStationsUpdated]'s `passComplete`.
  bool get pushesProgressively => false;

  /// Fetch weather stations within a bounding box
  /// Returns list of stations with coordinates and metadata
  /// May or may not include wind data depending on provider API
  ///
  /// [onApiCallStart] - Optional callback that provider calls BEFORE making API requests
  /// Allows UI to show loading indicator only for providers making network calls
  ///
  /// [onStationsUpdated] - Optional callback that provider calls whenever it
  /// has a better station list than the one it returned. Lets a provider
  /// return its cache instantly and refine in the background (point-based
  /// APIs like WU PWS discovery); other providers never call it. Intermediate
  /// calls carry only the stations whose state changed; the final call of a
  /// background pass carries `passComplete` = true and the full list.
  ///
  /// [focusPoint] - Optional point the caller is actually looking at, when it
  /// has one (the Nearby Sites screen passes the site nearest the map centre).
  /// A provider whose discovery is point-based should prefer it over the
  /// viewport centre; providers that answer for the whole bbox ignore it.
  ///
  /// [onError] - Optional callback for a failure the user should see, such as
  /// an API key that is throttled. Providers call it at most once per failure
  /// episode; providers without such a failure mode ignore it.
  Future<List<WeatherStation>> fetchStations(
    LatLngBounds bounds, {
    Function()? onApiCallStart,
    void Function(List<WeatherStation> stations, {bool passComplete})?
        onStationsUpdated,
    LatLng? focusPoint,
    void Function(String message)? onError,
  });

  /// Fetch current weather data for a list of stations
  /// Returns map of station ID -> WindData
  /// Some providers return weather data with station metadata, others require separate call
  Future<Map<String, WindData>> fetchWeatherData(
    List<WeatherStation> stations,
  );

  /// Check if provider is properly configured and ready to use
  /// For example, checks if required API key is present
  Future<bool> isConfigured();

  /// Warm this provider's cache ahead of first use (e.g. at app startup).
  /// Default: no-op - providers with a fetch-all-global strategy override
  /// this so their slow global fetch happens before any screen needs it.
  Future<void> warmCache() async {}

  /// Clear any cached data for this provider
  void clearCache();

  /// Get cache statistics for debugging
  Map<String, dynamic> getCacheStats();
}
