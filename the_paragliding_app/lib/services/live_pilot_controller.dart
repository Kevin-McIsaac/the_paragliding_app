import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/live_pilot_position.dart';
import '../data/models/live_pilot_snapshot.dart';
import '../data/models/tracked_pilot.dart';
import '../utils/live_pilot_snapshot_builder.dart';
import '../utils/live_pilot_utils.dart';
import '../utils/preferences_helper.dart';
import 'database_service.dart';
import 'live_pilot_poller.dart';
import 'logging_service.dart';
import 'skylines/skylines_api_client.dart';

/// A request to fit the map around one selected pilot's track.
class LivePilotPathFocus {
  const LivePilotPathFocus({
    required this.pilotId,
    required this.points,
    this.fallbackPoint,
  });

  final int pilotId;
  final List<LatLng> points;
  final LatLng? fallbackPoint;
}

/// Owns live-pilot polling, snapshots, visibility, and selection state.
class LivePilotController extends ChangeNotifier {
  LivePilotController({
    SkyLinesApiClient? client,
    this.onWarning,
    this.onPathFocus,
  }) : _client = client;

  static const String _enabledKey = 'nearby_sites_live_pilots_enabled';
  static const String _radiusKey = 'nearby_sites_live_pilot_radius_km';

  /// Called once for each new polling-error episode.
  final VoidCallback? onWarning;

  /// Called when a selected pilot should fit the map.
  final ValueChanged<LivePilotPathFocus>? onPathFocus;

  final DatabaseService _database = DatabaseService.instance;
  final ValueNotifier<LatLng?> _mapCenter = ValueNotifier(null);
  final ValueNotifier<LatLng?> _distanceReference = ValueNotifier(null);

  final Map<int, SkyLinesLatestFix> _latestFixes = {};
  final Map<int, SkyLinesProfile> _profiles = {};
  final Map<int, List<LivePilotTrackPoint>> _tracks = {};
  final Set<int> _visibleIds = {};
  final Map<int, double> _lastValidSpeeds = {};

  SkyLinesApiClient? _client;
  LivePilotPoller? _poller;
  List<TrackedPilot> _trackedPilots = [];
  LatLng? _mapCenterPosition;
  LatLng? _userLocation;
  bool _enabled = true;
  bool _foreground = true;
  bool _dataLoaded = false;
  bool _warningShown = false;
  bool _disposed = false;
  bool _initialized = false;
  double _radiusKm = defaultLivePilotRadiusKm;
  double _speedThresholdKmh = PreferencesHelper.defaultDetectionSpeedThreshold;
  int? _selectedPilotId;

