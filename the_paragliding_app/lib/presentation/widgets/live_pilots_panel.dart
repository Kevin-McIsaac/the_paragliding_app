import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/live_pilot_position.dart';
import '../../data/models/live_pilot_snapshot.dart';
import '../../data/models/pilot_source.dart';
import '../../data/models/tracked_pilot.dart';
import '../../services/database_service.dart';
import '../../services/logging_service.dart';
import '../../services/skylines/skylines_api_client.dart';
import '../../utils/live_pilot_descriptor.dart';
import '../../utils/live_pilot_utils.dart';
import 'common/app_search_field.dart';
import 'live_pilot_help_sheet.dart';
import 'live_pilot_mark.dart';

/// The narrow Live Pilots panel. It contains the live list, filter controls,
/// and a compact search for adding SkyLines users.
class LivePilotsPanel extends StatefulWidget {
  const LivePilotsPanel({
    super.key,
    this.client,
    this.selectedPilotId,
    required this.livePilots,
    required this.mapCenter,
    required this.distanceReference,
    required this.locationUnknown,
    required this.livePilotsEnabled,
    required this.radiusKm,
    required this.speedThresholdKmh,
    required this.onClose,
    required this.onLivePilotsEnabledChanged,
    required this.onRadiusChanged,
    required this.onPilotSelected,
    required this.onPilotSelectionCleared,
    required this.onFiltersChanged,
  });

  final SkyLinesApiClient? client;
  final int? selectedPilotId;
  final List<LivePilotSnapshot> livePilots;

  /// Center for the Within radius filter and the visible pilot set.
  final ValueListenable<LatLng?> mapCenter;

  /// Reference for displayed distances and bearings.
  final ValueListenable<LatLng?> distanceReference;

  /// True when the user location is unknown, so the map center is used.
  final bool locationUnknown;
  final bool livePilotsEnabled;
  final double radiusKm;
  final double speedThresholdKmh;
  final VoidCallback onClose;
  final ValueChanged<bool> onLivePilotsEnabledChanged;
  final ValueChanged<double> onRadiusChanged;
  final ValueChanged<int> onPilotSelected;
  final VoidCallback onPilotSelectionCleared;
  final VoidCallback onFiltersChanged;

  @override
  State<LivePilotsPanel> createState() => _LivePilotsPanelState();
}

class _LivePilotsPanelState extends State<LivePilotsPanel> {
  final DatabaseService _database = DatabaseService.instance;
  late final SkyLinesApiClient _client;
  late final bool _ownsClient;
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _generation = 0;

  List<TrackedPilot> _filters = const [];
  bool _loadingFilters = true;
  String? _filtersError;
  final Set<String> _busyKeys = {};
  bool _clearing = false;

  String _query = '';
  bool _isSearching = false;
  String? _searchError;
  List<SkyLinesUser> _results = const [];

