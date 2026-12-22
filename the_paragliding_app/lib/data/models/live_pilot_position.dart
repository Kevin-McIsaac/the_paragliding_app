import 'pilot_source.dart';

/// The most recent position the app holds for a saved pilot.
class LivePilotPosition {
  const LivePilotPosition({
    required this.pilotId,
    required this.source,
    required this.sourceId,
    required this.latitude,
    required this.longitude,
    required this.reportedAt,
    required this.savedAt,
    this.altitudeMeters,
    this.groundspeedKmh,
    this.headingDegrees,
    this.trackingDelayMinutes = 0,
  });

  final int pilotId;
  final PilotSource source;
  final String sourceId;
  final double latitude;
  final double longitude;
  final double? altitudeMeters;
  final double? groundspeedKmh;
  final double? headingDegrees;

  /// Time of the position report from the source.
  final DateTime reportedAt;

  /// Time this app stored the report.
  final DateTime savedAt;

  /// Delay that the source applies before a report becomes visible.
  final int trackingDelayMinutes;
}

/// One point on a SkyLines track.
class LivePilotTrackPoint {
  const LivePilotTrackPoint({
    required this.latitude,
    required this.longitude,
  });

  final double latitude;
  final double longitude;
}