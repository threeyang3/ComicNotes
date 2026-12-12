import 'package:comicnotes_application/src/offline_verification.dart';
import 'package:test/test.dart';

void main() {
  test('100,000 updates per second produce four ticks plus boundaries', () {
    var elapsed = 0;
    final events = <OfflineVerificationProgress>[];
    final reporter = OfflineVerificationReporter(
      operationId: 'download',
      elapsedMilliseconds: () => elapsed,
      publish: events.add,
    );
    for (final stage in [
      OfflineVerificationStage.file,
      OfflineVerificationStage.pages,
    ]) {
      if (stage == OfflineVerificationStage.pages) {
        reporter.report(stage, 0);
        expect(events.last.fraction, isNull);
      }
      final start = elapsed;
      for (var count = 0; count <= 100000; count++) {
        elapsed = start + count ~/ 100;
        reporter.report(stage, count, 100000);
      }
      reporter.report(stage, 100000, 100000);
      expect(
        events
            .where((e) => e.stage == stage && e.total != null)
            .map((e) => e.fraction),
        [0, .25, .5, .75, 1],
      );
    }
    reporter.report(OfflineVerificationStage.source, 0);
    expect(events, hasLength(12));
    expect(events.last.fraction, isNull);
    expect(events.map((e) => e.operationId), everyElement('download'));
  });

  test('fast phase changes and final counts bypass throttling', () {
    final events = <OfflineVerificationProgress>[];
    final reporter = OfflineVerificationReporter(
      operationId: 'short',
      elapsedMilliseconds: () => 0,
      publish: events.add,
    );
    reporter
      ..report(OfflineVerificationStage.file, 0, 20)
      ..report(OfflineVerificationStage.file, 10, 20)
      ..report(OfflineVerificationStage.file, 20, 20)
      ..report(OfflineVerificationStage.pages, 0)
      ..report(OfflineVerificationStage.pages, 0, 2)
      ..report(OfflineVerificationStage.pages, 1, 2)
      ..report(OfflineVerificationStage.pages, 2, 2)
      ..report(OfflineVerificationStage.source, 0);
    expect(events.map((e) => e.fraction), [0, 1, null, 0, 1, null]);
  });
}
