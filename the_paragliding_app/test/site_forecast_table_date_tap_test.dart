import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/presentation/widgets/flyability_cell.dart';
import 'package:the_paragliding_app/presentation/widgets/site_forecast_table.dart';

/// The site page opens the model forecast window from a date header and from
/// a cell. The hour is the row label now, so each date is a single column
/// header. The header is two lines - the weekday over the day number - so a
/// narrow day column still reads as a date.
void main() {
  ParaglidingSite site() => const ParaglidingSite(
    id: 1,
    name: 'Mount Bakewell',
    latitude: -34.0,
    longitude: 150.0,
    windDirections: ['W'],
    siteType: 'launch',
  );

  DateTime day(int dayIndex) => DateTime.now().add(Duration(days: dayIndex));

  /// The first header line for a day, such as "Sat".
  String weekday(int dayIndex) => DateFormat('EEE').format(day(dayIndex));

  /// The second header line for a day, such as "6".
  String dayNumber(int dayIndex) => DateFormat('d').format(day(dayIndex));

  /// One day of hourly data with a value only at [hourIndex].
  Map<int, List<WindData?>> oneCell(int hourIndex) {
    final hourly = List<WindData?>.filled(13, null);
    hourly[hourIndex] = WindData(
      speedKmh: 12,
      directionDegrees: 270,
      gustsKmh: 18,
      precipitationMm: 0,
      timestamp: day(0),
    );
    return {0: hourly};
  }

  Widget harness({
    ValueChanged<int>? onDayTap,
    void Function(int dayIndex, int hourIndex)? onCellTap,
    Map<int, List<WindData?>> windDataByDay = const {},
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SiteForecastTable(
            site: site(),
            windDataByDay: windDataByDay,
            maxWindSpeed: 25,
            cautionWindSpeed: 15,
            onDayTap: onDayTap,
            onCellTap: onCellTap,
          ),
        ),
      ),
    );
  }

  testWidgets('a date tap reports its day index', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(harness(onDayTap: taps.add));

    // The hour is the row label, so each date is a single column header.
    // One plain table, so each label appears once.
    expect(find.text('Time'), findsOneWidget);
    expect(find.text('7h'), findsOneWidget);
    expect(find.text(weekday(0)), findsOneWidget);
    expect(find.text(dayNumber(0)), findsOneWidget);

    await tester.tap(find.text(weekday(0)));
    await tester.pump();
    await tester.tap(find.text(weekday(1)));
    await tester.pump();

    expect(taps, [0, 1]);
  });

  testWidgets('a cell tap reports its day and hour', (tester) async {
    final taps = <(int, int)>[];
    await tester.pumpWidget(
      harness(
        onCellTap: (dayIndex, hourIndex) => taps.add((dayIndex, hourIndex)),
        windDataByDay: oneCell(5),
      ),
    );

    // One filled cell, so the first flyability cell is 12:00 today.
    await tester.tap(find.byType(FlyabilityCellWidget).first);
    await tester.pump();

    expect(taps, [(0, 5)]);
  });

  testWidgets('without a callback the dates are inert', (tester) async {
    await tester.pumpWidget(harness());

    final inkWell = tester.widget<InkWell>(
      find
          .ancestor(of: find.text(weekday(0)), matching: find.byType(InkWell))
          .first,
    );

    expect(inkWell.onTap, isNull);
  });

  testWidgets('without a callback the filled cells are inert', (tester) async {
    await tester.pumpWidget(harness(windDataByDay: oneCell(5)));

    expect(
      find.ancestor(
        of: find.byType(FlyabilityCellWidget).first,
        matching: find.byType(InkWell),
      ),
      findsNothing,
    );
  });
}
