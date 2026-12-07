import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/wind_forecast.dart';
import '../../data/models/weather_model.dart';
import '../../services/logging_service.dart';
import '../../services/weather_service.dart';
import '../../utils/flyability_constants.dart';
import '../../utils/flyability_helper.dart';
import '../../utils/preferences_helper.dart';
import '../widgets/multi_model_forecast_table.dart';
import '../widgets/wind_rose_widget.dart';

/// Loads every model's forecast for a location. Injected in tests.
typedef ModelForecastsLoader =
    Future<Map<WeatherModel, WindForecast>> Function(
      double latitude,
      double longitude,
    );

/// Loads the forecast for the current hour. Injected in tests.
typedef CurrentWindLoader =
    Future<WindData?> Function(double latitude, double longitude, DateTime at);

/// One site and one day, from every selected weather model.
///
/// This is the window that a forecast cell opens. It replaces the comparison
/// panel that used to grow below the 7-day table: the rose, the description
/// and the model table now share one screen, and a cell tap moves all three
/// to that hour and model.
///
/// The rose starts on the current forecast. The first tap on a cell selects
/// that cell and changes the sub-heading to the hour and the model.
class ModelForecastScreen extends StatefulWidget {
  final ParaglidingSite site;

  /// The day to compare. The time of day is ignored.
  final DateTime date;

  final double maxWindSpeed;
  final double cautionWindSpeed;

  /// A cell to select when the screen opens.
  ///
  /// The site page passes the hour of the 7-day cell that was tapped. Null
  /// starts on the current forecast, which is what the Forecast tab and a
  /// date header ask for.
  final int? initialHourIndex;

  /// Test seams. The defaults read the live weather service.
  final ModelForecastsLoader? loadModelForecasts;
  final CurrentWindLoader? loadCurrentWind;

  const ModelForecastScreen({
    super.key,
    required this.site,
    required this.date,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.initialHourIndex,
    this.loadModelForecasts,
    this.loadCurrentWind,
  });

  @override
  State<ModelForecastScreen> createState() => _ModelForecastScreenState();
}

class _ModelForecastScreenState extends State<ModelForecastScreen> {
  Set<WeatherModel> _selectedModels = {};
  Map<WeatherModel, List<WindData?>>? _data;

  /// The current forecast, used until the first cell tap.
  WindData? _currentWind;

  /// The open cell, or null for the current forecast.
  WeatherModel? _selectedModel;
  int? _selectedHourIndex;

  String? _error;
  bool _loading = true;
  bool _prefsReady = false;

  /// The initial hour is applied once, not after the user clears the cell.
  bool _didApplyInitialHour = false;

  /// Guards against an older fetch landing after a newer one.
  int _requestId = 0;

  static const double _roseSize = 72.0;

  @override
  void initState() {
    super.initState();
    LoggingService.action('ModelForecast', 'open', {
      'site_name': widget.site.name,
      'date': _dayOnly(widget.date).toIso8601String().split('T').first,
      'initial_hour_index': widget.initialHourIndex,
    });
    _loadCurrentWind();
    _loadPreferencesThenFetch();
  }

  DateTime get _date => _dayOnly(widget.date);

  static DateTime _dayOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  Future<void> _loadPreferencesThenFetch() async {
    final models = await PreferencesHelper.getComparisonModels();
    if (!mounted) return;
    setState(() {
      _selectedModels = models;
      _prefsReady = true;
    });
    await _fetch();
  }

  Future<void> _loadCurrentWind() async {
    final at = DateTime.now();
    try {
      final wind = widget.loadCurrentWind != null
          ? await widget.loadCurrentWind!(
              widget.site.latitude,
              widget.site.longitude,
              at,
            )
          : await WeatherService.instance.getWindData(
              widget.site.latitude,
              widget.site.longitude,
              at,
            );
      if (mounted) {
        setState(() => _currentWind = wind);
      }
    } catch (e, stackTrace) {
      // The current forecast is a convenience. A failure only removes the
      // starting rose, so the window still opens on the model table.
      LoggingService.error(
        'Failed to load current wind for model forecast',
        e,
        stackTrace,
      );
    }
  }

