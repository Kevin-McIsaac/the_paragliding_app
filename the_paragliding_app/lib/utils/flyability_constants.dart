import '../data/models/paragliding_site.dart';

/// Shared constants and utilities for flyability forecast tables
class FlyabilityConstants {
  // Table display constants
  static const double cellSize = 32.0;
  static const double siteColumnWidth = 120.0;
  static const double headerHeight = 36.0;

  // Width of the fixed hour-label column in the site forecast tables, and the
  // width one day or model column wants. On a wide screen the table stops at
  // these widths. On a narrow screen the data columns shrink together.
  static const double timeColumnWidth = 44.0;
  static const double dataColumnWidth = 44.0;

  /// The natural width of a site forecast table with [dataColumns] columns
  /// beside the hour label. The table grows no wider than this.
  static double tableMaxWidth(int dataColumns) =>
      timeColumnWidth + dataColumns * dataColumnWidth;

  // Time range constants
  static const int startHour = 9;  // 9am
  static const int endHour = 17;   // 5pm
  static const int hoursToShow = 9; // 9am to 5pm inclusive

  // Peak hours for daily summary (10am-4pm)
  static const int peakStartIndex = 1;  // 10am is index 1 (9am + 1 hour)
  static const int peakEndIndex = 7;    // 4pm is index 7 (9am + 7 hours)
}

/// Generate a unique key for a site based on its coordinates
///
/// Uses 4 decimal places for precision (±11m accuracy)
String generateSiteKey(ParaglidingSite site) {
  return '${site.latitude.toStringAsFixed(4)}_${site.longitude.toStringAsFixed(4)}';
}

/// Get a date for a given day index (0-6 for next 7 days)
DateTime getDay(int dayIndex) {
  return DateTime.now().add(Duration(days: dayIndex));
}
