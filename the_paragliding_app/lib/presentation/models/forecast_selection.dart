import '../../data/models/weather_model.dart';

/// One site page's shared selection: the day, the hour and the model.
///
/// The header, the Forecast summary and every day tab read this one object.
/// The wind is derived from it, so the sub-heading and the rose cannot drift.
class ForecastSelection {
  final DateTime date;

  /// 0 is 07:00 and 12 is 19:00.
  final int hourIndex;

  final WeatherModel model;

  ForecastSelection({
    required DateTime date,
    required this.hourIndex,
    required this.model,
  }) : date = DateTime(date.year, date.month, date.day);

  /// The state a site page opens on.
  ///
  /// [initialDayIndex] comes from the multi-site Forecast table. Without it the
  /// page starts on today. The time is the current hour, clamped to the table's
  /// 07:00-19:00 range, and the model is Auto.
  factory ForecastSelection.initial({
    int? initialDayIndex,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final today = DateTime(current.year, current.month, current.day);
    final day = (initialDayIndex ?? 0).clamp(0, 6);
    final hour = current.hour.clamp(7, 19) - 7;

    return ForecastSelection(
      date: today.add(Duration(days: day)),
      hourIndex: hour,
      model: WeatherModel.bestMatch,
    );
  }

  ForecastSelection copyWith({
    DateTime? date,
    int? hourIndex,
    WeatherModel? model,
  }) {
    return ForecastSelection(
      date: date ?? this.date,
      hourIndex: hourIndex ?? this.hourIndex,
      model: model ?? this.model,
    );
  }

  /// The table column this selection belongs to: 0 is today, 6 is day seven.
  int dayIndex([DateTime? now]) {
    final current = now ?? DateTime.now();
    final today = DateTime(current.year, current.month, current.day);
    return date.difference(today).inDays;
  }
}
