import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/weather_station.dart';
import 'package:the_paragliding_app/data/models/weather_station_source.dart';
import 'package:the_paragliding_app/presentation/widgets/weather_station_marker.dart';
import 'package:the_paragliding_app/services/weather_providers/aviation_weather_center_provider.dart';
import 'package:the_paragliding_app/services/weather_providers/nws_weather_provider.dart';

Future<void> _openStationPopup(
  WidgetTester tester,
  WeatherStation station,
) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: Center(
          child: WeatherStationMarker(
            station: station,
            maxWindSpeed: 40,
            cautionWindSpeed: 25,
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.byType(WeatherStationMarker));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('weather popup uses one View More button and static source text', (
    tester,
  ) async {
    await _openStationPopup(
      tester,
      const WeatherStation(
        id: 'WA:009091',
        source: WeatherStationSource.bom,
        name: 'Inner Dolphin Pylon',
        latitude: -31.99,
        longitude: 115.83,
        dataUrl:
            'https://www.bom.gov.au/weatherstation/australia/western-australia/009091/accessible-observations',
      ),
    );

    expect(find.text('View page'), findsNothing);
    expect(find.text('Open in browser'), findsNothing);
    expect(find.byType(TextButton), findsNothing);

    final sourceText = find.text('Data: Australian Bureau of Meteorology');
    expect(sourceText, findsOneWidget);
    expect(tester.widget<Text>(sourceText).data, isNotNull);

    final viewMore = find.text('View More...');
    expect(viewMore, findsOneWidget);

    final outlinedButton = find.ancestor(
      of: viewMore,
      matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
    );
    expect(outlinedButton, findsOneWidget);
    expect(
      find.descendant(
        of: outlinedButton,
        matching: find.byIcon(Icons.public),
      ),
      findsOneWidget,
    );

    expect(
      tester.getTopLeft(viewMore).dy,
      lessThan(tester.getTopLeft(sourceText).dy),
    );

    final dialogCenterX = tester.getCenter(find.byType(Dialog)).dx;
    expect(tester.getCenter(outlinedButton).dx, closeTo(dialogCenterX, 0.5));
    expect(tester.getCenter(sourceText).dx, closeTo(dialogCenterX, 0.5));
  });

  testWidgets('AWC and NWS popups use the shared View More button', (
    tester,
  ) async {
    final stations = [
      (
        station: WeatherStation(
          id: 'YPPH',
          source: WeatherStationSource.awcMetar,
          name: 'Perth Airport',
          latitude: -31.94,
          longitude: 115.97,
          dataUrl: AviationWeatherCenterProvider.decodedMetarUrl('YPPH'),
        ),
        attribution: AviationWeatherCenterProvider.instance.attributionName,
      ),
      (
        station: WeatherStation(
          id: 'KSEA',
          source: WeatherStationSource.nws,
          name: 'Seattle-Tacoma',
          latitude: 47.45,
          longitude: -122.31,
          dataUrl: NwsWeatherProvider.instance.attributionUrl,
        ),
        attribution: NwsWeatherProvider.instance.attributionName,
      ),
    ];

    for (final entry in stations) {
      await _openStationPopup(tester, entry.station);

      expect(find.text('View More...'), findsOneWidget);
      expect(find.text('View page'), findsNothing);
      expect(find.text('Open in browser'), findsNothing);
      expect(
        find.text('Data: ${entry.attribution}'),
        findsOneWidget,
      );
    }
  });

  test('Aviation Weather Center page URL targets the decoded report', () {
    expect(
      AviationWeatherCenterProvider.decodedMetarUrl('YPPH'),
      'https://aviationweather.gov/data/metar/?decoded=1&ids=YPPH',
    );
  });
}