  @override
  void initState() {
    super.initState();
    _ownsClient = widget.client == null;
    _client = widget.client ?? SkyLinesApiClient();
    _loadFilters(initial: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    if (_ownsClient) _client.close();
    super.dispose();
  }

  Future<void> _loadFilters({bool initial = false}) async {
    if (initial) {
      setState(() {
        _loadingFilters = true;
        _filtersError = null;
      });
    }
    try {
      final filters = await _database.getTrackedPilots();
      if (!mounted) return;
      setState(() {
        _filters = filters;
        _loadingFilters = false;
        _filtersError = null;
      });
    } catch (error, stackTrace) {
      LoggingService.error('Failed to load pilot filter', error, stackTrace);
      if (!mounted) return;
      setState(() {
        _loadingFilters = false;
        _filtersError = 'The pilot filter could not be loaded.';
      });
    }
  }

  void _notifyFiltersChanged() {
    if (mounted) widget.onFiltersChanged();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _skyKey(int userId) => 'sky:$userId';

  String _filterKey(TrackedPilot pilot) {
    final userId = pilot.skyLinesUserId;
    return userId == null ? 'db:${pilot.id}' : _skyKey(userId);
  }

  TrackedPilot? _filterFor(int userId) {
    for (final pilot in _filters) {
      if (pilot.skyLinesUserId == userId) return pilot;
    }
    return null;
  }

  Future<void> _toggleUser(SkyLinesUser user) async {
    final key = _skyKey(user.id);
    if (_busyKeys.contains(key) || _clearing) return;
    setState(() => _busyKeys.add(key));
    try {
      final existing = _filterFor(user.id);
      if (existing != null) {
        await _database.removeTrackedPilot(existing.id);
      } else {
        await _database.addTrackedPilot(
          displayName: user.name,
          source: PilotSource.skyLines,
          externalId: user.id.toString(),
        );
      }
      if (!mounted) return;
      await _loadFilters();
      _notifyFiltersChanged();
    } on DuplicateTrackedPilotException {
      if (mounted) await _loadFilters();
    } catch (error, stackTrace) {
      LoggingService.error('Failed to update pilot filter', error, stackTrace);
      _showMessage('The filter could not be updated.');
    } finally {
      if (mounted) setState(() => _busyKeys.remove(key));
    }
  }

  Future<void> _removeFilter(TrackedPilot pilot) async {
    final key = _filterKey(pilot);
    if (_busyKeys.contains(key) || _clearing) return;
    setState(() => _busyKeys.add(key));
    try {
      await _database.removeTrackedPilot(pilot.id);
      if (!mounted) return;
      await _loadFilters();
      _notifyFiltersChanged();
    } catch (error, stackTrace) {
      LoggingService.error('Failed to update pilot filter', error, stackTrace);
      _showMessage('The filter could not be updated.');
    } finally {
      if (mounted) setState(() => _busyKeys.remove(key));
    }
  }

  Future<void> _selectAllLive() async {
    if (_clearing || _filters.isNotEmpty) return;
    final center = widget.mapCenter.value;
    if (center == null) return;

    final liveById = <int, LivePilotSnapshot>{};
    for (final snapshot in widget.livePilots) {
      final userId = snapshot.skyLinesUserId ?? snapshot.pilotId;
      liveById.putIfAbsent(userId, () => snapshot);
    }
    final users = _nearbyRows(
      widget.distanceReference.value ?? center,
      center,
      liveById,
    ).map((row) => row.user).whereType<SkyLinesUser>().toList();
    if (users.isEmpty) return;

    setState(() => _clearing = true);
    var sawError = false;
    try {
      for (final user in users) {
        try {
          await _database.addTrackedPilot(
            displayName: user.name,
            source: PilotSource.skyLines,
            externalId: user.id.toString(),
          );
        } on DuplicateTrackedPilotException {
          // Already selected.
        } catch (error, stackTrace) {
          sawError = true;
          LoggingService.error(
            'Failed to select a live pilot',
            error,
            stackTrace,
          );
        }
      }
      if (!mounted) return;
      await _loadFilters();
      _notifyFiltersChanged();
      if (sawError) {
        _showMessage('Some pilots could not be selected.');
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Widget _buildHeaderMenu() {
    final canSelect = !_loadingFilters && _filtersError == null;
    final radiusLabel = _radiusLabel();
    return MenuAnchor(
      builder: (context, controller, child) {
        return IconButton(
          key: const ValueKey('live_pilots_header_menu'),
          tooltip: 'Live Pilots Options',
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
          icon: const Icon(Icons.more_vert, size: 18),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
        );
      },
      menuChildren: [
        CheckboxMenuButton(
          value: widget.livePilotsEnabled,
          onChanged: (value) {
            widget.onLivePilotsEnabledChanged(value ?? false);
          },
          child: const Text('Show Live Pilots'),
        ),
        const Divider(height: 1),
        if (widget.livePilotsEnabled)
          SubmenuButton(
            menuChildren: [
              for (final radius in livePilotRadiusChoicesKm)
                MenuItemButton(
                  leadingIcon: widget.radiusKm == radius
                      ? const Icon(Icons.check, size: 18)
                      : const SizedBox(width: 18),
                  onPressed: () => widget.onRadiusChanged(radius),
                  child: Text(_radiusOptionLabel(radius)),
                ),
            ],
            child: Text('Search Radius ($radiusLabel)'),
          )
        else
          MenuItemButton(
            onPressed: null,
            child: Text('Search Radius ($radiusLabel)'),
          ),
        const Divider(height: 1),
        if (canSelect)
          MenuItemButton(
            onPressed: widget.livePilotsEnabled && !_clearing
                ? (_filters.isNotEmpty
                      ? () => unawaited(_clearFilter())
                      : () => unawaited(_selectAllLive()))
                : null,
            child: Text(
              _filters.isNotEmpty
                  ? 'Clear Tracked Pilots'
                  : 'Track All Nearby Pilots',
            ),
          ),
        MenuItemButton(
          onPressed: _showHelp,
          child: const Text('How to Read Live Pilots'),
        ),
      ],
    );
  }

  String _radiusOptionLabel(double radiusKm) {
    final km = radiusKm.round();
    return '$km km';
  }

  void _showHelp() {
    LoggingService.action('LivePilots', 'help_opened', {});
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 560),
        builder: (context) => const LivePilotHelpSheet(),
      ),
    );
  }

  Future<void> _toggleUserAndSelect(SkyLinesUser user) async {
    if (_filterFor(user.id) != null) {
      widget.onPilotSelected(user.id);
      return;
    }
    await _toggleUser(user);
    if (!mounted) return;
    if (_filterFor(user.id) != null) {
      widget.onPilotSelected(user.id);
    }
  }

  Future<void> _clearFilter() async {
    if (_filters.isEmpty || _clearing) return;
    setState(() => _clearing = true);
    try {
      await _database.clearTrackedPilots();
      if (!mounted) return;
      await _loadFilters();
      _notifyFiltersChanged();
    } catch (error, stackTrace) {
      LoggingService.error('Failed to clear pilot filter', error, stackTrace);
      _showMessage('The filter could not be cleared.');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  void _onQueryChanged(String value) {
    final query = value.trim();
    _debounce?.cancel();
    final generation = ++_generation;
    if (query.isEmpty) {
      setState(() {
        _query = '';
        _results = const [];
        _isSearching = false;
        _searchError = null;
      });
      return;
    }
    setState(() {
      _query = query;
      _results = const [];
      _isSearching = true;
      _searchError = null;
    });
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _search(query, generation),
    );
  }

  Future<void> _search(String query, int generation) async {
    try {
      final results = await _client.searchUsers(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = results;
        _isSearching = false;
        _searchError = null;
      });
    } catch (error, stackTrace) {
      if (!mounted || generation != _generation) return;
      LoggingService.error('SkyLines pilot search failed', error, stackTrace);
      setState(() {
        _isSearching = false;
        _searchError = error is SkyLinesApiException
            ? error.message
            : 'SkyLines could not be reached.';
        _results = const [];
      });
    }
  }

  void _retrySearch() {
    final query = _query;
    if (query.isEmpty) return;
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _isSearching = true;
      _searchError = null;
    });
    _search(query, generation);
  }

