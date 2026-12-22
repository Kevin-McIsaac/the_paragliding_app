import 'package:flutter/material.dart';

import 'live_pilot_initial.dart';

/// The selected-pilot accent ring colour.
const Color livePilotAccent = Color(0xFF6D4DFF);

/// A pilot's status square with an optional selected ring.
///
/// The map and panel pass an outer size so the selected ring never shifts the
/// layout. Help examples leave it out and get the bare square.
class LivePilotMark extends StatelessWidget {
  const LivePilotMark({
    super.key,
    required this.initials,
    required this.color,
    required this.size,
    this.selected = false,
    this.outerSize,
    this.ringRadius = 11,
  });

  final String initials;
  final Color color;
  final double size;
  final bool selected;
  final double? outerSize;
  final double ringRadius;

  @override
  Widget build(BuildContext context) {
    final frameSize = outerSize ?? size;
    return Container(
      width: frameSize,
      height: frameSize,
      alignment: Alignment.center,
      decoration: selected
          ? BoxDecoration(
              border: Border.all(color: livePilotAccent, width: 2.5),
              borderRadius: BorderRadius.circular(ringRadius),
            )
          : null,
      child: LivePilotInitial(initials: initials, color: color, size: size),
    );
  }
}
