import 'package:flutter/material.dart';

import '../../utils/site_marker_utils.dart';

/// The map mark size for a live pilot.
///
/// It matches the height of the site marker logo.
const double livePilotInitialMapSize = SiteMarkerUtils.siteMarkerSize;

/// The panel mark size for a live pilot.
const double livePilotInitialPanelSize = 28;

/// A square status mark with the pilot's initials.
///
/// The fill carries the pilot status colour. The border is white, so the
/// mark reads on the map and in the panel.
class LivePilotInitial extends StatelessWidget {
  const LivePilotInitial({
    super.key,
    required this.initials,
    required this.color,
    required this.size,
  });

  final String initials;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isMapSize = size >= livePilotInitialMapSize;
    final borderWidth = isMapSize ? 2.0 : 1.5;
    final radius = isMapSize ? 9.0 : 7.0;
    final fontSize = initials.length > 1
        ? (isMapSize ? 12.0 : 9.5)
        : (isMapSize ? 16.0 : 12.0);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white, width: borderWidth),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          initials,
          maxLines: 1,
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: fontSize,
            height: 1,
          ),
        ),
      ),
    );
  }
}
