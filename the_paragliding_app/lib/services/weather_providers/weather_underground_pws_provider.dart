import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:latlong2/latlong.dart';

import '../../data/models/weather_station.dart';
import '../../data/models/weather_station_source.dart';
import '../../data/models/wind_data.dart';
import '../../utils/map_constants.dart';
import '../logging_service.dart';
import '../api_keys.dart';
import '../pws_catalogue_service.dart';
import 'pws_page_reader.dart';
import 'weather_station_provider.dart';

/// Weather Underground personal weather station (PWS) provider.
///
/// Data comes from The Weather Company API (api.weather.com). Unlike the other
/// providers there is no bbox listing: discovery uses
/// `v3/location/near?product=pws`, which takes a single geocode point and
/// returns the 10 nearest stations. To cover an arbitrary viewport with as few
/// API calls as possible this provider uses **gap probing** (see
/// docs/PWS_STATION_DISCOVERY.md):
///
/// - A persistent set of discovered stations is kept for the session.
/// - An area is "covered" when a fresh known station lies within
///   [MapConstants.wuLocalCoverageRadiusKm] of the point we would probe, or when
///   that same neighbourhood was probed recently - then zero API calls are made
///   and stations come straight from the cache.
/// - Otherwise that point is probed once and the results merged in. It is the
///   caller's `focusPoint` when it named one - the site the pilot is looking at
///   - and the viewport centre otherwise.
///
/// Wind readings come from `pws/observations/current` (units=m → km/h
/// natively). Stations whose `updateTimeUtc` is older than
/// [MapConstants.wuStaleObservationCutoff] are dropped as dead.
///
/// Rate limits (1500/day, 30/min) are respected with a simple request
/// throttle; any failure degrades to an empty result for that call.
class WeatherUndergroundPwsProvider implements WeatherStationProvider {
  static final WeatherUndergroundPwsProvider instance =
      WeatherUndergroundPwsProvider._();
  WeatherUndergroundPwsProvider._();

  static const String _nearUrl = 'https://api.weather.com/v3/location/near';
  static const String _currentUrl =
      'https://api.weather.com/v2/pws/observations/current';

  /// Maximum reading refreshes per background pass - keeps a wide viewport
  /// from eating the whole 30/minute rate limit in one go.
  static const int _maxReadingsPerPass = 30;

  /// Minimum interval between API requests: 30/minute ≈ 2s, with margin.
  /// Applied once per batch of readings, not once per station.
  static const Duration _defaultMinRequestInterval =
      Duration(milliseconds: 2050);

  /// The throttle interval in use. Tests set it to [Duration.zero] through
  /// [minRequestIntervalForTest]: a test that drives several batches otherwise
  /// spends seconds asleep on the real 30/minute limit.
  Duration _minRequestInterval = _defaultMinRequestInterval;

  @visibleForTesting
  set minRequestIntervalForTest(Duration interval) =>
      _minRequestInterval = interval;

  /// Readings in flight at once. Serial calls paid [_minRequestInterval] each in
  /// throttle alone, which is what made a 10-station viewport take ~27s; ten
  /// concurrent `observations/current` calls measured clean against the live API
  /// on 2026-09-12 (all HTTP 200, 115-646ms, no 429), so four at a time stays
  /// well inside what the endpoint serves.
  static const int _maxConcurrentReadings = 4;

  /// Where the last successful probe was aimed, and when. The point only
  /// counts as coverage while its findings are trustworthy: after
  /// [probePointTrustTTL] the probe's knowledge is considered aged out
  /// (cached stations may have gone stale without it noticing), so the area
  /// becomes probe-eligible again.
  LatLng? _lastProbePoint;
  DateTime? _lastProbeAt;
  static const Duration probePointTrustTTL = Duration(minutes: 30);

  /// Persistent session cache of discovered stations by stationId.
  @visibleForTesting
  final Map<String, DiscoveredPwsStation> discovered = {};

  DateTime? _measurementsTimestamp;
  DateTime _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// A 401/403 is an account-level problem - the shared key is throttled or
  /// revoked - so probing again on every pan cannot fix it and only adds load
  /// to an already-limited key. Stop calling until the cooldown expires.
  DateTime? _authThrottledUntil;
  static const Duration authThrottleCooldown = Duration(minutes: 15);
  static const String authThrottledMessage =
      'Weather Underground is unavailable. The shared API key is throttled. '
      'Other weather sources still work.';

  bool get _isAuthThrottled =>
      _authThrottledUntil != null &&
      DateTime.now().isBefore(_authThrottledUntil!);

  @visibleForTesting
  DateTime? get authThrottledUntilForTest => _authThrottledUntil;

  @visibleForTesting
  void resetAuthThrottleForTest() => _authThrottledUntil = null;

  /// Remember an auth failure and tell the UI once, not once per pass.
  void _markAuthThrottled(
      int statusCode, void Function(String message)? onError) {
    final wasThrottled = _isAuthThrottled;
    _authThrottledUntil = DateTime.now().add(authThrottleCooldown);
    LoggingService.structured('WU_PWS_AUTH_THROTTLED', {
      'status_code': statusCode,
      'cooldown_minutes': authThrottleCooldown.inMinutes,
      'retry_after': _authThrottledUntil!.toIso8601String(),
    });
    if (!wasThrottled) onError?.call(authThrottledMessage);
  }

  void _clearAuthThrottle() {
    if (_authThrottledUntil == null) return;
    _authThrottledUntil = null;
    LoggingService.structured(
        'WU_PWS_AUTH_RECOVERED', const <String, dynamic>{});
  }

  /// One client for every request, so the connection is reused. A fresh
  /// `http.get` builds a new client per call and pays TLS setup each time:
  /// measured 525ms cold against the live API where a warm connection answers
  /// the same request in 115-207ms (2026-09-12).
  http.Client _httpClient = http.Client();

  /// The published per-country catalogue (positions and identity).
  final PwsCatalogueService _catalogue = PwsCatalogueService.instance;

