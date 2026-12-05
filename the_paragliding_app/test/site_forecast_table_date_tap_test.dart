import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/presentation/widgets/site_forecast_table.dart';

/// The site page grows the model comparison from a date tap. The hour is the
/// row label now, so each date is a single column header. The header is two
/// lines - the weekday over the day number - so a narrow day column still
/// reads as a date.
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

  Widget harness({ValueChanged<int>? onDayTap, int? selectedDayIndex}) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SiteForecastTable(
            site: site(),
            windDataByDay: const {},
            maxWindSpeed: 25,
            cautionWindSpeed: 15,
            onDayTap: onDayTap,
            selectedDayIndex: selectedDayIndex,
          ),
        ),
      ),
    );
  }

  testWidgets('a date tap reports its day index', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(harness(onDayTap: taps.add));

    // The hour is the row label, so each date is a single column header.
    // The fixed-column overlay carries only the hour labels.
    expect(find.text('Time'), findsNWidgets(2));
    expect(find.text('7h'), findsNWidgets(2));
    expect(find.text(weekday(0)), findsOneWidget);
    expect(find.text(dayNumber(0)), findsOneWidget);

    await tester.tap(find.text(weekday(0)));
    await tester.pump();
    await tester.tap(find.text(weekday(1)));
    await tester.pump();

    expect(taps, [0, 1]);
  });

  testWidgets('the open day is highlighted', (tester) async {
    await tester.pumpWidget(harness(selectedDayIndex: 0));

    final today = tester.widget<Text>(find.text(weekday(0)));
    final tomorrow = tester.widget<Text>(find.text(weekday(1)));

    expect(today.style?.fontWeight, FontWeight.bold);
    expect(tomorrow.style?.fontWeight, FontWeight.w500);
  });

  testWidgets('without a callback the dates are inert', (tester) async {
    await tester.pumpWidget(harness());

    final inkWell = tester.widget<InkWell>(
      find
          .ancestor(
            of: find.text(weekday(0)),
            matching: find.byType(InkWell),
          )
          .first,
    );

    expect(inkWell.onTap, isNull);
  });
}
