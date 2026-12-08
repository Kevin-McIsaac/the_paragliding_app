import 'package:flutter/material.dart';

import 'package:the_paragliding_app/utils/flyability_helper.dart';

/// The flyability legend used by every forecast table.
///
/// One widget keeps the colours, labels and tooltips identical on the
/// multi-site Forecast and the site page.
class FlyabilityLegend extends StatelessWidget {
  const FlyabilityLegend({
    super.key,
    this.padding = const EdgeInsets.all(16),
  });

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: const Wrap(
        spacing: 16,
        runSpacing: 8,
        children: [
          _LegendItem(
            level: FlyabilityLevel.safe,
            label: 'Flyable',
            tooltip: '2+ consecutive green hours',
          ),
          _LegendItem(
            level: FlyabilityLevel.caution,
            label: 'Caution',
            tooltip: '2+ consecutive orange or green+orange pair',
          ),
          _LegendItem(
            level: FlyabilityLevel.unsafe,
            label: 'Not Flyable',
            tooltip: 'unsafe conditions',
          ),
          _LegendItem(
            level: FlyabilityLevel.unknown,
            label: 'Unknown',
            tooltip: 'scattered/insufficient data',
          ),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.level,
    required this.label,
    required this.tooltip,
  });

  final FlyabilityLevel level;
  final String label;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: FlyabilityHelper.getColorForLevel(level),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}