  /// Keyless live readings from each station's public page.
  final PwsPageReader _pageReader = PwsPageReader();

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

  /// Swap in a client with canned responses so the read path's request count
  /// and ordering can be asserted without touching the network.
  @visibleForTesting
  set httpClientForTest(http.Client client) => _httpClient = client;

  /// The real key arrives as a compile-time `--dart-define`, so it is empty in a
  /// plain `flutter test` and every pass would return before probing. Tests set
  /// this to exercise the pass.
  @visibleForTesting
  String? apiKeyForTest;

  @override
  WeatherStationSource get source => WeatherStationSource.weatherUndergroundPws;

  @override
  // The catalogue returns positions immediately, then the reading pass pushes
  // each station's wind as its page lands. The terminal push carries the full
  // in-bounds list, so the consumer never has to wait for the last page.
  bool get pushesProgressively => true;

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

  /// Discovery now comes from the published catalogue, which needs no API key.
  /// The provider is configured when a catalogue manifest is reachable.
  @override
  Future<bool> isConfigured() async {
    return _catalogue.isAvailable();
  }

  /// Serialized background-work queue. Probes and reading passes chain here
  /// so API calls stay within the 30/min limit; fetchStations itself returns
  /// instantly from cache and never waits on this queue.
  ///
  /// The queue tail is the task future itself - NOT a separate Completer. An
  /// earlier version completed the caller's result via `return await` but left
  /// the Completer never-completed, so the next caller to chain onto it parked
  /// forever (seen live 2026-09-05: the Bakewell fetch queued behind the
  /// warm-up and never ran).
  Future<void>? _fetchQueue;

  /// Bumped on every fetch request; background passes compare against this
  /// and abort when superseded so a navigation away doesn't keep spending
  /// rate limit.
  int _generation = 0;

  /// Passes enqueued but not yet running. A superseded pass abandons its
  /// remaining readings only when one of these exists - the newer pass will
  /// re-serve the area with its own probe/readings. Without this counter
  /// Option C's always-run readings block a queued probe behind up to 20s
  /// of work for a viewport the user has already left (seen live 2026-09-10:
  /// a 17s pan-to-probe delay).
  int _pendingPasses = 0;

  /// What the consumer was last told about each station, so an intermediate
  /// push can carry only the stations whose state changed. Re-sending the whole
  /// in-bounds list on every batch made the screen re-deduplicate, re-extract
  /// and re-setState the same stations up to ten times for one viewport (seen
  /// live 2026-09-12: 54% of all app log lines were this bookkeeping). The
  /// terminal push sends the full list regardless, so a delta cannot lose
  /// anything.
  final Map<String, String> _lastPushedState = {};

  void _rememberPushed(Iterable<WeatherStation> stations) {
    for (final s in stations) {
      _lastPushedState[s.key] = _fingerprint(s);
    }
  }

  static String _fingerprint(WeatherStation s) {
    final w = s.windData;
    return '${s.observationType}|${w?.speedKmh}|${w?.directionDegrees}|'
        '${w?.gustsKmh}|${w?.timestamp.millisecondsSinceEpoch}';
  }

  @override
  Future<List<WeatherStation>> fetchStations(
    LatLngBounds bounds, {
    Function()? onApiCallStart,
    void Function(List<WeatherStation> stations, {bool passComplete})?
        onStationsUpdated,
    LatLng? focusPoint,
    void Function(String message)? onError,
  }) async {
    // Bump the generation before any await: a fetch that arrives while an
    // earlier pass is mid-batch must be visible to that pass as soon as it
    // checks, or the pass keeps spending readings for the old viewport.
    final generation = ++_generation;
    // Catalogue-first: the published per-country file already holds the
    // stations near every launch, so discovery costs no API call and needs no
    // key. The legacy probe path below is dead while a catalogue is available.
    if (await _catalogueAvailable()) {
      final catalogueGeneration = ++_catalogueGeneration;
      final stations = await _fetchFromCatalogue(bounds);
      if (onStationsUpdated != null) {
        unawaited(_catalogueReadingPass(
          stations,
          catalogueGeneration,
          onApiCallStart: onApiCallStart,
          onStationsUpdated: onStationsUpdated,
        ));
      }
      return stations;
    }
    await _loadPersistedCache();

    // Cache-first: whatever we already know renders NOW - zero wait, always.
    final cached = _stationsInBounds(bounds);
    LoggingService.structured('WU_PWS_FETCH_CACHE_FIRST', {
      'cached_stations': cached.length,
      'known_stations': _discoveredCount,
    });
    // The caller renders `cached` immediately, so count it as delivered: the
    // pass then pushes only what the readings actually change.
    _rememberPushed(cached);

    // Background pass refines the view: one probe if the area is unknown, then
    // readings, pushing updates through onStationsUpdated. The probe goes to
    // focusPoint when the caller named one - the site the pilot is looking at -
    // and to the viewport centre otherwise.
    _enqueueBackgroundPass(bounds,
        apiKey: apiKeyForTest ?? ApiKeys.wundergroundApiKey,
        onApiCallStart: onApiCallStart, onStationsUpdated: onStationsUpdated,
        focusPoint: focusPoint,
        generation: generation,
        onError: onError);

    return cached;
  }

