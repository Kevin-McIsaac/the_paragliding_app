import 'package:flutter/material.dart';

/// The date-range filter used by the Log Book and Statistics screens.
///
/// One widget keeps the label, icon and menu identical on both screens.
class DateRangeFilterButton extends StatelessWidget {
  const DateRangeFilterButton({
    super.key,
    required this.selectedPreset,
    required this.selectedDateRange,
    required this.onSelected,
    required this.presetLabel,
    required this.formatRange,
  });

  final String selectedPreset;
  final DateTimeRange? selectedDateRange;
  final ValueChanged<String> onSelected;
  final String Function(String) presetLabel;
  final String Function(DateTimeRange) formatRange;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: onSelected,
      icon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.calendar_today, size: 16),
          const SizedBox(width: 4),
          Text(
            selectedPreset == 'custom' && selectedDateRange != null
                ? formatRange(selectedDateRange!)
                : presetLabel(selectedPreset),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          const Icon(Icons.arrow_drop_down, size: 18),
        ],
      ),
      itemBuilder: (context) => const [
        PopupMenuItem(value: 'all', child: Text('All time')),
        PopupMenuItem(value: '12_months', child: Text('Last 12 months')),
        PopupMenuItem(value: '6_months', child: Text('Last 6 months')),
        PopupMenuItem(value: '3_months', child: Text('Last 3 months')),
        PopupMenuDivider(),
        PopupMenuItem(value: 'custom', child: Text('Custom range...')),
      ],
    );
  }
}
