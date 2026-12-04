import 'package:flutter/material.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/weather_model.dart';
import '../../services/logging_service.dart';
import '../../services/weather_service.dart';
import '../../utils/flyability_constants.dart';
import '../../utils/preferences_helper.dart';
import 'multi_model_forecast_table.dart';

/// Hourly flyability for one site and one day, from every selected model.
///
/// It lives on the site page, below the 7-day table, and two entry points ask
/// for it: a date row on that page, and a summary cell in the Forecast tab
/// (which opens the page with that day already expanded). It was inside
/// `WeekSummaryTable` before, which is why the site page could not offer it:
/// the model selection, the loading states and the table were one widget's
/// private detail.
///
/// The saved model selection is shared with the Forecast tab's own model
/// preference, because both read and write the same preference.
class ForecastComparisonPanel extends StatefulWidget {
  final ParaglidingSite site;
  final DateTime date;
  final double maxWindSpeed;
  final double cautionWindSpeed;

  const ForecastComparisonPanel({
    super.key,
    required this.site,
    required this.date,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
  });

  @override
  State<ForecastComparisonPanel> createState() => _ForecastComparisonPanelState();
}

class _ForecastComparisonPanelState extends State<ForecastComparisonPanel> {
  Set<WeatherModel> _selectedModels = {};
  Map<WeatherModel, List<WindData?>>? _data;
  String? _error;
  bool _loading = true;
  bool _prefsReady = false;

  /// Guards against an older fetch landing after a newer one.
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _loadPreferencesThenFetch();
  }

  @override
  void didUpdateWidget(covariant ForecastComparisonPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new site or a new day is a new comparison. The table must not show
    // the old one while the new one loads.
    if (oldWidget.site != widget.site || !DateUtils.isSameDay(oldWidget.date, widget.date)) {
      _fetch();
    }
  }

  Future<void> _loadPreferencesThenFetch() async {
    final models = await PreferencesHelper.getComparisonModels();
    if (!mounted) return;
    setState(() {
      _selectedModels = models;
      _prefsReady = true;
    });
    await _fetch();
  }

  /// Toggle a model in the comparison and persist the choice.
  Future<void> _toggleModel(WeatherModel model) async {
    final next = Set<WeatherModel>.from(_selectedModels);
    if (next.contains(model)) {
      // One model always stays selected - an empty comparison is not a view.
      if (next.length == 1) return;
      next.remove(model);
    } else {
      next.add(model);
    }

    setState(() => _selectedModels = next);
    await PreferencesHelper.setComparisonModels(next);
    await _fetch(clear: false);
  }

  Future<void> _fetch({bool clear = true}) async {
    if (!_prefsReady) return;

    final site = widget.site;
    final date = DateTime(widget.date.year, widget.date.month, widget.date.day);
    final selectedModels = Set<WeatherModel>.from(_selectedModels);
    final requestId = ++_requestId;

    setState(() {
      _loading = true;
      _error = null;
      if (clear) _data = null;
    });

    final stopwatch = Stopwatch()..start();
    try {
      final forecasts = await WeatherService.instance.getAllModelForecasts(
        site.latitude,
        site.longitude,
      );

      final data = <WeatherModel, List<WindData?>>{};
      for (final entry in forecasts.entries) {
        if (!selectedModels.contains(entry.key)) continue;

        final hourlyData = <WindData?>[];
        for (int hour = FlyabilityConstants.startHour;
             hour <= FlyabilityConstants.startHour + FlyabilityConstants.hoursToShow - 1;
             hour++) {
          hourlyData.add(entry.value.getAtTime(DateTime(date.year, date.month, date.day, hour)));
        }
        data[entry.key] = hourlyData;
      }

      // A model with no valid hour has nothing to say, and an empty row would
      // read as "this model agrees" rather than "this model returned nothing".
      final modelsBeforeFilter = data.length;
      data.removeWhere((model, hourly) => hourly.every((wind) => wind == null));
      final modelsAfterFilter = data.length;
      stopwatch.stop();

      if (!mounted || requestId != _requestId) return;

      setState(() {
        _data = data;
        _loading = false;
      });

      LoggingService.structured('SELECTED_MODELS_FORECAST_LOADED', {
        'site': site.name,
        'date': date.toIso8601String().split('T').first,
        'models_selected': selectedModels.length,
        'models_loaded': modelsAfterFilter,
        'models_filtered': modelsBeforeFilter - modelsAfterFilter,
        'duration_ms': stopwatch.elapsedMilliseconds,
      });
    } catch (e, stackTrace) {
      LoggingService.error('Failed to load model forecasts for comparison', e, stackTrace);
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = 'Failed to load forecast';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Comparing all weather models',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
        const SizedBox(height: 6),
        _buildModelSelector(context),
        if (_error != null && !_loading)
          Padding(
            padding: const EdgeInsets.all(32.0),
            child: Center(
              child: Column(
                children: [
                  const Icon(Icons.error_outline, size: 48, color: Colors.orange),
                  const SizedBox(height: 16),
                  Text(_error!),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: _fetch,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          )
        else if (_data != null && _data!.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8.0, bottom: 16.0),
            child: MultiModelForecastTable(
              site: widget.site,
              date: widget.date,
              windDataByModel: _data!,
              maxWindSpeed: widget.maxWindSpeed,
              cautionWindSpeed: widget.cautionWindSpeed,
            ),
          ),
          // A model toggle keeps the old table in place while the new one
          // loads, so the screen does not jump to a spinner under the finger.
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text('Updating...',
                      style: TextStyle(fontSize: 13, color: Colors.grey)),
                ],
              ),
            ),
        ] else if (_loading)
          const Padding(
            padding: EdgeInsets.all(32.0),
            child: Center(
              child: Column(
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Loading forecasts...',
                      style: TextStyle(fontSize: 14, color: Colors.grey)),
                ],
              ),
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24.0),
            child: Text(
              'No model returned data for this day',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ),
      ],
    );
  }

  /// The model chips. One stays selected, so the comparison is never empty.
  Widget _buildModelSelector(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: WeatherModel.values.map((model) {
          final isSelected = _selectedModels.contains(model);
          final isLastSelected = isSelected && _selectedModels.length == 1;

          return Padding(
            padding: const EdgeInsets.only(right: 6.0),
            child: Tooltip(
              message: isLastSelected
                  ? 'At least one model must be selected'
                  : '${model.displayName}\n${model.description}',
              child: InkWell(
                onTap: isLastSelected ? null : () => _toggleModel(model),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Theme.of(context).colorScheme.primaryContainer
                        : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isSelected
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isSelected)
                        Padding(
                          padding: const EdgeInsets.only(right: 4.0),
                          child: Icon(
                            Icons.check,
                            size: 14,
                            color: Theme.of(context).colorScheme.onPrimaryContainer,
                          ),
                        ),
                      Text(
                        model.abbrev,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                          color: isSelected
                              ? Theme.of(context).colorScheme.onPrimaryContainer
                              : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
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
