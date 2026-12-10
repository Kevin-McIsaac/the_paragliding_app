/// Centralized constants for map-related functionality
class MapConstants {
  // Site loading limits
  static const int defaultSiteLimit = 100;
  static const int flightMapSiteLimit = 100; // Same as default for consistency

  // Debouncing durations
  static const int mapBoundsDebounceMs = 300; // Reduced from 500 for better responsiveness
  static const int searchDebounceMs = 300;
  static const Duration animationDuration = Duration(milliseconds: 300);

  // Site management distances
  static const double launchRadiusMeters = 500.0;
  static const double siteProximityMeters = 500.0;

  // Map defaults
  static const double defaultZoom = 13.0;
  static const double minZoom = 1.0;
  static const double maxZoom = 22.0;
  static const double maxAltitudeFt = 10000.0;

  // Weather forecast and station display
  static const double minForecastZoom = 10.0; // Minimum zoom for forecasts and weather stations
  static const int zoomDisplayDecimals = 1; // Zoom display precision (0.1 increments)

  /// Round zoom level to display precision (1 decimal place)
  /// This ensures behavior matches what users see in the UI
  static double roundZoomForDisplay(double zoom) {
    return (zoom * 10).round() / 10.0;
  }

  // Weather station caching (METAR data)
  static const Duration weatherStationCacheTTL = Duration(minutes: 30); // METAR updates every 30min
  static const Duration stationListCacheTTL = Duration(minutes: 30); // Combined with weather data

  // NWS-specific caching
  static const Duration nwsStationListCacheTTL = Duration(hours: 24); // Stations don't move/change
  static const Duration nwsObservationCacheTTL = Duration(minutes: 10); // Observations update 1-60min

  // OpenWindMap-specific caching (global station list strategy)
  static const Duration openWindMapStationListCacheTTL = Duration(hours: 24); // Stations don't move
  static const Duration openWindMapMeasurementsCacheTTL = Duration(minutes: 5); // Readings update about every 5 minutes

  // FFVL-specific caching (global beacon list strategy, similar to OpenWindMap)
  static const Duration ffvlBeaconListCacheTTL = Duration(hours: 24); // Beacon list published daily
  static const Duration ffvlMeasurementsCacheTTL = Duration(minutes: 5); // Readings published every 5 minutes
  // releves.json keeps the last reading of an offline beacon. Show it only
  // while it can still describe the wind a pilot would fly in.
  static const Duration ffvlMeasurementMaxAge = Duration(hours: 2);

  // BOM-specific caching (state-based global cache strategy)
  static const Duration bomStationListCacheTTL = Duration(hours: 24); // Station locations don't change
  static const Duration bomObservationCacheTTL = Duration(minutes: 10); // BOM updates every 10 minutes

  // Weather Underground PWS-specific caching (gap-probing discovery strategy)
  static const Duration wuStationListCacheTTL = Duration(hours: 24); // Stations don't move
  static const Duration wuMeasurementsCacheTTL = Duration(minutes: 10); // PWS updates ~5min
  // How close a known station, or the last probe point, must be to the point we
  // would probe for that area to count as already known.
  //
  // Deliberately tiny. v3/location/near answers with the 10 *nearest* stations,
  // so its answer is only ~25% shared 2 km away and effectively disjoint past
  // 4 km - a large radius lets a probe 10 km away suppress the probe this
  // viewport needs, and lets a viewport look covered while the stations at the
  // pilot's own launch are unknown.
  static const double wuLocalCoverageRadiusKm = 1.0;
  // Drop stations whose last update is older than this (dead stations)
  static const Duration wuStaleObservationCutoff = Duration(hours: 2);
  // WU PWS pages are read only on tap, serialized and paced so a rapid series
  // of taps does not look like bulk scraping of the public dashboard.
  static const Duration wuPwsPageMinRequestInterval = Duration(seconds: 1);

  // Published station catalogues change only when a human merges the
  // federation pipeline's pull request, so a weekly HEAD is enough and a month
  // without a change still forces one refresh as a fallback.
  static const Duration stationCatalogueCheckInterval = Duration(days: 7);
  static const Duration stationCatalogueMaxAge = Duration(days: 30);

  // Holfuy-specific caching (a published station catalogue, readings on demand)
  static const Duration holfuyStationListCacheTTL = Duration(hours: 24); // Stations don't move
  static const Duration holfuyReadingCacheTTL = Duration(minutes: 5); // Holfuy updates ~10 min
  // Holfuy's page endpoint is one request per station and its own JS points
  // bulk users at an API capped at three stations. Readings are serialized and
  // paced so a burst of taps never looks like the bulk use it refuses.
  static const Duration holfuyMinRequestInterval = Duration(seconds: 1);
  // How often the app asks whether the published station file has moved. The
  // file is regenerated only by a manual catalogue run, so this is a cheap HEAD
  // that almost always answers "unchanged".
  static const Duration holfuyStationFileMaxAge = Duration(days: 30);
  static const Duration holfuyStationFileCheckInterval = Duration(days: 7);

  // Map UI constants
  static const double mapPadding = 0.005;

  // Cache settings (if needed in future)
  static const int maxCacheSize = 20;

  // Loading delays
  static const int loadingIndicatorDelayMs = 500;

  MapConstants._(); // Prevent instantiation
}