import 'package:flutter/material.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../utils/flyability_constants.dart';
import 'flyability_cell.dart';
import 'fixed_column_table.dart';

/// Table widget displaying flyability for multiple sites across hours
/// Sites are shown as rows, hours (7am-7pm) as columns
class MultiSiteFlyabilityTable extends StatelessWidget {
  final List<ParaglidingSite> sites;
  final Map<String, List<WindData?>> windDataBySite; // Site key -> 13 hours of wind data
  final DateTime date;
  final double maxWindSpeed;
  final double cautionWindSpeed;

  /// A site name opens that site's page when this is set. The forecast has two
  /// tables with site rows, and a site name means the same thing in both.
  final void Function(ParaglidingSite site)? onSiteTap;

  const MultiSiteFlyabilityTable({
    super.key,
    required this.sites,
    required this.windDataBySite,
    required this.date,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.onSiteTap,
  });

  @override
  Widget build(BuildContext context) {
    final tableBorder = TableBorder.all(
      color: Theme.of(context).dividerColor,
      width: 1.0,
    );

    return FixedColumnTable(
      firstColumnWidth: FlyabilityConstants.siteColumnWidth,
      fullTable: Table(
        defaultColumnWidth: const FixedColumnWidth(FlyabilityConstants.cellSize),
        columnWidths: const {
          0: FixedColumnWidth(FlyabilityConstants.siteColumnWidth), // Site name column wider
        },
        border: tableBorder,
        children: [
          _buildHeaderRow(context),
          ...sites.map((site) => _buildSiteRow(context, site)),
        ],
      ),
      firstColumnTable: Table(
        columnWidths: const {
          0: FixedColumnWidth(FlyabilityConstants.siteColumnWidth),
        },
        border: tableBorder,
        children: [
          _buildHeaderRowFirstColumnOnly(context),
          ...sites.map((site) => _buildSiteRowFirstColumnOnly(context, site)),
        ],
      ),
    );
  }

  TableRow _buildHeaderRow(BuildContext context) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        _buildHeaderCell(context, 'Site', isFirst: true),
        ...List.generate(FlyabilityConstants.hoursToShow, (hour) =>
          _buildHeaderCell(context, '${hour + FlyabilityConstants.startHour}h')),
      ],
    );
  }

  Widget _buildHeaderCell(BuildContext context, String text, {bool isFirst = false}) {
    return Container(
      height: FlyabilityConstants.cellSize,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 2.0),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: isFirst ? FontWeight.bold : FontWeight.w500,
          fontSize: isFirst ? 12 : 10,
        ),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  TableRow _buildSiteRow(BuildContext context, ParaglidingSite site) {
    // Get site key for wind data lookup
    final siteKey = generateSiteKey(site);
    final siteWindData = windDataBySite[siteKey] ?? [];

    return TableRow(
      children: [
        // Site name cell
        _buildSiteNameCell(context, site),
        // Hour cells
        ...List.generate(FlyabilityConstants.hoursToShow, (hourIndex) {
          if (hourIndex >= siteWindData.length || siteWindData[hourIndex] == null) {
            return _buildEmptyCell();
          }

          return FlyabilityCellWidget(
            windData: siteWindData[hourIndex]!,
            site: site,
            maxWindSpeed: maxWindSpeed,
            cautionWindSpeed: cautionWindSpeed,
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
        _buildHeaderCell(context, 'Site', isFirst: true),
      ],
    );
  }

  /// Build site row with only the first column (for fixed column overlay)
  TableRow _buildSiteRowFirstColumnOnly(BuildContext context, ParaglidingSite site) {
    return TableRow(
      children: [
        _buildSiteNameCell(context, site),
      ],
    );
  }

  /// The site name cell, tappable when [onSiteTap] is set.
  ///
  /// Built once for both tables: the fixed-column overlay is what the finger
  /// actually lands on, so a cell that is only tappable in the full table is
  /// a cell that is not tappable at all.
  Widget _buildSiteNameCell(BuildContext context, ParaglidingSite site) {
    final cell = Container(
      height: FlyabilityConstants.cellSize,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: Tooltip(
        message: site.name,
        child: Text(
          site.name,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        ),
      ),
    );

    if (onSiteTap == null) return cell;

    return InkWell(
      onTap: () => onSiteTap!(site),
      child: cell,
    );
  }

  Widget _buildEmptyCell() {
    return Container(
      height: FlyabilityConstants.cellSize,
      alignment: Alignment.center,
      child: const Text('-', style: TextStyle(fontSize: 10, color: Colors.grey)),
    );
  }
}
