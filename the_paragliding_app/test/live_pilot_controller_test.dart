import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/data/models/tracked_pilot.dart';
import 'package:the_paragliding_app/services/live_pilot_controller.dart';
import 'package:the_paragliding_app/services/skylines/skylines_api_client.dart';

void main() {
  test('selecting a pilot requests path focus and keeps it visible', () {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.utc(2026, 1, 2, 12);
    LivePilotPathFocus? focus;
    final controller = LivePilotController(onPathFocus: (value) => focus = value);
    addTearDown(controller.dispose);

    controller.applyLiveUpdateForTest(
      SkyLinesLiveUpdate(
        latestFixes: {
          7: SkyLinesLatestFix(
            userId: 7,
            pilotName: 'Test Pilot',
            reportedAt: now,
            latitude: 47.2,
            longitude: 11.5,
            groundspeedKmh: 30,
          ),
        },
        profiles: const {7: SkyLinesProfile(trackingDelayMinutes: 0)},
        tracks: const {
          7: [
            LivePilotTrackPoint(latitude: 47.0, longitude: 11.5),
            LivePilotTrackPoint(latitude: 47.2, longitude: 11.5),
          ],
        },
        missingUserIds: const {},
      ),
    );
    controller.setTrackedPilotsForTest([
      const TrackedPilot(
        id: 42,
        displayName: 'Test Pilot',
        identifiers: [
          PilotIdentifier(source: PilotSource.skyLines, externalId: '7'),
        ],
      ),
    ]);
    controller.updateMapCenter(const LatLng(47.2, 11.5));

    expect(controller.visiblePilotSnapshots(now).single.lastValidSpeedKmh, 30);
    expect(controller.selectFromMap(7), isTrue);
    expect(controller.selectedPilotId, 7);
    expect(focus!.pilotId, 7);
    expect(focus!.points, hasLength(2));

    controller.updateMapCenter(const LatLng(0, 0));
    expect(
      controller.visiblePilotSnapshots(now).map((snapshot) => snapshot.pilotId),
      [7],
    );

    controller.clearSelection();
    expect(controller.visiblePilotSnapshots(now), isEmpty);
  });
}
