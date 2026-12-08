import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../services/logging_service.dart';
import '../../utils/flyability_helper.dart';
import '../../utils/flyability_constants.dart';
import '../screens/site_details_screen.dart';
import 'multi_site_flyability_table.dart';
import 'fixed_column_table.dart';

/// Week summary table showing flyability for multiple sites across 7 days
/// Sites are rows, days are columns with color-coded daily summary
///
/// Interactive features:
/// - Click date header: Shows flyability for all sites on that day
/// - Click site name: Opens that site's page, the same route the map marker
///   uses. The day-by-hour table lives there, so the Forecast tab no longer
///   grows a second copy of it.
/// - Click cell: Opens the model forecast window for that site and day
class WeekSummaryTable extends StatefulWidget {
  final List<ParaglidingSite> sites;
  final Map<int, Map<String, List<WindData?>>> windDataByDay; // dayIndex -> siteKey -> hourly data
  final double maxWindSpeed;
  final double cautionWindSpeed;

  /// Called when the site page changes data the Sites tab shows, such as a
  /// favourite. The Forecast tab sits inside the same navigation shell, so it
  /// forwards the shell's refresh rather than letting the tab go stale.
  final VoidCallback? onDataChanged;

  const WeekSummaryTable({
    super.key,
    required this.sites,
    required this.windDataByDay,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.onDataChanged,
  });

  @override
  State<WeekSummaryTable> createState() => _WeekSummaryTableState();
}

class _WeekSummaryTableState extends State<WeekSummaryTable> {
  /// The day whose "all sites" view is open below the summary, if any.
  int? _selectedDayIndex;

  void _onDateHeaderTap(int dayIndex) {
    setState(() {
      _selectedDayIndex = _selectedDayIndex == dayIndex ? null : dayIndex;
    });
  }

