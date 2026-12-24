import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:the_paragliding_app/data/models/weather_model.dart';
import 'package:the_paragliding_app/presentation/widgets/map_filter_dialog.dart';
import 'package:the_paragliding_app/utils/preferences_helper.dart';

void main() {
  testWidgets('Reset Filters restores the default forecast model', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      PreferencesHelper.weatherForecastModelKey:
          WeatherModel.gfsSeamless.apiValue,
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 600,
            child: MapFilterDialog(
              sitesEnabled: false,
              airspaceEnabled: false,
              forecastEnabled: false,
              weatherStationsEnabled: false,
              metarEnabled: false,
              nwsEnabled: false,
              openWindMapEnabled: false,
              ffvlEnabled: false,
              bomEnabled: false,
              wundergroundPwsEnabled: false,
              holfuyEnabled: false,
              airspaceTypes: const {},
              icaoClasses: const {},
              maxAltitudeFt: 20000,
              clippingEnabled: false,
              onApply: _noopApply,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(WeatherModel.gfsSeamless.displayName), findsOneWidget);

    await tester.tap(find.text('Reset Filters'));
    await tester.pumpAndSettle();

    expect(find.text(WeatherModel.bestMatch.displayName), findsOneWidget);
    final model = await tester.runAsync(
      PreferencesHelper.getWeatherForecastModel,
    );
    expect(model, PreferencesHelper.defaultWeatherForecastModel);
  });
}

void _noopApply(
  bool sitesEnabled,
  bool airspaceEnabled,
  bool forecastEnabled,
  bool weatherStationsEnabled,
  bool metarEnabled,
  bool nwsEnabled,
  bool openWindMapEnabled,
  bool ffvlEnabled,
  bool bomEnabled,
  bool wundergroundPwsEnabled,
  bool holfuyEnabled,
  Map<String, bool> types,
  Map<String, bool> classes,
  double maxAltitudeFt,
  bool clippingEnabled,
) {}
