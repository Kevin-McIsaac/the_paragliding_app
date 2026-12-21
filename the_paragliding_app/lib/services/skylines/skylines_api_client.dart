import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../../data/models/live_pilot_position.dart';

/// A SkyLines user returned by search.
class SkyLinesUser {
  const SkyLinesUser({required this.id, required this.name});

  final int id;
  final String name;
}

/// The part of a SkyLines profile that the live overlay needs.
class SkyLinesProfile {
  const SkyLinesProfile({
    required this.id,
    required this.name,
    required this.trackingDelayMinutes,
  });

  final int id;
  final String name;
  final int trackingDelayMinutes;
}

/// The latest fix for one pilot from the latest-fix endpoint.
class SkyLinesLatestFix {
  const SkyLinesLatestFix({
    required this.userId,
    required this.pilotName,
    required this.reportedAt,
    required this.latitude,
    required this.longitude,
    this.altitudeMeters,
    this.groundspeedKmh,
    this.headingDegrees,
  });

  final int userId;
  final String pilotName;
  final DateTime reportedAt;
  final double latitude;
  final double longitude;
  final double? altitudeMeters;
  final double? groundspeedKmh;
  final double? headingDegrees;
}

/// One poll of every watched SkyLines pilot.
class SkyLinesLiveUpdate {
  const SkyLinesLiveUpdate({
    required this.latestFixes,
    required this.profiles,
    required this.tracks,
    required this.missingUserIds,
  });

  final Map<int, SkyLinesLatestFix> latestFixes;
  final Map<int, SkyLinesProfile> profiles;
  final Map<int, List<LivePilotTrackPoint>> tracks;
  final Set<int> missingUserIds;

  static const empty = SkyLinesLiveUpdate(
    latestFixes: {},
    profiles: {},
    tracks: {},
    missingUserIds: {},
  );
}

