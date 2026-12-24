import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/presentation/widgets/common/map_provider_menu_button.dart';
import 'package:the_paragliding_app/utils/map_provider.dart';

void main() {
  testWidgets('provider menu lists providers and reports selection', (tester) async {
    MapProvider? selectedProvider;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              MapProviderMenuButton(
                selectedMapProvider: MapProvider.openStreetMap,
                onMapProviderSelected: (provider) => selectedProvider = provider,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byTooltip('Map Provider'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.map));
    await tester.pumpAndSettle();
    expect(find.text('Map Filters'), findsNothing);
    expect(find.text('Refresh All'), findsNothing);
    for (final provider in MapProvider.values) {
      expect(find.text(provider.displayName), findsOneWidget);
    }

    await tester.tap(find.text(MapProvider.googleSatellite.displayName));
    await tester.pumpAndSettle();
    expect(selectedProvider, MapProvider.googleSatellite);
  });
}
