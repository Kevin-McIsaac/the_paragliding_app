import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/presentation/widgets/flyability_cell.dart';
import 'package:the_paragliding_app/presentation/widgets/wind_rose_widget.dart';

/// A cell's hover tooltip used to be text only, so the pilot had to hold the
/// direction in their head and compare it with the site's launchable sectors.
/// The tooltip now draws the site's wind rose at the header's own size, and
/// nothing else.
void main() {
  ParaglidingSite site({List<String> directions = const ['W', 'NW']}) {
    return ParaglidingSite(
      id: 1,
      name: 'Mount Bakewell',
      latitude: -34.0,
      longitude: 150.0,
      siteType: 'launch',
      windDirections: directions,
    );
  }

  final wind = WindData(
    speedKmh: 18,
    directionDegrees: 280,
    gustsKmh: 25,
    timestamp: DateTime(2026, 12, 4, 12),
  );

  Widget harness(ParaglidingSite which) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: FlyabilityCellWidget(
              windData: wind,
              site: which,
              maxWindSpeed: 25,
              cautionWindSpeed: 15,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> hover(WidgetTester tester) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byType(FlyabilityCellWidget)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('hovering a cell shows the header-sized wind rose and no sentence',
      (tester) async {
    await tester.pumpWidget(harness(site()));

    expect(find.byType(WindRoseWidget), findsNothing);
    await hover(tester);

    final rose = tester.widget<WindRoseWidget>(find.byType(WindRoseWidget));
    // The site header's rose is 72, so the hover copy reads the same size.
    expect(rose.size, 72);
    expect(rose.windDirection, 280);

    // The sentence repeated the cell's own speed and covered the date row.
    expect(find.textContaining('km/h from'), findsNothing);
  });

  testWidgets('a site with no launchable directions keeps the text tooltip only', (tester) async {
    await tester.pumpWidget(harness(site(directions: const [])));

    await hover(tester);

    expect(find.byType(WindRoseWidget), findsNothing);
    expect(find.textContaining('No wind directions defined'), findsOneWidget);
  });

  testWidgets('the removed sentence is still read by screen readers', (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(harness(site()));

    expect(find.bySemanticsLabel(RegExp('km/h from')), findsOneWidget);
    semantics.dispose();
  });
}
