import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:the_paragliding_app/services/station_catalogue_store.dart';

/// Unit tests for the shared catalogue store: bundled fallback, disk copy,
/// conditional refresh (ETag 304) and atomic persistence. No network - the
/// client and the asset loader are injected.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  StationCatalogueConfig config() => const StationCatalogueConfig(
        assetPath: 'assets/test_catalogue.json',
        sourceUrl: 'https://example.test/catalogue.json',
        cacheFileName: 'catalogue.json',
        cacheSubdirectory: 'test_catalogue',
        sourceTag: 'TEST_CATALOGUE',
        validate: _isObject,
      );

  StationCatalogueStore store(http.Client client) => StationCatalogueStore(
        config: config(),
        client: client,
        directoryOverrideForTest: tempDir.path,
        bundledLoaderForTest: () async => '{"source":"asset"}',
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('station_catalogue_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('falls back to the bundled asset when no download exists', () async {
    var requests = 0;
    final reader = store(MockClient((request) async {
      requests++;
      return http.Response('{"source":"network"}', 200);
    }));

    expect(await reader.loadJson(), '{"source":"asset"}');
    expect(requests, 0, reason: 'reading the local copy must not use a network');
  });

  test('downloads, writes atomically, then serves the disk copy', () async {
    var gets = 0;
    final reader = store(MockClient((request) async {
      if (request.method == 'HEAD') {
        return http.Response('', 200, headers: {'etag': '"v1"'});
      }
      gets++;
      return http.Response('{"source":"network"}', 200);
    }));

    await reader.ensureFresh();

    expect(gets, 1);
    final file = await reader.localFileForTest();
    expect(file.existsSync(), isTrue);
    expect(await reader.loadJson(), '{"source":"network"}');
  });

  test('an ETag 304 keeps the cached copy and skips the download', () async {
    final first = store(MockClient((request) async {
      if (request.method == 'HEAD') {
        return http.Response('', 200, headers: {'etag': '"v1"'});
      }
      return http.Response('{"source":"network"}', 200);
    }));
    await first.ensureFresh();
    await first.forceCheckForTest();

    var gets = 0;
    String? sentEtag;
    final second = store(MockClient((request) async {
      if (request.method == 'HEAD') {
        sentEtag = request.headers['If-None-Match'];
        return http.Response('', 304);
      }
      gets++;
      return http.Response('{"source":"network-2"}', 200);
    }));

    await second.ensureFresh();

    expect(sentEtag, '"v1"', reason: 'the stored validator must be sent');
    expect(gets, 0, reason: '304 means the cached copy is current');
    expect(await second.loadJson(), '{"source":"network"}');
  });

  test('rejects a downloaded body that fails validation', () async {
    final reader = store(MockClient((request) async {
      if (request.method == 'HEAD') {
        return http.Response('', 200, headers: {'etag': '"v2"'});
      }
      return http.Response('<html>error page</html>', 200);
    }));

    await reader.ensureFresh();

    final file = await reader.localFileForTest();
    expect(file.existsSync(), isFalse, reason: 'nothing invalid is written');
    expect(await reader.loadJson(), '{"source":"asset"}');
  });

  test('a corrupt cached copy falls back to the bundled asset', () async {
    final reader = store(MockClient((request) async => http.Response('', 500)));

    final file = await reader.localFileForTest();
    await file.writeAsString('<html>truncated</html>');

    expect(await reader.loadJson(), '{"source":"asset"}');
  });
}

bool _isObject(String body) {
  try {
    return body.startsWith('{') && body.endsWith('}');
  } catch (_) {
    return false;
  }
}