  bool get enabled => _enabled;
  bool get dataLoaded => _dataLoaded;
  bool get hasTrackedPilots => _trackedPilots.isNotEmpty;
  double get radiusKm => _radiusKm;
  double get speedThresholdKmh => _speedThresholdKmh;
  int? get selectedPilotId => _selectedPilotId;
  ValueListenable<LatLng?> get mapCenter => _mapCenter;
  ValueListenable<LatLng?> get distanceReference => _distanceReference;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_enabledKey) ?? true;
      final radius = _validRadius(
        prefs.getDouble(_radiusKey) ?? defaultLivePilotRadiusKm,
      );
      final threshold = await PreferencesHelper.getDetectionSpeedThreshold();
      final pilots = await _database.getTrackedPilots();
      if (_disposed) return;

      _enabled = enabled;
      _radiusKm = radius;
      _speedThresholdKmh = threshold;
      _trackedPilots = pilots;
      _seedLastValidSpeeds(pilots);
      _refreshVisibleLivePilotIds();
      _restartPolling();
      notifyListeners();
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to initialize live pilots',
        error,
        stackTrace,
      );
    }
  }

  Future<void> reloadTrackedPilots() async {
    try {
      final pilots = await _database.getTrackedPilots();
      if (_disposed) return;
      _seedLastValidSpeeds(pilots);
      _trackedPilots = pilots;
      _refreshVisibleLivePilotIds();
      _restartPolling();
      notifyListeners();
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to reload tracked pilots',
        error,
        stackTrace,
      );
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (enabled == _enabled) return;
    _enabled = enabled;
    if (!enabled) {
      _selectedPilotId = null;
      _visibleIds.clear();
    }
    _restartPolling();
    if (enabled) _refreshVisibleLivePilotIds();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);
    LoggingService.action('LivePilots', 'visibility', {'enabled': enabled});
    if (!_disposed) notifyListeners();
  }

  Future<void> setRadius(double radius) async {
    if (radius == _radiusKm) return;
    _radiusKm = radius;
    _refreshVisibleLivePilotIds();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_radiusKey, radius);
    LoggingService.action('LivePilots', 'radius', {'radius_km': radius});
    if (!_disposed) notifyListeners();
  }

  void setForeground(bool foreground) {
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      _restartPolling();
      unawaited(_refreshSpeedThreshold());
    } else {
      _poller?.stop();
    }
  }

  void updateMapCenter(LatLng? center) {
    if (_mapCenterPosition == center) return;
    _mapCenterPosition = center;
    if (_mapCenter.value != center) _mapCenter.value = center;
    _updateDistanceReference();
    final visibleChanged = _refreshVisibleLivePilotIds();
    if (visibleChanged && !_disposed) notifyListeners();
  }

  void updateUserLocation(LatLng? userLocation) {
    if (_userLocation == userLocation) return;
    _userLocation = userLocation;
    _updateDistanceReference();
    if (!_disposed) notifyListeners();
  }

  List<LivePilotSnapshot> latestSnapshots(DateTime now) {
    return _builder(now).latestFixSnapshots();
  }

  List<LivePilotSnapshot> visiblePilotSnapshots(DateTime now) {
    return _builder(now)
        .trackedPilotSnapshots()
        .where((snapshot) => _visibleIds.contains(snapshot.pilotId))
        .toList(growable: false);
  }

  bool selectFromMap(int pilotId) {
    if (!_enabled || !_visibleIds.contains(pilotId)) return false;
    _selectedPilotId = pilotId;
    notifyListeners();
    _requestPathFocus(pilotId);
    return true;
  }

  bool selectFromPanel(int pilotId) {
    if (!_enabled || !_latestFixes.containsKey(pilotId)) return false;
    _selectedPilotId = pilotId;
    notifyListeners();
    _requestPathFocus(pilotId);
    return true;
  }

  @visibleForTesting
  void setTrackedPilotsForTest(Iterable<TrackedPilot> pilots) {
    _trackedPilots = pilots.toList(growable: false);
  }

  @visibleForTesting
  void applyLiveUpdateForTest(SkyLinesLiveUpdate update) {
    _applyUpdate(update);
  }

  void clearSelection() {
    if (_selectedPilotId == null) return;
    _selectedPilotId = null;
    _refreshVisibleLivePilotIds();
    notifyListeners();
  }

  void _requestPathFocus(int pilotId) {
    final track = _tracks[pilotId] ?? const <LivePilotTrackPoint>[];
    final points = track
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList(growable: false);
    final fix = _latestFixes[pilotId];
    final fallbackPoint = fix == null ? null : LatLng(fix.latitude, fix.longitude);
    if (points.isEmpty && fallbackPoint == null) return;
    onPathFocus?.call(
      LivePilotPathFocus(
        pilotId: pilotId,
        points: points,
        fallbackPoint: fallbackPoint,
      ),
    );
  }

  LivePilotSnapshotBuilder _builder(DateTime now) {
    return LivePilotSnapshotBuilder(
      latestFixes: _latestFixes,
      profiles: _profiles,
      tracks: _tracks,
      lastValidSpeeds: _lastValidSpeeds,
      speedThresholdKmh: _speedThresholdKmh,
      now: now,
      trackedPilots: _trackedPilots,
    );
  }

  Set<int> _computeVisibleLivePilotIds() {
    if (!_enabled || _trackedPilots.isEmpty) return {};
    final center = _mapCenterPosition;
    if (center == null) return {};
    final builder = _builder(DateTime.now().toUtc());
    final result = <int>{};
    for (final pilot in _trackedPilots) {
      final skylineId = pilot.skyLinesUserId;
      if (skylineId == null) continue;
      final position = builder.positionForTrackedPilot(pilot);
      if (position == null) continue;
      final distanceKm = livePilotDistanceKm(
        center.latitude,
        center.longitude,
        position.latitude,
        position.longitude,
      );
      if (distanceKm <= _radiusKm) result.add(skylineId);
    }
    final selected = _selectedPilotId;
    if (selected != null &&
        _trackedPilots.any((pilot) => pilot.skyLinesUserId == selected)) {
      result.add(selected);
    }
    return result;
  }

  bool _refreshVisibleLivePilotIds() {
    final next = _computeVisibleLivePilotIds();
    final selected = _selectedPilotId;
    final selectionVisible = selected == null || next.contains(selected);
    if (next.length == _visibleIds.length &&
        next.containsAll(_visibleIds) &&
        selectionVisible) {
      return false;
    }
    _visibleIds
      ..clear()
      ..addAll(next);
    if (!selectionVisible) _selectedPilotId = null;
    return true;
  }

  void _restartPolling() {
    _poller?.stop();
    _poller = null;
    if (!_enabled || !_foreground || _disposed) return;

    final ids = _trackedPilots
        .map((pilot) => pilot.skyLinesUserId)
        .whereType<int>()
        .toSet()
        .toList()
      ..sort();

    _client ??= SkyLinesApiClient();
    final poller = LivePilotPoller(
      client: _client!,
      userIds: ids,
      onUpdate: _applyUpdate,
      onError: _handlePollError,
    );
    _poller = poller;
    poller.start();
  }

  Future<void> _refreshSpeedThreshold() async {
    try {
      final threshold = await PreferencesHelper.getDetectionSpeedThreshold();
      if (_disposed || threshold == _speedThresholdKmh) return;
      _speedThresholdKmh = threshold;
      notifyListeners();
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to load the live speed threshold',
        error,
        stackTrace,
      );
    }
  }

  void _seedLastValidSpeeds(Iterable<TrackedPilot> pilots) {
    for (final pilot in pilots) {
      final skylineId = pilot.skyLinesUserId;
      final speed = pilot.lastPosition?.groundspeedKmh;
      if (skylineId != null && speed != null) {
        _lastValidSpeeds.putIfAbsent(skylineId, () => speed);
      }
    }
  }

  void _applyUpdate(SkyLinesLiveUpdate update) {
    if (_disposed) return;
    unawaited(_refreshSpeedThreshold());
    final now = DateTime.now().toUtc();
    final toSave = <LivePilotPosition>[];
    if (_trackedPilots.isNotEmpty) {
      final incoming = LivePilotSnapshotBuilder(
        latestFixes: update.latestFixes,
        profiles: update.profiles,
        tracks: update.tracks,
        lastValidSpeeds: _lastValidSpeeds,
        speedThresholdKmh: _speedThresholdKmh,
        now: now,
        trackedPilots: _trackedPilots,
      );
      for (final pilot in _trackedPilots) {
        final skylineId = pilot.skyLinesUserId;
        if (skylineId == null || !update.latestFixes.containsKey(skylineId)) {
          continue;
        }
        final position = incoming.positionForTrackedPilot(pilot);
        if (position != null) toSave.add(position);
      }
    }

    _warningShown = false;
    for (final entry in update.latestFixes.entries) {
      final speed = entry.value.groundspeedKmh;
      if (speed != null) _lastValidSpeeds[entry.key] = speed;
    }
    _latestFixes
      ..clear()
      ..addAll(update.latestFixes);
    _tracks
      ..clear()
      ..addAll(update.tracks);
    _profiles
      ..clear()
      ..addAll(update.profiles);
    _dataLoaded = true;
    _refreshVisibleLivePilotIds();
    notifyListeners();
    for (final position in toSave) {
      unawaited(_saveLivePilotPosition(position));
    }
  }

  void _handlePollError(Object error) {
    if (_disposed || _warningShown) return;
    _warningShown = true;
    LoggingService.warning('SkyLines live poll failed: $error');
    onWarning?.call();
    notifyListeners();
  }

  Future<void> _saveLivePilotPosition(LivePilotPosition position) async {
    try {
      await _database.saveLivePilotPosition(position);
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to save live pilot position',
        error,
        stackTrace,
      );
    }
  }

  void _updateDistanceReference() {
    final reference = livePilotDistanceReference(
      userLocation: _userLocation,
      mapCenter: _mapCenterPosition,
    );
    if (_distanceReference.value != reference) {
      _distanceReference.value = reference;
    }
  }

  double _validRadius(double value) {
    return livePilotRadiusChoicesKm.contains(value)
        ? value
        : defaultLivePilotRadiusKm;
  }

  @override
  void dispose() {
    _disposed = true;
    _poller?.stop();
    _client?.close();
    _mapCenter.dispose();
    _distanceReference.dispose();
    super.dispose();
  }
}
