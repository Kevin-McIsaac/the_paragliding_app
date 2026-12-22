import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/presentation/widgets/common/map_settings_menu.dart';
import 'package:the_paragliding_app/utils/map_provider.dart';

void main() {
  testWidgets('map menu keeps Map Filters and omits the pilot filter', (tester) async {
    var mapFilterTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              MapSettingsMenu(
                selectedMapProvider: MapProvider.openStreetMap,
                onMapProviderSelected: (_) {},
                onRefreshAll: () {},
                onMapFilters: () => mapFilterTaps++,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    expect(find.text('Map Filters'), findsOneWidget);
    expect(find.text('Filter pilots'), findsNothing);
    expect(find.text('Live Pilots'), findsNothing);

    await tester.tap(find.text('Map Filters'));
    await tester.pumpAndSettle();

    expect(mapFilterTaps, 1);
  });
}
