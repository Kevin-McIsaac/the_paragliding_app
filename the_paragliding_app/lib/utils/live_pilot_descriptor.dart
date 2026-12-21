import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

import '../data/models/live_pilot_position.dart';
import '../data/models/live_pilot_snapshot.dart';
import 'live_pilot_utils.dart';

enum LivePilotStatus { flying, landed, unknown }

extension LivePilotStatusInfo on LivePilotStatus {
  String get label {
    switch (this) {
      case LivePilotStatus.flying:
        return 'Flying';
      case LivePilotStatus.landed:
        return 'Landed';
      case LivePilotStatus.unknown:
        return 'No speed';
    }
  }

  Color get color {
    switch (this) {
      case LivePilotStatus.flying:
        return Colors.blue;
      case LivePilotStatus.landed:
        return Colors.green;
      case LivePilotStatus.unknown:
        return const Color(0xFF7F8A99);
    }
  }
}

/// The wording and colors for one pilot's marker and list row.
class LivePilotDescriptor {
  const LivePilotDescriptor({
    required this.title,
    required this.metrics,
    required this.status,
    this.distanceKm,
    this.name = '',
    this.distanceLabel = '',
    this.bearingDegrees,
  });

  final String title;
  final String metrics;
  final LivePilotStatus status;
  final double? distanceKm;
  final String name;
  final String distanceLabel;
  final double? bearingDegrees;

  String get statusLabel => status.label;
  Color get statusColor => status.color;
  String get initials => livePilotInitials(name);
}

final NumberFormat _number = NumberFormat('#,##0');

LivePilotStatus livePilotStatusFor({
  required double? lastValidSpeedKmh,
  required bool isLanded,
}) {
  if (lastValidSpeedKmh == null) return LivePilotStatus.unknown;
  return isLanded ? LivePilotStatus.landed : LivePilotStatus.flying;
}

LivePilotStatus livePilotStatusOf(LivePilotSnapshot snapshot) {
  return livePilotStatusFor(
    lastValidSpeedKmh: snapshot.lastValidSpeedKmh,
    isLanded: snapshot.isLanded,
  );
}

LivePilotDescriptor buildLivePilotDescriptor({
  required String name,
  required LivePilotPosition? position,
  required LatLng? mapCenter,
  required double? lastValidSpeedKmh,
  required Duration? age,
  required bool isLanded,
}) {
  final distanceKm = mapCenter == null || position == null
      ? null
      : livePilotDistanceKm(
          mapCenter.latitude,
          mapCenter.longitude,
          position.latitude,
          position.longitude,
        );
  final distanceLabel = livePilotLabelDistanceLabel(distanceKm);
  final bearingDegrees = mapCenter == null || position == null
      ? null
      : livePilotBearingDegrees(
          mapCenter.latitude,
          mapCenter.longitude,
          position.latitude,
          position.longitude,
        );
  final altitude = position?.altitudeMeters == null
      ? '—'
      : '${_number.format(position!.altitudeMeters!.round())}m';
  final speed = lastValidSpeedKmh == null
      ? '—'
      : '${_number.format(lastValidSpeedKmh.round())} km/h';
  final ageLabel = age == null ? '—' : livePilotAgeLabelCompact(age);
  return LivePilotDescriptor(
    title: '$name ($distanceLabel)',
    metrics: '$altitude, $speed, $ageLabel',
    status: livePilotStatusFor(
      lastValidSpeedKmh: lastValidSpeedKmh,
      isLanded: isLanded,
    ),
    distanceKm: distanceKm,
    name: name,
    distanceLabel: distanceLabel,
    bearingDegrees: bearingDegrees,
  );
}

LivePilotDescriptor livePilotDescriptorForSnapshot({
  required LivePilotSnapshot snapshot,
  required LatLng? mapCenter,
}) {
  return buildLivePilotDescriptor(
    name: snapshot.displayName,
    position: snapshot.position,
    mapCenter: mapCenter,
    lastValidSpeedKmh: snapshot.lastValidSpeedKmh,
    age: snapshot.age,
    isLanded: snapshot.isLanded,
  );
}

/// Compact distance text: metres below 1 km, kilometres above.
String livePilotLabelDistanceLabel(double? km) {
  if (km == null) return '—';
  if (km < 1) {
    final meters = (km * 1000).round();
    if (meters < 1000) return '${meters}m';
  }
  if (km < 10) return '${km.toStringAsFixed(1)}km';
  return '${km.round()}km';
}
