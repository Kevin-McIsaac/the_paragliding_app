import '../data/models/live_pilot_position.dart';
import '../data/models/live_pilot_snapshot.dart';
import '../data/models/pilot_source.dart';
import '../data/models/tracked_pilot.dart';
import '../services/skylines/skylines_api_client.dart';
import 'live_pilot_utils.dart';

/// Build the saved position for one latest SkyLines fix.
LivePilotPosition livePilotPositionFromFix({
  required SkyLinesLatestFix fix,
  required int pilotId,
  required int trackingDelayMinutes,
  required DateTime savedAt,
}) {
  return LivePilotPosition(
    pilotId: pilotId,
    source: PilotSource.skyLines,
    sourceId: fix.userId.toString(),
    latitude: fix.latitude,
    longitude: fix.longitude,
    altitudeMeters: fix.altitudeMeters,
    groundspeedKmh: fix.groundspeedKmh,
    headingDegrees: fix.headingDegrees,
    reportedAt: fix.reportedAt,
    savedAt: savedAt,
    trackingDelayMinutes: trackingDelayMinutes,
  );
}

/// Builds live-pilot snapshots from the current SkyLines and saved pilot data.
class LivePilotSnapshotBuilder {
  const LivePilotSnapshotBuilder({
    required this.latestFixes,
    required this.profiles,
    required this.tracks,
    required this.lastValidSpeeds,
    required this.speedThresholdKmh,
    required this.now,
    required this.trackedPilots,
  });

  final Map<int, SkyLinesLatestFix> latestFixes;
  final Map<int, SkyLinesProfile> profiles;
  final Map<int, List<LivePilotTrackPoint>> tracks;
  final Map<int, double> lastValidSpeeds;
  final double speedThresholdKmh;
  final DateTime now;
  final Iterable<TrackedPilot> trackedPilots;

  LivePilotPosition? positionForTrackedPilot(TrackedPilot pilot) {
    final skylineId = pilot.skyLinesUserId;
    if (skylineId == null) return null;
    final fix = latestFixes[skylineId];
    if (fix == null) return pilot.lastPosition;
    final delay = profiles[skylineId]?.trackingDelayMinutes ??
        pilot.lastPosition?.trackingDelayMinutes ??
        0;
    return livePilotPositionFromFix(
      fix: fix,
      pilotId: pilot.id,
      trackingDelayMinutes: delay,
      savedAt: now,
    );
  }

  LivePilotSnapshot? snapshotForTrackedPilot(TrackedPilot pilot) {
    final skylineId = pilot.skyLinesUserId;
    if (skylineId == null) return null;
    final position = positionForTrackedPilot(pilot);
    if (position == null) return null;
    final speed = lastValidSpeeds[skylineId] ?? position.groundspeedKmh;
    return LivePilotSnapshot(
      pilotId: skylineId,
      displayName: pilot.displayName,
      isLanded: livePilotIsLanded(speed, speedThresholdKmh),
      skyLinesUserId: skylineId,
      position: position,
      track: tracks[skylineId] ?? const <LivePilotTrackPoint>[],
      now: now,
      trackingDelayMinutes:
          profiles[skylineId]?.trackingDelayMinutes ??
          position.trackingDelayMinutes,
      lastValidSpeedKmh: speed,
    );
  }

  List<LivePilotSnapshot> trackedPilotSnapshots() {
    final snapshots = <LivePilotSnapshot>[];
    for (final pilot in trackedPilots) {
      final snapshot = snapshotForTrackedPilot(pilot);
      if (snapshot != null) snapshots.add(snapshot);
    }
    return snapshots;
  }

  LivePilotSnapshot snapshotForFix(SkyLinesLatestFix fix) {
    final skylineId = fix.userId;
    final delay = profiles[skylineId]?.trackingDelayMinutes ?? 0;
    final position = livePilotPositionFromFix(
      fix: fix,
      pilotId: skylineId,
      trackingDelayMinutes: delay,
      savedAt: now,
    );
    final speed = lastValidSpeeds[skylineId] ?? fix.groundspeedKmh;
    return LivePilotSnapshot(
      pilotId: skylineId,
      displayName:
          fix.pilotName.isEmpty ? 'SkyLines $skylineId' : fix.pilotName,
      isLanded: livePilotIsLanded(speed, speedThresholdKmh),
      skyLinesUserId: skylineId,
      position: position,
      track: tracks[skylineId] ?? const <LivePilotTrackPoint>[],
      now: now,
      trackingDelayMinutes: delay,
      lastValidSpeedKmh: speed,
    );
  }

  List<LivePilotSnapshot> latestFixSnapshots() =>
      latestFixes.values.map(snapshotForFix).toList(growable: false);

}
