@Timeout(Duration(seconds: 90))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:the_paragliding_app/data/datasources/database_helper.dart';

import 'helpers/test_helpers.dart';

/// The v5 -> v6 upgrade adds the live-pilot tables and keeps the flight log.
///
/// This drives the real openDatabase upgrade path, then opens the file again to
/// prove that sqflite recorded version 6.
void main() {
  late String dbPath;
  String? previousOverride;

  setUp(() async {
    await TestHelpers.initializeDatabaseForTesting();
    previousOverride = DatabaseHelper.databasePathOverride;
    dbPath = TestHelpers.fixturePath('live_pilot_v5_upgrade.db');
    await deleteDatabase(dbPath);
    await DatabaseHelper.instance.close();
    DatabaseHelper.databasePathOverride = dbPath;
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.databasePathOverride = previousOverride;
    await deleteDatabase(dbPath);
  });

  test('adds the pilot tables, keeps saved flights, and records v6', () async {
    final seed = await openDatabase(
      dbPath,
      version: 5,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE flights (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date TEXT NOT NULL,
            launch_time TEXT NOT NULL,
            landing_time TEXT NOT NULL,
            duration INTEGER NOT NULL
          )
        ''');
        await db.insert('flights', {
          'date': '2026-01-02',
          'launch_time': '2026-01-02T10:00:00Z',
          'landing_time': '2026-01-02T11:00:00Z',
          'duration': 3600,
        });
      },
    );
    expect(await seed.getVersion(), 5);
    await seed.close();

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

    final flights = await db.query('flights');
    expect(flights, hasLength(1));
    expect(flights.single['duration'], 3600);

    await DatabaseHelper.instance.close();
    final reopened = await DatabaseHelper.instance.database;
    expect(await reopened.getVersion(), 6);
    expect((await reopened.query('flights')).single['date'], '2026-01-02');
  });
}