  String _radiusLabel() => '${widget.radiusKm.round()} km';

  double? _radiusDistanceKm(LatLng? radiusCenter, LivePilotPosition? position) {
    if (radiusCenter == null || position == null) return null;
    return livePilotDistanceKm(
      radiusCenter.latitude,
      radiusCenter.longitude,
      position.latitude,
      position.longitude,
    );
  }

  LivePilotDescriptor _descriptorForFilter(
    TrackedPilot pilot,
    LivePilotSnapshot? live,
    LatLng? center,
    DateTime now,
  ) {
    if (live != null) {
      return buildLivePilotDescriptor(
        name: pilot.displayName,
        position: live.position,
        mapCenter: center,
        lastValidSpeedKmh: live.lastValidSpeedKmh,
        age: live.age,
        isLanded: live.isLanded,
      );
    }
    final position = pilot.lastPosition;
    final speed = position?.groundspeedKmh;
    final age = position == null
        ? null
        : now.isBefore(position.reportedAt)
        ? Duration.zero
        : now.difference(position.reportedAt);
    return buildLivePilotDescriptor(
      name: pilot.displayName,
      position: position,
      mapCenter: center,
      lastValidSpeedKmh: speed,
      age: age,
      isLanded: livePilotIsLanded(speed, widget.speedThresholdKmh),
    );
  }

