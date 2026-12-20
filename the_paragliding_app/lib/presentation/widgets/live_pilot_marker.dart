import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../data/models/live_pilot_snapshot.dart';
import '../../utils/live_pilot_descriptor.dart';
import '../../utils/live_pilot_utils.dart';
import 'live_pilot_canopy.dart';

const double livePilotMarkerWidth = 190;
const double livePilotMarkerHeight = 110;

/// The map mark for one live pilot.
///
/// The marker uses the status-coloured canopy and always draws its
/// two-line descriptor below the canopy.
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 60,
                height: 60,
                child: Center(
                  child: LivePilotCanopy(
                    color: descriptor.statusColor,
                    size: livePilotCanopyMapSize,
                  ),
                ),
              ),
              _PilotLabel(descriptor: descriptor, selected: selected),
            ],
          ),
        ),
      ),
    );
  }
}

class _PilotLabel extends StatelessWidget {
  const _PilotLabel({required this.descriptor, required this.selected});

  final LivePilotDescriptor descriptor;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return IntrinsicWidth(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 180),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(4),
          border: selected ? Border.all(color: Colors.white, width: 1.2) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              descriptor.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                height: 1.05,
              ),
            ),
            Text(
              descriptor.metrics,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w400,
                height: 1.05,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
