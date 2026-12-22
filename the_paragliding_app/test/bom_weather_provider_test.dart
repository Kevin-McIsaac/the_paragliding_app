import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/services/weather_providers/bom_weather_provider.dart';

void main() {
  test('BOM station link uses the state product and WMO id', () {
    expect(
      buildBomStationPageUrl('IDW60801', '94151'),
      'https://www.bom.gov.au/products/IDW60801/IDW60801.94151.shtml',
    );
    expect(
      buildBomStationPageUrl('IDN60801', '94768'),
      'https://www.bom.gov.au/products/IDN60801/IDN60801.94768.shtml',
    );
  });

  test('BOM station link needs a WMO id', () {
    expect(buildBomStationPageUrl('IDW60801', null), isNull);
    expect(buildBomStationPageUrl('IDW60801', ''), isNull);
    expect(buildBomStationPageUrl('IDW60801', '   '), isNull);
  });

  test('BOM station link trims the WMO id', () {
    expect(
      buildBomStationPageUrl('IDW60801', ' 94151 '),
      'https://www.bom.gov.au/products/IDW60801/IDW60801.94151.shtml',
    );
  });
}
