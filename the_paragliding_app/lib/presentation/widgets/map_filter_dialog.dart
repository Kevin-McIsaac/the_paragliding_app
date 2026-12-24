import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import '../../services/airspace_country_service.dart';
import '../../services/logging_service.dart';
import '../../data/models/airspace_enums.dart';
import '../../data/models/weather_station_source.dart';
import '../../data/models/weather_model.dart';
import '../../services/weather_providers/weather_station_provider_registry.dart';
import '../../services/weather_service.dart';
import '../../utils/preferences_helper.dart';
import 'package:multi_dropdown/multi_dropdown.dart';

/// Filter dialog for controlling map layer visibility
/// Supports sites toggle, airspace type filtering, ICAO class filtering, altitude filtering, clipping, and weather stations
class MapFilterDialog extends StatefulWidget {
  final bool sitesEnabled;
  final bool airspaceEnabled;
  final bool forecastEnabled;
  final bool weatherStationsEnabled;
  final bool metarEnabled;
  final bool nwsEnabled;
  final bool openWindMapEnabled;
  final bool ffvlEnabled;
  final bool bomEnabled;
  final bool wundergroundPwsEnabled;
  final bool holfuyEnabled;
  final Map<String, bool> airspaceTypes;
  final Map<String, bool> icaoClasses;
  final double maxAltitudeFt;
  final bool clippingEnabled;
  final Function(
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
  ) onApply;

  /// Called when the close button is pressed. Defaults to closing the route.
  final VoidCallback? onClose;

  /// Called after airspace country data is downloaded or removed.
  final VoidCallback? onAirspaceDataChanged;

  /// Country names or codes for sites in the current map view.
  final List<String> siteCountriesInView;


  const MapFilterDialog({
    super.key,
    required this.sitesEnabled,
    required this.airspaceEnabled,
    required this.forecastEnabled,
    required this.weatherStationsEnabled,
    required this.metarEnabled,
    required this.nwsEnabled,
    required this.openWindMapEnabled,
    required this.ffvlEnabled,
    required this.bomEnabled,
    required this.wundergroundPwsEnabled,
    required this.holfuyEnabled,
    required this.airspaceTypes,
    required this.icaoClasses,
    required this.maxAltitudeFt,
    required this.clippingEnabled,
    required this.onApply,
    this.onClose,
    this.onAirspaceDataChanged,
    this.siteCountriesInView = const [],
  });

  @override
  State<MapFilterDialog> createState() => _MapFilterDialogState();
}

class _MapFilterDialogState extends State<MapFilterDialog> {
  late bool _sitesEnabled;
  late bool _airspaceEnabled;
  late bool _forecastEnabled;
  late bool _weatherStationsEnabled;
  late bool _metarEnabled;
  late bool _nwsEnabled;
  late bool _openWindMapEnabled;
  late bool _ffvlEnabled;
  late bool _bomEnabled;
  late bool _wundergroundPwsEnabled;
  late bool _holfuyEnabled;
  late Map<String, bool> _airspaceTypes;
  late Map<String, bool> _icaoClasses;
  late double _maxAltitudeFt;
  late bool _clippingEnabled;
  WeatherModel? _selectedWeatherModel; // Will be loaded in initState

  Timer? _debounceTimer;

  // Controllers for multi_dropdown
  late final MultiSelectController<String> _typesController;
  late final MultiSelectController<String> _classesController;

  final ScrollController _scrollController = ScrollController();

  bool _airspaceDataAvailable = false;
  Set<String> _missingAirspaceCountries = const {};
  bool _downloadingMissingAirspace = false;
  double _downloadProgress = 0;
  String? _downloadStatus;
  bool _loadingAirspaceCountries = true;

  static const double _defaultMaxAltitudeFt = 10000;

  bool get _airspaceHasData => _airspaceDataAvailable;

  // Dynamic generation of all airspace types from enum
  static Map<String, String> get _typeDescriptions {
    final Map<String, String> descriptions = {};
    for (final type in AirspaceType.values) {
      descriptions[type.abbreviation] = '${type.displayName} - ${type.description}';
    }
    return descriptions;
  }

  // Available ICAO classes with detailed descriptions
  static const Map<String, String> _classDescriptions = {
    'A': 'Class A - IFR only. All flights receive ATC service and separation',
    'B': 'Class B - IFR/VFR. All flights receive ATC service and separation',
    'C': 'Class C - IFR/VFR. All receive ATC, IFR separated from all',
    'D': 'Class D - IFR/VFR. All receive ATC, IFR separated from IFR only',
    'E': 'Class E - IFR/VFR. IFR receives ATC service and separation',
    'F': 'Class F - IFR/VFR. Advisory service, not widely implemented',
    'G': 'Class G - Uncontrolled airspace, flight information only',
    'None': 'No ICAO class assigned in the OpenAIP system',
  };

