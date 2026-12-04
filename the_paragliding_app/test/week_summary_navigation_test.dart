import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/guide.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/presentation/screens/site_details_screen.dart';
import 'package:the_paragliding_app/presentation/widgets/week_summary_table.dart';
import 'package:the_paragliding_app/services/pge_sites_database_service.dart';
import 'package:the_paragliding_app/utils/flyability_constants.dart';

/// The forecast has one way into a site: its page. A site name and a summary
/// cell both go there, and the cell additionally asks the page to open that
/// day's model comparison. Before this, the two controls expanded two
/// different inline tables and neither could reach the site.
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
    return {for (var day = 0; day < 7; day++) day: {siteKey: emptyDay}};
  }

  setUp(() async {
    // The pushed page reads favourites and guide tabs on open.
    await PgeSitesDatabaseService.instance.initializeTables();
    await Guides.load();
  });

  Future<void> pumpSummary(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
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
    ));
  }

  Future<void> settleRoute(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('a site name opens the site page with no comparison', (tester) async {
    await pumpSummary(tester);

    // The fixed-column overlay carries the second copy, and it is the one on
    // top, so it is the one a finger reaches.
    expect(find.text(site.name), findsNWidgets(2));
    await tester.tap(find.text(site.name).last);
    await settleRoute(tester);

    final page = tester.widget<SiteDetailsScreen>(find.byType(SiteDetailsScreen));
    expect(page.initialComparisonDayIndex, isNull);
  });

  testWidgets('a summary cell opens that site page with its day comparison', (tester) async {
    await pumpSummary(tester);

    final cells = find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          (widget.message ?? '').contains('Tap to open this site and compare models'),
    );
    expect(cells, findsNWidgets(7));

    // Day 0 is the first row.
    await tester.tap(cells.first);
    await settleRoute(tester);

    final page = tester.widget<SiteDetailsScreen>(find.byType(SiteDetailsScreen));
    expect(page.initialComparisonDayIndex, 0);
  });
}
