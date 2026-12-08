import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_paragliding_app/services/igc_parser.dart';

void main() {
  test('IGC Parser performance without isolates', () async {
    final parser = IgcParser();
    const testFile = 'test_data/sample_flight.igc';

    // Warm up
    await parser.parseFile(testFile);

    // Benchmark 10 runs. Time each one and keep the fastest: the test suite runs
    // files concurrently, so a contended run reads 3-4x slower than the parser's
    // own cost. The fastest run is the one least disturbed by the scheduler.
    // Measured spread on an 8-core box: 11.8ms idle to 51.6ms at -j 16.
    var fastestMs = double.infinity;
    final total = Stopwatch()..start();
    for (int i = 0; i < 10; i++) {
      final run = Stopwatch()..start();
      final result = await parser.parseFile(testFile);
      run.stop();
      final runMs = run.elapsedMicroseconds / 1000;
      if (runMs < fastestMs) fastestMs = runMs;
      expect(result.trackPoints.isNotEmpty, true);
    }
    total.stop();

    debugPrint('Fastest parse: ${fastestMs.toStringAsFixed(2)}ms');
    debugPrint('Total time for 10 parses: ${total.elapsedMilliseconds}ms');

    // Should be under 50ms for small files (no isolate overhead)
    expect(fastestMs, lessThan(50));
  });
}
