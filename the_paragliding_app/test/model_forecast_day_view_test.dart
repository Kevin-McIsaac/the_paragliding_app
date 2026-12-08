import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/paragliding_site.dart';
import 'package:the_paragliding_app/data/models/weather_model.dart';
import 'package:the_paragliding_app/data/models/wind_forecast.dart';
import 'package:the_paragliding_app/presentation/widgets/flyability_cell.dart';
import 'package:the_paragliding_app/presentation/widgets/multi_model_forecast_table.dart';
import 'package:the_paragliding_app/presentation/widgets/model_forecast_day_view.dart';

/// A day tab: the chips and the model table. The site header owns the
/// selection, the sub-title and the rose.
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
      speedsKmh: [
        for (var i = 0; i < timestamps.length; i++) baseSpeed + i,
      ],
      directionsDegs: List<double>.filled(timestamps.length, 270),
      gustsKmh: [
        for (var i = 0; i < timestamps.length; i++) baseSpeed + i + 5,
      ],
      precipitationMm: List<double>.filled(timestamps.length, 0),
      timestamps: timestamps,
      fetchedAt: DateTime.now(),
    );
  }

  Widget harness({
    WeatherModel? selectedModel,
    int? selectedHourIndex,
    ValueChanged<WeatherModel>? onToggleModel,
    void Function(WeatherModel model, int hourIndex)? onCellTap,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: ModelForecastDayView(
          site: site,
          date: day,
          forecasts: {
            WeatherModel.bestMatch: forecast(10),
            WeatherModel.gfsSeamless: forecast(18),
          },
          selectedModels: {
            WeatherModel.bestMatch,
            WeatherModel.gfsSeamless,
          },
          onToggleModel: onToggleModel ?? (_) {},
          selectedModel: selectedModel,
          selectedHourIndex: selectedHourIndex,
          onCellTap: onCellTap ?? (_, _) {},
          maxWindSpeed: 25,
          cautionWindSpeed: 15,
        ),
      ),
    );
  }

  testWidgets('shows one cell per model per hour', (tester) async {
    await tester.pumpWidget(harness());

    expect(find.byType(FlyabilityCellWidget), findsNWidgets(18));
  });

  testWidgets('a cell tap reports the model and hour', (tester) async {
    final taps = <(WeatherModel, int)>[];
    await tester.pumpWidget(
      harness(onCellTap: (model, hour) => taps.add((model, hour))),
    );

    // '23-28' is the GFS cell at 12:00, index 3 of the 09:00-17:00 table.
    await tester.tap(find.text('23-28'));
    await tester.pump();

    expect(taps, [(WeatherModel.gfsSeamless, 3)]);
  });

  testWidgets('a chip calls the shared toggle', (tester) async {
    final toggled = <WeatherModel>[];
    await tester.pumpWidget(harness(onToggleModel: toggled.add));

    await tester.tap(find.widgetWithText(InkWell, 'GFS'));
    await tester.pump();

    expect(toggled, [WeatherModel.gfsSeamless]);
  });

  testWidgets('the open cell is passed to the table', (tester) async {
    await tester.pumpWidget(
      harness(
        selectedModel: WeatherModel.gfsSeamless,
        selectedHourIndex: 5,
      ),
    );

    final table = tester.widget<MultiModelForecastTable>(
      find.byType(MultiModelForecastTable),
    );
    expect(table.selectedModel, WeatherModel.gfsSeamless);
    expect(table.selectedHourIndex, 5);
  });
}
