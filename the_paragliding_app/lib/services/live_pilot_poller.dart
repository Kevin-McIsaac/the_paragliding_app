import 'dart:async';

import 'skylines/skylines_api_client.dart';

/// Polls SkyLines for the filtered users, or for all live users when the
/// filter is empty.
///
/// The screen creates one poller for the pilot layer and stops it when the
/// layer leaves the foreground. It does not own the client.
class LivePilotPoller {
  LivePilotPoller({
    required this.client,
    required this.userIds,
    required this.onUpdate,
    required this.onError,
    this.interval = const Duration(seconds: 15),
  });

  final SkyLinesApiClient client;
  final List<int> userIds;
  final void Function(SkyLinesLiveUpdate update) onUpdate;
  final void Function(Object error) onError;
  final Duration interval;

  Timer? _timer;
  bool _running = false;
  bool _inFlight = false;

  bool get isRunning => _running;

  void start() {
    if (_running) return;
    _running = true;
    unawaited(_tick());
    _timer = Timer.periodic(interval, (_) => unawaited(_tick()));
  }

  Future<void> _tick() async {
    if (!_running || _inFlight) return;
    _inFlight = true;
    try {
      final update = await client.fetchLiveUpdate(userIds);
      if (_running) onUpdate(update);
    } catch (error) {
      if (_running) onError(error);
    } finally {
      _inFlight = false;
    }
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }
}
