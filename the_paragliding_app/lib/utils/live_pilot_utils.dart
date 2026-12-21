import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../data/models/live_pilot_position.dart';

const List<double> livePilotRadiusChoicesKm = [25, 50, 100, 200];
const double defaultLivePilotRadiusKm = 100;

const double _earthRadiusKm = 6371.0;

/// Great-circle distance in kilometres.
double livePilotDistanceKm(
  double latitude1,
  double longitude1,
  double latitude2,
  double longitude2,
) {
  final dLat = _radians(latitude2 - latitude1);
  final dLon = _radians(longitude2 - longitude1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_radians(latitude1)) *
          math.cos(_radians(latitude2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return _earthRadiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

double _radians(double degrees) => degrees * math.pi / 180.0;

/// The reference for displayed live-pilot distances and bearings.
///
/// It uses the user location when available, then the map center.
LatLng? livePilotDistanceReference({
  required LatLng? userLocation,
  required LatLng? mapCenter,
}) {
  return userLocation ?? mapCenter;
}

/// Initial bearing in degrees from the first point to the second.
///
/// 0 degrees is north, 90 is east, 180 is south, and 270 is west.
double livePilotBearingDegrees(
  double latitude1,
  double longitude1,
  double latitude2,
  double longitude2,
) {
  final phi1 = _radians(latitude1);
  final phi2 = _radians(latitude2);
  final deltaLon = _radians(longitude2 - longitude1);
  final y = math.sin(deltaLon) * math.cos(phi2);
  final x = math.cos(phi1) * math.sin(phi2) -
      math.sin(phi1) * math.cos(phi2) * math.cos(deltaLon);
  return (math.atan2(y, x) * 180.0 / math.pi + 360.0) % 360.0;
}

/// How far back the track can show airborne movement.
const Duration livePilotAirborneLookback = Duration(minutes: 2);

/// How far a pilot must move in that window to stay airborne.
const double livePilotAirborneDistanceKm = 0.2;

/// Up to two uppercase initials from a display name.
///
/// A single-word name gives one initial. A longer name gives the first
/// letter of the first word and the first letter of the last word.
String livePilotInitials(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  final initials = <String>[];
  for (final word in words) {
    for (final rune in word.runes) {
      final character = String.fromCharCode(rune);
      final upper = character.toUpperCase();
      if (RegExp(r'\d').hasMatch(character) || upper != character.toLowerCase()) {
        initials.add(upper);
        break;
      }
    }
  }
  if (initials.isEmpty) return '?';
  if (initials.length == 1) return initials.first;
  return '${initials.first}${initials.last}';
}

/// True when a valid groundspeed is below the takeoff speed threshold and
/// the recent track shows no airborne movement.
bool livePilotIsLanded(
  double? groundspeedKmh,
  double speedThresholdKmh, {
  List<LivePilotTrackPoint> track = const [],
  Duration? fixAge,
}) {
  if (groundspeedKmh == null || groundspeedKmh >= speedThresholdKmh) {
    return false;
  }
  final fresh = fixAge == null || fixAge <= livePilotAirborneLookback;
  if (fresh && livePilotTrackMovedRecently(track)) return false;
  return true;
}

/// True when the recent part of a SkyLines track moved at least
/// [minDistanceKm] in [lookback].
bool livePilotTrackMovedRecently(
  List<LivePilotTrackPoint> track, {
  Duration lookback = livePilotAirborneLookback,
  double minDistanceKm = livePilotAirborneDistanceKm,
}) {
  if (track.length < 2) return false;
  final latest = track.reduce(
    (a, b) => a.seconds >= b.seconds ? a : b,
  );
  final earliestSeconds = latest.seconds - lookback.inSeconds;
  for (final point in track) {
    if (point.seconds < earliestSeconds || point.seconds > latest.seconds) {
      continue;
    }
    final distance = livePilotDistanceKm(
      point.latitude,
      point.longitude,
      latest.latitude,
      latest.longitude,
    );
    if (distance >= minDistanceKm) return true;
  }
  return false;
}

/// The map explains an empty filtered result only after a successful live poll.
bool shouldShowNoLiveFilterNotice({
  required bool livePilotsEnabled,
  required bool filterActive,
  required bool liveDataLoaded,
  required bool hasMapCenter,
  required bool hasVisiblePilots,
}) {
  return livePilotsEnabled &&
      filterActive &&
      liveDataLoaded &&
      hasMapCenter &&
      !hasVisiblePilots;
}

/// Compact age text for live labels and panel rows.
String livePilotAgeLabelCompact(Duration age) {
  if (age.inSeconds < 60) return '${age.inSeconds}s ago';
  if (age.inMinutes < 60) return '${age.inMinutes}min ago';
  if (age.inHours < 24) return '${age.inHours}h ago';
  return '${age.inDays}d ago';
}

/// Compass name and rounded degrees for a heading, for example "NW · 314°".
String livePilotHeadingLabel(double headingDegrees) {
  final normalized = ((headingDegrees % 360) + 360) % 360;
  const points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  final index = ((normalized + 22.5) / 45).floor() % 8;
  return '${points[index]} · ${normalized.round() % 360}°';
}
