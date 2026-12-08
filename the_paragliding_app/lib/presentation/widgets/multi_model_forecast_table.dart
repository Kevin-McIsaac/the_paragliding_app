import 'package:flutter/material.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/weather_model.dart';
import '../../utils/flyability_constants.dart';
import 'flyability_cell.dart';

/// Widget for displaying hourly flyability forecast from multiple weather models
///
/// Shows an Hours × Models table with:
/// - 13 rows (hours from 7am to 7pm)
/// - one column per weather model
/// - Color-coded flyability cells using FlyabilityCellWidget
///
/// The hour is the row label, so each model reads down its own column. The
/// model columns divide the available width, and only the hour label column
/// is a fixed width. The currently selected model column is tinted.
class MultiModelForecastTable extends StatelessWidget {
  final ParaglidingSite site;
  final Map<WeatherModel, List<WindData?>> windDataByModel; // model -> hourly data (7am-7pm)
  final double maxWindSpeed;
  final double cautionWindSpeed;
  final WeatherModel? selectedModel; // Currently selected model to highlight

  /// The hour whose cell is open, if any. The cell gets an outline so the
  /// wind rose above the table and the table agree on one cell.
  final int? selectedHourIndex;

  /// Called with the tapped model and hour index (0 is 07:00). Null leaves
  /// the cells inert.
  final void Function(WeatherModel model, int hourIndex)? onCellTap;

  const MultiModelForecastTable({
    super.key,
    required this.site,
    required this.windDataByModel,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.selectedModel,
    this.selectedHourIndex,
    this.onCellTap,
  });

  @override
  Widget build(BuildContext context) {
    // Columns keep one order: alphabetically by display name. Moving the
    // selected model first made a cell tap rearrange the table under the
    // finger, so the column the pilot just tapped jumped to the start.
    final models = windDataByModel.keys.toList()
      ..sort(WeatherModel.byDisplayName);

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
          maxWidth: FlyabilityConstants.tableMaxWidth(models.length),
        ),
        child: Table(
          defaultColumnWidth: const FlexColumnWidth(),
          columnWidths: const {
            0: FixedColumnWidth(FlyabilityConstants.timeColumnWidth),
          },
          border: tableBorder,
          children: [
            _buildHeaderRow(context, models),
            ...List.generate(
              FlyabilityConstants.hoursToShow,
              (hourIndex) => _buildHourRow(context, models, hourIndex),
            ),
          ],
        ),
      ),
    );
  }

  /// The header row: the hour label, then one model per column.
  TableRow _buildHeaderRow(BuildContext context, List<WeatherModel> models) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        _buildHeaderCell('Time', isFirst: true),
        ...models.map((model) => _buildModelHeaderCell(context, model)),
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

  /// The column header for one model, tinted when that model is selected.
  Widget _buildModelHeaderCell(BuildContext context, WeatherModel model) {
    final isSelected = model == selectedModel;

    return Tooltip(
      message: '${model.displayName}\n${model.description}',
      child: Container(
        height: FlyabilityConstants.headerHeight,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2.0),
        decoration: isSelected
            ? BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.2),
              )
            : null,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                model.abbrev,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? Theme.of(context).colorScheme.primary : null,
                ),
              ),
            ),
            if (isSelected) ...[
              const SizedBox(width: 2),
              Icon(
                Icons.check_circle,
                size: 10,
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// One hour row: the hour label, then that hour's cell for every model.
  TableRow _buildHourRow(BuildContext context, List<WeatherModel> models, int hourIndex) {
    return TableRow(
      children: [
        _buildHourLabelCell(hourIndex),
        ...models.map((model) => _buildModelDataCell(context, model, hourIndex)),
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

  Widget _buildModelDataCell(BuildContext context, WeatherModel model, int hourIndex) {
    final modelWindData = windDataByModel[model];
    final isSelected = model == selectedModel;
    final isSelectedCell = isSelected && hourIndex == selectedHourIndex;

    Widget cell;
    if (modelWindData == null ||
        hourIndex >= modelWindData.length ||
        modelWindData[hourIndex] == null) {
      cell = _buildEmptyCell();
    } else {
      cell = FlyabilityCellWidget(
        windData: modelWindData[hourIndex]!,
        site: site,
        maxWindSpeed: maxWindSpeed,
        cautionWindSpeed: cautionWindSpeed,
      );
    }

    if (onCellTap != null) {
      cell = InkWell(
        onTap: () => onCellTap!(model, hourIndex),
        child: cell,
      );
    }

    if (!isSelected) return cell;

    return Container(
      color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.1),
      // The outline is painted over the cell, so it adds no size to the fixed
      // row height.
      foregroundDecoration: isSelectedCell
          ? BoxDecoration(
              border: Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
              ),
            )
          : null,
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
