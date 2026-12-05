import 'dart:math';
import 'package:flutter/material.dart';
import '../../data/models/paragliding_site.dart';
import '../../data/models/wind_data.dart';
import '../../data/models/wind_forecast.dart';
import '../../utils/flyability_helper.dart';
import '../../utils/flyability_constants.dart';
import 'wind_rose_widget.dart';

/// Whether the hover tooltip draws the site's wind rose above its text.
///
/// This is the rollback switch. Set it to false and every flyability cell
/// returns to the plain text tooltip, with no other edit.
const bool kWindRoseInCellTooltip = true;

/// Reusable flyability cell widget displaying wind conditions with color-coded background
///
/// Shows:
/// - Color-coded background (green/yellow/red) based on flyability
/// - Wind arrow showing direction
/// - Wind speed and gusts in km/h (format: "speed-gusts")
/// - Tooltip with detailed flyability information, and the site's wind rose so
///   the wind arrow can be read against the launchable sectors
class FlyabilityCellWidget extends StatelessWidget {
  final WindData windData;
  final ParaglidingSite site;
  final double maxWindSpeed;
  final double cautionWindSpeed;
  final double? cellSize;
  final WindForecast? forecast; // Optional forecast for daylight times

  const FlyabilityCellWidget({
    super.key,
    required this.windData,
    required this.site,
    required this.maxWindSpeed,
    required this.cautionWindSpeed,
    this.cellSize,
    this.forecast,
  });

  @override
  Widget build(BuildContext context) {
    final size = cellSize ?? FlyabilityConstants.cellSize;

    // Calculate flyability using centralized helper
    final flyabilityLevel = FlyabilityHelper.getFlyabilityLevel(
      windData: windData,
      siteDirections: site.windDirections,
      maxSpeed: maxWindSpeed,
      cautionSpeed: cautionWindSpeed,
    );

    // Get color with full opacity
    final bgColor = FlyabilityHelper.getColorForLevel(flyabilityLevel);

    // Generate tooltip with detailed flyability explanation
    final tooltipMessage = FlyabilityHelper.getTooltipForLevel(
      level: flyabilityLevel,
      windData: windData,
      siteDirections: site.windDirections,
      maxSpeed: maxWindSpeed,
    );

    final cell = Container(
      height: size,
      color: bgColor,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Wind arrow and speed with white color for contrast
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Wind arrow points where wind is blowing TO (meteorological convention)
              // Wind direction = FROM direction, so add 180° to point downwind
              Transform.rotate(
                angle: (windData.directionDegrees + 180) * (pi / 180),
                child: const Icon(
                  Icons.arrow_upward,
                  size: 12,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                windData.gustsKmh != null
                    ? '${windData.speedKmh.round()}-${windData.gustsKmh!.round()}'
                    : '${windData.speedKmh.round()}',
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  height: 1.0,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    // A site with no launchable directions has no sectors to draw. The text
    // tooltip already says so, so it stands alone.
    if (!kWindRoseInCellTooltip || site.windDirections.isEmpty) {
      return Tooltip(message: tooltipMessage, child: cell);
    }

    // The rose is the size of the one in the site header (72), so the sectors
    // read the same on hover as on the page. The plate keeps a soft shadow and
    // a surface colour for contrast over the table, but no border: the painted
    // ring around the rose already marks the disc, and a second circle a few
    // pixels outside it read as a different widget from the header's.
    //
    // The tooltip's semantics cannot come from the rose, and an empty span
    // would announce a placeholder, so the sentence moves to a label. Screen
    // readers keep it and sighted users do not see it.
    return Semantics(
      label: tooltipMessage,
      child: Tooltip(
        excludeFromSemantics: true,
        decoration: const BoxDecoration(),
        padding: EdgeInsets.zero,
        richMessage: WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            width: 88,
            height: 88,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Theme.of(context).colorScheme.surface,
              boxShadow: [
                // Contact shadow: a tight, near shadow that pins the disc to
                // the table.
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 3,
                  offset: const Offset(0, 2),
                ),
                // Key shadow: the wide downward throw. A 0.18 alpha at 14 px
                // blur darkened the cells below the disc by about 10%, which
                // read as nothing. This one is meant to be seen.
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.26),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            // The direction labels are painted outside the disc, so the plate
            // is bigger than the rose: 8px of surface keeps them off the table.
            child: WindRoseWidget(
              launchableDirections: site.windDirections,
              size: 72,
              windSpeed: windData.speedKmh,
              windDirection: windData.directionDegrees,
              centerDotColor: bgColor,
              // The plate casts the shadow; a second one would ring the disc.
              showShadow: false,
            ),
          ),
        ),
        child: cell,
      ),
    );
  }
}