  /// The catalogue answer for [bounds]: positions and identity, with any wind
  /// reading still fresh enough to reuse. Live readings are fetched by
  /// [fetchWeatherData] so the markers can render before the pages load.
  Future<List<WeatherStation>> _fetchFromCatalogue(LatLngBounds bounds) async {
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
          dataUrl: station.url ??
              'https://www.wunderground.com/dashboard/pws/${station.id}',
          windData: _pageReader.cached(station.id),
        ),
    ];
  }

  /// Bumped on every catalogue fetch. A pass that has been superseded stops
  /// pushing: the next viewport owns the screen.
  int _catalogueGeneration = 0;

  /// Scrape the stations in view, pushing each reading as it lands, then a
  /// terminal push with the full list. Positions were already returned, so a
  /// slow page delays only its own barb.
  Future<void> _catalogueReadingPass(
    List<WeatherStation> stations,
    int generation, {
    Function()? onApiCallStart,
    required void Function(List<WeatherStation> stations, {bool passComplete})
        onStationsUpdated,
  }) async {
    final updated = {for (final station in stations) station.id: station};
    final pending = stations
        .where((station) => station.windData == null)
        .map((station) => station.id)
        .toList();
    if (pending.isNotEmpty) onApiCallStart?.call();

    bool superseded() => generation != _catalogueGeneration;
    try {
      // Await each station directly instead of batching here: the page reader
      // shares an in-flight request with the screen's own fetch, so each
      // reading resolves as soon as its page lands and can be pushed on its
      // own. The reader's cache and in-flight map do the coordination.
      for (final id in pending.take(PwsPageReader.maxPerCall)) {
        if (superseded()) break;
        final wind = await _pageReader.reading(id);
        if (wind == null) continue;
        final withWind = updated[id]?.copyWith(windData: wind);
        if (withWind == null) continue;
        updated[id] = withWind;
        onStationsUpdated([withWind]);
      }
    } catch (error) {
      LoggingService.error('WU PWS catalogue reading pass failed', error);
    }
    if (superseded()) return;
    onStationsUpdated(
      [for (final station in stations) updated[station.id] ?? station],
      passComplete: true,
    );
  }

  /// Queue a discovery + reading pass behind any in-flight one. Fire and
  /// forget: callers already have the cache answer.
  void _enqueueBackgroundPass(
    LatLngBounds bounds, {
    required String apiKey,
    Function()? onApiCallStart,
    void Function(List<WeatherStation> stations, {bool passComplete})?
        onStationsUpdated,
    LatLng? focusPoint,
    required int generation,
    void Function(String message)? onError,
  }) {
    final previous = _fetchQueue ?? Future.value();
    _pendingPasses++;
    final task = previous
        .catchError((_) {})
        .then((_) => _backgroundPass(
              bounds,
              apiKey: apiKey,
              onApiCallStart: onApiCallStart,
              onStationsUpdated: onStationsUpdated,
              focusPoint: focusPoint,
              generation: generation,
              onError: onError,
            ))
        .whenComplete(() => _pendingPasses--);
    _fetchQueue = task;
  }

  /// One background pass: a probe when the area is unknown, then readings -
  /// pushing refined station lists as each stage lands.
  Future<void> _backgroundPass(
    LatLngBounds bounds, {
    required String apiKey,
    Function()? onApiCallStart,
    void Function(List<WeatherStation> stations, {bool passComplete})?
        onStationsUpdated,
    LatLng? focusPoint,
    required int generation,
    void Function(String message)? onError,
  }) async {
    try {
      if (apiKey.isEmpty) return;

      // Where to probe: the point the caller is focused on when it named one,
      // else the viewport centre. Discovery is point-based and returns only the
      // 10 nearest, so probing the pilot's own site is what puts the station at
      // their launch on the map.
      final target = focusPoint ?? _boundsCentre(bounds);

      bool superseded() => generation != _generation;
      void push({bool passComplete = false}) {
        final all = _stationsInBounds(bounds);
        if (passComplete) {
          // Terminal: the full in-bounds list, so the consumer can drop the
          // stations that have left the viewport. That is what makes the
          // intermediate deltas safe.
          _rememberPushed(all);
          onStationsUpdated?.call(all, passComplete: true);
          return;
        }
        final delta = [
          for (final s in all)
            if (_lastPushedState[s.key] != _fingerprint(s)) s,
        ];
        // Nothing changed: do not wake the consumer for it.
        if (delta.isEmpty) return;
        _rememberPushed(delta);
        onStationsUpdated?.call(delta);
      }

      if (_isAuthThrottled) {
        LoggingService.structured('WU_PWS_AUTH_COOLDOWN', {
          'retry_after': _authThrottledUntil!.toIso8601String(),
        });
        // Terminal push, so the screen's provider overlay closes instead of
        // waiting for a probe that will not happen.
        push(passComplete: true);
        return;
      }

      // Probe when the area around `target` is unknown to the cache. The 10
      // nearest stations to that point are what the pilot is looking at;
      // country-wide density is not worth a grid of probes at 2s each.
      if (_isViewportCovered(bounds, focusPoint)) {
        LoggingService.structured('WU_PWS_CACHE_HIT', {
          'total_stations': _discoveredCount,
          'fresh_stations': _freshCount,
        });
      } else {
        if (superseded()) return;
        onApiCallStart?.call();
        await _probePoint(target, apiKey, onError: onError);
        // Persist before the supersession check. The discovered set is not
        // viewport-dependent: a pass that has been superseded still found these
        // stations, and the write is what carries them past a restart. Only the
        // push depends on the viewport, and a superseded pass must not push
        // stale bounds - so that stays behind the check.
        // Seen live 2026-09-12: two of four probes aborted with 10 new stations
        // each and, with the write behind the check, neither was persisted.
        await _persistCacheNow();
        if (superseded()) {
          LoggingService.structured('WU_PWS_ABORTED', {'stage': 'probe'});
          return;
        }
        push();
      }

      // Readings are NOT generation-cancelled (unlike probes). A freshly
      // probed area needs its readings no matter which viewport triggered
      // the pass - seen live 2026-09-10: a probe found 10 new stations, the
      // user kept panning, every later pass was CACHE_HIT (last-probe TTL
      // said covered), and those stations showed "pending" for ~90s until
      // an unrelated pass swept them in. The queue serializes passes
      // anyway, and _maxReadingsPerPass bounds the cost, so running the
      // readings is always worth it. Generation still guards the pushes
      // (an old pass must not push to the screen).
      bool wasSuperseded = superseded();
      // Surface the wind refresh in the overlay: a stale-reading cache hit
      // can spend 20-60s of rate limit (N readings at 2s each), and the
      // screen should show that work, not just the probe. Only when this
      // pass is current - a superseded pass's overlay slot is already
      // owned by the newer fetch.
      if (!wasSuperseded && _stationsNeedingReadings(bounds).isNotEmpty) {
        onApiCallStart?.call();
      }
      await _refreshReadings(apiKey, bounds, superseded,
          onBatch: push, pushBatches: !wasSuperseded, onError: onError);
      // passComplete only matters for the screen's overlay lifecycle: a
      // superseded pass's overlay was already cleared by the newer fetch,
      // so skip the terminal push for it (and never push stale bounds).
      if (!wasSuperseded && !superseded()) push(passComplete: true);
    } catch (e) {
      LoggingService.error('WU PWS background pass failed', e);
    }
  }

  /// The area around the point we would probe is "covered" when a fresh known
  /// station lies within [MapConstants.wuLocalCoverageRadiusKm] of it, or when
  /// a recent probe already asked about that same neighbourhood.
  ///
  /// The station test is **proximity to the probe target**, not "any station in
  /// the viewport" and not a radius around the centre. Both earlier forms let a
  /// viewport look covered while the stations at the pilot's own launch were
  /// unknown. Seen live 2026-09-12 at Quinns Beach Launch: the viewport held six
  /// known stations (1.4-3.7 km out, found by a probe 2.5 km south), so no probe
  /// ran - while `location/near` at the launch returns ten stations, all ten
  /// unknown, the nearest 0.3 km away.
  ///
  /// The probe target is the caller's [focusPoint] when it named one (the site
  /// the pilot is looking at), else the viewport centre. The probe-point credit
  /// is deliberately local for the same reason: `location/near` answers with the
  /// 10 *nearest* stations, and measured against a real point that answer is only
  /// ~25% shared 2 km away and effectively disjoint past 4 km, so a probe 2.7 km
  /// away (the same live session) says nothing about the launch. With no named
  /// focus, a probe point still on screen also counts - there the ask is about
  /// the viewport, and that scales with it.
  ///
  /// The credit expires: without this, a session two hours old would consider
  /// an area covered while every cached station in it has gone stale and
  /// dropped off the map - the view would stay empty forever.
  bool _isViewportCovered(LatLngBounds bounds, LatLng? focusPoint) {
    final target = focusPoint ?? _boundsCentre(bounds);
    const radius = MapConstants.wuLocalCoverageRadiusKm;
    final fresh = discovered.values.where((s) => !s.isStale);
    if (fresh.any((s) =>
        _distanceKm(target.latitude, target.longitude, s.latitude,
                s.longitude) <
            radius)) {
      return true;
    }
    final probe = _lastProbePoint;
    final lastProbeAt = _lastProbeAt;
    if (probe == null || lastProbeAt == null) return false;
    if (DateTime.now().difference(lastProbeAt) >= probePointTrustTTL) {
      return false;
    }
    if (_distanceKm(target.latitude, target.longitude, probe.latitude,
            probe.longitude) <
        radius) {
      return true;
    }
    // A named focus is asked about directly: a probe elsewhere on screen does
    // not answer "is there a station at this launch".
    return focusPoint == null && bounds.contains(probe);
  }

  /// Centre of [bounds] - the natural "where is the user looking" anchor for
  /// a single location/near call.
  LatLng _boundsCentre(LatLngBounds bounds) => LatLng(
        (bounds.south + bounds.north) / 2,
        (bounds.west + bounds.east) / 2,
      );

  /// Stations in [bounds] whose readings are missing or past the TTL.
  List<DiscoveredPwsStation> _stationsNeedingReadings(LatLngBounds bounds) {
    final inBounds = discovered.values
        .where((s) =>
            !s.isStale &&
            bounds.contains(LatLng(s.latitude, s.longitude)))
        .toList();
    return inBounds.where((s) {
      final fetched = s.readingFetchedAt;
      if (fetched == null) return true;
      return DateTime.now().difference(fetched) >
          MapConstants.wuMeasurementsCacheTTL;
    }).toList();
  }

  /// The stations one readings pass will refresh: [bounds] limited to what is
  /// missing or past the measurements TTL, nearest to the view centre first,
  /// capped at [_maxReadingsPerPass].
  ///
  /// The order is the point. Both the cap and the supersession yield cut the
  /// list short, and what gets cut should be the stations furthest from what
  /// the user is looking at - not whichever the probes happened to discover
  /// last, which is what insertion order gave (seen live 2026-09-12: a yield
  /// abandoned 7 of 10 stations in bounds, in discovery order).
  List<DiscoveredPwsStation> _readingsToRefresh(LatLngBounds bounds) {
    final stations = _stationsNeedingReadings(bounds);
    final centre = _boundsCentre(bounds);
    final distanceToCentre = {
      for (final s in stations)
        s.id: _distanceKm(
            centre.latitude, centre.longitude, s.latitude, s.longitude),
    };
    stations.sort(
        (a, b) => distanceToCentre[a.id]!.compareTo(distanceToCentre[b.id]!));
    if (stations.length > _maxReadingsPerPass) {
      stations.removeRange(_maxReadingsPerPass, stations.length);
    }
    return stations;
  }

  /// The ids [_readingsToRefresh] would read, in the order it would read them.
  @visibleForTesting
  List<String> readingsOrderForTest(LatLngBounds bounds) =>
      _readingsToRefresh(bounds).map((s) => s.id).toList();

  @override
  Future<void> warmCache() async {
    // Deliberately a no-op, unlike the other providers: OpenWindMap/FFVL have
    // global list endpoints where one warm call pre-loads everything, but WU
    // discovery is point-based - a world warm-up spends ~12 probe calls on
    // random grid points that may never be visited. Gap probing makes
    // on-demand discovery cheap, so the first real viewport fetch discovers
    // what it needs instead. This also stops the warm-up blocking the first
    // viewport pass in the fetch queue (seen live: ~23s head-of-line wait).
  }

  @override
  Future<Map<String, WindData>> fetchWeatherData(
    List<WeatherStation> stations,
  ) async {
    if (stations.isEmpty) return {};

    // Catalogue mode: the station page is the keyless reading source.
    if (await _catalogue.isAvailable()) {
      final readings = await _pageReader.readings(stations.map((s) => s.id));
      final result = <String, WindData>{};
      for (final station in stations) {
        final wind = readings[station.id] ?? station.windData;
        if (wind != null) result[station.key] = wind;
      }
      LoggingService.structured('WU_PWS_PAGE_WEATHER_EXTRACTED', {
        'total_stations': stations.length,
        'stations_with_data': result.length,
      });
      return result;
    }

    // Readings are attached during discovery (probes trigger a reading
    // refresh), so just extract them by station key - like FFVL.
    final Map<String, WindData> result = {};
    for (final station in stations) {
      if (station.windData != null) {
        result[station.key] = station.windData!;
      }
    }

    LoggingService.structured('WU_PWS_WEATHER_EXTRACTED', {
      'total_stations': stations.length,
      'stations_with_data': result.length,
    });

    return result;
  }

  @override
  /// Drop readings, keep discovery. Called by the service's clearCache()
  /// (refresh-all, filter changes): station positions are world knowledge
  /// that cost probes to rebuild, so they survive; wind readings re-fetch on
  /// the next background pass via the TTL check anyway. A user "refresh"
  /// must not empty the map or re-spend the rate limit re-discovering.
  ///
  /// Tests use [clearCacheForTest] to reset the provider fully.
  @override
  void clearCache() {
    _pageReader.clear();
    for (final station in discovered.values) {
      station.windData = null;
      station.readingFetchedAt = null;
      station.noData = false;
    }
    _measurementsTimestamp = null;
    LoggingService.structured('WU_PWS_READINGS_CLEARED', {
      'stations': discovered.length,
    });
  }

  /// Full reset - discovery map AND persisted cache. Test-only seam;
  /// production code goes through [clearCache], which preserves discovery.
  @visibleForTesting
  void clearCacheForTest() {
    discovered.clear();
    _measurementsTimestamp = null;
    _lastProbePoint = null;
    _lastProbeAt = null;
    // Reset the pass queue and the rate-limit clock too. A pass left over from
    // an earlier test otherwise stays at the head of the queue and holds the
    // throttle, so the next test's probe races a 2s delay it never asked for.
    _fetchQueue = null;
    _pendingPasses = 0;
    _generation = 0;
    _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_cachePrefsKey);
      } catch (_) {}
    }());
    LoggingService.info('WU PWS cache cleared (incl. persisted)');
  }

  /// Drop only the in-memory stations and the memoized load, leaving the
  /// persisted cache alone - so a test can prove the next load reads back what
  /// a pass wrote.
  @visibleForTesting
  void resetInMemoryCacheForTest() {
    discovered.clear();
    _cacheLoadFuture = null;
  }

  /// Completes when every queued background pass has finished. Test-only:
  /// production callers never wait on the queue. Awaiting this lets a test
  /// prove "no further batch ran" without sleeping out a throttle slot.
  @visibleForTesting
  Future<void> get passQueueForTest => _fetchQueue ?? Future.value();

  @override
  Map<String, dynamic> getCacheStats() {
    return {
      'cached': discovered.isNotEmpty,
      'total_stations': discovered.length,
      'fresh_stations': _freshCount,
      'stations_with_data':
          discovered.values.where((s) => s.windData != null).length,
      'catalogue_stations': _catalogue.loadedStationCount,
      'measurements_age_minutes': _measurementsTimestamp == null
          ? null
          : DateTime.now().difference(_measurementsTimestamp!).inMinutes,
    };
  }

  // --- discovery internals -------------------------------------------------

  int get _discoveredCount => discovered.length;

  int get _freshCount =>
      discovered.values.where((s) => !s.isStale).length;

  /// Backing store for the discovered-station cache, so discovery survives
  /// an app restart - station locations are a property of the world, not of
  /// the session. Without this every restart re-probed 12 points for an
  /// already-explored area (seen live 2026-09-05: a restart discarded 118
  /// known stations and re-probed 12 points at ~2s each).
  static const String _cachePrefsKey = 'wu_pws_discovered_stations_v1';

  /// Memoized load: concurrent callers await the SAME future instead of the
  /// second one racing past a prematurely-set flag and reading an empty map.
  Future<void>? _cacheLoadFuture;

  Future<void> _loadPersistedCache() {
    return _cacheLoadFuture ??= _doLoadPersistedCache();
  }

  Future<void> _doLoadPersistedCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachePrefsKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final entry in decoded) {
        if (entry is! Map<String, dynamic>) continue;
        final s = DiscoveredPwsStation.fromJson(entry);
        if (s != null) discovered.putIfAbsent(s.id, () => s);
      }
      LoggingService.structured('WU_PWS_CACHE_LOADED', {
        'stations': discovered.length,
      });
    } catch (e) {
      LoggingService.error('Failed to load WU PWS discovery cache', e);
    }
  }

  /// Persist after discovery changes. Immediate (not debounced): a hot
  /// restart or quick app kill never fired the old 5s debounce, so the
  /// freshly probed area was re-probed on the next start - the exact cost
  /// persistence exists to avoid.
  Future<void> _persistCacheNow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Persist position + identity only - readings age out and are
      // re-fetched; staleness is judged at read time. Prune first so what
      // survives a restart is what this session actually kept.
      final pruned = _pruneDiscovered();
      final json = discovered.values.map((s) => s.toJson()).toList();
      await prefs.setString(_cachePrefsKey, jsonEncode(json));
      LoggingService.structured('WU_PWS_CACHE_PERSISTED', {
        'stations': json.length,
        'pruned': pruned,
      });
    } catch (e) {
      LoggingService.error('Failed to persist WU PWS discovery cache', e);
    }
  }

  /// Drop stations that have stopped reporting, and keep everything else -
  /// across sessions, which is the whole point of the cache.
  ///
  /// There is deliberately no count cap. The cache exists to avoid re-probing,
  /// and a probe is the most expensive thing this provider does (a throttle
  /// slot plus a round trip), so discarding entries to bound memory throws away
  /// the expensive part. What bounds the set is observation age instead: a
  /// station whose last observation is older than
  /// [MapConstants.wuStaleObservationCutoff] is excluded from coverage, from
  /// the map and from the readings list, so it can never be used or refreshed
  /// again. Dropping it costs nothing a later probe cannot re-discover, and it
  /// keeps both the per-push scans and the persisted JSON proportional to the
  /// stations that are actually live.
  int _pruneDiscovered() {
    final before = discovered.length;
    discovered.removeWhere((_, s) => s.isStale);
    return before - discovered.length;
  }

  /// The retention policy, without needing a probe to trigger it.
  @visibleForTesting
  int pruneDiscoveredForTest() => _pruneDiscovered();

  /// Probe one point via v3/location/near, merging results into the cache.
  Future<void> _probePoint(LatLng point, String apiKey,
      {void Function(String message)? onError}) async {
    await _throttle();

    final stopwatch = Stopwatch()..start();
    final uri = Uri.parse(
      '$_nearUrl'
      '?geocode=${point.latitude.toStringAsFixed(4)},${point.longitude.toStringAsFixed(4)}'
      '&product=pws&format=json&apiKey=$apiKey',
    );

    LoggingService.structured('WU_PWS_REQUEST_START', {
      'url': _nearUrl,
      'geocode': '${point.latitude.toStringAsFixed(4)},${point.longitude.toStringAsFixed(4)}',
      'key': '***',
    });

    final http.Response response;
    try {
      response = await _httpClient.get(uri, headers: {
        'Accept': 'application/json',
        'User-Agent': 'TheParaglidingApp/1.0',
      }).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      LoggingService.structured('WU_PWS_TIMEOUT', {
        'endpoint': 'location_near',
        'duration_ms': stopwatch.elapsedMilliseconds,
      });
      return;
    }

    if (response.statusCode != 200) {
      LoggingService.structured('WU_PWS_HTTP_ERROR', {
        'endpoint': 'location_near',
        'status_code': response.statusCode,
      });
      if (response.statusCode == 401 || response.statusCode == 403) {
        _markAuthThrottled(response.statusCode, onError);
      }
      return;
    }
    _clearAuthThrottle();

    final Map<String, dynamic>? decoded = _tryDecode(response.body);
    if (decoded == null) return;

    final location = decoded['location'];
    if (location is! Map<String, dynamic>) return;
    final ids = location['stationId'];
    if (ids is! List) return;

    int added = 0;
    for (int i = 0; i < ids.length; i++) {
      final id = ids[i]?.toString();
      final lat = _asDouble(_at(location['latitude'], i));
      final lon = _asDouble(_at(location['longitude'], i));
      if (id == null || lat == null || lon == null) continue;

      final distanceKm = _asDouble(_at(location['distanceKm'], i));
      final existing = discovered[id];
      if (existing != null) {
        // Re-probe over a known station: refresh identity fields but keep
        // reading state - clobbering windData/noData here would reset
        // stations with wind back to "pending" and re-spend the rate limit
        // re-fetching what we already have.
        existing.name = _at(location['stationName'], i)?.toString();
        existing.latitude = lat;
        existing.longitude = lon;
        existing.distanceKm = distanceKm;
        existing.qcStatus = _asInt(_at(location['qcStatus'], i));
        // Follow the API's latest observation, not the first one ever seen. With
        // `??=` a station that went quiet for longer than the staleness cutoff
        // was pinned stale forever: excluded from coverage, from the map and
        // from the readings list, so nothing could ever refresh it - the area
        // re-probed on every visit and the station never came back.
        existing.updateTimeUtc = _parseTime(_at(location['updateTimeUtc'], i));
        existing.coverageRadiusKm = distanceKm ?? 0;
        continue;
      }

      added++;
      discovered[id] = DiscoveredPwsStation(
        id: id,
        name: _at(location['stationName'], i)?.toString(),
        latitude: lat,
        longitude: lon,
        distanceKm: distanceKm,
        qcStatus: _asInt(_at(location['qcStatus'], i)),
        updateTimeUtc: _parseTime(_at(location['updateTimeUtc'], i)),
        coverageRadiusKm: distanceKm ?? 0,
      );
    }

    LoggingService.structured('WU_PWS_PROBE_DONE', {
      'returned': ids.length,
      'new_stations': added,
      'total_stations': _discoveredCount,
      'duration_ms': stopwatch.elapsedMilliseconds,
    });

    _lastProbePoint = point;
    _lastProbeAt = DateTime.now();
  }

  /// Fetch current observations for stations within [bounds] whose readings
  /// are missing or older than the measurements TTL.
  ///
  /// Runs ONCE per fetch pass, after all probes - not per probe. Re-scanning
  /// the whole cache after every probe made a pass take minutes (every call
  /// throttled to 30/min) and starved the map of stations. At most
  /// [_maxReadingsPerPass] stations are refreshed per pass so a world-sized
  /// warm pass can't hog the rate limit, read [_maxConcurrentReadings] at a
  /// time with a single throttle slot per batch; stations that answered without
  /// data (HTTP 204) get their attempt stamped too, so they retry no more often
  /// than the TTL instead of on every pass.
  Future<void> _refreshReadings(
    String apiKey,
    LatLngBounds bounds,
    bool Function() superseded, {
    void Function()? onBatch,
    bool pushBatches = true,
    void Function(String message)? onError,
  }) async {
    final inBounds = discovered.values
        .where((s) =>
            !s.isStale &&
            bounds.contains(LatLng(s.latitude, s.longitude)))
        .toList();
    final needsReading = _readingsToRefresh(bounds);
    if (needsReading.isEmpty) return;

    LoggingService.structured('WU_PWS_READING_PASS', {
      'in_bounds': inBounds.length,
      'to_refresh': needsReading.length,
    });

    var done = 0;
    for (var start = 0;
        start < needsReading.length;
        start += _maxConcurrentReadings) {
      // Yield to a newer queued pass: a superseded pass must not block the
      // current viewport's probe behind readings for an abandoned area - the
      // queued pass re-probes and re-reads. Checked once per batch, because a
      // request already in flight cannot be recalled. When nothing is queued
      // (e.g. the user navigated away entirely) readings still complete:
      // freshly probed stations need them and nobody else will fetch them (the
      // Option C fix).
      if (superseded() && _pendingPasses > 0) {
        LoggingService.structured('WU_PWS_READINGS_YIELDED', {
          'readings_done': done,
          'readings_total': needsReading.length,
          'pending_passes': _pendingPasses,
        });
        return;
      }

      final batch =
          needsReading.skip(start).take(_maxConcurrentReadings).toList();
      // One throttle slot per batch rather than per station. The interval is
      // what kept the request rate sane; four requests inside one slot is well
      // inside what the endpoint serves (ten concurrent measured clean).
      await _throttle();
      await Future.wait([
        for (final station in batch)
          _readStation(station, apiKey, onError: onError),
      ]);
      done += batch.length;

      if (_isAuthThrottled) {
        LoggingService.structured('WU_PWS_READINGS_ABORTED', {
          'reason': 'auth_throttled',
          'readings_done': done,
        });
        return;
      }

      // Push the refined view after each batch, so wind trails the markers by
      // seconds rather than by the whole pass. A superseded pass must not push:
      // its bounds are the old viewport, and the screen would momentarily show
      // the previous area's station list.
      if (pushBatches && !superseded()) onBatch?.call();
    }
  }

  /// One `observations/current` call, with its own error handling so one
  /// station's failure cannot take the rest of its batch down.
  Future<void> _readStation(DiscoveredPwsStation station, String apiKey,
      {void Function(String message)? onError}) async {
    final stopwatch = Stopwatch()..start();
    try {
      final uri = Uri.parse(
        '$_currentUrl?stationId=${station.id}&format=json&units=m'
        '&apiKey=$apiKey',
      );
      final response = await _httpClient.get(uri, headers: {
        'Accept': 'application/json',
        'User-Agent': 'TheParaglidingApp/1.0',
      }).timeout(const Duration(seconds: 30));

      if (response.statusCode != 200) {
        LoggingService.structured('WU_PWS_HTTP_ERROR', {
          'endpoint': 'observations_current',
          'station_id': station.id,
          'status_code': response.statusCode,
        });
        if (response.statusCode == 401 || response.statusCode == 403) {
          _markAuthThrottled(response.statusCode, onError);
        }
        // 204 (and 404) mean the station itself is silent/absent - remember
        // that so the marker shows "no data" instead of pending forever.
        // Any OTHER status (401 bad key, 429 rate limit, 5xx outage) is a
        // service problem, not a property of the station: leave the attempt
        // unstamped so the next pass retries as soon as possible.
        if (response.statusCode == 204 || response.statusCode == 404) {
          station.readingFetchedAt = DateTime.now();
          station.noData = true;
        }
        return;
      }
      _clearAuthThrottle();

      final decoded = _tryDecode(response.body);
      if (decoded == null) return;
      final obsList = decoded['observations'];
      if (obsList is! List || obsList.isEmpty) {
        station.readingFetchedAt = DateTime.now();
        station.noData = true;
        return;
      }
      final obs = obsList.first;
      if (obs is! Map<String, dynamic>) return;

      // Stamp before parsing: a record without wind (temp-only PWS) must not be
      // re-fetched every pass either.
      station.readingFetchedAt = DateTime.now();
      // The observation's own time is the staleness anchor: a restored station
      // (freshness unknown) converges to real staleness, and a station that has
      // started reporting again is pulled back out of it. `??=` would only ever
      // do the first, pinning a revived station stale.
      station.updateTimeUtc = _parseTime(obs['obsTimeUtc']);
      final wind = _parseWind(obs);
      if (wind != null) {
        station.windData = wind;
        // A station that once answered empty can recover; a successful wind
        // reading always supersedes the no-data conclusion.
        station.noData = false;
      } else {
        // Answered but carries no usable wind (temp-only PWS).
        station.noData = true;
      }
      LoggingService.structured('WU_PWS_READING_OK', {
        'station_id': station.id,
        'has_wind': wind != null,
        'duration_ms': stopwatch.elapsedMilliseconds,
      });
    } on TimeoutException {
      LoggingService.structured('WU_PWS_TIMEOUT', {
        'endpoint': 'observations_current',
        'station_id': station.id,
      });
    } catch (e) {
      LoggingService.error(
        'Failed to refresh WU PWS reading for ${station.id}',
        e,
      );
    }
  }

  /// Parse wind from a pws/observations/current observation record.
  @visibleForTesting
  WindData? parseWind(Map<String, dynamic> obs) => _parseWind(obs);

  WindData? _parseWind(Map<String, dynamic> obs) {
    final metric = obs['metric'];
    // observations/current names: metric.windSpeed/windGust, top-level winddir.
    // (windspeedAvg/winddirAvg are the pws/history/all names - accepted as
    // fallbacks so a shared parser stays honest if reused.)
    final speed = metric is Map<String, dynamic>
        ? _asDouble(metric['windSpeed'] ?? metric['windspeedAvg'])
        : null;
    final gust = metric is Map<String, dynamic>
        ? _asDouble(metric['windGust'] ?? metric['windspeedHigh'])
        : null;
    final dir = _asDouble(obs['winddir'] ?? obs['winddirAvg']);
    if (speed == null || dir == null) return null;

    return WindData(
      speedKmh: speed,
      gustsKmh: gust,
      directionDegrees: dir,
      timestamp:
          _parseTime(obs['obsTimeUtc']) ?? DateTime.now().toUtc(),
    );
  }

  /// Convert discovered stations within bounds to [WeatherStation]s, dropping
  /// stale ones so the map never shows dead stations.
  List<WeatherStation> _stationsInBounds(LatLngBounds bounds) {    final stations = <WeatherStation>[];
    int staleCount = 0;

    for (final s in discovered.values) {
      if (s.isStale) {
        staleCount++;
        continue;
      }
      if (!bounds.contains(LatLng(s.latitude, s.longitude))) continue;

      stations.add(WeatherStation(
        id: s.id,
        source: source,
        name: s.name,
        latitude: s.latitude,
        longitude: s.longitude,
        windData: s.windData,
        observationType: s.noData
            ? 'WU PWS (no wind data)'
            : s.qcStatus == 1
                ? 'WU PWS (QC passed)'
                : 'WU PWS',
        dataUrl: 'https://www.wunderground.com/dashboard/pws/${s.id}',
      ));
    }

    LoggingService.structured('WU_PWS_BBOX_FILTER', {
      'total_stations': _discoveredCount,
      'stale_skipped': staleCount,
      'filtered_count': stations.length,
      'bounds':
          '${bounds.south},${bounds.west},${bounds.north},${bounds.east}',
    });

    return stations;
  }

  /// Test seam for [_stationsInBounds]: converts the current discovery cache
  /// to stations without any network access.
  @visibleForTesting
  List<WeatherStation> stationsInBoundsForTest(LatLngBounds bounds) =>
      _stationsInBounds(bounds);

  /// Test seam for [_isViewportCovered].
  @visibleForTesting
  bool viewportCoveredForTest(LatLngBounds bounds, {LatLng? focusPoint}) =>
      _isViewportCovered(bounds, focusPoint);

  /// Test seam for [_lastProbePoint]; stamps the probe as just-made so the
  /// trust TTL passes.
  @visibleForTesting
  set lastProbePointForTest(LatLng? point) {
    _lastProbePoint = point;
    _lastProbeAt = point == null ? null : DateTime.now();
  }

  /// Test seam for [_lastProbeAt].
  @visibleForTesting
  set lastProbeAtForTest(DateTime? at) => _lastProbeAt = at;

  /// Wait so probe + reading calls together never exceed 30/minute.
  Future<void> _throttle() async {
    final now = DateTime.now();
    final elapsed = now.difference(_lastRequestAt);
    if (elapsed < _minRequestInterval) {
      await Future.delayed(_minRequestInterval - elapsed);
    }
    _lastRequestAt = DateTime.now();
  }

  static dynamic _at(dynamic list, int index) =>
      list is List && index < list.length ? list[index] : null;

  static double? _asDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static DateTime? _parseTime(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }

  static Map<String, dynamic>? _tryDecode(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      LoggingService.error('WU PWS: invalid JSON response', e);
      return null;
    }
  }

  /// Great-circle distance in km (haversine).
  @visibleForTesting
  double distanceKm(double lat1, double lon1, double lat2, double lon2) =>
      _distanceKm(lat1, lon1, lat2, lon2);

  double _distanceKm(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.asin(math.sqrt(a));
  }

  double _degToRad(double deg) => deg * math.pi / 180.0;
}

