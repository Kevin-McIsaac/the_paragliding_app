import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:the_paragliding_app/data/models/guide.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/presentation/screens/model_forecast_screen.dart';
import 'package:the_paragliding_app/presentation/screens/site_details_screen.dart';
import 'package:the_paragliding_app/presentation/widgets/week_summary_table.dart';
import 'package:the_paragliding_app/services/pge_sites_database_service.dart';
import 'package:the_paragliding_app/utils/flyability_constants.dart';

/// A site name still opens the site page. A summary cell opens the model
/// forecast window for that site and day, because the window names both.
void main() {
  const site = ParaglidingSite(
    id: 9247,
    name: 'Manilla - Mt Borah - West launch',
    latitude: -30.6792,
    longitude: 150.6086,
    siteType: 'launch',
    windDirections: ['W', 'NW'],
  );

  Map<int, Map<String, List<WindData?>>> weekData() {
    final siteKey = generateSiteKey(site);
    final emptyDay = List<WindData?>.filled(13, null);
    return {
      for (var day = 0; day < 7; day++) day: {siteKey: emptyDay},
    };
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // The site page reads favourites and guide tabs on open.
    await PgeSitesDatabaseService.instance.initializeTables();
    await Guides.load();
  });

  Future<void> pumpSummary(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WeekSummaryTable(
              sites: const [site],
              windDataByDay: weekData(),
              maxWindSpeed: 25,
              cautionWindSpeed: 15,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> settleRoute(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('a site name opens the site page', (tester) async {
    await pumpSummary(tester);

    // The fixed-column overlay carries the second copy, and it is the one on
    // top, so it is the one a finger reaches.
    expect(find.text(site.name), findsNWidgets(2));
    await tester.tap(find.text(site.name).last);
    await settleRoute(tester);

    expect(find.byType(SiteDetailsScreen), findsOneWidget);
  });

  testWidgets('a summary cell opens the model window for that day', (
    tester,
  ) async {
    await pumpSummary(tester);

    // Day 0 is the first row.
    final cell = find.byKey(ValueKey('summary-${generateSiteKey(site)}-0'));
    expect(cell, findsOneWidget);

    await tester.tap(cell);
    await settleRoute(tester);

    final window = tester.widget<ModelForecastScreen>(
      find.byType(ModelForecastScreen),
    );
    expect(window.site.name, site.name);
    expect(window.initialHourIndex, isNull);
    expect(DateUtils.isSameDay(window.date, DateTime.now()), isTrue);
  });
}
