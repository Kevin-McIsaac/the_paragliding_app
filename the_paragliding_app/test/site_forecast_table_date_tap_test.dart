import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/presentation/widgets/site_forecast_table.dart';

/// The site page grows the model comparison from a date tap. Until now the
/// date column was the one part of the table with no tap target at all, and
/// the fixed-column overlay is what the finger actually lands on - so a cell
/// that is only tappable in the full table is a cell that is not tappable.
void main() {
  ParaglidingSite site() => const ParaglidingSite(
        id: 1,
        name: 'Mount Bakewell',
        latitude: -34.0,
        longitude: 150.0,
        windDirections: ['W'],
        siteType: 'launch',
      );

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

    // The fixed-column overlay carries a second copy of every date, and it is
    // the copy on top.
    expect(find.text('Today'), findsNWidgets(2));

    await tester.tap(find.text('Today').last);
    await tester.pump();
    await tester.tap(find.text('Tomorrow').last);
    await tester.pump();

    expect(taps, [0, 1]);
  });

  testWidgets('the open day is highlighted', (tester) async {
    await tester.pumpWidget(harness(selectedDayIndex: 0));

    final today = tester.widget<Text>(find.text('Today').last);
    final tomorrow = tester.widget<Text>(find.text('Tomorrow').last);

    expect(today.style?.fontWeight, FontWeight.bold);
    expect(tomorrow.style?.fontWeight, FontWeight.w500);
  });

  testWidgets('without a callback the dates are inert', (tester) async {
    await tester.pumpWidget(harness());

    final inkWell = tester.widget<InkWell>(
      find
          .ancestor(
            of: find.text('Today').last,
            matching: find.byType(InkWell),
          )
          .first,
    );

    expect(inkWell.onTap, isNull);
  });
}
