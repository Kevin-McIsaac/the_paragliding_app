import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/weather_model.dart';
import 'package:the_paragliding_app/data/models/wind_data.dart';
import 'package:the_paragliding_app/data/models/wind_forecast.dart';
import 'package:the_paragliding_app/presentation/screens/model_forecast_screen.dart';
import 'package:the_paragliding_app/presentation/widgets/flyability_cell.dart';
import 'package:the_paragliding_app/presentation/widgets/multi_model_forecast_table.dart';
import 'package:the_paragliding_app/utils/preferences_helper.dart';

/// The window starts on the current forecast. A cell tap moves the rose,
/// the description and the sub-heading to that hour and model.
void main() {
  const site = ParaglidingSite(
    id: 1,
    name: 'Mount Bakewell',
    latitude: -34.0,
    longitude: 150.0,
    windDirections: ['W'],
    siteType: 'launch',
  );

  final day = DateTime.now();

  /// Thirteen hours of forecast for [day], with a different speed per hour.
  WindForecast forecast(double baseSpeed) {
    final timestamps = [
      for (var hour = 7; hour <= 19; hour++)
        DateTime(day.year, day.month, day.day, hour),
    ];
    return WindForecast(
      latitude: site.latitude,
      longitude: site.longitude,
      speedsKmh: [for (var i = 0; i < timestamps.length; i++) baseSpeed + i],
      directionsDegs: List<double>.filled(timestamps.length, 270),
      gustsKmh: [for (var i = 0; i < timestamps.length; i++) baseSpeed + i + 5],
      precipitationMm: List<double>.filled(timestamps.length, 0),
      timestamps: timestamps,
      fetchedAt: DateTime.now(),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      PreferencesHelper.forecastComparisonModelsKey: [
        WeatherModel.bestMatch.apiValue,
        WeatherModel.gfsSeamless.apiValue,
      ],
    });
  });

  Widget harness({int? initialHourIndex}) {
    return MaterialApp(
      home: ModelForecastScreen(
        site: site,
        date: day,
        maxWindSpeed: 25,
        cautionWindSpeed: 15,
        initialHourIndex: initialHourIndex,
        loadCurrentWind: (_, _, _) async => WindData(
          speedKmh: 5,
          directionDegrees: 270,
          gustsKmh: 8,
          timestamp: DateTime.now(),
        ),
        loadModelForecasts: (_, _) async => {
          WeatherModel.bestMatch: forecast(10),
          WeatherModel.gfsSeamless: forecast(18),
        },
      ),
    );
  }

  Future<void> pumpWindow(WidgetTester tester, {int? initialHourIndex}) async {
    await tester.pumpWidget(harness(initialHourIndex: initialHourIndex));
    await tester.pumpAndSettle();
  }

  testWidgets('opens on the current forecast with site and day', (
    tester,
  ) async {
    await pumpWindow(tester);

    expect(find.text(site.name), findsOneWidget);
    expect(find.text(DateFormat('EEEE, d MMM').format(day)), findsOneWidget);
    expect(find.text('Now · current forecast'), findsOneWidget);
    expect(find.textContaining('good conditions'), findsOneWidget);
    // Two models over thirteen hours.
    expect(find.byType(FlyabilityCellWidget), findsNWidgets(26));
  });

  testWidgets('a cell tap moves the sub-heading, rose and description', (
    tester,
  ) async {
    await pumpWindow(tester);

    // '23-28' is the GFS cell at 12:00: 23 km/h with 28 km/h gusts.
    await tester.tap(find.text('23-28'));
    await tester.pump();

    expect(find.text('12:00 · GFS'), findsOneWidget);
    expect(find.textContaining('GFS:'), findsOneWidget);
    expect(find.text('Now · current forecast'), findsNothing);
  });

  testWidgets('a mouse hover then click still selects the cell', (tester) async {
    await pumpWindow(tester);

    // A desktop mouse hovers a cell before it clicks it, and the hover opens
    // the flyability tooltip. The click must still reach the cell.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('23-28')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('23-28'));
    await tester.pump();

    expect(find.text('12:00 · GFS'), findsOneWidget);
  });

  testWidgets('a second tap on the same cell returns to the current forecast', (
    tester,
  ) async {
    await pumpWindow(tester);

    await tester.tap(find.text('23-28'));
    await tester.pump();
    expect(find.text('12:00 · GFS'), findsOneWidget);

    // The selected column moves first, so tap the same text, not the index.
    await tester.tap(find.text('23-28'));
    await tester.pump();

    expect(find.text('Now · current forecast'), findsOneWidget);
  });

  testWidgets('an opening hour from the site page selects that cell', (
    tester,
  ) async {
    await pumpWindow(tester, initialHourIndex: 5);

    // Best Match is first alphabetically, so it carries the initial hour.
    expect(find.text('12:00 · Auto'), findsOneWidget);
    expect(find.textContaining('Auto:'), findsOneWidget);
  });

  testWidgets('a chip removes its model column', (tester) async {
    await pumpWindow(tester);

    await tester.tap(find.widgetWithText(InkWell, 'GFS'));
    await tester.pumpAndSettle();

    final table = tester.widget<MultiModelForecastTable>(
      find.byType(MultiModelForecastTable),
    );
    expect(
      table.windDataByModel.keys,
      isNot(contains(WeatherModel.gfsSeamless)),
    );
    expect(table.windDataByModel.keys, contains(WeatherModel.bestMatch));
  });
}
