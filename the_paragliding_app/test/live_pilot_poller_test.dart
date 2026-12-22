import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:the_paragliding_app/services/live_pilot_poller.dart';
import 'package:the_paragliding_app/services/skylines/skylines_api_client.dart';

class _FakeClient extends SkyLinesApiClient {
  _FakeClient()
      : super(
          baseUrl: 'https://example.test/api',
          client: MockClient((request) async => http.Response('{}', 200)),
        );

  int calls = 0;
  bool fail = false;
  List<int>? lastUserIds;

  @override
  Future<SkyLinesLiveUpdate> fetchLiveUpdate(Iterable<int> userIds) async {
    calls++;
    lastUserIds = userIds.toList();
    if (fail) throw const SkyLinesApiException('offline');
    return SkyLinesLiveUpdate.empty;
  }
}

void main() {
  test('polls at once, repeats, and stops on request', () async {
    final client = _FakeClient();
    var updates = 0;
    final poller = LivePilotPoller(
      client: client,
      userIds: const [7],
      interval: const Duration(milliseconds: 30),
      onUpdate: (update) => updates++,
      onError: (error) => fail('unexpected error'),
    );

    poller.start();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(client.calls, 1);
    expect(poller.isRunning, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 55));
    expect(client.calls, greaterThanOrEqualTo(2));
    expect(updates, greaterThanOrEqualTo(2));

    poller.stop();
    final callsAtStop = client.calls;
    await Future<void>.delayed(const Duration(milliseconds: 55));
    expect(client.calls, callsAtStop);
    expect(poller.isRunning, isFalse);
  });

  test('polls for all live pilots with an empty filter list', () async {
    final client = _FakeClient();
    var updates = 0;
    final poller = LivePilotPoller(
      client: client,
      userIds: const [],
      onUpdate: (update) => updates++,
      onError: (error) => fail('unexpected error'),
    );

    poller.start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    poller.stop();

    expect(client.calls, 1);
    expect(client.lastUserIds, isEmpty);
    expect(updates, 1);
    expect(poller.isRunning, isFalse);
  });

  test('reports a failed poll', () async {
    final client = _FakeClient()..fail = true;
    var errors = 0;
    final poller = LivePilotPoller(
      client: client,
      userIds: const [7],
      interval: const Duration(milliseconds: 100),
      onUpdate: (update) => fail('unexpected update'),
      onError: (error) => errors++,
    );

    poller.start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    poller.stop();
    expect(errors, 1);
    expect(client.calls, 1);
  });
}