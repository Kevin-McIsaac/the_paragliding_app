import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/presentation/widgets/flyability_cell.dart';
import 'package:the_paragliding_app/presentation/widgets/wind_rose_widget.dart';

/// Forecast table cells are tap targets. They have no hover card: the card
/// covered the cells and interfered with the tap. The reading is still read
/// by screen readers.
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

  testWidgets('hovering a cell shows no card', (tester) async {
    await tester.pumpWidget(harness(site()));

    expect(find.byType(WindRoseWidget), findsNothing);
    await hover(tester);

    expect(find.byType(WindRoseWidget), findsNothing);
    expect(find.textContaining('km/h from'), findsNothing);
  });

  testWidgets('the reading is still read by screen readers', (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(harness(site()));

    expect(find.bySemanticsLabel(RegExp('km/h from')), findsOneWidget);
    semantics.dispose();
  });
}
