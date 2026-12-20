import 'live_pilot_position.dart';
import 'pilot_source.dart';

/// A pilot in the local watch list.
class TrackedPilot {
  const TrackedPilot({
    required this.id,
    required this.displayName,
    required this.identifiers,
    this.lastPosition,
  });

  final int id;
  final String displayName;
  final List<PilotIdentifier> identifiers;
  final LivePilotPosition? lastPosition;

  /// The first SkyLines user id for this pilot, when one is saved.
  int? get skyLinesUserId {
    for (final identifier in identifiers) {
      if (identifier.source != PilotSource.skyLines) continue;
      return int.tryParse(identifier.externalId);
    }
    return null;
  }

  String? get skyLinesId {
    for (final identifier in identifiers) {
      if (identifier.source == PilotSource.skyLines) return identifier.externalId;
    }
    return null;
  }

  TrackedPilot copyWith({
    String? displayName,
    List<PilotIdentifier>? identifiers,
    LivePilotPosition? lastPosition,
  }) {
    return TrackedPilot(
      id: id,
      displayName: displayName ?? this.displayName,
      identifiers: identifiers ?? this.identifiers,
      lastPosition: lastPosition ?? this.lastPosition,
    );
  }
}

/// Raised when a source id is already attached to a saved pilot.
class DuplicateTrackedPilotException implements Exception {
  const DuplicateTrackedPilotException(this.message);

  final String message;

  @override
  String toString() => message;
}
