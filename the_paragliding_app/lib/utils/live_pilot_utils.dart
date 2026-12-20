import 'dart:math' as math;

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

/// True when a valid groundspeed is below the takeoff speed threshold.
bool livePilotIsLanded(double? groundspeedKmh, double speedThresholdKmh) {
  return groundspeedKmh != null && groundspeedKmh < speedThresholdKmh;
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
