import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/live_pilot_snapshot.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/presentation/widgets/live_pilot_canopy.dart';
import 'package:the_paragliding_app/presentation/widgets/live_pilot_marker.dart';
import 'package:the_paragliding_app/utils/live_pilot_descriptor.dart';
import 'package:the_paragliding_app/utils/live_pilot_utils.dart';

LivePilotSnapshot _snapshot({
  Duration age = const Duration(seconds: 32),
  int delayMinutes = 0,
  bool isFiltered = false,
  bool isLanded = false,
  double? speed = 38,
}) {
  final now = DateTime.utc(2026, 1, 2, 12);
  return LivePilotSnapshot(
    pilotId: 7,
    displayName: 'Test Pilot',
    isFiltered: isFiltered,
    isLanded: isLanded,
    skyLinesUserId: 7,
    now: now,
    trackingDelayMinutes: delayMinutes,
    lastValidSpeedKmh: speed,
    position: LivePilotPosition(
      pilotId: 7,
      source: PilotSource.skyLines,
      sourceId: '7',
      latitude: 47.2,
      longitude: 11.5,
      altitudeMeters: 1580,
      groundspeedKmh: speed,
      headingDegrees: 245,
      reportedAt: now.subtract(age),
      savedAt: now,
      trackingDelayMinutes: delayMinutes,
    ),
  );
}

Future<void> _pumpMarker(
  WidgetTester tester, {
  required LivePilotSnapshot snapshot,
  required ValueNotifier<LatLng?> mapCenter,
  VoidCallback? onTap,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: LivePilotMarker(
            snapshot: snapshot,
            mapCenter: mapCenter,
            onTap: onTap,
          ),
        ),
      ),
    ),
  );
}

bool _hasCanopyColor(WidgetTester tester, Color color) {
  return tester
      .widgetList<LivePilotCanopy>(find.byType(LivePilotCanopy))
      .any((canopy) => canopy.color == color);
}

void main() {
  testWidgets('marker shows the two-line descriptor and a blue flying canopy',
      (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(),
      mapCenter: mapCenter,
    );

    expect(find.text('Test Pilot (0m)'), findsOneWidget);
    expect(find.text('1,580m, 38 km/h, 32s ago'), findsOneWidget);
    expect(find.text('Flying'), findsNothing);
    expect(find.byIcon(Icons.location_on), findsNothing);
    expect(find.byIcon(Icons.paragliding), findsNothing);
    expect(
      find.descendant(
        of: find.byType(LivePilotMarker),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(_hasCanopyColor(tester, Colors.blue), isTrue);
    expect(_hasCanopyColor(tester, Colors.green), isFalse);
    expect(
      tester.widget<LivePilotCanopy>(find.byType(LivePilotCanopy)).size,
      livePilotCanopyMapSize,
    );
  });

  testWidgets('marker distance follows the map centre', (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(48.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(),
      mapCenter: mapCenter,
    );

    final firstDistance = livePilotLabelDistanceLabel(
      livePilotDistanceKm(48.2, 11.5, 47.2, 11.5),
    );
    expect(find.text('Test Pilot ($firstDistance)'), findsOneWidget);

    mapCenter.value = const LatLng(47.2, 11.5);
    await tester.pump();

    expect(find.text('Test Pilot (0m)'), findsOneWidget);
  });

  testWidgets('marker tap selects the pilot', (tester) async {
    var taps = 0;
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(),
      mapCenter: mapCenter,
      onTap: () => taps++,
    );

    await tester.tap(find.byType(LivePilotMarker));
    await tester.pump();

    expect(taps, 1);
  });

  testWidgets('a landed marker uses a green canopy', (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(isLanded: true, speed: 0),
      mapCenter: mapCenter,
    );

    expect(find.text('Test Pilot (0m)'), findsOneWidget);
    expect(find.text('1,580m, 0 km/h, 32s ago'), findsOneWidget);
    expect(find.text('Landed'), findsNothing);
    expect(_hasCanopyColor(tester, Colors.green), isTrue);
    expect(_hasCanopyColor(tester, Colors.blue), isFalse);
  });

  testWidgets('a pilot without a speed uses the neutral canopy', (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(speed: null),
      mapCenter: mapCenter,
    );

    expect(find.text('Test Pilot (0m)'), findsOneWidget);
    expect(find.text('1,580m, —, 32s ago'), findsOneWidget);
    expect(_hasCanopyColor(tester, Colors.blue), isFalse);
    expect(_hasCanopyColor(tester, Colors.green), isFalse);
    expect(
      _hasCanopyColor(tester, LivePilotStatus.unknown.color),
      isTrue,
    );
  });

  testWidgets('filtered pilot snapshot marks its filter state', (tester) async {
    final snapshot = _snapshot(isFiltered: true);
    expect(snapshot.isFiltered, isTrue);
    expect(snapshot.displayName, 'Test Pilot');
    expect(snapshot.skyLinesId, '7');
  });
}
