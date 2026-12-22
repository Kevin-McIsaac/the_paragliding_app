import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:the_paragliding_app/data/datasources/database_helper.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/data/models/tracked_pilot.dart';
import 'package:the_paragliding_app/services/database_service.dart';

import 'helpers/test_helpers.dart';

void main() {
  final service = DatabaseService.instance;

  setUpAll(() async {
    await TestHelpers.initializeDatabaseForTesting();
  });

  setUp(() async {
    await DatabaseHelper.instance.recreateDatabase();
  });

  test('stores and removes a filter entry with its position', () async {
    final id = await service.addTrackedPilot(
      displayName: 'Test Pilot',
      source: PilotSource.skyLines,
      externalId: '7',
    );

    var pilots = await service.getTrackedPilots();
    expect(pilots, hasLength(1));
    expect(pilots.single.id, id);
    expect(pilots.single.displayName, 'Test Pilot');
    expect(pilots.single.skyLinesId, '7');
    expect(pilots.single.skyLinesUserId, 7);
    expect(pilots.single.lastPosition, isNull);

    final now = DateTime.utc(2026, 1, 2, 3, 4, 5);
    await service.saveLivePilotPosition(LivePilotPosition(
      pilotId: id,
      source: PilotSource.skyLines,
      sourceId: '7',
      latitude: 47.2,
      longitude: 11.5,
      altitudeMeters: 1580,
      groundspeedKmh: 38,
      headingDegrees: 245,
      reportedAt: now.subtract(const Duration(seconds: 32)),
      savedAt: now,
      trackingDelayMinutes: 30,
    ));

    pilots = await service.getTrackedPilots();
    final position = pilots.single.lastPosition;
    expect(position, isNotNull);
    expect(position!.latitude, 47.2);
    expect(position.longitude, 11.5);
    expect(position.altitudeMeters, 1580);
    expect(position.groundspeedKmh, 38);
    expect(position.headingDegrees, 245);
    expect(position.trackingDelayMinutes, 30);
    expect(position.reportedAt, now.subtract(const Duration(seconds: 32)));
    expect(position.savedAt, now);

    await service.removeTrackedPilot(id);
    expect(await service.getTrackedPilots(), isEmpty);

    final db = await DatabaseHelper.instance.database;
    expect(await db.query('tracked_pilot_identifiers'), isEmpty);
    expect(await db.query('live_pilot_positions'), isEmpty);
  });

  test('rejects a duplicate source id', () async {
    await service.addTrackedPilot(
      displayName: 'First Pilot',
      source: PilotSource.skyLines,
      externalId: '7',
    );

    await expectLater(
      service.addTrackedPilot(
        displayName: 'Second Pilot',
        source: PilotSource.skyLines,
        externalId: '7',
      ),
      throwsA(isA<DuplicateTrackedPilotException>()),
    );
    expect(await service.getTrackedPilots(), hasLength(1));
  });

  test('clears every filter entry and its saved position', () async {
    final first = await service.addTrackedPilot(
      displayName: 'First Pilot',
      source: PilotSource.skyLines,
      externalId: '7',
    );
    await service.addTrackedPilot(
      displayName: 'Second Pilot',
      source: PilotSource.skyLines,
      externalId: '8',
    );
    await service.saveLivePilotPosition(LivePilotPosition(
      pilotId: first,
      source: PilotSource.skyLines,
      sourceId: '7',
      latitude: 47.2,
      longitude: 11.5,
      reportedAt: DateTime.utc(2026, 1, 2),
      savedAt: DateTime.utc(2026, 1, 2),
    ));

    await service.clearTrackedPilots();

    expect(await service.getTrackedPilots(), isEmpty);
    final db = await DatabaseHelper.instance.database;
    expect(await db.query('tracked_pilot_identifiers'), isEmpty);
    expect(await db.query('live_pilot_positions'), isEmpty);
  });

  test('fresh database has the v6 pilot tables', () async {
    final db = await DatabaseHelper.instance.database;
    expect(await db.getVersion(), 6);
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final names = tables.map((row) => row['name']).toSet();
    expect(
      names,
      containsAll([
        'tracked_pilots',
        'tracked_pilot_identifiers',
        'live_pilot_positions',
      ]),
    );
  });
}