  List<_PanelRow> _selectedRows(
    LatLng? distanceReference,
    LatLng? radiusCenter,
    DateTime now,
    Map<int, LivePilotSnapshot> liveById,
  ) {
    final rows = <_PanelRow>[];
    for (final pilot in _filters) {
      final userId = pilot.skyLinesUserId;
      final live = userId == null ? null : liveById[userId];
      final descriptor = _descriptorForFilter(
        pilot,
        live,
        distanceReference,
        now,
      );
      final position = live != null ? live.position : pilot.lastPosition;
      final radiusDistance = _radiusDistanceKm(radiusCenter, live?.position);
      rows.add(
        _PanelRow(
          descriptor: descriptor,
          position: position,
          filter: pilot,
          skylineId: userId,
          canSelect:
              userId != null &&
              live != null &&
              live.position != null &&
              radiusDistance != null &&
              radiusDistance <= widget.radiusKm,
        ),
      );
    }
    rows.sort(_compareRows);
    return rows;
  }

  List<_PanelRow> _nearbyRows(
    LatLng? distanceReference,
    LatLng? radiusCenter,
    Map<int, LivePilotSnapshot> liveById,
  ) {
    final selectedIds = _filters
        .map((pilot) => pilot.skyLinesUserId)
        .whereType<int>()
        .toSet();
    final rows = <_PanelRow>[];
    for (final snapshot in widget.livePilots) {
      final userId = snapshot.skyLinesUserId ?? snapshot.pilotId;
      if (selectedIds.contains(userId)) continue;
      final position = snapshot.position;
      if (position == null) continue;
      final descriptor = livePilotDescriptorForSnapshot(
        snapshot: snapshot,
        mapCenter: distanceReference,
      );
      final radiusDistance = _radiusDistanceKm(radiusCenter, position);
      if (radiusDistance == null || radiusDistance > widget.radiusKm) continue;
      rows.add(
        _PanelRow(
          descriptor: descriptor,
          position: position,
          user: SkyLinesUser(id: userId, name: snapshot.displayName),
          skylineId: userId,
          canSelect: true,
        ),
      );
    }
    rows.sort(_compareRows);
    return rows;
  }