/// A station learned from a v3/location/near response.
///
/// Mutable so wind readings can be refreshed in place without rebuilding the
/// cache map.
class DiscoveredPwsStation {
  final String id;

  /// Identity/position fields are mutable so a re-probe can refresh them
  /// while keeping the object identity (and its reading state) intact.
  String? name;
  double latitude;
  double longitude;
  double? distanceKm;
  int? qcStatus;

  /// Distance from the probe point that discovered this station, reused as a
  /// rough "already covered" radius for gap probing.
  double coverageRadiusKm;

  WindData? windData;
  DateTime? readingFetchedAt;

  /// Set once a reading pass confirms the station reports no usable wind
  /// (HTTP 204, empty observations, or a record without wind). Session-only:
  /// not persisted, so a future session re-checks the station once.
  bool noData = false;

  /// Last known report time. Mutable: after a cache restore it is null
  /// (unknown, assumed alive) and the first successful reading sets it.
  DateTime? updateTimeUtc;

  DiscoveredPwsStation({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.distanceKm,
    required this.qcStatus,
    required this.updateTimeUtc,
    required this.coverageRadiusKm,
  });

  /// True when the station hasn't reported within the staleness cutoff -
  /// dead stations are dropped from the map.
  ///
  /// A null updateTimeUtc means freshness is UNKNOWN (fresh from a probe
  /// response that omitted it, or a cache restore) - assume alive and let the
  /// next reading pass stamp it. Treating unknown as stale made every
  /// restored station vanish from coverage AND from the map (seen live:
  /// 131 stations restored, PROBE_PLAN still reported known_stations=0).
  bool get isStale {
    final updated = updateTimeUtc;
    if (updated == null) return false;
    return DateTime.now().difference(updated) >
        MapConstants.wuStaleObservationCutoff;
  }

  /// Persisted form: identity + position only. Readings and timestamps are
  /// deliberately excluded - they age out and are re-fetched on demand.
  Map<String, dynamic> toJson() => {
        'id': id,
        if (name != null) 'name': name,
        'lat': latitude,
        'lon': longitude,
        'cov': coverageRadiusKm,
      };

  static DiscoveredPwsStation? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString();
    final lat = (json['lat'] as num?)?.toDouble();
    final lon = (json['lon'] as num?)?.toDouble();
    if (id == null || id.isEmpty || lat == null || lon == null) return null;
    return DiscoveredPwsStation(
      id: id,
      name: json['name']?.toString(),
      latitude: lat,
      longitude: lon,
      distanceKm: null,
      qcStatus: null,
      updateTimeUtc: null, // unknown after restore; will refresh on fetch
      coverageRadiusKm: (json['cov'] as num?)?.toDouble() ?? 0,
    );
  }
}
