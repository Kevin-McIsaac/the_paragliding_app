import 'live_pilot_position.dart';

/// One live pilot, calculated for one instant.
///
/// A snapshot can come from a saved filter entry or from the latest live
/// data. It does not need a database row of its own.
class LivePilotSnapshot {
  const LivePilotSnapshot({
    required this.pilotId,
    required this.displayName,
    required this.now,
    required this.trackingDelayMinutes,
    this.isFiltered = false,
    this.isLanded = false,
    this.skyLinesUserId,
    this.position,
    this.track = const [],
    this.lastValidSpeedKmh,
  });

  /// Stable identity for this overlay. For SkyLines data this is the user id.
  final int pilotId;
  final String displayName;
  final bool isFiltered;

  /// True when the last valid groundspeed is below the takeoff speed
  /// threshold and the recent track shows no airborne movement.
  final bool isLanded;

  final int? skyLinesUserId;
  final LivePilotPosition? position;
  final List<LivePilotTrackPoint> track;
  final DateTime now;
  final int trackingDelayMinutes;

  /// The most recent non-null groundspeed reading for this pilot.
  final double? lastValidSpeedKmh;

  String? get skyLinesId => skyLinesUserId?.toString();

  double? get latitude => position?.latitude;
  double? get longitude => position?.longitude;

  bool get hasPosition => position != null;

  /// The configured source delay makes the position older than the clock reads.
  bool get isDelayed => trackingDelayMinutes > 0;

  Duration? get age {
    final p = position;
    if (p == null) return null;
    final age = now.difference(p.reportedAt);
    return age.isNegative ? Duration.zero : age;
  }
}
