import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/services/weather_providers/pws_page_reader.dart';

const _connected = '''
<html><body>
<wind-widget-view data-pws-id="IBURGE35" data-status="connected"
  data-unit="m" data-wind-speed="6.4" data-wind-gust="6.8"
  data-wind-dir="45" data-description="gentle"></wind-widget-view>
<div data-obs-time-utc="Tue Dec 08 2026 22:34:18 GMT+0000 (Coordinated Universal Time)"></div>
</body></html>
''';

const _offline = '''
<wind-widget-view data-pws-id="IBURGE35" data-status="offline"
  data-unit="m" data-wind-speed="0" data-wind-gust="0" data-wind-dir="0">
</wind-widget-view>
''';

const _imperial = '''
<wind-widget-view data-pws-id="KCASANFR1753" data-status="connected"
  data-unit="e" data-wind-speed="10" data-wind-gust="20" data-wind-dir="270">
</wind-widget-view>
''';

void main() {
  group('PwsPageReader.parsePage', () {
    test('parses a connected metric page', () {
      final wind = PwsPageReader.parsePage(_connected);
      expect(wind, isNotNull);
      expect(wind!.speedKmh, 6.4);
      expect(wind.gustsKmh, 6.8);
      expect(wind.directionDegrees, 45);
      expect(wind.timestamp, DateTime.utc(2026, 12, 8, 22, 34, 18));
    });

    test('returns null when the station is offline', () {
      expect(PwsPageReader.parsePage(_offline), isNull);
    });

    test('converts imperial winds to km/h', () {
      final wind = PwsPageReader.parsePage(_imperial);
      expect(wind, isNotNull);
      expect(wind!.speedKmh, closeTo(16.09, 0.01));
      expect(wind.gustsKmh, closeTo(32.19, 0.01));
    });

    test('returns null when the wind widget is missing', () {
      expect(PwsPageReader.parsePage('<html>changed</html>'), isNull);
    });

    test('builds the public station page url', () {
      expect(
        PwsPageReader.pageUrl('IBURGE35'),
        'https://www.wunderground.com/dashboard/pws/IBURGE35',
      );
    });
  });

}
