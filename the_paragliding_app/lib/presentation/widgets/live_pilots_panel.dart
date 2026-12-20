import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../data/models/live_pilot_snapshot.dart';
import '../../data/models/pilot_source.dart';
import '../../data/models/tracked_pilot.dart';
import '../../services/database_service.dart';
import '../../services/logging_service.dart';
import '../../services/skylines/skylines_api_client.dart';
import '../../utils/live_pilot_descriptor.dart';
import '../../utils/live_pilot_utils.dart';
import 'common/app_search_field.dart';
import 'live_pilot_canopy.dart';

/// The narrow Live Pilots panel. It contains the live list, filter controls,
/// and a compact search for adding SkyLines users.
class LivePilotsPanel extends StatefulWidget {
  const LivePilotsPanel({
    super.key,
    this.client,
    required this.livePilots,
    required this.mapCenter,
    required this.livePilotsEnabled,
    required this.radiusKm,
    required this.speedThresholdKmh,
    required this.onClose,
    required this.onLivePilotsEnabledChanged,
    required this.onRadiusChanged,
    required this.onPilotSelected,
    required this.onFiltersChanged,
    this.isSheet = false,
  });

  final SkyLinesApiClient? client;
  final List<LivePilotSnapshot> livePilots;
  final ValueListenable<LatLng?> mapCenter;
  final bool livePilotsEnabled;
  final double radiusKm;
  final double speedThresholdKmh;
  final VoidCallback onClose;
  final ValueChanged<bool> onLivePilotsEnabledChanged;
  final ValueChanged<double> onRadiusChanged;
  final ValueChanged<int> onPilotSelected;
  final VoidCallback onFiltersChanged;
  final bool isSheet;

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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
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
    final users = _nearbyRows(center, liveById)
        .map((row) => row.user)
        .whereType<SkyLinesUser>()
        .toList();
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
    LatLng? center,
    DateTime now,
    Map<int, LivePilotSnapshot> liveById,
  ) {
    final rows = <_PanelRow>[];
    for (final pilot in _filters) {
      final userId = pilot.skyLinesUserId;
      final live = userId == null ? null : liveById[userId];
      final descriptor = _descriptorForFilter(pilot, live, center, now);
      final distance = descriptor.distanceKm;
      rows.add(_PanelRow(
        descriptor: descriptor,
        filter: pilot,
        skylineId: userId,
        canSelect: userId != null &&
            live != null &&
            live.position != null &&
            distance != null &&
            distance <= widget.radiusKm,
      ));
    }
    rows.sort(_compareRows);
    return rows;
  }

  List<_PanelRow> _nearbyRows(
    LatLng? center,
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
        mapCenter: center,
      );
      final distance = descriptor.distanceKm;
      if (distance == null || distance > widget.radiusKm) continue;
      rows.add(_PanelRow(
        descriptor: descriptor,
        user: SkyLinesUser(id: userId, name: snapshot.displayName),
        skylineId: userId,
        canSelect: true,
      ));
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
    return Material(
      color: theme.colorScheme.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            if (widget.isSheet)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Live Pilots',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (!_loadingFilters && _filtersError == null)
                    TextButton(
                      onPressed: _clearing
                          ? null
                          : _filters.isNotEmpty
                              ? _clearFilter
                              : _selectAllLive,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: Text(
                        _filters.isNotEmpty ? 'Deselect all' : 'Select all',
                      ),
                    ),
                  IconButton(
                    tooltip: 'Close Live Pilots',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
              child: Row(
                children: [
                  Checkbox(
                    value: widget.livePilotsEnabled,
                    onChanged: (value) =>
                        widget.onLivePilotsEnabledChanged(value ?? false),
                    visualDensity: VisualDensity.compact,
                  ),
                  const Expanded(child: Text('Live pilots')),
                  Text(
                    'Within',
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(width: 4),
                  DropdownButton<double>(
                    value: widget.radiusKm,
                    isDense: true,
                    underline: const SizedBox.shrink(),
                    items: livePilotRadiusChoicesKm.map((value) {
                      return DropdownMenuItem<double>(
                        value: value,
                        child: Text('${value.round()} km'),
                      );
                    }).toList(),
                    onChanged: widget.livePilotsEnabled
                        ? (value) {
                            if (value != null) {
                              widget.onRadiusChanged(value);
                            }
                          }
                        : null,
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
          ],
        ),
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
        title: 'Live pilots are off',
        message: 'Turn on Live pilots to see live pilots again.',
      );
    }
    return ValueListenableBuilder<LatLng?>(
      valueListenable: widget.mapCenter,
      builder: (context, center, _) => _buildList(theme, center),
    );
  }

  Widget _buildList(ThemeData theme, LatLng? center) {
    final now = DateTime.now().toUtc();
    final liveById = <int, LivePilotSnapshot>{};
    for (final snapshot in widget.livePilots) {
      final userId = snapshot.skyLinesUserId ?? snapshot.pilotId;
      liveById.putIfAbsent(userId, () => snapshot);
    }

    final selectedRows = _selectedRows(center, now, liveById);
    final nearbyRows = _nearbyRows(center, liveById);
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
      children.add(_PanelMessage(
        icon: Icons.people_outline,
        title: 'No live pilots within ${_radiusLabel()}',
        message: 'Search SkyLines to choose pilots.',
      ));
    } else {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Text(
          'No other live pilots within ${_radiusLabel()}.',
          style: theme.textTheme.bodySmall,
        ),
      ));
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: children,
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge,
      ),
    );
  }

  List<Widget> _rowWidgets(List<_PanelRow> rows) {
    final widgets = <Widget>[];
    for (var index = 0; index < rows.length; index++) {
      widgets.add(_buildRow(rows[index]));
      if (index < rows.length - 1) {
        widgets.add(const Divider(height: 1, indent: 44));
      }
    }
    return widgets;
  }

  Widget _buildRow(_PanelRow row) {
    final filter = row.filter;
    final user = row.user;
    final busyKey = filter != null ? _filterKey(filter) : _skyKey(user!.id);
    final busy = _busyKeys.contains(busyKey) || _clearing;
    final onToggle = filter != null
        ? () => _removeFilter(filter)
        : () => _toggleUser(user!);
    VoidCallback? onSelect;
    if (row.canSelect && row.skylineId != null) {
      if (filter != null) {
        onSelect = () => widget.onPilotSelected(row.skylineId!);
      } else if (user != null) {
        onSelect = () => _toggleUserAndSelect(user);
      }
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 44,
          child: Checkbox(
            value: filter != null,
            onChanged: busy ? null : (_) => onToggle(),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        Expanded(
          child: InkWell(
            onTap: onSelect,
            child: Padding(
              padding: const EdgeInsets.only(top: 7, right: 8, bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1, right: 8),
                    child: LivePilotCanopy(
                      color: row.descriptor.statusColor,
                      size: livePilotCanopyPanelSize,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.descriptor.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          row.descriptor.metrics,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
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
    final selected = _filterFor(user.id) != null;
    final busyKey = _skyKey(user.id);
    final busy = _busyKeys.contains(busyKey) || _clearing;
    final userId = user.id;
    return Row(
      children: [
        SizedBox(
          width: 44,
          child: Checkbox(
            value: selected,
            onChanged: busy ? null : (_) => _toggleUser(user),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        Expanded(
          child: InkWell(
            onTap: busy ? null : () => _toggleUser(user),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'SkyLines · $userId',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PanelRow {
  const _PanelRow({
    required this.descriptor,
    this.filter,
    this.user,
    this.skylineId,
    this.canSelect = false,
  });

  final LivePilotDescriptor descriptor;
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
              TextButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
