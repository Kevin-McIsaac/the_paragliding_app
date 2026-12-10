import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:the_paragliding_app/services/pws_catalogue_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bundled catalogue', () {
    test('the AU country file is available offline', () async {
      PwsCatalogueService.instance.clearMemoryForTest();
      expect(await PwsCatalogueService.instance.isAvailable(), isTrue);

      // A box around Perth, where the published AU catalogue has stations.
      final bounds = LatLngBounds(
        const LatLng(-32.2, 115.5),
        const LatLng(-31.6, 116.0),
      );
      final stations =
          await PwsCatalogueService.instance.stationsInBounds(bounds);

      expect(stations, isNotEmpty);
    });
  });

  group('PwsCatalogueService.parseStations', () {
    test('reads the stations map of a country file', () {
      final stations = PwsCatalogueService.parseStations({
        'country': 'au',
        'stations': {
          'IBURGE35': {
            'lat': -31.853339,
            'lon': 116.762605,
            'qc': 1,
            'url': 'https://www.wunderground.com/dashboard/pws/IBURGE35',
          },
          'broken': {'lat': 'x'},
        },
      });
      expect(stations, hasLength(1));
      expect(stations.single.id, 'IBURGE35');
      expect(stations.single.latitude, -31.853339);
      expect(stations.single.qc, 1);
    });

    test('tolerates a file with no stations', () {
      expect(PwsCatalogueService.parseStations({'country': 'au'}), isEmpty);
    });
  });

  group('PwsCatalogueService bbox', () {
    final au = LatLngBounds(
      const LatLng(-31.0, 115.0),
      const LatLng(-32.0, 116.0),
    );

    test('matches a viewport inside the country bbox', () {
      final bbox = {
        'min_lat': -35.0,
        'max_lat': -30.0,
        'min_lon': 114.0,
        'max_lon': 117.0,
      };
      expect(PwsCatalogueService.intersectsForTest(au, bbox), isTrue);
    });

    test('rejects a viewport outside the country bbox', () {
      final bbox = {
        'min_lat': 40.0,
        'max_lat': 50.0,
        'min_lon': 0.0,
        'max_lon': 10.0,
      };
      expect(PwsCatalogueService.intersectsForTest(au, bbox), isFalse);
    });

    test('a country without a bbox is treated as global', () {
      expect(PwsCatalogueService.intersectsForTest(au, {}), isTrue);
    });
  });
}