  @override
  void initState() {
    super.initState();
    _sitesEnabled = widget.sitesEnabled;
    _airspaceEnabled = widget.airspaceEnabled;
    _forecastEnabled = widget.forecastEnabled;
    _weatherStationsEnabled = widget.weatherStationsEnabled;
    _metarEnabled = widget.metarEnabled;
    _nwsEnabled = widget.nwsEnabled;
    _openWindMapEnabled = widget.openWindMapEnabled;
    _ffvlEnabled = widget.ffvlEnabled;
    _bomEnabled = widget.bomEnabled;
    _wundergroundPwsEnabled = widget.wundergroundPwsEnabled;
    _holfuyEnabled = widget.holfuyEnabled;
    _airspaceTypes = Map<String, bool>.from(widget.airspaceTypes);
    _icaoClasses = Map<String, bool>.from(widget.icaoClasses);
    _maxAltitudeFt = widget.maxAltitudeFt;
    _clippingEnabled = widget.clippingEnabled;

    // Load saved weather model preference
    _loadWeatherModelPreference();

    // Initialize any missing types/classes with false
    for (final type in _typeDescriptions.keys) {
      _airspaceTypes[type] ??= false;
    }
    for (final icaoClass in _classDescriptions.keys) {
      _icaoClasses[icaoClass] ??= false;
    }

    // Initialize controllers
    _typesController = MultiSelectController<String>();
    _classesController = MultiSelectController<String>();

    _loadAirspaceCountryState();

    // Update controller selections after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateControllerSelections();
    });
  }

  Future<void> _loadAirspaceCountryState() async {
    try {
      final metadata = await AirspaceCountryService.instance.getCountryMetadata();
      final downloadedCodes = metadata.keys.toSet();
      final viewCodes = _availableCountryCodesInView();
      final hasViewData = viewCodes.isEmpty
          ? metadata.isNotEmpty
          : viewCodes.any(downloadedCodes.contains);
      final missing = _missingAirspaceCountriesFor(downloadedCodes);
      if (!mounted) return;
      setState(() {
        _airspaceDataAvailable = hasViewData;
        _missingAirspaceCountries = missing;
        _loadingAirspaceCountries = false;
      });
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to load airspace country state',
        error,
        stackTrace,
      );
      if (!mounted) return;
      setState(() => _loadingAirspaceCountries = false);
    }
  }

  Set<String> _availableCountryCodesInView() {
    final byNameOrCode = <String, String>{};
    for (final entry in AirspaceCountryService.availableCountries.entries) {
      byNameOrCode[entry.key.toLowerCase()] = entry.key;
      byNameOrCode[entry.value.name.toLowerCase()] = entry.key;
    }
    final codes = <String>{};
    for (final country in widget.siteCountriesInView) {
      final code = byNameOrCode[country.trim().toLowerCase()];
      if (code != null) codes.add(code);
    }
    return codes;
  }

  Set<String> _missingAirspaceCountriesFor(Set<String> downloadedCodes) {
    return _availableCountryCodesInView()
        .where((code) => !downloadedCodes.contains(code))
        .toSet();
  }

  String _missingAirspaceLabel() {
    final names = _missingAirspaceCountries
        .map(
          (code) =>
              AirspaceCountryService.availableCountries[code]?.name ?? code,
        )
        .toList()
      ..sort();
    if (names.length == 1) return 'Download airspace for ${names.first}';
    if (names.length <= 3) return 'Download airspace for ${names.join(', ')}';
    return 'Download airspace for ${names.length} countries';
  }

  Future<void> _downloadMissingAirspace() async {
    if (_downloadingMissingAirspace || _missingAirspaceCountries.isEmpty) {
      return;
    }
    final countriesToDownload = _missingAirspaceCountries.toList()..sort();
    setState(() {
      _downloadingMissingAirspace = true;
      _downloadProgress = 0;
      _downloadStatus = 'Downloading airspace...';
    });

    final service = AirspaceCountryService.instance;
    final total = countriesToDownload.length;
    var successfulDownloads = 0;
    var failedDownloads = 0;
    try {
      final selected = (await service.getSelectedCountries()).toSet();
      for (var index = 0; index < total; index++) {
        if (!mounted) return;
        final code = countriesToDownload[index];
        final name =
            AirspaceCountryService.availableCountries[code]?.name ?? code;
        setState(() => _downloadStatus = 'Downloading $name...');
        selected.add(code);
        await service.setSelectedCountries(selected.toList());
        final result = await service.downloadCountryData(
          code,
          onProgress: (progress) {
            if (!mounted) return;
            setState(() {
              _downloadProgress = ((index + progress) / total).clamp(0.0, 1.0);
              _downloadStatus =
                  'Downloading $name... ${(progress * 100).round()}%';
            });
          },
        );
        if (result.success) {
          successfulDownloads++;
          if (mounted) {
            setState(() {
              _downloadProgress = ((index + 1) / total).clamp(0.0, 1.0);
            });
          }
        } else {
          failedDownloads++;
          selected.remove(code);
          await service.setSelectedCountries(selected.toList());
          LoggingService.error(
            'Failed to download airspace for $code: ${result.error}',
          );
        }
      }
    } catch (error, stackTrace) {
      LoggingService.error(
        'Failed to download missing airspace',
        error,
        stackTrace,
      );
      failedDownloads++;
    } finally {
      if (mounted) {
        await _loadAirspaceCountryState();
        if (mounted) {
          setState(() {
            _downloadingMissingAirspace = false;
            _downloadProgress = 0;
            _downloadStatus = null;
          });
          if (successfulDownloads > 0) {
            if (!_airspaceEnabled) {
              setState(() => _airspaceEnabled = true);
            }
            _applyFiltersImmediately();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _updateControllerSelections();
            });
            widget.onAirspaceDataChanged?.call();
          }
          if (failedDownloads > 0) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Some airspace data could not be downloaded.'),
              ),
            );
          }
        }
      }
    }
  }


  /// Load the saved weather model preference
  Future<void> _loadWeatherModelPreference() async {
    final modelApiValue = await PreferencesHelper.getWeatherForecastModel();
    setState(() {
      _selectedWeatherModel = WeatherModel.fromApiValue(modelApiValue);
    });
  }

  @override
  void didUpdateWidget(MapFilterDialog oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Update local maps if widget props changed
    if (oldWidget.airspaceTypes != widget.airspaceTypes) {
      _airspaceTypes = Map<String, bool>.from(widget.airspaceTypes);
      for (final type in _typeDescriptions.keys) {
        _airspaceTypes[type] ??= false;
      }
    }

    if (oldWidget.icaoClasses != widget.icaoClasses) {
      _icaoClasses = Map<String, bool>.from(widget.icaoClasses);
      for (final icaoClass in _classDescriptions.keys) {
        _icaoClasses[icaoClass] ??= false;
      }
    }

    // Update controller selections if filter data changed
    if (oldWidget.airspaceTypes != widget.airspaceTypes ||
        oldWidget.icaoClasses != widget.icaoClasses) {
      _updateControllerSelections();
    }

    if (!listEquals(oldWidget.siteCountriesInView, widget.siteCountriesInView)) {
      _loadAirspaceCountryState();
    }
  }

  /// Update dropdown controller selections based on current filter state
  void _updateControllerSelections() {
    final hiddenTypes = _airspaceTypes.entries
        .where((e) => e.value)
        .map((e) => e.key)
        .toList();
    final hiddenClasses = _icaoClasses.entries
        .where((e) => e.value)
        .map((e) => e.key)
        .toList();

    // Clear and reset type selections
    _typesController.clearAll();
    for (final key in hiddenTypes) {
      final index = _typeDescriptions.keys.toList().indexOf(key);
      if (index >= 0) {
        _typesController.selectAtIndex(index);
      }
    }

    // Clear and reset class selections
    _classesController.clearAll();
    for (final key in hiddenClasses) {
      final index = _classDescriptions.keys.toList().indexOf(key);
      if (index >= 0) {
        _classesController.selectAtIndex(index);
      }
    }
  }


  ColorScheme get _colors => Theme.of(context).colorScheme;

  TextTheme get _text => Theme.of(context).textTheme;

  TextStyle get _rowLabelStyle =>
      _text.bodyMedium?.copyWith(color: _colors.onSurface) ??
      TextStyle(color: _colors.onSurface, fontSize: 14);

  TextStyle get _rowSubtitleStyle =>
      _text.bodySmall?.copyWith(
        color: _colors.onSurface.withValues(alpha: 0.75),
      ) ??
      TextStyle(
        color: _colors.onSurface.withValues(alpha: 0.75),
        fontSize: 12,
      );

  TextStyle get _sectionTitleStyle =>
      _text.titleSmall?.copyWith(
        color: _colors.onSurface,
        fontWeight: FontWeight.w600,
      ) ??
      TextStyle(
        color: _colors.onSurface,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      );

  TextStyle get _fieldLabelStyle =>
      _text.labelMedium?.copyWith(
        color: _colors.onSurface,
        fontWeight: FontWeight.w600,
      ) ??
      TextStyle(
        color: _colors.onSurface,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      );

  TextStyle get _fieldTextStyle =>
      _text.bodySmall?.copyWith(color: _colors.onSurface) ??
      TextStyle(color: _colors.onSurface, fontSize: 12);

  FieldDecoration _buildFieldDecoration(String hint) => FieldDecoration(
    hintText: hint,
    hintStyle: _text.bodySmall?.copyWith(
      color: _colors.onSurface.withValues(alpha: 0.7),
    ),
    backgroundColor: Colors.transparent,
    border: OutlineInputBorder(
      borderSide: BorderSide(color: _colors.outline),
      borderRadius: BorderRadius.circular(8),
    ),
    focusedBorder: OutlineInputBorder(
      borderSide: BorderSide(color: _colors.primary),
      borderRadius: BorderRadius.circular(8),
    ),
    suffixIcon: Icon(
      Icons.arrow_drop_down,
      color: _colors.onSurfaceVariant,
      size: 18,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    showClearIcon: false,
  );

  ChipDecoration _buildChipDecoration(Color accent) => ChipDecoration(
    backgroundColor: accent.withValues(alpha: 0.18),
    labelStyle:
        _text.labelSmall?.copyWith(color: _colors.onSurface) ??
        TextStyle(color: _colors.onSurface, fontSize: 11),
    deleteIcon: Icon(
      Icons.close,
      size: 12,
      color: _colors.onSurfaceVariant,
    ),
    borderRadius: BorderRadius.circular(8),
    border: Border.all(color: accent.withValues(alpha: 0.5)),
    wrap: true,
    spacing: 2,
    runSpacing: 2,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
  );

  DropdownDecoration _buildDropdownDecoration({required double maxHeight}) =>
      DropdownDecoration(
        backgroundColor: _colors.surfaceContainerHigh,
        marginTop: 1,
        maxHeight: maxHeight,
        borderRadius: BorderRadius.circular(8),
        elevation: 4,
      );

  SearchFieldDecoration _buildSearchDecoration() => SearchFieldDecoration(
    hintText: 'Search...',
    hintStyle: _text.bodySmall?.copyWith(
      color: _colors.onSurface.withValues(alpha: 0.7),
    ),
    searchIcon: Icon(Icons.search, color: _colors.onSurfaceVariant, size: 16),
    border: OutlineInputBorder(
      borderSide: BorderSide(color: _colors.outline),
      borderRadius: BorderRadius.circular(8),
    ),
    focusedBorder: OutlineInputBorder(
      borderSide: BorderSide(color: _colors.primary),
      borderRadius: BorderRadius.circular(8),
    ),
  );

  Widget _buildSectionDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Divider(
        height: 1,
        thickness: 1,
        color: _colors.outlineVariant.withValues(alpha: 0.8),
      ),
    );
  }

  Widget _buildCheckboxRow({
    required bool value,
    required ValueChanged<bool?>? onChanged,
    required String label,
    required String subtitle,
    Widget? trailing,
  }) {
    final enabled = onChanged != null;
    final disabledColor = _colors.onSurface.withValues(alpha: 0.38);
    final labelStyle = _rowLabelStyle.copyWith(
      color: enabled ? _colors.onSurface : disabledColor,
    );
    final subtitleStyle = _rowSubtitleStyle.copyWith(
      color: enabled ? _colors.onSurface.withValues(alpha: 0.75) : disabledColor,
    );

    return InkWell(
      onTap: enabled ? () => onChanged(!value) : null,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: value,
                  onChanged: onChanged,
                  activeColor: enabled ? _colors.primary : disabledColor,
                  checkColor: enabled ? _colors.onPrimary : _colors.surface,
                  fillColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return states.contains(WidgetState.selected)
                          ? disabledColor
                          : Colors.transparent;
                    }
                    return states.contains(WidgetState.selected)
                        ? _colors.primary
                        : Colors.transparent;
                  }),
                  side: BorderSide(
                    color: enabled ? _colors.outline : disabledColor,
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: labelStyle),
                    Text(subtitle, style: subtitleStyle),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing,
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: _colors.surface.withValues(alpha: 0.82),
          elevation: 8,
          surfaceTintColor: Colors.transparent,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 0, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.filter_list, color: _colors.primary, size: 20),
                                SizedBox(width: 8),
                                Text(
                                  'Map Filters',
                                  style: _text.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: _colors.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('map_filters_reset'),
                        onPressed: _resetFilters,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        child: const Text('Reset Filters'),
                      ),
                      IconButton(
                        tooltip: 'Close Map Filters',
                        onPressed: widget.onClose ?? () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close, color: _colors.onSurfaceVariant, size: 20),
                        iconSize: 20,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                      ),
                    ],
                  ),
                ),

                // Content
                Expanded(
                  child: Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    interactive: true,
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Horizontal Layers section
                        _buildLayersSection(),

                        // Stacked full-width airspace controls
                        // Always shown, indented, disabled when airspace is disabled
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(left: 24),
                          child: IgnorePointer(
                            ignoring: !(_airspaceEnabled && _airspaceHasData),
                            child: Opacity(
                              opacity: (_airspaceEnabled && _airspaceHasData)
                                  ? 1.0
                                  : 0.4,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: _colors.onSurface.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _colors.onSurface.withValues(alpha: 0.1)),
                                ),
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _buildTypesColumn(),
                                    const SizedBox(height: 12),
                                    _buildClassesColumn(),
                                    const SizedBox(height: 12),
                                    _buildAltitudeColumn(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLayersSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: 'Toggle map layers to customize your view',
          textStyle: _text.bodySmall?.copyWith(color: _colors.onSurface),
          decoration: BoxDecoration(
            color: _colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _colors.outlineVariant),
          ),
          child: Text('Layers', style: _sectionTitleStyle),
        ),
        const SizedBox(height: 8),
        // Row 1: Sites
        _buildCheckboxRow(
          value: _sitesEnabled,
          onChanged: (value) => setState(() {
            _sitesEnabled = value ?? true;
            _applyFiltersImmediately();
          }),
          label: 'Sites',
          subtitle: 'Paragliding Earth',
        ),
        // Forecast checkbox (indented, disabled when sites are disabled)
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: _buildProviderCheckbox(
            value: _forecastEnabled,
            label: 'Forecast',
            subtitle: 'Wind forecast and flyability',
            onChanged: _sitesEnabled ? (value) => setState(() {
              _forecastEnabled = value ?? true;
              _applyFiltersImmediately();
            }) : null,
          ),
        ),
        // Weather model dropdown (indented below forecast, disabled when sites/forecast disabled)
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 48),
          child: IgnorePointer(
            ignoring: !_sitesEnabled || !_forecastEnabled,
            child: Opacity(
              opacity: (_sitesEnabled && _forecastEnabled) ? 1.0 : 0.4,
              child: _buildWeatherModelDropdown(),
            ),
          ),
        ),
        _buildSectionDivider(),
        // Row 2: Weather
        _buildCheckboxRow(
          value: _weatherStationsEnabled,
          onChanged: (value) => setState(() {
            _weatherStationsEnabled = value ?? true;
            _applyFiltersImmediately();
          }),
          label: 'Weather Stations',
          subtitle: 'Current weather observations',
        ),
        // Weather provider checkboxes (indented, disabled when stations disabled)
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Aviation Weather Center provider
              _buildProviderCheckbox(
                value: _metarEnabled,
                label: 'Aviation Weather Center',
                subtitle: WeatherStationProviderRegistry.getProvider(WeatherStationSource.awcMetar).description,
                onChanged: _weatherStationsEnabled ? (value) => setState(() {
                  _metarEnabled = value ?? true;
                  _applyFiltersImmediately();
                }) : null,
              ),
              const SizedBox(height: 2),
              // NWS provider (US only)
              _buildProviderCheckbox(
                value: _nwsEnabled,
                label: 'NWS (US only)',
                subtitle: WeatherStationProviderRegistry.getProvider(WeatherStationSource.nws).description,
                onChanged: _weatherStationsEnabled ? (value) => setState(() {
                  _nwsEnabled = value ?? true;
                  _applyFiltersImmediately();
                }) : null,
              ),
              const SizedBox(height: 2),
              // OpenWindMap provider (global)
              _buildProviderCheckbox(
                value: _openWindMapEnabled,
                label: 'OpenWindMap',
                subtitle: WeatherStationProviderRegistry.getProvider(WeatherStationSource.openWindMap).description,
                onChanged: _weatherStationsEnabled ? (value) => setState(() {
                  _openWindMapEnabled = value ?? true;
                  _applyFiltersImmediately();
                }) : null,
              ),
              const SizedBox(height: 2),
              // FFVL provider (France)
              _buildProviderCheckbox(
                value: _ffvlEnabled,
                label: 'FFVL Beacons (France)',
                subtitle: WeatherStationProviderRegistry.getProvider(WeatherStationSource.ffvl).description,
                onChanged: _weatherStationsEnabled ? (value) => setState(() {
                  _ffvlEnabled = value ?? true;
                  _applyFiltersImmediately();
                }) : null,
              ),
              const SizedBox(height: 2),
              // BOM provider (Australia)
              _buildProviderCheckbox(
                value: _bomEnabled,
                label: 'Bureau of Meteorology (Australia)',
                subtitle: WeatherStationProviderRegistry.getProvider(WeatherStationSource.bom).description,
                onChanged: _weatherStationsEnabled ? (value) => setState(() {
                  _bomEnabled = value ?? true;
                  _applyFiltersImmediately();
                }) : null,
              ),
              const SizedBox(height: 2),
              // Weather Underground PWS provider (global). Stations come from
              // the published catalogue; live wind comes from each station page.
              _buildProviderCheckbox(
                value: _wundergroundPwsEnabled,
                label: 'Wunderground PWS',
                subtitle: WeatherStationProviderRegistry.getProvider(
                    WeatherStationSource.weatherUndergroundPws).description,
                onChanged: _weatherStationsEnabled
                    ? (value) => setState(() {
                          _wundergroundPwsEnabled = value ?? true;
                          _applyFiltersImmediately();
                        })
                    : null,
              ),
              const SizedBox(height: 2),
              // Holfuy provider (global; positions from the published catalogue,
              // live wind fetched one station at a time)
              _buildProviderCheckbox(
                value: _holfuyEnabled,
                label: 'Holfuy',
                subtitle: WeatherStationProviderRegistry.getProvider(WeatherStationSource.holfuy).description,
                onChanged: _weatherStationsEnabled ? (value) => setState(() {
                  _holfuyEnabled = value ?? true;
                  _applyFiltersImmediately();
                }) : null,
              ),
            ],
          ),
        ),
        _buildSectionDivider(),
        if (!_loadingAirspaceCountries && _missingAirspaceCountries.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _downloadingMissingAirspace
                        ? null
                        : _downloadMissingAirspace,
                    icon: const Icon(Icons.download, size: 16),
                    label: Text(
                      _downloadingMissingAirspace
                          ? (_downloadStatus ?? 'Downloading airspace...')
                          : _missingAirspaceLabel(),
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size.fromHeight(40),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                if (_downloadingMissingAirspace) ...[
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: _downloadProgress.clamp(0.0, 1.0),
                      minHeight: 4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        // Row 3: Airspace
        _buildCheckboxRow(
          value: _airspaceEnabled && _airspaceHasData,
          onChanged: _airspaceHasData
              ? (value) {
                  final wasDisabled = !_airspaceEnabled;
                  setState(() {
                    _airspaceEnabled = value ?? true;
                    _applyFiltersImmediately();
                  });
                  // Update controllers after enabling airspace so dropdowns reflect saved values
                  if (wasDisabled && _airspaceEnabled) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _updateControllerSelections();
                    });
                  }
                }
              : null,
          label: 'Airspace',
          subtitle: _loadingAirspaceCountries
              ? 'Checking airspace countries...'
              : !_airspaceHasData
              ? 'Download airspace data first'
              : 'OpenAIP airspaces overlays',
        ),
        // Clip checkbox (indented, disabled when airspace is disabled)
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: _buildProviderCheckbox(
            value: _clippingEnabled,
            label: 'Clip',
            subtitle: 'Clip upper layers to just show the lowest layer?',
            onChanged: _airspaceEnabled && _airspaceHasData
                ? (value) => setState(() {
                    _clippingEnabled = value ?? true;
                    _applyFiltersImmediately();
                  })
                : null,
          ),
        ),
      ],
    );
  }

  Widget _buildTypesColumn() {
    // Create dropdown items from airspace types - show only abbreviations
    final typeItems = _typeDescriptions.entries.map((entry) {
      final abbrev = entry.key;
      return DropdownItem<String>(
        label: abbrev,  // Only show abbreviation
        value: abbrev,
      );
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: 'Exclude these Airspace Types from the airspace overlay',
          child: Text(
            'Exclude Airspace Types',
            style: _fieldLabelStyle,
          ),
        ),
        const SizedBox(height: 4),
        MultiDropdown<String>(
          controller: _typesController,
          items: typeItems,
          enabled: true,
          searchEnabled: true,
          itemBuilder: (item, index, onTap) {
            return InkWell(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.label,
                        style: _fieldTextStyle.copyWith(
                          color: item.selected
                              ? _colors.onSurface
                              : _colors.onSurface.withValues(alpha: 0.75),
                          fontWeight: item.selected
                              ? FontWeight.w500
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (item.selected)
                      Icon(
                        Icons.check,
                        size: 12,
                        color: _colors.primary,
                      ),
                  ],
                ),
              ),
            );
          },
          chipDecoration: _buildChipDecoration(_colors.primary),
          fieldDecoration: _buildFieldDecoration('Select types to hide'),
          dropdownDecoration: _buildDropdownDecoration(maxHeight: 280),
          dropdownItemDecoration: DropdownItemDecoration(
            selectedBackgroundColor: _colors.primary.withValues(alpha: 0.2),
            selectedTextColor: _colors.onSurface,
            textColor: _colors.onSurface.withValues(alpha: 0.75),
          ),
          searchDecoration: _buildSearchDecoration(),
          onSelectionChange: (selectedItems) {
            // Convert to Map<String, bool> (true = hidden)
            final newTypes = Map<String, bool>.from(_airspaceTypes);
            // First, set all to false (visible)
            for (final key in newTypes.keys) {
              newTypes[key] = false;
            }
            // Then set selected items to true (hidden)
            for (final item in selectedItems) {
              newTypes[item] = true;
            }
            setState(() {
              _airspaceTypes = newTypes;
              _applyFiltersDebounced();
            });
          },
        ),
      ],
    );
  }

  Widget _buildClassesColumn() {
    // Create dropdown items from ICAO classes
    final classItems = _classDescriptions.entries.map((entry) {
      final className = entry.key;
      return DropdownItem<String>(
        label: className,
        value: className,
      );
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: 'Exclude these Airspace Classes from the airspace overlay',
          child: Text(
            'Exclude ICAO Classes',
            style: _fieldLabelStyle,
          ),
        ),
        const SizedBox(height: 4),
        MultiDropdown<String>(
          controller: _classesController,
          items: classItems,
          enabled: true,
          searchEnabled: false, // Less items, no need for search
          itemBuilder: (item, index, onTap) {
            return InkWell(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.label,
                        style: _fieldTextStyle.copyWith(
                          color: item.selected
                              ? _colors.onSurface
                              : _colors.onSurface.withValues(alpha: 0.75),
                          fontWeight: item.selected
                              ? FontWeight.w500
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (item.selected)
                      Icon(
                        Icons.check,
                        size: 12,
                        color: _colors.tertiary,
                      ),
                  ],
                ),
              ),
            );
          },
          chipDecoration: _buildChipDecoration(_colors.tertiary),
          fieldDecoration: _buildFieldDecoration('Select classes to hide'),
          dropdownDecoration: _buildDropdownDecoration(maxHeight: 240),
          dropdownItemDecoration: DropdownItemDecoration(
            selectedBackgroundColor: _colors.tertiary.withValues(alpha: 0.2),
            selectedTextColor: _colors.onSurface,
            textColor: _colors.onSurface.withValues(alpha: 0.75),
          ),
          onSelectionChange: (selectedItems) {
            // Convert to Map<String, bool> (true = hidden)
            final newClasses = Map<String, bool>.from(_icaoClasses);
            // First, set all to false (visible)
            for (final key in newClasses.keys) {
              newClasses[key] = false;
            }
            // Then set selected items to true (hidden)
            for (final item in selectedItems) {
              newClasses[item] = true;
            }
            setState(() {
              _icaoClasses = newClasses;
              _applyFiltersDebounced();
            });
          },
        ),
      ],
    );
  }

  String _formatAltitude(double feet) {
    final text = feet.round().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
      buffer.write(text[i]);
    }
    return '$buffer ft';
  }

  Widget _buildAltitudeColumn() {
    final altitudeLabel = _formatAltitude(_maxAltitudeFt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message:
                    'Exclude airspace with lower altitude above this elevation (in feet)',
                child: Text('Elevation', style: _fieldLabelStyle),
              ),
            ),
            Text(
              altitudeLabel,
              style: _text.labelMedium?.copyWith(
                color: _colors.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 3,
            thumbColor: _colors.primary,
            activeTrackColor: _colors.primary,
            inactiveTrackColor: _colors.outlineVariant,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 1),
            activeTickMarkColor: _colors.primary,
            inactiveTickMarkColor: _colors.outlineVariant,
            valueIndicatorColor: _colors.inverseSurface,
            valueIndicatorTextStyle: _text.labelSmall?.copyWith(
              color: _colors.onInverseSurface,
            ),
          ),
          child: Slider(
            value: _maxAltitudeFt,
            min: 0,
            max: 30000,
            divisions: 30,
            label: altitudeLabel,
            semanticFormatterCallback: (value) =>
                '${value.round()} feet',
            onChanged: (value) {
              setState(() {
                _maxAltitudeFt = value;
                _applyFiltersDebounced();
              });
            },
          ),
        ),
      ],
    );
  }

  /// Build weather model dropdown widget
  Widget _buildWeatherModelDropdown() {
    // Show loading state if model not yet loaded
    if (_selectedWeatherModel == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Model',
            style: _fieldLabelStyle.copyWith(
              color: _colors.onSurface.withValues(alpha: 0.75),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _colors.outline),
            ),
            child: Text(
              'Loading...',
              style: _fieldTextStyle,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Model',
          style: _fieldLabelStyle.copyWith(
            color: _colors.onSurface.withValues(alpha: 0.75),
          ),
        ),
        const SizedBox(height: 4),
        IntrinsicWidth(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _colors.outline),
            ),
            child: DropdownButton<WeatherModel>(
              value: _selectedWeatherModel!,
              underline: Container(),
              dropdownColor: _colors.surfaceContainerHigh,
              style: _fieldTextStyle,
              icon: Icon(Icons.arrow_drop_down, color: _colors.onSurfaceVariant, size: 18),
              isDense: true,
              menuWidth: 320,
            // Customize selected item display (collapsed state)
            selectedItemBuilder: (BuildContext context) {
              return WeatherModel.values.map((model) {
                return Text(
                  model.displayName,
                  style: _fieldTextStyle,
                  overflow: TextOverflow.ellipsis,
                );
              }).toList();
            },
            // Dropdown menu items (expanded state)
            items: WeatherModel.values.map((model) {
              return DropdownMenuItem<WeatherModel>(
                value: model,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      model.displayName,
                      style: _text.bodySmall?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: _colors.onSurface,
                      ),
                    ),
                    Text(
                      model.description,
                      style: _text.labelSmall?.copyWith(
                        color: _colors.onSurface.withValues(alpha: 0.75),
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2,
                    ),
                  ],
                ),
              );
            }).toList(),
            onChanged: (WeatherModel? newModel) async {
              if (newModel != null && newModel != _selectedWeatherModel) {
                setState(() {
                  _selectedWeatherModel = newModel;
                });

                // Save preference
                await PreferencesHelper.setWeatherForecastModel(newModel.apiValue);

                // Clear weather cache to force refresh with new model
                WeatherService.instance.clearCache();

                LoggingService.structured('WEATHER_MODEL_CHANGED', {
                  'model': newModel.displayName,
                  'api_value': newModel.apiValue,
                });

                // Immediately refresh forecasts
                _applyFiltersImmediately();
              }
            },
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _typesController.dispose();
    _classesController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _applyFiltersDebounced() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      _applyFiltersImmediately();
    });
  }

  Future<void> _resetFilters() async {
    _debounceTimer?.cancel();
    final modelChanged = _selectedWeatherModel != WeatherModel.bestMatch;
    setState(() {
      _sitesEnabled = true;
      _airspaceEnabled = true;
      _forecastEnabled = true;
      _weatherStationsEnabled = true;
      _metarEnabled = true;
      _nwsEnabled = true;
      _openWindMapEnabled = true;
      _ffvlEnabled = true;
      _bomEnabled = true;
      _wundergroundPwsEnabled = true;
      _holfuyEnabled = true;
      _maxAltitudeFt = _defaultMaxAltitudeFt;
      _clippingEnabled = true;
      _selectedWeatherModel = WeatherModel.bestMatch;
      _airspaceTypes = {
        for (final type in AirspaceType.values)
          type.abbreviation: type.isHiddenByDefault,
      };
      _icaoClasses = {
        for (final icaoClass in IcaoClass.values)
          icaoClass.abbreviation: icaoClass.isHiddenByDefault,
      };
    });
    await PreferencesHelper.setWeatherForecastModel(
      PreferencesHelper.defaultWeatherForecastModel,
    );
    if (modelChanged) {
      WeatherService.instance.clearCache();
      LoggingService.structured('WEATHER_MODEL_CHANGED', {
        'model': WeatherModel.bestMatch.displayName,
        'api_value': WeatherModel.bestMatch.apiValue,
      });
    }
    LoggingService.action('MapFilter', 'filters_reset');
    _applyFiltersImmediately();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateControllerSelections();
    });
  }

  void _applyFiltersImmediately() {
    final selectedTypes = _airspaceTypes.entries
        .where((entry) => entry.value)
        .length;
    final selectedClasses = _icaoClasses.entries
        .where((entry) => entry.value)
        .length;

    LoggingService.structured('MAP_FILTER_APPLIED', {
      'sites_enabled': _sitesEnabled,
      'airspace_enabled': _airspaceEnabled,
      'forecast_enabled': _forecastEnabled,
      'weather_stations_enabled': _weatherStationsEnabled,
      'selected_types': selectedTypes,
      'selected_classes': selectedClasses,
      'total_types': _airspaceTypes.length,
      'total_classes': _icaoClasses.length,
      'max_altitude_ft': _maxAltitudeFt,
      'clipping_enabled': _clippingEnabled,
    });

    widget.onApply(_sitesEnabled, _airspaceEnabled, _forecastEnabled, _weatherStationsEnabled, _metarEnabled, _nwsEnabled, _openWindMapEnabled, _ffvlEnabled, _bomEnabled, _wundergroundPwsEnabled, _holfuyEnabled, _airspaceTypes, _icaoClasses, _maxAltitudeFt, _clippingEnabled);
  }

  /// Build a provider checkbox widget.
  Widget _buildProviderCheckbox({
    required bool value,
    required String label,
    required String subtitle,
    required ValueChanged<bool?>? onChanged,
  }) {
    return _buildCheckboxRow(
      value: value,
      onChanged: onChanged,
      label: label,
      subtitle: subtitle,
    );
  }

}

