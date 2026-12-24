import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:the_paragliding_app/data/datasources/database_helper.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/live_pilot_snapshot.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/presentation/widgets/live_pilots_panel.dart';
import 'package:the_paragliding_app/services/database_service.dart';
import 'package:the_paragliding_app/services/skylines/skylines_api_client.dart';

import 'helpers/test_helpers.dart';

Future<void> _pumpFrames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) {
      await _pumpFrames(tester);
      return;
    }
  }
  fail('Timed out waiting for the expected widget.');
}

Future<void> _pumpUntilGone(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isEmpty) {
      await _pumpFrames(tester);
      return;
    }
  }
  fail('Timed out waiting for the widget to disappear.');
}

Future<void> _openHeaderMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('live_pilots_header_menu')));
  await tester.pumpAndSettle();
}

SkyLinesApiClient _searchClient(List<Map<String, Object?>> users) {
  return SkyLinesApiClient(
    baseUrl: 'https://example.test/api',
    client: MockClient((request) async {
      if (request.url.path == '/api/search') {
        return http.Response(jsonEncode({'results': users}), 200);
      }
      return http.Response('missing', 404);
    }),
  );
}

LivePilotSnapshot _snapshot({
  required int id,
  required String name,
  required double latitude,
  required double longitude,
  int altitude = 1000,
  double speed = 20,
}) {
  final now = DateTime.utc(2026, 1, 2, 12);
  return LivePilotSnapshot(
    pilotId: id,
    displayName: name,
    skyLinesUserId: id,
    now: now,
    trackingDelayMinutes: 0,
    isLanded: speed < 9,
    lastValidSpeedKmh: speed,
    position: LivePilotPosition(
      pilotId: id,
      source: PilotSource.skyLines,
      sourceId: id.toString(),
      latitude: latitude,
      longitude: longitude,
      altitudeMeters: altitude.toDouble(),
      groundspeedKmh: speed,
      headingDegrees: 90,
      reportedAt: now,
      savedAt: now,
    ),
  );
}