  int _compareRows(_PanelRow a, _PanelRow b) {
    final aDistance = a.descriptor.distanceKm;
    final bDistance = b.descriptor.distanceKm;
    if (aDistance == null && bDistance != null) return 1;
    if (aDistance != null && bDistance == null) return -1;
    if (aDistance != null && bDistance != null) {
      final byDistance = aDistance.compareTo(bDistance);
      if (byDistance != 0) return byDistance;
    }
    return a.descriptor.title.toLowerCase().compareTo(
      b.descriptor.title.toLowerCase(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final panelColor = theme.colorScheme.surface.withValues(alpha: 0.82);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: panelColor,
          elevation: 8,
          surfaceTintColor: Colors.transparent,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 0, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Live Pilots',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ),
                      ),
                      _buildHeaderMenu(),
                      IconButton(
                        tooltip: 'Close Live Pilots',
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: AppSearchField(
                    controller: _searchController,
                    hintText: 'Search SkyLines...',
                    onChanged: _onQueryChanged,
                  ),
                ),
                Expanded(child: _buildBody(theme)),
                if (widget.locationUnknown)
                  _buildLocationFallbackWarning(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLocationFallbackWarning(ThemeData theme) {
    return Container(
      key: const ValueKey('live_pilot_location_warning'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: theme.colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Your location is unknown. '
              'Distances and bearings use the map center.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onTertiaryContainer,
                fontSize: 10.5,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_query.isNotEmpty) return _buildSearchBody(theme);
    if (_loadingFilters) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_filtersError != null) {
      return _PanelMessage(
        icon: Icons.error_outline,
        title: 'Could not load the pilot filter',
        message: _filtersError!,
        actionLabel: 'Try again',
        onAction: () => _loadFilters(initial: true),
      );
    }
    if (!widget.livePilotsEnabled) {
      return _PanelMessage(
        icon: Icons.visibility_off_outlined,
        title: 'Live Pilots Are Off',
        message: 'Use the menu to turn on Live Pilots.',
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.mapCenter,
        widget.distanceReference,
      ]),
      builder: (context, _) {
        final center = widget.mapCenter.value;
        final distanceReference = widget.distanceReference.value ?? center;
        return _buildList(theme, center, distanceReference);
      },
    );
  }

  Widget _buildList(
    ThemeData theme,
    LatLng? center,
    LatLng? distanceReference,
  ) {
    final now = DateTime.now().toUtc();
    final liveById = <int, LivePilotSnapshot>{};
    for (final snapshot in widget.livePilots) {
      final userId = snapshot.skyLinesUserId ?? snapshot.pilotId;
      liveById.putIfAbsent(userId, () => snapshot);
    }

    final selectedRows = _selectedRows(
      distanceReference,
      center,
      now,
      liveById,
    );
    final nearbyRows = _nearbyRows(distanceReference, center, liveById);
    final children = <Widget>[];

    if (_filters.isNotEmpty) {
      children.add(_sectionHeader('Selected pilots (${selectedRows.length})'));
      children.addAll(_rowWidgets(selectedRows));
    }

    if (nearbyRows.isNotEmpty) {
      if (_filters.isNotEmpty) {
        children.add(_sectionHeader('Other live pilots'));
      }
      children.addAll(_rowWidgets(nearbyRows));
    } else if (_filters.isEmpty) {
      children.add(
        _PanelMessage(
          icon: Icons.people_outline,
          title: 'No live pilots within ${_radiusLabel()}',
          message: 'Search SkyLines to choose pilots.',
        ),
      );
    } else {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Text(
            'No other live pilots within ${_radiusLabel()}.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: children,
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(title, style: Theme.of(context).textTheme.labelLarge),
    );
  }

  List<Widget> _rowWidgets(List<_PanelRow> rows) {
    final widgets = <Widget>[];
    for (var index = 0; index < rows.length; index++) {
      widgets.add(_buildRow(rows[index]));
      if (index < rows.length - 1) {
        widgets.add(const Divider(height: 1, indent: 20));
      }
    }
    return widgets;
  }

  Widget _buildRow(_PanelRow row) {
    final theme = Theme.of(context);
    final filter = row.filter;
    final user = row.user;
    final busyKey = filter != null ? _filterKey(filter) : _skyKey(user!.id);
    final busy = _busyKeys.contains(busyKey) || _clearing;
    final onToggle = filter != null
        ? () => _removeFilter(filter)
        : () => _toggleUser(user!);
    final skylineId = row.skylineId;
    final name = row.descriptor.name;
    final isSelected =
        skylineId != null && skylineId == widget.selectedPilotId;
    VoidCallback? onShowPath;
    if (isSelected) {
      onShowPath = widget.onPilotSelectionCleared;
    } else if (row.canSelect && skylineId != null) {
      if (filter != null) {
        onShowPath = () => widget.onPilotSelected(skylineId);
      } else if (user != null) {
        onShowPath = () => _toggleUserAndSelect(user);
      }
    }
    final bearing = row.descriptor.bearingDegrees;
    final canNavigate = row.position != null;
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(
                    left: 8,
                    top: 7,
                    bottom: 7,
                  ),
                  child: Container(
                    key: ValueKey('live_pilot_status_bar_$skylineId'),
                    width: 4,
                    decoration: BoxDecoration(
                      color: row.descriptor.statusColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: filter != null
                        ? 'Untrack $name'
                        : 'Track $name',
                    child: InkWell(
                      onTap: busy ? null : onToggle,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 7, bottom: 7),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              key: ValueKey('live_pilot_name_$skylineId'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              row.descriptor.metrics,
                              key: ValueKey('live_pilot_metrics_$skylineId'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10.5),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              key: ValueKey('live_pilot_third_line_$skylineId'),
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Text(
                                  row.descriptor.distanceLabel,
                                  key: ValueKey('live_pilot_distance_$skylineId'),
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                if (bearing != null)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 2),
                                    child: Transform.rotate(
                                      angle: bearing * math.pi / 180,
                                      child: Icon(
                                        Icons.arrow_upward,
                                        key: ValueKey('live_pilot_bearing_$skylineId'),
                                        size: 10,
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                IconButton(
                                  key: ValueKey('live_pilot_navigate_$skylineId'),
                                  tooltip: 'Navigate to $name',
                                  onPressed: canNavigate && !busy
                                      ? () => unawaited(_navigateToPilot(row))
                                      : null,
                                  icon: const Icon(Icons.directions, size: 18),
                                  color: Colors.blue,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 32,
                                    height: 18,
                                  ),
                                  style: IconButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(32, 18),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey('live_pilot_show_path_$skylineId'),
                                  tooltip: isSelected ? 'Hide path' : 'Show path',
                                  onPressed: busy ? null : onShowPath,
                                  isSelected: isSelected,
                                  icon: const Icon(
                                    Icons.visibility,
                                    size: 18,
                                    color: livePilotAccent,
                                  ),
                                  selectedIcon: const Icon(
                                    Icons.visibility,
                                    size: 18,
                                    color: Colors.white,
                                  ),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 32,
                                    height: 18,
                                  ),
                                  style: IconButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(32, 18),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    backgroundColor: isSelected
                                        ? livePilotAccent
                                        : null,
                                    shape: const CircleBorder(),
                                  ),
                                ),
                              ],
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
    );
  }

  Future<void> _navigateToPilot(_PanelRow row) async {
    final position = row.position;
    if (position == null) return;
    final uri = Uri.parse(
      'https://maps.google.com/?daddr=${position.latitude},${position.longitude}',
    );
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      LoggingService.action('LivePilots', 'launch_navigation', {
        'latitude': position.latitude,
        'longitude': position.longitude,
      });
    } catch (error, stackTrace) {
      LoggingService.error('Failed to open navigation', error, stackTrace);
      _showMessage('Could not open navigation.');
    }
  }

  Widget _buildSearchBody(ThemeData theme) {
    if (_isSearching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_searchError != null) {
      return _PanelMessage(
        icon: Icons.cloud_off_outlined,
        title: 'SkyLines search failed',
        message: _searchError!,
        actionLabel: 'Try again',
        onAction: _retrySearch,
      );
    }
    if (_results.isEmpty) {
      return _PanelMessage(
        icon: Icons.search_off,
        title: 'No pilots found',
        message: 'No SkyLines user matches "$_query".',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: _results.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) => _buildSearchRow(_results[index]),
    );
  }

  Widget _buildSearchRow(SkyLinesUser user) {
    final theme = Theme.of(context);
    final selected = _filterFor(user.id) != null;
    final busyKey = _skyKey(user.id);
    final busy = _busyKeys.contains(busyKey) || _clearing;
    final userId = user.id;
    return Semantics(
      button: true,
      label: selected ? 'Remove ${user.name}' : 'Add ${user.name}',
      child: InkWell(
        onTap: busy ? null : () => _toggleUser(user),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      'SkyLines · $userId',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                selected ? Icons.check_circle : Icons.add_circle_outline,
                size: 18,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PanelRow {
  const _PanelRow({
    required this.descriptor,
    this.position,
    this.filter,
    this.user,
    this.skylineId,
    this.canSelect = false,
  });

  final LivePilotDescriptor descriptor;
  final LivePilotPosition? position;
  final TrackedPilot? filter;
  final SkyLinesUser? user;
  final int? skylineId;
  final bool canSelect;
}

class _PanelMessage extends StatelessWidget {
  const _PanelMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: theme.colorScheme.outline),
            const SizedBox(height: 8),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 8),
              TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
