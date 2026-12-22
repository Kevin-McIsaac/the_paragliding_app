import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/data/models/pilot_source.dart';
import 'package:the_paragliding_app/utils/live_pilot_descriptor.dart';
import 'package:the_paragliding_app/utils/live_pilot_utils.dart';

LivePilotPosition _position({
  required DateTime reportedAt,
  double latitude = 47.01,
  double longitude = 11.0,
  double? altitudeMeters = 331,
  double? groundspeedKmh = 0,
}) {
  return LivePilotPosition(
    pilotId: 7,
    source: PilotSource.skyLines,
    sourceId: '7',
    latitude: latitude,
    longitude: longitude,
    altitudeMeters: altitudeMeters,
    groundspeedKmh: groundspeedKmh,
    headingDegrees: 245,
    reportedAt: reportedAt,
    savedAt: reportedAt,
  );
}

void main() {
  final now = DateTime.utc(2026, 1, 2, 12);

  test('formats the compact two-line descriptor', () {
    final descriptor = buildLivePilotDescriptor(
      name: 'Gavin Hanlon',
      position: _position(reportedAt: now),
      mapCenter: const LatLng(47.0, 11.0),
      lastValidSpeedKmh: 0,
      age: const Duration(minutes: 20),
      isLanded: true,
    );

    final distance = livePilotDistanceKm(47.0, 11.0, 47.01, 11.0);
    final distanceLabel = livePilotLabelDistanceLabel(distance);

    expect(descriptor.title, 'Gavin Hanlon ($distanceLabel)');
    expect(descriptor.name, 'Gavin Hanlon');
    expect(descriptor.initials, 'GH');
    expect(descriptor.distanceLabel, distanceLabel);
    expect(descriptor.bearingDegrees, closeTo(0, 0.1));
    expect(descriptor.metrics, '331m, 0 km/h, 20min ago');
    expect(descriptor.statusLabel, 'Landed');
    expect(descriptor.statusColor, Colors.green);
  });

  test('status uses the last valid speed and the landed flag', () {
    final unknown = livePilotStatusFor(
      lastValidSpeedKmh: null,
      isLanded: false,
    );
    final landed = livePilotStatusFor(
      lastValidSpeedKmh: 0,
      isLanded: true,
    );
    final flying = livePilotStatusFor(
      lastValidSpeedKmh: 9,
      isLanded: false,
    );

    expect(unknown, LivePilotStatus.unknown);
    expect(unknown.label, 'No speed');
    expect(landed, LivePilotStatus.landed);
    expect(landed.label, 'Landed');
    expect(landed.color, Colors.green);
    expect(flying, LivePilotStatus.flying);
    expect(flying.label, 'Flying');
    expect(flying.color, Colors.blue);
  });

  test('distance labels use metres below one kilometre', () {
    expect(livePilotLabelDistanceLabel(null), '—');
    expect(livePilotLabelDistanceLabel(0.05), '50m');
    expect(livePilotLabelDistanceLabel(0.1), '100m');
    expect(livePilotLabelDistanceLabel(0.999), '999m');
    expect(livePilotLabelDistanceLabel(1.0), '1.0km');
    expect(livePilotLabelDistanceLabel(7.8), '7.8km');
    expect(livePilotLabelDistanceLabel(12.4), '12km');
  });

  test('a missing position keeps all three descriptor lines', () {
    final descriptor = buildLivePilotDescriptor(
      name: 'Offline Pilot',
      position: null,
      mapCenter: const LatLng(47.0, 11.0),
      lastValidSpeedKmh: null,
      age: null,
      isLanded: false,
    );

    expect(descriptor.title, 'Offline Pilot (—)');
    expect(descriptor.name, 'Offline Pilot');
    expect(descriptor.initials, 'OP');
    expect(descriptor.distanceLabel, '—');
    expect(descriptor.bearingDegrees, isNull);
    expect(descriptor.metrics, '—, —, —');
    expect(descriptor.statusLabel, 'No speed');
    expect(
      descriptor.statusColor,
      LivePilotStatus.unknown.color,
    );
  });
}