class SkyLinesApiException implements Exception {
  const SkyLinesApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Minimal client for the SkyLines live endpoints.
///
/// These are the JSON routes the SkyLines web client uses. They need a
/// User-Agent and no login. Keep parsing here so API changes stay local.
class SkyLinesApiClient {
  SkyLinesApiClient({
    http.Client? client,
    this.baseUrl = defaultBaseUrl,
    this.timeout = const Duration(seconds: 12),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const String defaultBaseUrl = 'https://skylines.aero/api';
  static const String userAgent = 'TheParaglidingApp/1.0 (Flutter)';

  final http.Client _client;
  final String baseUrl;
  final Duration timeout;
  final bool _ownsClient;

  Future<List<SkyLinesUser>> searchUsers(String query) async {
    final text = query.trim();
    if (text.isEmpty) return const [];

    final json = await _getJson(_uri('search', {'text': text}));
    final results = json['results'];
    if (results is! List) return const [];

    final users = <SkyLinesUser>[];
    for (final item in results) {
      if (item is! Map) continue;
      if (item['type'] != 'user') continue;
      final id = item['id'];
      final name = item['name'];
      if (id is int && name is String) {
        users.add(SkyLinesUser(id: id, name: name));
      }
    }
    return users;
  }

  /// Fetch current positions and recent tracks.
  ///
  /// An empty [userIds] fetches live tracks for every pilot with a current
  /// fix. The screen uses that for the unfiltered all-pilot map.
  Future<SkyLinesLiveUpdate> fetchLiveUpdate(Iterable<int> userIds) async {
    final ids = userIds.toSet().toList()..sort();
    if (ids.isEmpty) {
      final latest = await _fetchLatestFixes();
      final allIds = latest.keys.toList()..sort();
      if (allIds.isEmpty) {
        return SkyLinesLiveUpdate(
          latestFixes: latest,
          profiles: const {},
          tracks: const {},
          missingUserIds: const {},
        );
      }
      final live = await _fetchLiveData(allIds);
      return SkyLinesLiveUpdate(
        latestFixes: latest,
        profiles: live.profiles,
        tracks: live.tracks,
        missingUserIds: live.missing,
      );
    }

    final latestFuture = _fetchLatestFixes();
    final liveFuture = _fetchLiveData(ids);
    final latest = await latestFuture;
    final live = await liveFuture;

    return SkyLinesLiveUpdate(
      latestFixes: latest,
      profiles: live.profiles,
      tracks: live.tracks,
      missingUserIds: live.missing,
    );
  }

  Future<Map<int, SkyLinesLatestFix>> _fetchLatestFixes() async {
    final json = await _getJson(_uri('tracking/latest.json'));
    final fixes = json['fixes'];
    if (fixes is! List) return {};

    final result = <int, SkyLinesLatestFix>{};
    for (final item in fixes) {
      if (item is! Map) continue;
      final pilot = item['pilot'];
      if (pilot is! Map) continue;
      final userId = pilot['id'];
      final name = pilot['name'];
      final reportedAt = _parseTime(item['time']);
      final location = _parseLocation(item['location']);
      if (userId is! int || reportedAt == null || location == null) continue;

      // SkyLines reports ground speed in metres per second.
      final groundSpeedMps = _asDouble(item['ground_speed']);

      result[userId] = SkyLinesLatestFix(
        userId: userId,
        pilotName: name is String ? name : '',
        reportedAt: reportedAt,
        latitude: location.latitude,
        longitude: location.longitude,
        altitudeMeters: _asDouble(item['altitude']),
        groundspeedKmh:
            groundSpeedMps == null ? null : groundSpeedMps * 3.6,
        headingDegrees: _asDouble(item['track']),
      );
    }
    return result;
  }

  Future<_LiveData> _fetchLiveData(List<int> ids) async {
    if (ids.length == 1) {
      try {
        return _parseLiveJson(
          await _getJson(_uri('live/${ids.single}')),
        );
      } on SkyLinesApiException catch (error) {
        if (error.statusCode == 404) {
          return _LiveData()..missing.add(ids.single);
        }
        rethrow;
      }
    }

    try {
      return _parseLiveJson(await _getJson(_uri('live/${ids.join(',')}')));
    } on SkyLinesApiException catch (error) {
      if (error.statusCode != 404) rethrow;
    }

    // A batch fails when one id is missing. Ask one at a time so one deleted
    // user cannot hide every other pilot.
    final combined = _LiveData();
    for (final id in ids) {
      try {
        final part = _parseLiveJson(
          await _getJson(_uri('live/$id')),
        );
        combined.merge(part);
      } on SkyLinesApiException catch (error) {
        if (error.statusCode == 404) {
          combined.missing.add(id);
        } else {
          rethrow;
        }
      }
    }
    return combined;
  }

  _LiveData _parseLiveJson(Map<String, dynamic> json) {
    final data = _LiveData();
    final pilots = json['pilots'];
    if (pilots is List) {
      for (final item in pilots) {
        if (item is! Map) continue;
        final id = item['id'];
        final name = item['name'];
        final delay = item['trackingDelay'];
        if (id is! int) continue;
        data.profiles[id] = SkyLinesProfile(
          id: id,
          name: name is String ? name : id.toString(),
          trackingDelayMinutes:
              delay is num ? delay.round().clamp(0, 60).toInt() : 0,
        );
      }
    }

    final flights = json['flights'];
    if (flights is List) {
      for (final item in flights) {
        if (item is! Map) continue;
        final userId = item['sfid'];
        if (userId is! int) continue;
        final track = _decodeTrack(item);
        if (track != null && track.isNotEmpty) data.tracks[userId] = track;
      }
    }
    return data;
  }

  List<LivePilotTrackPoint>? _decodeTrack(Map<dynamic, dynamic> flight) {
    final points = flight['points'];
    final times = flight['barogram_t'];
    if (points is! String ||
        times is! String ||
        points.isEmpty ||
        times.isEmpty) {
      return null;
    }
    try {
      final coordinates = decodeSkyLinesDeltas(points, stride: 2);
      final seconds = decodeSkyLinesDeltas(times, stride: 1, factor: 1);
      final count = math.min(coordinates.length ~/ 2, seconds.length);
      if (count < 1) return null;

      final result = <LivePilotTrackPoint>[];
      for (var i = 0; i < count; i++) {
        // SkyLines encodes track points as latitude, longitude pairs.
        final latitude = coordinates[i * 2];
        final longitude = coordinates[i * 2 + 1];
        if (!latitude.isFinite ||
            !longitude.isFinite ||
            latitude < -90 ||
            latitude > 90 ||
            longitude < -180 ||
            longitude > 180) {
          continue;
        }
        result.add(LivePilotTrackPoint(
          latitude: latitude,
          longitude: longitude,
          seconds: seconds[i],
        ));
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base/$path').replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: const {
          'User-Agent': userAgent,
          'Accept': 'application/json',
        },
      ).timeout(timeout);
    } on TimeoutException {
      throw const SkyLinesApiException('SkyLines took too long to answer.');
    } on http.ClientException {
      throw const SkyLinesApiException('SkyLines could not be reached.');
    } on Exception {
      throw const SkyLinesApiException('SkyLines could not be reached.');
    }

    if (response.statusCode == 404) {
      throw const SkyLinesApiException('SkyLines user not found.',
          statusCode: 404);
    }
    if (response.statusCode != 200) {
      throw SkyLinesApiException(
        'SkyLines answered with status ${response.statusCode}.',
        statusCode: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const SkyLinesApiException('SkyLines returned an unexpected reply.');
      }
      return Map<String, dynamic>.from(decoded);
    } on FormatException {
      throw const SkyLinesApiException('SkyLines returned an unexpected reply.');
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class _LiveData {
  final Map<int, SkyLinesProfile> profiles = {};
  final Map<int, List<LivePilotTrackPoint>> tracks = {};
  final Set<int> missing = {};

  void merge(_LiveData other) {
    profiles.addAll(other.profiles);
    tracks.addAll(other.tracks);
    missing.addAll(other.missing);
  }
}

DateTime? _parseTime(Object? value) {
  if (value is! String) return null;
  return DateTime.tryParse(value)?.toUtc();
}

double? _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return null;
}

({double latitude, double longitude})? _parseLocation(Object? value) {
  if (value is List && value.length >= 2) {
    final longitude = _asDouble(value[0]);
    final latitude = _asDouble(value[1]);
    if (latitude != null && longitude != null) {
      return (latitude: latitude, longitude: longitude);
    }
    return null;
  }
  if (value is String) {
    final match = RegExp(r'POINT\s*\(\s*([-+0-9.eE]+)\s+([-+0-9.eE]+)\s*\)')
        .firstMatch(value);
    if (match != null) {
      final longitude = double.tryParse(match.group(1)!);
      final latitude = double.tryParse(match.group(2)!);
      if (latitude != null && longitude != null) {
        return (latitude: latitude, longitude: longitude);
      }
    }
  }
  return null;
}

/// Decode the signed-delta encoding used by OpenLayers and SkyLines.
///
/// [factor] is 100000 for coordinates and 1 for the integer time values.
List<double> decodeSkyLinesDeltas(
  String encoded, {
  required int stride,
  double factor = 100000,
}) {
  final signed = <int>[];
  var current = 0;
  var shift = 0;
  for (final unit in encoded.codeUnits) {
    final b = unit - 63;
    if (b < 0) throw const FormatException('Invalid encoded integer.');
    current |= (b & 0x1f) << shift;
    if (b < 0x20) {
      signed.add((current & 1) == 1 ? ~(current >> 1) : current >> 1);
      current = 0;
      shift = 0;
    } else {
      shift += 5;
    }
  }

  final last = List<double>.filled(stride, 0);
  final result = <double>[];
  for (var i = 0; i + stride <= signed.length; i += stride) {
    for (var d = 0; d < stride; d++) {
      last[d] += signed[i + d] / factor;
      result.add(last[d]);
    }
  }
  return result;
}
