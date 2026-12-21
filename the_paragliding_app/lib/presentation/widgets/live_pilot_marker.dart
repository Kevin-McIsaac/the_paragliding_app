import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../data/models/live_pilot_snapshot.dart';
import '../../utils/live_pilot_descriptor.dart';
import '../../utils/live_pilot_utils.dart';
import 'live_pilot_initial.dart';

const double livePilotMarkerWidth = livePilotInitialMapSize + 8;
const double livePilotMarkerHeight = livePilotInitialMapSize + 8;

/// The icon-only map mark for one live pilot.
///
/// The mark uses the status-coloured square with the pilot's two-letter
/// initial. It has no text label. A selected pilot gets an accent ring.
class LivePilotMarker extends StatelessWidget {
  const LivePilotMarker({
    super.key,
    required this.snapshot,
    this.selected = false,
    this.mapCenter,
    this.onTap,
  });

  final LivePilotSnapshot snapshot;
  final bool selected;
  final ValueListenable<LatLng?>? mapCenter;
  final VoidCallback? onTap;

  static const Color accent = Color(0xFF6D4DFF);

  @override
  Widget build(BuildContext context) {
    final listenable = mapCenter;
    if (listenable == null) return _buildMarker(null);
    return ValueListenableBuilder<LatLng?>(
      valueListenable: listenable,
      builder: (context, center, _) => _buildMarker(center),
    );
  }

  Widget _buildMarker(LatLng? center) {
    final position = snapshot.position;
    if (position == null) return const SizedBox.shrink();

    final descriptor = livePilotDescriptorForSnapshot(
      snapshot: snapshot,
      mapCenter: center,
    );
    final heading = position.headingDegrees;
    final headingLabel =
        heading == null ? null : livePilotHeadingLabel(heading);
    final delayMinutes = snapshot.trackingDelayMinutes;
    final semantics = <String>[
      descriptor.title,
      descriptor.metrics,
      descriptor.statusLabel,
      if (headingLabel != null) 'Heading $headingLabel',
      if (snapshot.isDelayed) 'Delayed $delayMinutes min',
    ].join('. ');

    return Semantics(
      button: true,
      label: semantics,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: livePilotMarkerWidth,
          height: livePilotMarkerHeight,
          child: Container(
            alignment: Alignment.center,
            decoration: selected
                ? BoxDecoration(
                    border: Border.all(color: accent, width: 2.5),
                    borderRadius: BorderRadius.circular(12),
                  )
                : null,
            child: LivePilotInitial(
              initials: descriptor.initials,
              color: descriptor.statusColor,
              size: livePilotInitialMapSize,
            ),
          ),
        ),
      ),
    );
  }
}
