import 'package:flutter/material.dart';

import '../../../data/models/weather_model.dart';
import '../../../data/models/wind_forecast.dart';
import '../forecast_attribution_bar.dart';
import 'flyability_legend.dart';

/// The forecast footer: the flyability legend and the attribution line.
///
/// The site Week page, the site Day page and the multi-site Forecast screen
/// use this one block, so the legend and the source line cannot drift.
class ForecastSummaryFooter extends StatelessWidget {
  const ForecastSummaryFooter({
    super.key,
    this.model,
    this.forecast,
    this.customAgeText,
    this.isCustomStale,
    this.onRefresh,
  });

  /// The model used by the wind rose. Null on the multi-site Forecast screen.
  final WeatherModel? model;

  /// The forecast behind the rose. Used for the age and staleness.
  final WindForecast? forecast;

  /// Custom age for the multi-site Forecast screen.
  final String? customAgeText;

  /// Custom staleness for the multi-site Forecast screen.
  final bool? isCustomStale;

  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FlyabilityLegend(padding: EdgeInsets.symmetric(vertical: 8)),
        ForecastAttributionBar(
          model: model,
          forecast: forecast,
          customAgeText: customAgeText,
          isCustomStale: isCustomStale,
          onRefresh: onRefresh,
        ),
      ],
    );
  }
}
