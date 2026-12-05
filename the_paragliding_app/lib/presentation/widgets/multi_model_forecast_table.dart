import 'package:flutter/material.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/weather_model.dart';
import '../../utils/flyability_constants.dart';
import 'flyability_cell.dart';
import 'fixed_column_table.dart';

/// Widget for displaying hourly flyability forecast from multiple weather models
///
/// Shows an Hours × Models table with:
/// - 13 rows (hours from 7am to 7pm)
/// - one column per weather model
/// - Color-coded flyability cells using FlyabilityCellWidget
///
/// The hour is the row label, so each model reads down its own column. The
/// currently selected model column is tinted.
class MultiModelForecastTable extends StatelessWidget {
  final ParaglidingSite site;
  final DateTime date;
  final Map<WeatherModel, List<WindData?>> windDataByModel; // model -> hourly data (7am-7pm)
  final double maxWindSpeed;
  final double cautionWindSpeed;
  final WeatherModel? selectedModel; // Currently selected model to highlight

  /// Width of each model column, in the header and in the body.
  final double modelColumnWidth;

  /// Width of the fixed hour-label column on the left.
  final double timeColumnWidth;

  const MultiModelForecastTable({
    super.key,
    required this.site,
    required this.date,
    required this.windDataByModel,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.selectedModel,
    this.modelColumnWidth = 44.0,
    this.timeColumnWidth = 44.0,
  });

  @override
  Widget build(BuildContext context) {
    // Get all models and sort them: selected model first, then alphabetically
    final models = windDataByModel.keys.toList();
    models.sort((a, b) {
      if (a == selectedModel) return -1;
      if (b == selectedModel) return 1;
      return a.displayName.compareTo(b.displayName);
    });

    final tableBorder = TableBorder.all(
      color: Theme.of(context).dividerColor,
      width: 1.0,
    );

    return FixedColumnTable(
      firstColumnWidth: timeColumnWidth,
      fullTable: Table(
        defaultColumnWidth: FixedColumnWidth(modelColumnWidth),
        columnWidths: {
          0: FixedColumnWidth(timeColumnWidth),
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

  /// The header row: the hour label, then one model per column.
  TableRow _buildHeaderRow(BuildContext context, List<WeatherModel> models) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        _buildHeaderCell(context, 'Time', isFirst: true),
        ...models.map((model) => _buildModelHeaderCell(context, model)),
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
      ),
    );
  }

  /// The column header for one model, tinted when that model is selected.
  Widget _buildModelHeaderCell(BuildContext context, WeatherModel model) {
    final isSelected = model == selectedModel;

    return Tooltip(
      message: '${model.displayName}\n${model.description}',
      child: Container(
        height: FlyabilityConstants.cellSize,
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
                  fontSize: 9,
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

    if (!isSelected) return cell;

    return Container(
      color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.1),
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

  /// Build header row with only the first column (for fixed column overlay)
  TableRow _buildHeaderRowFirstColumnOnly(BuildContext context) {
    return TableRow(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      ),
      children: [
        _buildHeaderCell(context, 'Time', isFirst: true),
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
}
