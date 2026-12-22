import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/data/models/tracked_pilot.dart';
import 'package:the_paragliding_app/services/skylines/skylines_api_client.dart';
import 'package:the_paragliding_app/utils/live_pilot_snapshot_builder.dart';

void main() {
  final now = DateTime.utc(2026, 1, 2, 12);

  SkyLinesLatestFix fix({
    int id = 7,
    String name = 'Test Pilot',
    double speed = 10,
  }) {
    return SkyLinesLatestFix(
      userId: id,
      pilotName: name,
      reportedAt: now.subtract(const Duration(seconds: 10)),
      latitude: 47.2,
      longitude: 11.5,
      altitudeMeters: 1500,
      groundspeedKmh: speed,
      headingDegrees: 245,
    );
  }

  TrackedPilot trackedPilot({LivePilotPosition? lastPosition}) {
    return TrackedPilot(
      id: 42,
      displayName: 'Saved Pilot',
      identifiers: const [
        PilotIdentifier(source: PilotSource.skyLines, externalId: '7'),
      ],
      lastPosition: lastPosition,
    );
  }

  LivePilotPosition savedPosition({
    double speed = 2,
    DateTime? reportedAt,
  }) {
    return LivePilotPosition(
      pilotId: 42,
      source: PilotSource.skyLines,
      sourceId: '7',
      latitude: 47.1,
      longitude: 11.5,
      groundspeedKmh: speed,
      reportedAt: reportedAt ?? now.subtract(const Duration(minutes: 5)),
      savedAt: now,
      trackingDelayMinutes: 4,
    );
  }

  test('builds selected and other live rows from one snapshot path', () {
    final latest = fix(speed: 10);
    final track = const [
      LivePilotTrackPoint(latitude: 47.0, longitude: 11.5),
      LivePilotTrackPoint(latitude: 47.2, longitude: 11.5),
    ];
    final builder = LivePilotSnapshotBuilder(
      latestFixes: {7: latest},
      profiles: const {7: SkyLinesProfile(trackingDelayMinutes: 5)},
      tracks: {7: track},
      lastValidSpeeds: const {7: 20},
      speedThresholdKmh: 9,
      now: now,
      trackedPilots: [trackedPilot(lastPosition: savedPosition())],
    );

    final other = builder.latestFixSnapshots().single;
    expect(other.displayName, 'Test Pilot');
    expect(other.lastValidSpeedKmh, 20);
    expect(other.isLanded, isFalse);
    expect(other.trackingDelayMinutes, 5);
    expect(other.track, hasLength(2));
    expect(other.pilotId, 7);
    expect(other.position!.pilotId, 7);
    expect(other.position!.groundspeedKmh, 10);

    final selected = builder.trackedPilotSnapshots().single;
    expect(selected.displayName, 'Saved Pilot');
    expect(selected.lastValidSpeedKmh, 20);
    expect(selected.isLanded, isFalse);
    expect(selected.trackingDelayMinutes, 5);
    expect(selected.track, hasLength(2));
    expect(selected.pilotId, 7);
    expect(selected.position!.pilotId, 42);
    expect(selected.position!.groundspeedKmh, 10);
  });

  test('falls back to saved position and speed without a live fix', () {
    final builder = LivePilotSnapshotBuilder(
      latestFixes: const {},
      profiles: const {},
      tracks: const {},
      lastValidSpeeds: const {},
      speedThresholdKmh: 9,
      now: now,
      trackedPilots: [trackedPilot(lastPosition: savedPosition(speed: 2))],
    );

    final selected = builder.trackedPilotSnapshots().single;
    expect(selected.displayName, 'Saved Pilot');
    expect(selected.lastValidSpeedKmh, 2);
    expect(selected.isLanded, isTrue);
    expect(selected.trackingDelayMinutes, 4);
    expect(selected.track, isEmpty);
    expect(selected.position!.pilotId, 42);
    expect(selected.position!.groundspeedKmh, 2);
  });

  test('a slow pilot with a fast track is still marked Landed', () {
    final builder = LivePilotSnapshotBuilder(
      latestFixes: {7: fix(speed: 1)},
      profiles: const {7: SkyLinesProfile(trackingDelayMinutes: 0)},
      tracks: const {
        7: [
          LivePilotTrackPoint(latitude: 47.0, longitude: 11.5),
          LivePilotTrackPoint(latitude: 47.3, longitude: 11.5),
        ],
      },
      lastValidSpeeds: const {},
      speedThresholdKmh: 9,
      now: now,
      trackedPilots: const [],
    );

    expect(builder.latestFixSnapshots().single.isLanded, isTrue);
  });
}
