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
    return MenuAnchor(
      builder: (context, controller, child) {
        return TextButton(
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.calendar_today, size: 16),
              const SizedBox(width: 4),
              Text(
                selectedPreset == 'custom' && selectedDateRange != null
                    ? formatRange(selectedDateRange!)
                    : presetLabel(selectedPreset),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
        );
      },
      menuChildren: [
        for (final entry in const [
          ('all', 'All time'),
          ('12_months', 'Last 12 months'),
          ('6_months', 'Last 6 months'),
          ('3_months', 'Last 3 months'),
        ])
          MenuItemButton(
            onPressed: () => onSelected(entry.$1),
            child: Text(entry.$2),
          ),
        const Divider(),
        MenuItemButton(
          onPressed: () => onSelected('custom'),
          child: const Text('Custom range...'),
        ),
      ],
    );
  }
}