Widget _panelApp({
  SkyLinesApiClient? client,
  List<LivePilotSnapshot> livePilots = const [],
  required ValueListenable<LatLng?> mapCenter,
  ValueListenable<LatLng?>? distanceReference,
  bool locationUnknown = false,
  int? selectedPilotId,
  double panelWidth = 160,
  bool enabled = true,
  double radiusKm = 100,
  double speedThresholdKmh = 9,
  ValueChanged<bool>? onEnabledChanged,
  ValueChanged<double>? onRadiusChanged,
  ValueChanged<int>? onPilotSelected,
  VoidCallback? onPilotSelectionCleared,
  VoidCallback? onFiltersChanged,
  VoidCallback? onClose,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: panelWidth,
        height: 600,
        child: LivePilotsPanel(
          client: client,
          selectedPilotId: selectedPilotId,
          livePilots: livePilots,
          mapCenter: mapCenter,
          distanceReference: distanceReference ?? mapCenter,
          locationUnknown: locationUnknown,
          livePilotsEnabled: enabled,
          radiusKm: radiusKm,
          speedThresholdKmh: speedThresholdKmh,
          onClose: onClose ?? () {},
          onLivePilotsEnabledChanged: onEnabledChanged ?? (_) {},
          onRadiusChanged: onRadiusChanged ?? (_) {},
          onPilotSelected: onPilotSelected ?? (_) {},
          onPilotSelectionCleared: onPilotSelectionCleared ?? () {},
          onFiltersChanged: onFiltersChanged ?? () {},
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await TestHelpers.initializeDatabaseForTesting();
  });

  setUp(() async {
    await DatabaseHelper.instance.recreateDatabase();
  });

  testWidgets('shows the unfiltered empty state', (tester) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(client: _searchClient(const []), mapCenter: center),
    );
    await _pumpUntilFound(tester, find.text('No pilots'));

    expect(find.text('Selected pilots (0)'), findsOneWidget);
    expect(find.text('Other live pilots'), findsOneWidget);
    expect(find.text('No pilots'), findsNWidgets(2));
    expect(find.text('Live Pilots'), findsOneWidget);
    await _openHeaderMenu(tester);
    expect(find.text('Show Live Pilots'), findsOneWidget);
    expect(find.text('Search Radius (100 km)'), findsOneWidget);
    expect(find.text('Track All Nearby Pilots'), findsOneWidget);
    expect(find.text('How to Read Live Pilots'), findsOneWidget);
    expect(find.text('Add pilot'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('Live Pilots Are Off'), findsNothing);
  });

  testWidgets('overflow menu fits the phone width and opens the help sheet', (
    tester,
  ) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        panelWidth: 160,
      ),
    );
    await _pumpUntilFound(tester, find.text('Live Pilots'));

    await _openHeaderMenu(tester);
    await tester.tap(find.text('How to Read Live Pilots'));
    await tester.pumpAndSettle();

    expect(find.text('How to read Live Pilots'), findsOneWidget);
    expect(find.text('First line'), findsOneWidget);
    expect(find.text('Second line'), findsOneWidget);
    expect(find.text('Third line'), findsOneWidget);
    expect(find.text('Pilot Icon'), findsOneWidget);
    expect(find.text('Flying'), findsOneWidget);
    expect(find.text('Landed'), findsOneWidget);
    expect(find.text('No speed'), findsOneWidget);

    await tester.tap(find.byTooltip('Close help'));
    await tester.pumpAndSettle();

    expect(find.text('How to read Live Pilots'), findsNothing);
    expect(
      find.byKey(const ValueKey('live_pilots_header_menu')),
      findsOneWidget,
    );
  });

  testWidgets('sorts live pilots and shows the descriptor lines', (
    tester,
  ) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        livePilots: [
          _snapshot(id: 1, name: 'Gamma', latitude: 49.0, longitude: 11.0),
          _snapshot(id: 2, name: 'Beta', latitude: 47.05, longitude: 11.0),
          _snapshot(
            id: 3,
            name: 'Alpha',
            latitude: 47.01,
            longitude: 11.0,
            altitude: 1580,
            speed: 38,
          ),
        ],
      ),
    );
    await _pumpUntilFound(tester, find.textContaining('Alpha'));

    expect(find.textContaining('Beta'), findsOneWidget);
    expect(find.textContaining('Gamma'), findsNothing);
    expect(
      tester.getTopLeft(find.textContaining('Alpha')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Beta')).dy),
    );
    expect(find.text('1,580m, 38 km/h, 0s ago'), findsOneWidget);
    expect(find.textContaining('ago'), findsWidgets);
    expect(find.text('Flying'), findsNothing);
    expect(find.text('Landed'), findsNothing);

    expect(find.byType(Checkbox), findsNothing);
    expect(find.byKey(const ValueKey('live_pilot_navigate_2')), findsOneWidget);
    expect(find.byKey(const ValueKey('live_pilot_show_path_2')), findsNothing);
    expect(find.byKey(const ValueKey('live_pilot_navigate_3')), findsOneWidget);
    expect(find.byKey(const ValueKey('live_pilot_show_path_3')), findsNothing);
  });

  testWidgets(
    'Track All Nearby Pilots tracks pilots inside the radius and Clear Tracked Pilots clears them',
    (tester) async {
      final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
      addTearDown(center.dispose);
      await tester.pumpWidget(
        _panelApp(
          client: _searchClient(const []),
          mapCenter: center,
          livePilots: [
            _snapshot(id: 1, name: 'Gamma', latitude: 49.0, longitude: 11.0),
            _snapshot(id: 2, name: 'Beta', latitude: 47.05, longitude: 11.0),
            _snapshot(id: 3, name: 'Alpha', latitude: 47.01, longitude: 11.0),
          ],
        ),
      );
      await _pumpUntilFound(tester, find.textContaining('Alpha'));

      await _openHeaderMenu(tester);
      expect(find.text('Track All Nearby Pilots'), findsOneWidget);
      await tester.tap(find.text('Track All Nearby Pilots'));
      await _pumpUntilFound(tester, find.text('Selected pilots (2)'));
      await _openHeaderMenu(tester);
      expect(find.text('Clear Tracked Pilots'), findsOneWidget);

      var filters = await tester.runAsync(
        () => DatabaseService.instance.getTrackedPilots(),
      );
      expect(filters, hasLength(2));
      expect(filters!.map((pilot) => pilot.skyLinesUserId).toSet(), {2, 3});

      await tester.tap(find.text('Clear Tracked Pilots'));
      await _pumpUntilGone(tester, find.text('Selected pilots (2)'));
      await _openHeaderMenu(tester);
      expect(find.text('Track All Nearby Pilots'), findsOneWidget);

      filters = await tester.runAsync(
        () => DatabaseService.instance.getTrackedPilots(),
      );
      expect(filters, isEmpty);
    },
  );

  testWidgets('panel row status bars use the status colors', (tester) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        livePilots: [
          _snapshot(
            id: 1,
            name: 'Blue Pilot',
            latitude: 47.01,
            longitude: 11.0,
          ),
          _snapshot(
            id: 2,
            name: 'Green Pilot',
            latitude: 47.02,
            longitude: 11.0,
            speed: 0,
          ),
        ],
      ),
    );
    await _pumpUntilFound(tester, find.textContaining('Blue Pilot'));

    Color? statusColor(int id) {
      final bar = tester.widget<Container>(
        find.byKey(ValueKey('live_pilot_status_bar_$id')),
      );
      final decoration = bar.decoration;
      return decoration is BoxDecoration ? decoration.color : null;
    }

    expect(statusColor(1), Colors.blue);
    expect(statusColor(2), Colors.green);
    expect(find.text('BP'), findsNothing);
    expect(find.text('GP'), findsNothing);
    expect(find.byIcon(Icons.arrow_upward), findsNWidgets(2));
    expect(find.byKey(const ValueKey('live_pilot_navigate_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('live_pilot_show_path_1')), findsNothing);
    expect(find.byKey(const ValueKey('live_pilot_navigate_2')), findsOneWidget);
    expect(find.byKey(const ValueKey('live_pilot_show_path_2')), findsNothing);
    expect(find.byIcon(Icons.directions), findsNWidgets(2));
    expect(find.byIcon(Icons.visibility), findsNothing);

    final barRect = tester.getRect(
      find.byKey(const ValueKey('live_pilot_status_bar_1')),
    );
    final nameRect = tester.getRect(
      find.byKey(const ValueKey('live_pilot_name_1')),
    );
    final metricsRect = tester.getRect(
      find.byKey(const ValueKey('live_pilot_metrics_1')),
    );
    final thirdRect = tester.getRect(
      find.byKey(const ValueKey('live_pilot_third_line_1')),
    );
    expect(barRect.top, lessThanOrEqualTo(nameRect.top));
    expect(barRect.bottom, greaterThanOrEqualTo(thirdRect.bottom));
    expect(
      metricsRect.top - nameRect.top,
      closeTo(thirdRect.top - metricsRect.top, 1.5),
    );

    final distanceCenter = tester.getCenter(
      find.byKey(const ValueKey('live_pilot_distance_1')),
    );
    final bearingCenter = tester.getCenter(
      find.byKey(const ValueKey('live_pilot_bearing_1')),
    );
    final navigateCenter = tester.getCenter(
      find.byKey(const ValueKey('live_pilot_navigate_1')),
    );
    expect(distanceCenter.dy, closeTo(navigateCenter.dy, 0.5));
    expect(bearingCenter.dy, closeTo(navigateCenter.dy, 0.5));
  });

  testWidgets('a selected pilot highlights Show path and the icon clears it', (
    tester,
  ) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    var cleared = 0;
    final selected = <int>[];
    await tester.runAsync(() async {
      await DatabaseService.instance.addTrackedPilot(
        displayName: 'Blue Pilot',
        source: PilotSource.skyLines,
        externalId: '1',
      );
      await DatabaseService.instance.addTrackedPilot(
        displayName: 'Green Pilot',
        source: PilotSource.skyLines,
        externalId: '2',
      );
    });
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        selectedPilotId: 1,
        onPilotSelected: selected.add,
        onPilotSelectionCleared: () => cleared++,
        livePilots: [
          _snapshot(
            id: 1,
            name: 'Blue Pilot',
            latitude: 47.01,
            longitude: 11.0,
          ),
          _snapshot(
            id: 2,
            name: 'Green Pilot',
            latitude: 47.02,
            longitude: 11.0,
          ),
        ],
      ),
    );
    await _pumpUntilFound(tester, find.textContaining('Blue Pilot'));

    final selectedButton = tester.widget<IconButton>(
      find.byKey(const ValueKey('live_pilot_show_path_1')),
    );
    expect(selectedButton.isSelected, isTrue);
    expect(selectedButton.tooltip, 'Hide path');

    final unselectedButton = tester.widget<IconButton>(
      find.byKey(const ValueKey('live_pilot_show_path_2')),
    );
    expect(unselectedButton.isSelected, isFalse);
    expect(unselectedButton.tooltip, 'Show path');

    await tester.tap(
      find.byKey(const ValueKey('live_pilot_show_path_1')),
    );
    await tester.pumpAndSettle();

    expect(cleared, 1);
    expect(selected, isEmpty);
  });

  testWidgets('shows selected pilots above other live pilots', (tester) async {
    await tester.runAsync(() async {
      await DatabaseService.instance.addTrackedPilot(
        displayName: 'Alpha',
        source: PilotSource.skyLines,
        externalId: '7',
      );
      final offlineId = await DatabaseService.instance.addTrackedPilot(
        displayName: 'Offline',
        source: PilotSource.skyLines,
        externalId: '8',
      );
      await DatabaseService.instance.saveLivePilotPosition(
        LivePilotPosition(
          pilotId: offlineId,
          source: PilotSource.skyLines,
          sourceId: '8',
          latitude: 47.02,
          longitude: 11.0,
          altitudeMeters: 900,
          groundspeedKmh: 10,
          headingDegrees: 180,
          reportedAt: DateTime.utc(2026, 1, 1, 10),
          savedAt: DateTime.utc(2026, 1, 1, 10),
        ),
      );
    });

    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        livePilots: [
          _snapshot(
            id: 7,
            name: 'Alpha',
            latitude: 47.01,
            longitude: 11.0,
            altitude: 1580,
            speed: 38,
          ),
          _snapshot(id: 9, name: 'Beta', latitude: 47.05, longitude: 11.0),
        ],
      ),
    );
    await _pumpUntilFound(tester, find.text('Selected pilots (2)'));

    expect(find.text('Other live pilots'), findsOneWidget);
    expect(find.textContaining('Alpha'), findsOneWidget);
    expect(find.textContaining('Offline'), findsOneWidget);
    expect(find.textContaining('Beta'), findsOneWidget);
    expect(find.textContaining('900m, 10 km/h'), findsOneWidget);
    expect(find.textContaining('Last known:'), findsNothing);
    expect(find.textContaining('ago'), findsWidgets);

    expect(
      tester.getTopLeft(find.text('Selected pilots (2)')).dy,
      lessThan(tester.getTopLeft(find.text('Other live pilots')).dy),
    );
    expect(
      tester.getTopLeft(find.textContaining('Alpha')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Beta')).dy),
    );
  });

  testWidgets('tapping a live row tracks it and its menu selects it', (
    tester,
  ) async {
    final selected = <int>[];
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        livePilots: [
          _snapshot(id: 8, name: 'Beta', latitude: 47.05, longitude: 11.0),
        ],
        onPilotSelected: selected.add,
      ),
    );
    await _pumpUntilFound(tester, find.textContaining('Beta'));

    await tester.tap(find.text('Beta'));
    await _pumpUntilFound(tester, find.text('Selected pilots (1)'));
    expect(selected, isEmpty);

    final filters = await tester.runAsync(
      () => DatabaseService.instance.getTrackedPilots(),
    );
    expect(filters, hasLength(1));
    expect(filters!.single.skyLinesUserId, 8);

    await tester.tap(find.byKey(const ValueKey('live_pilot_show_path_8')));
    await tester.pumpAndSettle();

    expect(selected, [8]);
    expect(find.text('Beta'), findsOneWidget);
  });

  testWidgets('tapping a live row adds and removes a filter', (tester) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        livePilots: [
          _snapshot(id: 3, name: 'Alpha', latitude: 47.01, longitude: 11.0),
          _snapshot(id: 2, name: 'Beta', latitude: 47.05, longitude: 11.0),
        ],
      ),
    );
    await _pumpUntilFound(tester, find.textContaining('Alpha'));

    await tester.tap(find.text('Alpha'));
    await _pumpUntilFound(tester, find.text('Selected pilots (1)'));

    var filters = await tester.runAsync(
      () => DatabaseService.instance.getTrackedPilots(),
    );
    expect(filters, hasLength(1));
    expect(filters!.single.skyLinesUserId, 3);

    await tester.tap(find.text('Alpha'));
    await _pumpUntilGone(tester, find.text('Selected pilots (1)'));

    filters = await tester.runAsync(
      () => DatabaseService.instance.getTrackedPilots(),
    );
    expect(filters, isEmpty);
  });

  testWidgets('search adds and Clear Tracked Pilots clears a filtered pilot', (
    tester,
  ) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient([
          {'type': 'user', 'id': 7, 'name': 'Test Pilot'},
        ]),
        mapCenter: center,
      ),
    );
    await _pumpUntilFound(tester, find.text('No pilots'));

    await tester.enterText(find.byType(TextField), 'Test');
    await _pumpUntilFound(tester, find.text('Test Pilot'));
    expect(find.text('SkyLines · 7'), findsOneWidget);

    await tester.tap(find.text('Test Pilot'));
    await _pumpUntilFound(tester, find.byIcon(Icons.check_circle));

    var filters = await tester.runAsync(
      () => DatabaseService.instance.getTrackedPilots(),
    );
    expect(filters, hasLength(1));
    expect(filters!.single.skyLinesUserId, 7);

    await tester.enterText(find.byType(TextField), '');
    await _pumpUntilFound(tester, find.text('Selected pilots (1)'));
    expect(find.textContaining('Test Pilot'), findsOneWidget);

    await _openHeaderMenu(tester);
    expect(find.text('Clear Tracked Pilots'), findsOneWidget);
    await tester.tap(find.text('Clear Tracked Pilots'));
    await _pumpUntilGone(tester, find.text('Selected pilots (1)'));
    await _openHeaderMenu(tester);
    expect(find.text('Track All Nearby Pilots'), findsOneWidget);

    filters = await tester.runAsync(
      () => DatabaseService.instance.getTrackedPilots(),
    );
    expect(filters, isEmpty);
  });

  testWidgets('tapping a filtered row removes it', (tester) async {
    await tester.runAsync(() async {
      await DatabaseService.instance.addTrackedPilot(
        displayName: 'Alice',
        source: PilotSource.skyLines,
        externalId: '7',
      );
    });
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(client: _searchClient(const []), mapCenter: center),
    );
    await _pumpUntilFound(tester, find.text('Selected pilots (1)'));
    expect(find.textContaining('Alice'), findsOneWidget);

    await tester.tap(find.text('Alice'));
    await _pumpUntilGone(tester, find.text('Selected pilots (1)'));

    final filters = await tester.runAsync(
      () => DatabaseService.instance.getTrackedPilots(),
    );
    expect(filters, isEmpty);
  });

  testWidgets('shows no results when the search is empty', (tester) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(client: _searchClient(const []), mapCenter: center),
    );
    await _pumpUntilFound(tester, find.text('No pilots'));

    await tester.enterText(find.byType(TextField), 'Nobody');
    await _pumpUntilFound(tester, find.text('No pilots found'));
  });

  testWidgets('map centre changes update row distances', (tester) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        livePilots: [
          _snapshot(id: 2, name: 'Beta', latitude: 47.05, longitude: 11.0),
        ],
      ),
    );
    await _pumpUntilFound(tester, find.textContaining('Beta'));

    center.value = const LatLng(47.05, 11.0);
    await tester.pump();

    expect(find.text('0m'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.textContaining('Beta (0m'), findsNothing);
  });

  testWidgets(
    'warns when the user location is unknown and falls back to map distances',
    (tester) async {
      final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
      addTearDown(center.dispose);
      await tester.pumpWidget(
        _panelApp(
          client: _searchClient(const []),
          mapCenter: center,
          locationUnknown: true,
          livePilots: [
            _snapshot(id: 1, name: 'Alpha', latitude: 47.01, longitude: 11.0),
          ],
        ),
      );
      await _pumpUntilFound(tester, find.textContaining('Alpha'));

      expect(find.textContaining('Your location is unknown'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('live_pilot_location_warning')),
        findsOneWidget,
      );
      expect(find.text('1.1km'), findsOneWidget);
    },
  );

  testWidgets(
    'uses the user location for distance while the radius stays at the map center',
    (tester) async {
      final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
      final user = ValueNotifier<LatLng?>(const LatLng(47.05, 11.0));
      addTearDown(center.dispose);
      addTearDown(user.dispose);
      await tester.pumpWidget(
        _panelApp(
          client: _searchClient(const []),
          mapCenter: center,
          distanceReference: user,
          livePilots: [
            _snapshot(id: 1, name: 'Alpha', latitude: 47.05, longitude: 11.0),
          ],
        ),
      );
      await _pumpUntilFound(tester, find.textContaining('Alpha'));

      expect(find.textContaining('Your location is unknown'), findsNothing);
      expect(find.text('0m'), findsOneWidget);
      expect(find.text('5.6km'), findsNothing);
    },
  );

  testWidgets(
    'keeps the radius around the map center when the user location is elsewhere',
    (tester) async {
      final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
      final user = ValueNotifier<LatLng?>(const LatLng(47.3, 11.0));
      addTearDown(center.dispose);
      addTearDown(user.dispose);
      await tester.pumpWidget(
        _panelApp(
          client: _searchClient(const []),
          mapCenter: center,
          distanceReference: user,
          radiusKm: 25,
          livePilots: [
            _snapshot(id: 1, name: 'Alpha', latitude: 47.3, longitude: 11.0),
          ],
        ),
      );
      await _pumpUntilFound(tester, find.text('No pilots'));

      expect(find.textContaining('Alpha'), findsNothing);
    },
  );

  testWidgets('the overflow menu toggles live pilots and search radius', (
    tester,
  ) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    bool? enabledValue;
    double? radiusValue;
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        onEnabledChanged: (value) => enabledValue = value,
        onRadiusChanged: (value) => radiusValue = value,
      ),
    );
    await _pumpUntilFound(tester, find.text('No pilots'));

    await _openHeaderMenu(tester);
    expect(find.text('Search Radius (100 km)'), findsOneWidget);
    await tester.tap(find.text('Show Live Pilots'));
    await tester.pumpAndSettle();
    expect(enabledValue, isFalse);

    await _openHeaderMenu(tester);
    await tester.tap(find.text('Search Radius (100 km)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('200 km'));
    await tester.pumpAndSettle();
    expect(radiusValue, 200);
  });

  testWidgets('shows the off state when live pilots are disabled', (
    tester,
  ) async {
    final center = ValueNotifier<LatLng?>(const LatLng(47.0, 11.0));
    addTearDown(center.dispose);
    await tester.pumpWidget(
      _panelApp(
        client: _searchClient(const []),
        mapCenter: center,
        enabled: false,
      ),
    );
    await _pumpUntilFound(tester, find.text('Live Pilots Are Off'));
  });
}
