import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/live_pilot_snapshot.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/presentation/widgets/live_pilot_initial.dart';
import 'package:the_paragliding_app/presentation/widgets/live_pilot_marker.dart';
import 'package:the_paragliding_app/utils/live_pilot_descriptor.dart';
import 'package:the_paragliding_app/utils/site_marker_utils.dart';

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
  bool selected = false,
  VoidCallback? onTap,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: LivePilotMarker(
            snapshot: snapshot,
            selected: selected,
            mapCenter: mapCenter,
            onTap: onTap,
          ),
        ),
      ),
    ),
  );
}

bool _hasInitialColor(WidgetTester tester, Color color) {
  return tester
      .widgetList<LivePilotInitial>(find.byType(LivePilotInitial))
      .any((mark) => mark.color == color);
}

void main() {
  testWidgets('marker shows only the two-letter initial and a blue flying mark',
      (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(),
      mapCenter: mapCenter,
    );

    expect(find.text('TP'), findsOneWidget);
    expect(find.textContaining('Test Pilot'), findsNothing);
    expect(find.text('1,580m, 38 km/h, 32s ago'), findsNothing);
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
    expect(_hasInitialColor(tester, Colors.blue), isTrue);
    expect(_hasInitialColor(tester, Colors.green), isFalse);
    final mark = tester.widget<LivePilotInitial>(
      find.byType(LivePilotInitial),
    );
    expect(mark.initials, 'TP');
    expect(mark.size, livePilotInitialMapSize);
  });

  testWidgets('a selected marker gets the accent ring', (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(),
      mapCenter: mapCenter,
      selected: true,
    );

    final hasAccentRing = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(LivePilotMarker),
            matching: find.byType(Container),
          ),
        )
        .any((container) {
      final decoration = container.decoration;
      if (decoration is! BoxDecoration) return false;
      final border = decoration.border;
      return border is Border && border.top.color == LivePilotMarker.accent;
    });
    expect(hasAccentRing, isTrue);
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

    expect(find.text('TP'), findsOneWidget);
    expect(find.text('Landed'), findsNothing);
    expect(find.text('1,580m, 0 km/h, 32s ago'), findsNothing);
    expect(_hasInitialColor(tester, Colors.green), isTrue);
    expect(_hasInitialColor(tester, Colors.blue), isFalse);
  });

  testWidgets('a pilot without a speed uses the neutral canopy', (tester) async {
    final mapCenter = ValueNotifier<LatLng?>(const LatLng(47.2, 11.5));
    addTearDown(mapCenter.dispose);
    await _pumpMarker(
      tester,
      snapshot: _snapshot(speed: null),
      mapCenter: mapCenter,
    );

    expect(find.text('TP'), findsOneWidget);
    expect(find.text('1,580m, —, 32s ago'), findsNothing);
    expect(_hasInitialColor(tester, Colors.blue), isFalse);
    expect(_hasInitialColor(tester, Colors.green), isFalse);
    expect(
      _hasInitialColor(tester, LivePilotStatus.unknown.color),
      isTrue,
    );
  });

  test('map live-pilot mark matches the site marker height', () {
    expect(livePilotInitialMapSize, SiteMarkerUtils.siteMarkerSize);
  });

  testWidgets('filtered pilot snapshot marks its filter state', (tester) async {
    final snapshot = _snapshot(isFiltered: true);
    expect(snapshot.isFiltered, isTrue);
    expect(snapshot.displayName, 'Test Pilot');
    expect(snapshot.skyLinesId, '7');
  });
}
