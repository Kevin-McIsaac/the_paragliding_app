import 'wind_data.dart';

/// What one on-demand read of an HTML station page produced.
///
/// A plain `WindData?` cannot say *why* there is no reading, and for these
/// catalogue-only sources the difference matters: Holfuy stations are
/// frequently solar-powered and go flat for days, so "offline - battery empty"
/// is normal information, while "couldn't reach the page" is a real failure.
/// Collapsing both into null is what made an offline station look like a broken
/// feature.
enum StationReadingStatus {
  /// A usable wind reading.
  ok,

  /// The station answered and says it is not reporting - flat battery, offline,
  /// not activated. Not a failure, and not retryable by tapping again.
  offline,

  /// The station answered "connected" but its page carries no wind values.
  /// Calm or broken, this is not a fetch failure, and the marker stays an icon.
  noData,

  /// The request failed, or the page did not match the contract (wrong units,
  /// unexpected markup). Worth retrying later.
  unavailable,
}

/// The result of one on-tap station page read.
class StationReading {
  final StationReadingStatus status;

  /// Present only for [StationReadingStatus.ok].
  final WindData? wind;

  /// The station's own words for why it is offline, when it says so.
  final String? offlineReason;

  /// The page's own "Last update:" text, kept verbatim: it may carry a timezone
  /// abbreviation (`AEST`) that `DateTime.parse` does not accept, and the raw
  /// string is more honest than a guessed conversion.
  final String? lastUpdate;

  const StationReading._({
    required this.status,
    this.wind,
    this.offlineReason,
    this.lastUpdate,
  });

  const StationReading.ok(WindData wind)
      : this._(status: StationReadingStatus.ok, wind: wind);

  const StationReading.offline({String? reason, String? lastUpdate})
      : this._(
          status: StationReadingStatus.offline,
          offlineReason: reason,
          lastUpdate: lastUpdate,
        );

  const StationReading.noData({String? lastUpdate})
      : this._(status: StationReadingStatus.noData, lastUpdate: lastUpdate);

  const StationReading.unavailable()
      : this._(status: StationReadingStatus.unavailable);

  bool get hasWind => wind != null;

  @override
  String toString() =>
      'StationReading(${status.name}, wind: $wind, reason: $offlineReason, '
      'lastUpdate: $lastUpdate)';
}
