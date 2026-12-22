import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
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

    // Update controller selections after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateControllerSelections();
    });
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
                                Icon(Icons.tune, color: _colors.primary, size: 20),
                                SizedBox(width: 8),
                                Text(
                                  'Filter Map',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: _colors.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close Map Filters',
                        onPressed: widget.onClose ?? () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close, color: _colors.onSurfaceVariant, size: 20),
                        iconSize: 20,
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(32, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ),

                // Content
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Horizontal Layers section
                        _buildLayersSection(),

                        // Two-column layout: (Types + Classes) | Altitude
                        // Always shown, indented, disabled when airspace is disabled
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(left: 24),
                          child: IgnorePointer(
                            ignoring: !_airspaceEnabled,
                            child: Opacity(
                              opacity: _airspaceEnabled ? 1.0 : 0.4,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: _colors.onSurface.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: _colors.onSurface.withValues(alpha: 0.1)),
                                ),
                                padding: const EdgeInsets.all(8),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Left column: Types and Classes stacked
                                    Expanded(
                                      flex: 7,  // Much wider column (78% width)
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          // Airspace Types
                                          _buildTypesColumn(),
                                          const SizedBox(height: 12),
                                          // ICAO Classes
                                          _buildClassesColumn(),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),

                                    // Right column: Altitude
                                    Expanded(
                                      flex: 2,  // Narrower column (33% width)
                                      child: _buildAltitudeColumn(),
                                    ),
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
          textStyle: TextStyle(color: _colors.onSurface, fontSize: 12),
          decoration: BoxDecoration(
            color: _colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: _colors.outlineVariant),
          ),
          child: Text(
            'Layers',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: _colors.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 8),
        // Row 1: Sites
        InkWell(
          onTap: () => setState(() {
            _sitesEnabled = !_sitesEnabled;
            _applyFiltersImmediately();
          }),
          borderRadius: BorderRadius.circular(4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: Checkbox(
                  value: _sitesEnabled,
                  onChanged: (value) => setState(() {
                    _sitesEnabled = value ?? true;
                    _applyFiltersImmediately();
                  }),
                  activeColor: _colors.primary,
                  checkColor: _colors.onPrimary,
                  fillColor: WidgetStateProperty.resolveWith((states) {
                    return states.contains(WidgetState.selected)
                        ? _colors.primary
                        : Colors.transparent;
                  }),
                  side: BorderSide(color: _colors.outline),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sites',
                      style: TextStyle(color: _colors.onSurface, fontSize: 12),
                    ),
                    Text(
                      'Paragliding Earth',
                      style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10),
                    ),
                  ],
                ),
              ),
            ],
          ),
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
        const SizedBox(height: 8),
        // Row 2: Weather
        InkWell(
          onTap: () => setState(() {
            _weatherStationsEnabled = !_weatherStationsEnabled;
            _applyFiltersImmediately();
          }),
          borderRadius: BorderRadius.circular(4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: Checkbox(
                  value: _weatherStationsEnabled,
                  onChanged: (value) => setState(() {
                    _weatherStationsEnabled = value ?? true;
                    _applyFiltersImmediately();
                  }),
                  activeColor: _colors.primary,
                  checkColor: _colors.onPrimary,
                  fillColor: WidgetStateProperty.resolveWith((states) {
                    return states.contains(WidgetState.selected)
                        ? _colors.primary
                        : Colors.transparent;
                  }),
                  side: BorderSide(color: _colors.outline),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Weather Stations',
                      style: TextStyle(color: _colors.onSurface, fontSize: 12),
                    ),
                    Text(
                      'Current weather observations',
                      style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10),
                    ),
                  ],
                ),
              ),
            ],
          ),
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
        const SizedBox(height: 8),
        // Row 3: Airspace
        InkWell(
          onTap: () {
            final wasDisabled = !_airspaceEnabled;
            setState(() {
              _airspaceEnabled = !_airspaceEnabled;
              _applyFiltersImmediately();
            });
            // Update controllers after enabling airspace so dropdowns reflect saved values
            if (wasDisabled && _airspaceEnabled) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _updateControllerSelections();
              });
            }
          },
          borderRadius: BorderRadius.circular(4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: Checkbox(
                  value: _airspaceEnabled,
                  onChanged: (value) {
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
                  },
                  activeColor: _colors.primary,
                  checkColor: _colors.onPrimary,
                  fillColor: WidgetStateProperty.resolveWith((states) {
                    return states.contains(WidgetState.selected)
                        ? _colors.primary
                        : Colors.transparent;
                  }),
                  side: BorderSide(color: _colors.outline),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Airspace',
                      style: TextStyle(color: _colors.onSurface, fontSize: 12),
                    ),
                    Text(
                      'OpenAIP airspaces overlays',
                      style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Clip checkbox (indented, disabled when airspace is disabled)
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: _buildProviderCheckbox(
            value: _clippingEnabled,
            label: 'Clip',
            subtitle: 'Just the lowest layers',
            onChanged: _airspaceEnabled ? (value) => setState(() {
              _clippingEnabled = value ?? true;
              _applyFiltersImmediately();
            }) : null,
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
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: _colors.onSurface,
            ),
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
                        style: TextStyle(
                          fontSize: 10,
                          color: item.selected ? _colors.onSurface : _colors.onSurfaceVariant,
                          fontWeight: item.selected ? FontWeight.w500 : FontWeight.normal,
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
          chipDecoration: ChipDecoration(
            backgroundColor: _colors.primary.withValues(alpha: 0.2),
            labelStyle: TextStyle(color: _colors.onSurface, fontSize: 9),
            deleteIcon: Icon(Icons.close, size: 10, color: _colors.onSurfaceVariant),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _colors.primary.withValues(alpha: 0.5)),
            wrap: true,
            spacing: 2,
            runSpacing: 2,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          ),
          fieldDecoration: FieldDecoration(
            hintText: 'Select types to hide',
            hintStyle: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10),
            backgroundColor: Colors.transparent,
            border: OutlineInputBorder(
              borderSide: BorderSide(color: _colors.outline),
              borderRadius: BorderRadius.circular(6),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: _colors.primary),
              borderRadius: BorderRadius.circular(6),
            ),
            suffixIcon: Icon(Icons.arrow_drop_down, color: _colors.onSurfaceVariant, size: 16),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            showClearIcon: false,
          ),
          dropdownDecoration: DropdownDecoration(
            backgroundColor: _colors.surfaceContainerHigh,
            marginTop: 1,
            maxHeight: 280,
            borderRadius: BorderRadius.circular(6),
            elevation: 4,
          ),
          dropdownItemDecoration: DropdownItemDecoration(
            selectedBackgroundColor: _colors.primary.withValues(alpha: 0.3),
            selectedTextColor: _colors.onSurface,
            textColor: _colors.onSurfaceVariant,
          ),
          searchDecoration: SearchFieldDecoration(
            hintText: 'Search...',
            searchIcon: Icon(Icons.search, color: _colors.onSurfaceVariant, size: 14),
            border: OutlineInputBorder(
              borderSide: BorderSide(color: _colors.outlineVariant),
              borderRadius: BorderRadius.circular(4),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: _colors.primary),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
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
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: _colors.onSurface,
            ),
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
                        style: TextStyle(
                          fontSize: 10,
                          color: item.selected ? _colors.onSurface : _colors.onSurfaceVariant,
                          fontWeight: item.selected ? FontWeight.w500 : FontWeight.normal,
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
          chipDecoration: ChipDecoration(
            backgroundColor: _colors.tertiary.withValues(alpha: 0.2),
            labelStyle: TextStyle(color: _colors.onSurface, fontSize: 9),
            deleteIcon: Icon(Icons.close, size: 10, color: _colors.onSurfaceVariant),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _colors.tertiary.withValues(alpha: 0.5)),
            wrap: true,
            spacing: 2,
            runSpacing: 2,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          ),
          fieldDecoration: FieldDecoration(
            hintText: 'Select classes to hide',
            hintStyle: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10),
            backgroundColor: Colors.transparent,
            border: OutlineInputBorder(
              borderSide: BorderSide(color: _colors.outline),
              borderRadius: BorderRadius.circular(6),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: _colors.primary),
              borderRadius: BorderRadius.circular(6),
            ),
            suffixIcon: Icon(Icons.arrow_drop_down, color: _colors.onSurfaceVariant, size: 16),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            showClearIcon: false,
          ),
          dropdownDecoration: DropdownDecoration(
            backgroundColor: _colors.surfaceContainerHigh,
            marginTop: 1,
            maxHeight: 240,
            borderRadius: BorderRadius.circular(6),
            elevation: 4,
          ),
          dropdownItemDecoration: DropdownItemDecoration(
            selectedBackgroundColor: _colors.tertiary.withValues(alpha: 0.3),
            selectedTextColor: _colors.onSurface,
            textColor: _colors.onSurfaceVariant,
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

  Widget _buildAltitudeColumn() {
    return Padding(
      padding: const EdgeInsets.only(left: 4), // Reduced from 8 to 4
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
        Tooltip(
          message: 'Exclude airspace with lower altitude above this elevation (in feet)',
          child: Text(
            'Elevation',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: _colors.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 144,
          child: Row(
            children: [
              // Labels on the left
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('30k', style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 8)),
                  Text('20k', style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 8)),
                  Text('10k', style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 8)),
                  Text('0', style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 8)),
                ],
              ),
              const SizedBox(width: 2), // Reduced from 4 to 2
              // Vertical slider
              Expanded(
                child: Padding(
                  padding: EdgeInsets.zero, // Remove padding to align slider with labels
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          RotatedBox(
                            quarterTurns: 3,
                            child: SliderTheme(
                              data: SliderThemeData(
                                trackHeight: 2,
                                thumbColor: _colors.primary,
                                activeTrackColor: _colors.primary,
                                inactiveTrackColor: _colors.outlineVariant,
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 0),
                                overlayShape: const RoundSliderOverlayShape(overlayRadius: 0),
                                tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 1),
                                activeTickMarkColor: _colors.primary,
                                inactiveTickMarkColor: _colors.onSurfaceVariant,
                              ),
                              child: SizedBox(
                                width: constraints.maxHeight, // Use the actual available height
                                child: Slider(
                                  value: _maxAltitudeFt,
                                  min: 0,
                                  max: 30000,
                                  onChanged: (value) {
                                    setState(() {
                                      _maxAltitudeFt = value;
                                      _applyFiltersDebounced();
                                    });
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 2), // Reduced from 4 to 2
              // Current value display
              SizedBox(
                width: 25,
                child: Text(
                  '${(_maxAltitudeFt / 1000).toStringAsFixed(0)} k',
                  style: TextStyle(
                    color: _colors.onSurface,
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ],
      ),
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
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: _colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: _colors.outline),
            ),
            child: Text(
              'Loading...',
              style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 10),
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
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: _colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        IntrinsicWidth(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: _colors.outline),
            ),
            child: DropdownButton<WeatherModel>(
              value: _selectedWeatherModel!,
              underline: Container(),
              dropdownColor: _colors.surfaceContainerHigh,
              style: TextStyle(color: _colors.onSurface, fontSize: 10),
              icon: Icon(Icons.arrow_drop_down, color: _colors.onSurfaceVariant, size: 16),
              isDense: true,
            // Customize selected item display (collapsed state)
            selectedItemBuilder: (BuildContext context) {
              return WeatherModel.values.map((model) {
                return Text(
                  model.displayName,
                  style: TextStyle(fontSize: 10, color: _colors.onSurface),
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
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                    ),
                    Text(
                      model.description,
                      style: TextStyle(fontSize: 9, color: _colors.onSurfaceVariant),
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
    super.dispose();
  }

  void _applyFiltersDebounced() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      _applyFiltersImmediately();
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

  /// Build a provider checkbox widget
  Widget _buildProviderCheckbox({
    required bool value,
    required String label,
    required String subtitle,
    required ValueChanged<bool?>? onChanged,
  }) {
    return InkWell(
      onTap: onChanged != null ? () => onChanged(!value) : null,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: Checkbox(
                value: value,
                onChanged: onChanged,
                activeColor: _colors.primary,
                checkColor: _colors.onPrimary,
                fillColor: WidgetStateProperty.resolveWith((states) {
                  return states.contains(WidgetState.selected)
                      ? _colors.primary
                      : Colors.transparent;
                }),
                side: BorderSide(color: _colors.outline),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(color: _colors.onSurface, fontSize: 11),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 9),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}

