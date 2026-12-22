import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/services/weather_providers/bom_weather_provider.dart';

void main() {
  test('BOM station link uses the region slug and six-digit station number', () {
    expect(
      buildBomStationPageUrl('western-australia', '009091'),
      'https://www.bom.gov.au/weatherstation/australia/western-australia/009091/accessible-observations',
    );
    expect(
      buildBomStationPageUrl('new-south-wales', '066214'),
      'https://www.bom.gov.au/weatherstation/australia/new-south-wales/066214/accessible-observations',
    );
  });

  test('BOM station link needs a six-digit station number', () {
    expect(buildBomStationPageUrl('western-australia', null), isNull);
    expect(buildBomStationPageUrl('western-australia', ''), isNull);
    expect(buildBomStationPageUrl('western-australia', '   '), isNull);
    expect(buildBomStationPageUrl('western-australia', '9562'), isNull);
    expect(
      buildBomStationPageUrl('western-australia', '95620'),
      isNull,
    );
    expect(buildBomStationPageUrl('western-australia', '0090911'), isNull);
    expect(buildBomStationPageUrl('western-australia', '00a091'), isNull);
  });

  test('BOM station link trims the station number', () {
    expect(
      buildBomStationPageUrl('western-australia', ' 009091 '),
      'https://www.bom.gov.au/weatherstation/australia/western-australia/009091/accessible-observations',
    );
  });
}