  Future<void> _fetch({bool clear = true}) async {
    if (!_prefsReady) return;

    final date = _date;
    final selectedModels = Set<WeatherModel>.from(_selectedModels);
    final requestId = ++_requestId;

    setState(() {
      _loading = true;
      _error = null;
      if (clear) _data = null;
    });

    try {
      final forecasts = widget.loadModelForecasts != null
          ? await widget.loadModelForecasts!(
              widget.site.latitude,
              widget.site.longitude,
            )
          : await WeatherService.instance.getAllModelForecasts(
              widget.site.latitude,
              widget.site.longitude,
            );

      final data = <WeatherModel, List<WindData?>>{};
      for (final entry in forecasts.entries) {
        if (!selectedModels.contains(entry.key)) continue;

        final hourlyData = <WindData?>[];
        for (
          int hour = FlyabilityConstants.startHour;
          hour <= FlyabilityConstants.endHour;
          hour++
        ) {
          hourlyData.add(
            entry.value.getAtTime(
              DateTime(date.year, date.month, date.day, hour),
            ),
          );
        }
        data[entry.key] = hourlyData;
      }

      // A model with no valid hour has nothing to say. An empty row would read
      // as "this model agrees" rather than "this model returned nothing".
      data.removeWhere((model, hourly) => hourly.every((wind) => wind == null));

      if (!mounted || requestId != _requestId) return;

      setState(() {
        _data = data;
        _loading = false;

        if (_selectedModel != null && !data.containsKey(_selectedModel)) {
          _selectedModel = null;
          _selectedHourIndex = null;
        }

        _applyInitialHour(data);
      });
    } catch (e, stackTrace) {
      LoggingService.error('Failed to load model forecasts', e, stackTrace);
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = 'Failed to load forecast';
      });
    }
  }

  /// Select the hour that the site page passed, once the data exists.
  void _applyInitialHour(Map<WeatherModel, List<WindData?>> data) {
    if (_didApplyInitialHour) return;
    final requested = widget.initialHourIndex;
    if (requested == null || data.isEmpty) {
      _didApplyInitialHour = true;
      return;
    }

    final hour = requested.clamp(0, FlyabilityConstants.hoursToShow - 1);
    final models = _orderedModels(data.keys);
    final hasData = models.any((model) => data[model]?[hour] != null);
    if (hasData) {
      _selectedModel = models.firstWhere((model) => data[model]?[hour] != null);
      _selectedHourIndex = hour;
    }
    _didApplyInitialHour = true;
  }

  /// The table's own order: the selected model first, then by name.
  List<WeatherModel> _orderedModels(Iterable<WeatherModel> models) {
    final ordered = models.toList()
      ..sort((a, b) {
        if (a == _selectedModel) return -1;
        if (b == _selectedModel) return 1;
        return a.displayName.compareTo(b.displayName);
      });
    return ordered;
  }

  WindData? get _selectedWindData {
    final model = _selectedModel;
    final hour = _selectedHourIndex;
    if (model == null || hour == null) return null;
    final hourly = _data?[model];
    if (hourly == null || hour < 0 || hour >= hourly.length) return null;
    return hourly[hour];
  }

  bool get _hasCellSelected =>
      _selectedModel != null && _selectedHourIndex != null;

  String get _subheading {
    if (_hasCellSelected) {
      final hour = FlyabilityConstants.startHour + _selectedHourIndex!;
      final label = '${hour.toString().padLeft(2, '0')}:00';
      return '$label · ${_selectedModel!.abbrev}';
    }
    return 'Now';
  }

  void _onCellTap(WeatherModel model, int hourIndex) {
    // A selected cell stays selected. The pilot uses it to read the reading,
    // and a second tap that cleared it would undo the view they wanted.
    setState(() {
      _selectedModel = model;
      _selectedHourIndex = hourIndex;
    });

    LoggingService.action('ModelForecast', 'cell_tap', {
      'site_name': widget.site.name,
      'model': model.apiValue,
      'hour_index': hourIndex,
    });
  }

  Future<void> _toggleModel(WeatherModel model) async {
    final next = Set<WeatherModel>.from(_selectedModels);
    if (next.contains(model)) {
      // One model always stays selected - an empty comparison is not a view.
      if (next.length == 1) return;
      next.remove(model);
    } else {
      next.add(model);
    }

    setState(() {
      _selectedModels = next;
      if (_selectedModel == model && !next.contains(model)) {
        _selectedModel = null;
        _selectedHourIndex = null;
      }
    });
    await PreferencesHelper.setComparisonModels(next);
    await _fetch(clear: false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.site.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '${DateFormat('EEEE, d MMM').format(_date)} · $_subheading',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            _buildConditions(context),
            const SizedBox(height: 12),
            Text(
              'Comparing all weather models',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 6),
            _buildModelSelector(context),
            const SizedBox(height: 8),
            ..._buildTableSection(context),
          ],
        ),
      ),
    );
  }

  /// The rose and the description beside it, taken from the open cell or from
  /// the current forecast when no cell is open.
  ///
  /// The layout matches the site page header: the rose at the site header's
  /// own size, the condition sentence, then the launch facts. The window is a
  /// forecast view of the same site, so it should read like that header.
  Widget _buildConditions(BuildContext context) {
    final wind = _hasCellSelected ? _selectedWindData : _currentWind;
    final level = wind == null
        ? null
        : FlyabilityHelper.getFlyabilityLevel(
            windData: wind,
            siteDirections: widget.site.windDirections,
            maxSpeed: widget.maxWindSpeed,
            cautionSpeed: widget.cautionWindSpeed,
          );
    final description = _describe(wind, level);
    final altitude = widget.site.altitude;
    final directions = widget.site.windDirections;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WindRoseWidget(
          launchableDirections: widget.site.windDirections,
          size: _roseSize,
          windSpeed: wind?.speedKmh,
          windDirection: wind?.directionDegrees,
          centerDotColor: level == null
              ? null
              : FlyabilityHelper.getColorForLevel(level),
          showShadow: false,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                description,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    '${_formatSiteType(widget.site.siteType)}:',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (altitude != null)
                    _iconFact(
                      Icons.terrain,
                      '$altitude m AMSL',
                      tooltip: 'Altitude above mean sea level',
                    ),
                  if (directions.isNotEmpty)
                    _iconFact(Icons.air, directions.join(', '), bold: true),
                  InkWell(
                    onTap: _launchMap,
                    child: const Icon(Icons.map, size: 16, color: Colors.blue),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// An icon and the value it stands for, as one unbreakable unit.
  Widget _iconFact(
    IconData icon,
    String value, {
    bool bold = false,
    String? tooltip,
  }) {
    final fact = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: Colors.grey),
        const SizedBox(width: 4),
        Text(
          value,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: bold ? FontWeight.w500 : null,
          ),
        ),
      ],
    );

    return tooltip == null ? fact : Tooltip(message: tooltip, child: fact);
  }

  String _formatSiteType(String siteType) {
    switch (siteType.toLowerCase()) {
      case 'launch':
        return 'Launch';
      case 'landing':
        return 'Landing';
      case 'both':
        return 'Launch & Landing';
      default:
        return siteType;
    }
  }

  Future<void> _launchMap() async {
    final uri = Uri.parse(
      'https://maps.google.com/?q=${widget.site.latitude},${widget.site.longitude}',
    );
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      LoggingService.action('ModelForecast', 'launch_map', {
        'site_name': widget.site.name,
        'latitude': widget.site.latitude,
        'longitude': widget.site.longitude,
      });
    } catch (e) {
      LoggingService.error('ModelForecast: Could not launch map', e);
    }
  }

  /// What the rose is showing, in words.
  ///
  /// Same sentence as the site page header. The model is already named in the
  /// AppBar sub-header, so prefixing it here would only repeat it.
  String _describe(WindData? wind, FlyabilityLevel? level) {
    if (wind == null || level == null) {
      return _hasCellSelected
          ? 'No data for this hour.'
          : 'Tap a cell to see its conditions.';
    }

    return FlyabilityHelper.getTooltipForLevel(
      level: level,
      windData: wind,
      siteDirections: widget.site.windDirections,
      maxSpeed: widget.maxWindSpeed,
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
          final canTap = _prefsReady && !isLastSelected;

          return Padding(
            padding: const EdgeInsets.only(right: 6.0),
            child: Tooltip(
              message: isLastSelected
                  ? 'At least one model must be selected'
                  : '${model.displayName}\n${model.description}',
              child: InkWell(
                onTap: canTap ? () => _toggleModel(model) : null,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Theme.of(context).colorScheme.primaryContainer
                        : Theme.of(context).colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.3),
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
                            color: Theme.of(
                              context,
                            ).colorScheme.onPrimaryContainer,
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
                              ? Theme.of(context).colorScheme.onPrimaryContainer
                              : Theme.of(
                                  context,
                                ).colorScheme.onSurface.withValues(alpha: 0.7),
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

  List<Widget> _buildTableSection(BuildContext context) {
    if (_error != null && !_loading) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32.0),
          child: Column(
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.orange),
              const SizedBox(height: 16),
              Text(_error!),
              const SizedBox(height: 8),
              ElevatedButton(onPressed: _fetch, child: const Text('Retry')),
            ],
          ),
        ),
      ];
    }

    if (_data == null) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 32.0),
          child: Center(
            child: Column(
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text(
                  'Loading forecasts...',
                  style: TextStyle(fontSize: 14, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      ];
    }

    if (_data!.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24.0),
          child: Text(
            'No model returned data for this day',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Colors.grey),
          ),
        ),
      ];
    }

    return [
      MultiModelForecastTable(
        site: widget.site,
        windDataByModel: _data!,
        maxWindSpeed: widget.maxWindSpeed,
        cautionWindSpeed: widget.cautionWindSpeed,
        selectedModel: _selectedModel,
        selectedHourIndex: _selectedHourIndex,
        onCellTap: _onCellTap,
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
              Text(
                'Updating...',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
            ],
          ),
        ),
    ];
  }
}
