import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../utils/flyability_constants.dart';
import 'flyability_cell.dart';

/// Shared widget for displaying a single site's 7-day flyability forecast
///
/// Displays an Hours × Dates table with:
/// - 13 rows (hours from 7am to 7pm)
/// - one column per day (7 days)
/// - Color-coded flyability cells using FlyabilityCellWidget
///
/// The hour is the row label, so each day reads down its own column. The day
/// columns divide the available width, and only the hour label column is a
/// fixed width, so the table fits without a sideways scroll.
///
/// A date header is tappable when [onDayTap] is set. A cell is tappable when
/// [onCellTap] is set. The site page uses both to open the model forecast
/// window for that day, with the cell's hour selected when one was tapped.
///
/// Note: Attribution bar should be added by parent widget using ForecastAttributionBar
class SiteForecastTable extends StatelessWidget {
  final ParaglidingSite site;
  final Map<int, List<WindData?>> windDataByDay; // dayIndex (0-6) -> hourly data (7am-7pm)
  final double maxWindSpeed;
  final double cautionWindSpeed;

  /// Called with the tapped day index (0-6). Null leaves the dates read-only.
  final ValueChanged<int>? onDayTap;

  /// Called with the tapped day and hour index (0 is 07:00). Null leaves the
  /// cells read-only.
  final void Function(int dayIndex, int hourIndex)? onCellTap;

  /// A cell to outline, such as the current hour on today's column.
  final int? selectedDayIndex;
  final int? selectedHourIndex;

  const SiteForecastTable({
    super.key,
    required this.site,
    required this.windDataByDay,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.onDayTap,
    this.onCellTap,
    this.selectedDayIndex,
    this.selectedHourIndex,
  });

  @override
  Widget build(BuildContext context) {
    final tableBorder = TableBorder.all(
      color: Theme.of(context).dividerColor,
      width: 1.0,
    );

    // Align loosens the tight width a stretched Column hands down, so the
    // ConstrainedBox cap can actually apply on a wide screen. Without it the
    // table fills the whole tab and the columns grow with it.
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: FlyabilityConstants.tableMaxWidth(7),
        ),
        child: Table(
          defaultColumnWidth: const FlexColumnWidth(),
          columnWidths: const {
            0: FixedColumnWidth(FlyabilityConstants.timeColumnWidth),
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
      height: FlyabilityConstants.headerHeight,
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
  Widget _buildDayHeaderCell(BuildContext context, int dayIndex) {
    final date = DateTime.now().add(Duration(days: dayIndex));

    return InkWell(
      onTap: onDayTap == null ? null : () => onDayTap!(dayIndex),
      child: Container(
        height: FlyabilityConstants.headerHeight,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _weekdayLabel(date),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
            Text(
              _dayNumber(date),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 10, color: Colors.grey),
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
        ...List.generate(
          7,
          (dayIndex) => _buildDataCell(context, dayIndex, hourIndex),
        ),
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

  Widget _buildDataCell(
    BuildContext context,
    int dayIndex,
    int hourIndex,
  ) {
    final siteWindData = windDataByDay[dayIndex];
    if (siteWindData == null ||
        hourIndex >= siteWindData.length ||
        siteWindData[hourIndex] == null) {
      return _buildEmptyCell();
    }

    final cell = FlyabilityCellWidget(
      windData: siteWindData[hourIndex]!,
      site: site,
      maxWindSpeed: maxWindSpeed,
      cautionWindSpeed: cautionWindSpeed,
    );

    Widget result = cell;
    if (onCellTap != null) {
      result = InkWell(
        onTap: () => onCellTap!(dayIndex, hourIndex),
        child: cell,
      );
    }

    final isSelected =
        dayIndex == selectedDayIndex && hourIndex == selectedHourIndex;
    if (!isSelected) return result;

    // The outline is painted over the cell, so the row height does not change.
    return Container(
      foregroundDecoration: BoxDecoration(
        border: Border.all(
          color: Theme.of(context).colorScheme.primary,
          width: 2,
        ),
      ),
      child: result,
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
