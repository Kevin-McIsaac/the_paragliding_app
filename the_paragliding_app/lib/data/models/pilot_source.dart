/// A live-tracking source that can identify a saved pilot.
enum PilotSource {
  skyLines('skylines', 'SkyLines'),
  ogn('ogn', 'OGN');

  const PilotSource(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static PilotSource? fromDbValue(String? value) {
    for (final source in values) {
      if (source.dbValue == value) return source;
    }
    return null;
  }
}

/// One identifier from one source for a saved pilot.
class PilotIdentifier {
  const PilotIdentifier({
    required this.source,
    required this.externalId,
  });

  final PilotSource source;
  final String externalId;
}
