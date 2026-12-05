import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../utils/flyability_constants.dart';
import 'flyability_cell.dart';
import 'fixed_column_table.dart';

/// Shared widget for displaying a single site's 7-day flyability forecast
///
/// Displays an Hours × Dates table with:
/// - 13 rows (hours from 7am to 7pm)
/// - one column per day (7 days)
/// - Color-coded flyability cells using FlyabilityCellWidget
///
/// The hour is the row label, so each day reads down its own column. A date
/// column header is tappable when [onDayTap] is set. The site page uses that
/// to open the model comparison for that day.
///
/// Note: Attribution bar should be added by parent widget using ForecastAttributionBar
class SiteForecastTable extends StatelessWidget {
  final ParaglidingSite site;
  final Map<int, List<WindData?>> windDataByDay; // dayIndex (0-6) -> hourly data (7am-7pm)
  final double maxWindSpeed;
  final double cautionWindSpeed;

  /// Width of each day column, in the header and in the body.
  final double dayColumnWidth;

  /// Width of the fixed hour-label column on the left.
  final double timeColumnWidth;

  /// Called with the tapped day index (0-6). Null leaves the dates read-only.
  final ValueChanged<int>? onDayTap;

  /// The day whose comparison is open, if any. Highlights that column.
  final int? selectedDayIndex;

  const SiteForecastTable({
    super.key,
    required this.site,
    required this.windDataByDay,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.dayColumnWidth = 44.0,
    this.timeColumnWidth = 44.0,
    this.onDayTap,
    this.selectedDayIndex,
  });

  @override
  Widget build(BuildContext context) {
    final tableBorder = TableBorder.all(
      color: Theme.of(context).dividerColor,
      width: 1.0,
    );

    return FixedColumnTable(
      firstColumnWidth: timeColumnWidth,
      fullTable: Table(
        defaultColumnWidth: FixedColumnWidth(dayColumnWidth),
        columnWidths: {
          0: FixedColumnWidth(timeColumnWidth),
        },
        border: tableBorder,
        children: [
          _buildHeaderRow(context),
          ...List.generate(
            FlyabilityConstants.hoursToShow,
            (hourIndex) => _buildHourRow(context, hourIndex),
          ),
        ],
      ),
      firstColumnTable: Table(
        columnWidths: {
          0: FixedColumnWidth(timeColumnWidth),
        },
        border: tableBorder,
        children: [
          _buildHeaderRowFirstColumnOnly(context),
          ...List.generate(
            FlyabilityConstants.hoursToShow,
            _buildHourRowFirstColumnOnly,
          ),
        ],
      ),
    );
  }

  /// The header row: the hour label, then one day per column.
  TableRow _buildHeaderRow(BuildContext context) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        _buildHeaderCell('Time', isFirst: true),
        ...List.generate(7, (dayIndex) => _buildDayHeaderCell(context, dayIndex)),
      ],
    );
  }

  Widget _buildHeaderCell(String text, {bool isFirst = false}) {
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
      ),
    );
  }

  /// The date header for one day column, tappable when [onDayTap] is set.
  ///
  /// The fixed-column overlay only carries the hour labels now, so this cell
  /// is the single copy the finger can reach.
  Widget _buildDayHeaderCell(BuildContext context, int dayIndex) {
    final date = DateTime.now().add(Duration(days: dayIndex));
    final isSelected = selectedDayIndex == dayIndex;

    return InkWell(
      onTap: onDayTap == null ? null : () => onDayTap!(dayIndex),
      child: Container(
        height: FlyabilityConstants.cellSize,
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
              _weekdayLabel(date),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
            Text(
              _dayNumber(date),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 9, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  /// One hour row: the hour label, then that hour's cell for every day.
  TableRow _buildHourRow(BuildContext context, int hourIndex) {
    return TableRow(
      children: [
        _buildHourLabelCell(hourIndex),
        ...List.generate(7, (dayIndex) => _buildDataCell(dayIndex, hourIndex)),
      ],
    );
  }

  Widget _buildHourLabelCell(int hourIndex) {
    return Container(
      height: FlyabilityConstants.cellSize,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: Text(
        '${hourIndex + FlyabilityConstants.startHour}h',
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _buildDataCell(int dayIndex, int hourIndex) {
    final siteWindData = windDataByDay[dayIndex];
    if (siteWindData == null ||
        hourIndex >= siteWindData.length ||
        siteWindData[hourIndex] == null) {
      return _buildEmptyCell();
    }

    return FlyabilityCellWidget(
      windData: siteWindData[hourIndex]!,
      site: site,
      maxWindSpeed: maxWindSpeed,
      cautionWindSpeed: cautionWindSpeed,
    );
  }

  /// Build header row with only the first column (for fixed column overlay)
  TableRow _buildHeaderRowFirstColumnOnly(BuildContext context) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        _buildHeaderCell('Time', isFirst: true),
      ],
    );
  }

  /// Build an hour row with only the first column (for fixed column overlay)
  TableRow _buildHourRowFirstColumnOnly(int hourIndex) {
    return TableRow(
      children: [
        _buildHourLabelCell(hourIndex),
      ],
    );
  }

  Widget _buildEmptyCell() {
    return Container(
      height: FlyabilityConstants.cellSize,
      alignment: Alignment.center,
      child: const Text('-', style: TextStyle(fontSize: 10, color: Colors.grey)),
    );
  }

  /// The weekday, such as "Sat", on the first header line.
  ///
  /// "Today" and "Tomorrow" were replaced by the date. The label is split over
  /// two lines so a narrow column still reads as a date: the weekday on top
  /// and the day number below it.
  String _weekdayLabel(DateTime date) {
    return DateFormat('EEE').format(date);
  }

  /// The day number, such as "6", on the second header line.
  String _dayNumber(DateTime date) {
    return DateFormat('d').format(date);
  }
}
