import 'package:flutter/material.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/wind_forecast.dart';
import '../../data/models/weather_model.dart';
import '../../utils/flyability_constants.dart';
import 'multi_model_forecast_table.dart';
import 'common/flyability_legend.dart';

/// One day's model table, shown in a day tab on the site page.
///
/// The site header owns the wind rose, the sub-title and the condition
/// sentence. This view owns the chips and the table only. The open cell lives
/// in the site page, so the same time and model stay selected when the pilot
/// moves between days.
class ModelForecastDayView extends StatelessWidget {
  final ParaglidingSite site;
  final DateTime date;

  /// All model forecasts for the site. Each day view picks its own date out
  /// of this map, so the site page fetches the models once.
  final Map<WeatherModel, WindForecast> forecasts;

  /// The models the shared chip row has switched on.
  final Set<WeatherModel> selectedModels;

  /// Called when a chip is tapped. The site page owns the shared set.
  final ValueChanged<WeatherModel> onToggleModel;

  /// The open cell, owned by the site page so it survives a day switch.
  final WeatherModel? selectedModel;
  final int? selectedHourIndex;

  /// Called with the tapped model and hour.
  final void Function(WeatherModel model, int hourIndex) onCellTap;

  final double maxWindSpeed;
  final double cautionWindSpeed;

  /// Optional source line. It sits above the model pills.
  final Widget? attribution;

  const ModelForecastDayView({
    super.key,
    required this.site,
    required this.date,
    required this.forecasts,
    required this.selectedModels,
    required this.onToggleModel,
    required this.selectedModel,
    required this.selectedHourIndex,
    required this.onCellTap,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.attribution,
  });

  DateTime get _date => DateTime(date.year, date.month, date.day);

  /// The selected models' hourly data for this day, 07:00 to 19:00.
  Map<WeatherModel, List<WindData?>> _buildData() {
    final data = <WeatherModel, List<WindData?>>{};
    for (final entry in forecasts.entries) {
      if (!selectedModels.contains(entry.key)) continue;

      final hourly = <WindData?>[];
      for (var hour = FlyabilityConstants.startHour;
          hour <= FlyabilityConstants.endHour;
          hour++) {
        hourly.add(entry.value.getAtTime(
          DateTime(_date.year, _date.month, _date.day, hour),
        ));
      }
      data[entry.key] = hourly;
    }

    // A model with no valid hour has nothing to say, and an empty column
    // would read as "this model agrees" rather than "this model returned
    // nothing".
    data.removeWhere((model, hourly) => hourly.every((wind) => wind == null));
    return data;
  }

  @override
  Widget build(BuildContext context) {
    final data = _buildData();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24.0),
            child: Text(
              'No model returned data for this day',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.grey),
            ),
          )
        else
          MultiModelForecastTable(
            site: site,
            windDataByModel: data,
            maxWindSpeed: maxWindSpeed,
            cautionWindSpeed: cautionWindSpeed,
            selectedModel: selectedModel,
            selectedHourIndex: selectedHourIndex,
            onCellTap: onCellTap,
          ),
        const FlyabilityLegend(
          padding: EdgeInsets.symmetric(vertical: 8),
        ),
        ?attribution,
        const SizedBox(height: 8),
        _buildModelSelector(context),
      ],
    );
  }

  /// The model chips. One stays selected, so the comparison is never empty.
  Widget _buildModelSelector(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: WeatherModel.displayOrder.map((model) {
          final isSelected = selectedModels.contains(model);
          final isLastSelected = isSelected && selectedModels.length == 1;

          return Padding(
            padding: const EdgeInsets.only(right: 3.0),
            child: Tooltip(
              message: isLastSelected
                  ? 'At least one model must be selected'
                  : '${model.displayName}\n${model.description}',
              child: SizedBox(
                height: 44,
                child: Center(
                  child: InkWell(
                    onTap: isLastSelected ? null : () => onToggleModel(model),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 30,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest
                                  .withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isSelected)
                            Padding(
                              padding: const EdgeInsets.only(right: 2.0),
                              child: Icon(
                                Icons.check,
                                size: 14,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                              ),
                            ),
                          Text(
                            model.abbrev,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: isSelected
                                  ? Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer
                                  : Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
