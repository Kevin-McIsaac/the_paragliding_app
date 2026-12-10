import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/data/models/station_reading.dart';
import 'package:the_paragliding_app/services/weather_providers/pws_page_reader.dart';

const _withWind = '''
<wind-widget-view data-pws-id="IBURGE35" data-status="connected"
  data-unit="m" data-wind-speed="6.4" data-wind-gust="6.8"
  data-wind-dir="45"></wind-widget-view>
<div data-obs-time-utc="Tue Dec 08 2026 22:34:18 GMT+0000 (Coordinated Universal Time)"></div>
''';

const _offline = '''
<wind-widget-view data-pws-id="IBURGE35" data-status="offline"
  data-unit="m" data-wind-speed="0" data-wind-gust="0" data-wind-dir="0">
</wind-widget-view>
''';

const _connectedNoWind = '''
<wind-widget-view data-pws-id="IBURGE35" data-status="connected"
  data-unit="m" data-description=""></wind-widget-view>
''';

void main() {
  group('PwsPageReader.parseReading', () {
    test('a connected page with wind is ok', () {
      final reading = PwsPageReader.parseReading(_withWind);
      expect(reading.status, StationReadingStatus.ok);
      expect(reading.wind?.speedKmh, 6.4);
    });

    test('a station that says offline is offline, not a failure', () {
      final reading = PwsPageReader.parseReading(_offline);
      expect(reading.status, StationReadingStatus.offline);
      expect(reading.offlineReason, contains('offline'));
    });

    test('connected without wind values is no data', () {
      final reading = PwsPageReader.parseReading(_connectedNoWind);
      expect(reading.status, StationReadingStatus.noData);
      expect(reading.hasWind, isFalse);
    });

    test('a page without the wind widget is unavailable', () {
      final reading = PwsPageReader.parseReading('<html>changed</html>');
      expect(reading.status, StationReadingStatus.unavailable);
    });
  });
}
