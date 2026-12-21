import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:the_paragliding_app/services/skylines/skylines_api_client.dart';

String _encodeUnsigned(int value) {
  var current = value;
  var out = '';
  while (current >= 0x20) {
    out += String.fromCharCode((0x20 | (current & 0x1f)) + 63);
    current >>= 5;
  }
  out += String.fromCharCode(current + 63);
  return out;
}

String _encodeDeltas(List<double> numbers, int stride, double factor) {
  final ints = numbers.map((value) => (value * factor).round()).toList();
  final last = List<int>.filled(stride, 0);
  final buffer = StringBuffer();
  for (var i = 0; i < ints.length; i += stride) {
    for (var d = 0; d < stride; d++) {
      final value = ints[i + d];
      final delta = value - last[d];
      last[d] = value;
      buffer.write(_encodeUnsigned(
        delta < 0 ? ~(delta << 1) : delta << 1,
      ));
    }
  }
  return buffer.toString();
}

String _json(Map<String, Object?> value) => jsonEncode(value);

void main() {
  // SkyLines encodes track points as latitude, longitude pairs.
  final encodedPoints = _encodeDeltas(
    [47.2, 11.5, 47.3, 11.6, 47.4, 11.7],
    2,
    100000,
  );
  final encodedTimes = _encodeDeltas([1000, 1060, 1120], 1, 1);

  Map<String, Object?> latestBody() => {
        'fixes': [
          {
            'time': '2026-01-01T10:00:00Z',
            'location': 'POINT(11.5 47.2)',
            'altitude': 1580,
            'ground_speed': 38.5,
            'track': 245,
            'pilot': {'id': 7, 'name': 'Test Pilot'},
          },
        ],
      };

  Map<String, Object?> liveBody() => {
        'pilots': [
          {
            'id': 7,
            'name': 'Test Pilot',
            'trackingDelay': 30,
          },
        ],
        'flights': [
          {
            'sfid': 7,
            'points': encodedPoints,
            'barogram_t': encodedTimes,
          },
        ],
      };

  Map<String, Object?> latestBodyAll() => {
        'fixes': [
          {
            'time': '2026-01-01T10:00:00Z',
            'location': 'POINT(11.5 47.2)',
            'pilot': {'id': 7, 'name': 'Test Pilot'},
          },
          {
            'time': '2026-01-01T10:05:00Z',
            'location': 'POINT(11.6 47.3)',
            'pilot': {'id': 8, 'name': 'Second Pilot'},
          },
        ],
      };

  Map<String, Object?> liveBodyAll() => {
        'pilots': [
          {
            'id': 7,
            'name': 'Test Pilot',
            'trackingDelay': 30,
          },
          {
            'id': 8,
            'name': 'Second Pilot',
            'trackingDelay': 0,
          },
        ],
        'flights': [
          {
            'sfid': 7,
            'points': encodedPoints,
            'barogram_t': encodedTimes,
          },
          {
            'sfid': 8,
            'points': encodedPoints,
            'barogram_t': encodedTimes,
          },
        ],
      };

  test('search returns users only and sends a User-Agent', () async {
    late Uri seenUri;
    late Map<String, String> seenHeaders;
    final client = SkyLinesApiClient(
      baseUrl: 'https://example.test/api',
      client: MockClient((request) async {
        seenUri = request.url;
        seenHeaders = request.headers;
        return http.Response(
          _json({
            'results': [
              {'type': 'user', 'id': 7, 'name': 'Test Pilot'},
              {'type': 'airport', 'id': 1, 'name': 'Airport'},
            ],
          }),
          200,
        );
      }),
    );

    final users = await client.searchUsers('  Test Pilot  ');

    expect(users, hasLength(1));
    expect(users.single.id, 7);
    expect(users.single.name, 'Test Pilot');
    expect(seenUri.path, '/api/search');
    expect(seenUri.queryParameters['text'], 'Test Pilot');
    final userAgent = seenHeaders['user-agent'] ?? seenHeaders['User-Agent'];
    expect(userAgent, SkyLinesApiClient.userAgent);
  });

  test('fetchLiveUpdate parses the latest fix and the track', () async {
    final paths = <String>[];
    final client = SkyLinesApiClient(
      baseUrl: 'https://example.test/api',
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/tracking/latest.json') {
          return http.Response(_json(latestBody()), 200);
        }
        if (request.url.path == '/api/live/7') {
          return http.Response(_json(liveBody()), 200);
        }
        return http.Response('missing', 404);
      }),
    );

    final update = await client.fetchLiveUpdate([7]);

    expect(paths, containsAll(['/api/tracking/latest.json', '/api/live/7']));
    final fix = update.latestFixes[7]!;
    expect(fix.pilotName, 'Test Pilot');
    expect(fix.latitude, 47.2);
    expect(fix.longitude, 11.5);
    expect(fix.altitudeMeters, 1580);
    expect(fix.groundspeedKmh, closeTo(38.5 * 3.6, 0.001));
    expect(fix.headingDegrees, 245);
    expect(fix.reportedAt, DateTime.utc(2026, 1, 1, 10));
    expect(update.profiles[7]!.trackingDelayMinutes, 30);

    final track = update.tracks[7]!;
    expect(track, hasLength(3));
    expect(track.first.seconds, 1000);
    expect(track.first.latitude, closeTo(47.2, 0.00001));
    expect(track.first.longitude, closeTo(11.5, 0.00001));
    expect(track.last.seconds, 1120);
    expect(update.missingUserIds, isEmpty);
  });

  test('an empty id list asks for every live pilot', () async {
    final paths = <String>[];
    final client = SkyLinesApiClient(
      baseUrl: 'https://example.test/api',
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/tracking/latest.json') {
          return http.Response(_json(latestBodyAll()), 200);
        }
        if (request.url.path == '/api/live/7,8') {
          return http.Response(_json(liveBodyAll()), 200);
        }
        return http.Response('missing', 404);
      }),
    );

    final update = await client.fetchLiveUpdate(<int>[]);

    expect(paths, [
      '/api/tracking/latest.json',
      '/api/live/7,8',
    ]);
    expect(update.latestFixes.keys, containsAll([7, 8]));
    expect(update.latestFixes[8]!.pilotName, 'Second Pilot');
    expect(update.profiles.keys, containsAll([7, 8]));
    expect(update.tracks.keys, containsAll([7, 8]));
  });

  test('an empty id list with no live fixes requests no tracks', () async {
    final paths = <String>[];
    final client = SkyLinesApiClient(
      baseUrl: 'https://example.test/api',
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/tracking/latest.json') {
          return http.Response(_json({'fixes': []}), 200);
        }
        return http.Response('missing', 404);
      }),
    );

    final update = await client.fetchLiveUpdate(<int>[]);

    expect(paths, ['/api/tracking/latest.json']);
    expect(update.latestFixes, isEmpty);
    expect(update.tracks, isEmpty);
  });

  test('a missing id in a batch does not hide the other pilot', () async {
    final paths = <String>[];
    final client = SkyLinesApiClient(
      baseUrl: 'https://example.test/api',
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/tracking/latest.json') {
          return http.Response(_json(latestBody()), 200);
        }
        if (request.url.path == '/api/live/7,8') {
          return http.Response('missing', 404);
        }
        if (request.url.path == '/api/live/7') {
          return http.Response(_json(liveBody()), 200);
        }
        return http.Response('missing', 404);
      }),
    );

    final update = await client.fetchLiveUpdate([7, 8]);

    expect(update.profiles, contains(7));
    expect(update.tracks, contains(7));
    expect(update.missingUserIds, contains(8));
    expect(paths, contains('/api/live/7,8'));
    expect(paths, contains('/api/live/7'));
    expect(paths, contains('/api/live/8'));
  });

  test('a server error becomes a SkyLinesApiException', () async {
    final client = SkyLinesApiClient(
      baseUrl: 'https://example.test/api',
      client: MockClient((request) async => http.Response('error', 500)),
    );

    await expectLater(
      client.searchUsers('Test'),
      throwsA(isA<SkyLinesApiException>()),
    );
  });
}
