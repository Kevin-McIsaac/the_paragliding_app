import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:the_paragliding_app/data/models/live_pilot_position.dart';
import 'package:the_paragliding_app/services/skylines/skylines_api_client.dart';
import 'package:the_paragliding_app/utils/live_pilot_utils.dart';

void main() {
  test('decoder matches the OpenLayers sample', () {
    final encoded = '_p~iF~ps|U_ulLnnqC_mqNvxq${String.fromCharCode(96)}@';
    final values = decodeSkyLinesDeltas(encoded, stride: 2);

    expect(values, hasLength(6));
    expect(values[0], closeTo(38.5, 0.00001));
    expect(values[1], closeTo(-120.2, 0.00001));
    expect(values[2], closeTo(40.7, 0.00001));
    expect(values[3], closeTo(-120.95, 0.00001));
    expect(values[4], closeTo(43.252, 0.00001));
    expect(values[5], closeTo(-126.453, 0.00001));
  });

  test('distance is zero for one point and about 111 km for one degree', () {
    expect(livePilotDistanceKm(47.0, 11.0, 47.0, 11.0), 0);
    final degree = livePilotDistanceKm(0, 0, 0, 1);
    expect(degree, closeTo(111.19, 0.1));
  });

  test('distance reference prefers the user location and falls back to the map center', () {
    const user = LatLng(47.05, 11.0);
    const mapCenter = LatLng(47.0, 11.0);

    final fromUser = livePilotDistanceReference(
      userLocation: user,
      mapCenter: mapCenter,
    );
    expect(fromUser!.latitude, 47.05);
    expect(fromUser.longitude, 11.0);

    final fallback = livePilotDistanceReference(
      userLocation: null,
      mapCenter: mapCenter,
    );
    expect(fallback!.latitude, 47.0);
    expect(fallback.longitude, 11.0);
  });

  test('bearing points from the map center to the pilot', () {
    expect(livePilotBearingDegrees(0, 0, 1, 0), closeTo(0, 0.01));
    expect(livePilotBearingDegrees(0, 0, 0, 1), closeTo(90, 0.01));
    expect(livePilotBearingDegrees(0, 0, -1, 0), closeTo(180, 0.01));
    expect(livePilotBearingDegrees(0, 0, 0, -1), closeTo(270, 0.01));
  });

  test('initials use the first and last name and stay simple', () {
    expect(livePilotInitials('Geoff Wong'), 'GW');
    expect(livePilotInitials('richard charlton'), 'RC');
    expect(livePilotInitials('John Paul Smith'), 'JS');
    expect(livePilotInitials('M. Berger'), 'MB');
    expect(livePilotInitials('Madonna'), 'M');
    expect(livePilotInitials('Émile Zola'), 'ÉZ');
    expect(livePilotInitials('  '), '?');
  });

  test('landed uses a valid speed below the takeoff threshold', () {
    expect(livePilotIsLanded(8.9, 9), isTrue);
    expect(livePilotIsLanded(0, 9), isTrue);
    expect(livePilotIsLanded(9, 9), isFalse);
    expect(livePilotIsLanded(10, 9), isFalse);
    expect(livePilotIsLanded(null, 9), isFalse);
  });

  test('recent track movement keeps a slow pilot airborne', () {
    final track = [
      const LivePilotTrackPoint(latitude: 0, longitude: 0, seconds: 0),
      const LivePilotTrackPoint(latitude: 0.003, longitude: 0, seconds: 120),
    ];
    expect(livePilotIsLanded(2, 9, track: track), isFalse);
  });

  test('a stationary recent track still marks a slow pilot landed', () {
    final track = [
      const LivePilotTrackPoint(latitude: 0, longitude: 0, seconds: 0),
      const LivePilotTrackPoint(
        latitude: 0.0005,
        longitude: 0,
        seconds: 120,
      ),
    ];
    expect(livePilotIsLanded(2, 9, track: track), isTrue);
  });

  test('old track movement does not keep a slow pilot airborne', () {
    final track = [
      const LivePilotTrackPoint(latitude: 0, longitude: 0, seconds: 0),
      const LivePilotTrackPoint(latitude: 0.003, longitude: 0, seconds: 300),
    ];
    expect(livePilotIsLanded(2, 9, track: track), isTrue);
  });

  test('a stale fix does not use old track movement', () {
    final track = [
      const LivePilotTrackPoint(latitude: 0, longitude: 0, seconds: 0),
      const LivePilotTrackPoint(latitude: 0.003, longitude: 0, seconds: 120),
    ];
    expect(
      livePilotIsLanded(
        2,
        9,
        track: track,
        fixAge: const Duration(minutes: 12),
      ),
      isTrue,
    );
    expect(
      livePilotIsLanded(
        2,
        9,
        track: track,
        fixAge: const Duration(seconds: 30),
      ),
      isFalse,
    );
  });

  test('heading labels give a compass point and degrees', () {
    expect(livePilotHeadingLabel(0), 'N · 0°');
    expect(livePilotHeadingLabel(90), 'E · 90°');
    expect(livePilotHeadingLabel(245), 'SW · 245°');
    expect(livePilotHeadingLabel(359.7), 'N · 0°');
  });

  test('age labels use compact units', () {
    expect(livePilotAgeLabelCompact(const Duration(seconds: 32)), '32s ago');
    expect(livePilotAgeLabelCompact(const Duration(minutes: 3)), '3min ago');
    expect(livePilotAgeLabelCompact(const Duration(hours: 2)), '2h ago');
    expect(livePilotAgeLabelCompact(const Duration(days: 1)), '1d ago');
  });

  test('the no-match notice waits for a successful live poll', () {
    bool notice({
      bool enabled = true,
      bool filter = true,
      bool loaded = true,
      bool center = true,
      bool visible = false,
    }) {
      return shouldShowNoLiveFilterNotice(
        livePilotsEnabled: enabled,
        filterActive: filter,
        liveDataLoaded: loaded,
        hasMapCenter: center,
        hasVisiblePilots: visible,
      );
    }

    expect(notice(), isTrue);
    expect(notice(visible: true), isFalse);
    expect(notice(loaded: false), isFalse);
    expect(notice(filter: false), isFalse);
    expect(notice(enabled: false), isFalse);
    expect(notice(center: false), isFalse);
  });
}