  /// Open a site's page - the route the Sites map marker already uses.
  ///
  /// A site name lands on the plain forecast table. A summary cell no longer
  /// comes here: it opens the model forecast window directly, because the
  /// cell already names the site and the day.
  void _openSitePage(ParaglidingSite site) {
    LoggingService.action('Forecast', 'site_page_open', {
      'site_id': site.id,
      'site_name': site.name,
    });

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => SiteDetailsScreen(
          site: null,
          paraglidingSite: site,
          maxWindSpeed: widget.maxWindSpeed,
          cautionWindSpeed: widget.cautionWindSpeed,
          onFavoriteToggled: widget.onDataChanged,
        ),
      ),
    );
  }

  /// Open the site page on one day's tab.
  ///
  /// The day tabs live on the site page, so a summary cell opens that page
  /// with the day selected instead of pushing a separate window.
  void _onCellTap(ParaglidingSite site, int dayIndex) {
    LoggingService.action('Forecast', 'day_tab_open', {
      'site_id': site.id,
      'site_name': site.name,
      'day_index': dayIndex,
    });

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => SiteDetailsScreen(
          site: null,
          paraglidingSite: site,
          maxWindSpeed: widget.maxWindSpeed,
          cautionWindSpeed: widget.cautionWindSpeed,
          onFavoriteToggled: widget.onDataChanged,
          initialDayIndex: dayIndex,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tableBorder = TableBorder.all(
      color: Theme.of(context).dividerColor,
      width: 1.0,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Table with fixed first column. The day width follows the screen so
        // all seven days fit a phone. A narrow screen scrolls the table.
        LayoutBuilder(
          builder: (context, constraints) {
            const minDayWidth = 36.0;
            final available = constraints.maxWidth;
            final dayWidth = ((available -
                        FlyabilityConstants.siteColumnWidth) /
                    7)
                .clamp(minDayWidth, 48.0)
                .toDouble();
            final needed =
                FlyabilityConstants.siteColumnWidth + 7 * minDayWidth;

            final table = FixedColumnTable(
              firstColumnWidth: FlyabilityConstants.siteColumnWidth,
              fullTable: Table(
                defaultColumnWidth: FixedColumnWidth(dayWidth),
                columnWidths: const {
                  0: FixedColumnWidth(FlyabilityConstants.siteColumnWidth),
                },
                border: tableBorder,
                children: [
                  _buildHeaderRow(context),
                  ...widget.sites.map((site) => _buildSiteRow(context, site)),
                ],
              ),
              firstColumnTable: Table(
                columnWidths: const {
                  0: FixedColumnWidth(FlyabilityConstants.siteColumnWidth),
                },
                border: tableBorder,
                children: [
                  _buildHeaderRowFirstColumnOnly(context),
                  ...widget.sites.map(
                    (site) => _buildSiteRowFirstColumnOnly(context, site),
                  ),
                ],
              ),
            );

            if (available >= needed) return table;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: needed, child: table),
            );
          },
        ),

        // Legend
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _buildLegendItem(
                FlyabilityHelper.getColorForLevel(FlyabilityLevel.safe),
                'Flyable',
                '2+ consecutive green hours',
              ),
              _buildLegendItem(
                FlyabilityHelper.getColorForLevel(FlyabilityLevel.caution),
                'Caution',
                '2+ consecutive orange or green+orange pair',
              ),
              _buildLegendItem(
                FlyabilityHelper.getColorForLevel(FlyabilityLevel.unsafe),
                'Not Flyable',
                'unsafe conditions',
              ),
              _buildLegendItem(
                FlyabilityHelper.getColorForLevel(FlyabilityLevel.unknown),
                'Unknown',
                'scattered/insufficient data',
              ),
            ],
          ),
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Text(
            'Tap a date for all sites, a site name for its page, or a cell for its models',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ),

        // Detail table (shown below summary)
        if (_selectedDayIndex != null) _buildDetailSection(context),
      ],
    );
  }

  Widget _buildDetailSection(BuildContext context) {
    final dayIndex = _selectedDayIndex!;
    final date = DateTime.now().add(Duration(days: dayIndex));
    final title = DateFormat('EEEE, MMMM d').format(date);
    final windDataBySite = widget.windDataByDay[dayIndex] ?? {};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 32, thickness: 2),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                onPressed: () {
                  setState(() {
                    _selectedDayIndex = null;
                  });
                },
                tooltip: 'Close detail view',
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(16.0),
          child: MultiSiteFlyabilityTable(
            sites: widget.sites,
            windDataBySite: windDataBySite,
            date: date,
            maxWindSpeed: widget.maxWindSpeed,
            cautionWindSpeed: widget.cautionWindSpeed,
            onSiteTap: _openSitePage,
          ),
        ),
      ],
    );
  }


  TableRow _buildHeaderRow(BuildContext context) {
    final now = DateTime.now();

    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        Container(
          height: FlyabilityConstants.headerHeight,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
          child: const Text(
            'Site',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
        ),
        ...List.generate(7, (dayIndex) {
          final date = now.add(Duration(days: dayIndex));
          final dayName = DateFormat('EEE').format(date);
          final dayNum = DateFormat('d').format(date);

          final isSelected = _selectedDayIndex == dayIndex;

          return InkWell(
            onTap: () => _onDateHeaderTap(dayIndex),
            child: Container(
              height: FlyabilityConstants.headerHeight,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 2.0),
              decoration: isSelected
                  ? BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.3),
                    )
                  : null,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    dayName,
                    style: TextStyle(
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                  Text(
                    dayNum,
                    style: const TextStyle(
                      fontSize: 9,
                      color: Colors.grey,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  TableRow _buildSiteRow(BuildContext context, ParaglidingSite site) {
    final siteKey = generateSiteKey(site);

    return TableRow(
      children: [
        // Site name cell - opens that site's page
        InkWell(
          onTap: () => _openSitePage(site),
          child: Container(
            height: 48.0, // Week summary uses larger cells
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 4.0),
            child: Tooltip(
              message: site.name,
              child: Text(
                site.name,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
          ),
        ),
        // Day cells
        ...List.generate(7, (dayIndex) {
          final dayData = widget.windDataByDay[dayIndex];
          if (dayData == null) return _buildEmptyCell();

          final siteWindData = dayData[siteKey];
          if (siteWindData == null) return _buildEmptyCell();

          return _buildSummaryCell(
            site: site,
            dayIndex: dayIndex,
            hourlyData: siteWindData,
          );
        }),
      ],
    );
  }

  /// Build header row with only the first column (for fixed column overlay)
  TableRow _buildHeaderRowFirstColumnOnly(BuildContext context) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        Container(
          height: FlyabilityConstants.headerHeight,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
          child: const Text(
            'Site',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
        ),
      ],
    );
  }

  /// Build site row with only the first column (for fixed column overlay)
  TableRow _buildSiteRowFirstColumnOnly(BuildContext context, ParaglidingSite site) {
    return TableRow(
      children: [
        InkWell(
          onTap: () => _openSitePage(site),
          child: Container(
            height: 48.0, // Week summary uses larger cells
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 4.0),
            child: Tooltip(
              message: site.name,
              child: Text(
                site.name,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyCell() {
    return Container(
      height: 48.0, // Week summary uses larger cells
      alignment: Alignment.center,
      child: const Text(
        '-',
        style: TextStyle(fontSize: 10, color: Colors.grey),
      ),
    );
  }

  Widget _buildSummaryCell({
    required ParaglidingSite site,
    required int dayIndex,
    required List<WindData?> hourlyData,
  }) {
    // Calculate daily summary (peak hours: 10am-4pm, indices 3-9 in 7am-7pm range)
    final peakHours = hourlyData.sublist(3, 10); // 10am (index 3) to 4pm (index 9)

    final flyabilityLevel = _calculateDailySummary(
      peakHours: peakHours,
      site: site,
    );

    final bgColor = FlyabilityHelper.getColorForLevel(flyabilityLevel);

    // No hover tooltip. A summary cell is a tap target, and the hover card
    // covered the table. The cell opens the model forecast window for the day.
    return InkWell(
      key: ValueKey('summary-${generateSiteKey(site)}-$dayIndex'),
      onTap: () => _onCellTap(site, dayIndex),
      child: Container(
        height: 48.0, // Week summary uses larger cells
        alignment: Alignment.center,
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: bgColor,
          ),
        ),
      ),
    );
  }

  FlyabilityLevel _calculateDailySummary({
    required List<WindData?> peakHours,
    required ParaglidingSite site,
  }) {
    // Calculate flyability for each peak hour
    final levels = peakHours.map((windData) {
      if (windData == null) return null;

      // Note: daylight times not available here as we don't have forecast objects
      // Only WindData is passed to this widget. This is acceptable as the week summary
      // shows aggregate flyability and doesn't need precise daylight filtering.
      return FlyabilityHelper.getFlyabilityLevel(
        windData: windData,
        siteDirections: site.windDirections,
        maxSpeed: widget.maxWindSpeed,
        cautionSpeed: widget.cautionWindSpeed,
      );
    }).toList();

    // Check for 2+ consecutive green hours
    if (FlyabilityHelper.hasConsecutiveLevels(
      levels: levels,
      targetLevel: FlyabilityLevel.safe,
    )) {
      return FlyabilityLevel.safe;
    }

    // Check for 2+ consecutive yellow hours OR green+orange pair
    // This checks for flyable windows BEFORE penalizing for scattered red hours
    if (FlyabilityHelper.hasConsecutiveLevels(
      levels: levels,
      targetLevel: FlyabilityLevel.caution,
    ) || _hasGreenOrangePair(levels)) {
      return FlyabilityLevel.caution;
    }

    // Check for any red (unsafe) hours
    if (levels.contains(FlyabilityLevel.unsafe)) {
      return FlyabilityLevel.unsafe;
    }

    // Default to unknown if no clear pattern (scattered/insufficient data)
    return FlyabilityLevel.unknown;
  }

  /// Check if there's a consecutive pair of green and orange hours (in any order)
  bool _hasGreenOrangePair(List<FlyabilityLevel?> levels) {
    for (int i = 0; i < levels.length - 1; i++) {
      final current = levels[i];
      final next = levels[i + 1];

      if (current == null || next == null) continue;

      // Check for green+orange or orange+green pair
      if ((current == FlyabilityLevel.safe && next == FlyabilityLevel.caution) ||
          (current == FlyabilityLevel.caution && next == FlyabilityLevel.safe)) {
        return true;
      }
    }
    return false;
  }

  Widget _buildLegendItem(Color color, String label, String tooltip) {
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 11),
          ),
        ],
      ),
    );
  }
}
