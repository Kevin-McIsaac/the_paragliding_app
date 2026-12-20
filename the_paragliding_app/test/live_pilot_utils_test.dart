import 'package:flutter_test/flutter_test.dart';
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

  test('landed uses a valid speed below the takeoff threshold', () {
    expect(livePilotIsLanded(8.9, 9), isTrue);
    expect(livePilotIsLanded(0, 9), isTrue);
    expect(livePilotIsLanded(9, 9), isFalse);
    expect(livePilotIsLanded(10, 9), isFalse);
    expect(livePilotIsLanded(null, 9), isFalse);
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
