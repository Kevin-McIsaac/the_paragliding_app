import 'package:flutter/material.dart';

import '../../utils/live_pilot_descriptor.dart';
import 'live_pilot_initial.dart';
import 'live_pilot_mark.dart';

/// The phone-friendly help sheet for the Live Pilots panel and map.
class LivePilotHelpSheet extends StatelessWidget {
  const LivePilotHelpSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.4,
    );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('live_pilot_help_sheet'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'How to read Live Pilots',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Close help',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              'The panel lists live pilots in two groups: selected and other. '
              'Selected pilots are displayed on the map. '
              'Tap a pilot to move it between groups. '
              'Pilots are sorted by distance to your location. ',
              style: bodyStyle,
            ),
            const SizedBox(height: 8),
            _HelpSection(
              icon: Icons.explore_outlined,
              title: 'First line',
              body: 'Pilot name.',
              bodyStyle: bodyStyle,
            ),
            _HelpSection(
              icon: Icons.show_chart,
              title: 'Second line',
              body:
                  'Altitude (AMSL), ground speed and time since the last fix.',
              bodyStyle: bodyStyle,
            ),
            _HelpSection(
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.directions, size: 20, color: Colors.blue),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.visibility,
                    size: 20,
                    color: livePilotAccent,
                  ),
                ],
              ),
              title: 'Third line',
              body:
                  'Shows distance and bearing from your GPS position, then '
                  'Navigate and Show path. Navigate opens your external '
                  "navigation app at the pilot's last position. Show path "
                  'toggles the path on and off and highlights the icon.',
              bodyStyle: bodyStyle,
            ),
            _HelpSection(
              leading: LivePilotMark(
                initials: 'GW',
                color: LivePilotStatus.flying.color,
                size: 20,
              ),
              title: 'Pilot Icon',
              body:
                  "Each pilot is displayed on the map using a square "
                  "with the pilot's two-letter initials and status colour. "
                  'Tap the square to select the pilot and '
                  'fit the track on the map.',
              bodyStyle: bodyStyle,
            ),
            const SizedBox(height: 12),
            const _StatusHelpRow(
              initials: 'GW',
              status: LivePilotStatus.flying,
            ),
            const _StatusHelpRow(
              initials: 'RC',
              status: LivePilotStatus.landed,
            ),
            const _StatusHelpRow(
              initials: 'NP',
              status: LivePilotStatus.unknown,
            ),
          ],
        ),
      ),
    );
  }
}

class _HelpSection extends StatelessWidget {
  const _HelpSection({
    this.icon,
    this.leading,
    required this.title,
    required this.body,
    required this.bodyStyle,
  }) : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String body;
  final TextStyle? bodyStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          leading ?? Icon(icon!, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(body, style: bodyStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusHelpRow extends StatelessWidget {
  const _StatusHelpRow({required this.initials, required this.status});

  final String initials;
  final LivePilotStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 32),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LivePilotMark(
            initials: initials,
            color: status.color,
            size: livePilotInitialPanelSize,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(status.label, style: theme.textTheme.labelLarge)],
            ),
          ),
        ],
      ),
    );
  }
}
