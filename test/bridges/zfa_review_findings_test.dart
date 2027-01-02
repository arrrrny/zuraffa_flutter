// Hand-written regression tests for review fixes on PR #265.
// Imports the main facade barrel only (not the companion testing barrel, whose
// E2E drivers carry pre-existing compile errors separate from these findings).
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

/// Minimal controllable clock: the builder reads clock.nowMillis on each poll.
class _FakeClock implements ZfaClock {
  _FakeClock(this.nowMillis);

  @override
  int nowMillis;

  @override
  DateTime get now =>
      DateTime.fromMillisecondsSinceEpoch(nowMillis, isUtc: true);

  @override
  Timer createTimer(Duration duration, void Function() callback) =>
      Timer(duration, callback);

  @override
  Future<void> sleep(Duration by) => Future<void>.delayed(by);
}

void main() {
  group('review fix: ZfaTaskProgressBuilder dedup refreshes on clock advance '
      '(finding 5)', () {
    testWidgets('rebuilds when records are equal but nowMillis advances', (
      tester,
    ) async {
      final storage = InMemoryTaskStorage();
      await storage.upsertTask(
        const ZfaTaskRecord(
          taskId: 'task-1',
          taskName: 'demo',
          taskVersion: 1,
          status: ZfaTaskStatus.running,
          initialWireInput: <String, Object?>{},
          ownerId: 'owner',
          leaseExpiresAtMillis: 0,
        ),
      );
      final clock = _FakeClock(1000);
      ZfaTaskProgress? progress;
      Widget app() => Directionality(
        textDirection: TextDirection.ltr,
        child: ZfaTaskProgressBuilder(
          storage: storage,
          clock: clock,
          interval: const Duration(milliseconds: 100),
          builder: (context, slice) {
            if (slice case AsyncSliceReady<ZfaTaskProgress>(:final data)) {
              progress = data;
            }
            return const SizedBox.shrink();
          },
        ),
      );

      await tester.pumpWidget(app());
      await tester.pump(); // initial poll: records=1, nowMillis=1000
      expect(progress, isNotNull);
      expect(progress!.total, 1);
      expect(progress!.nowMillis, 1000);

      // Records stay identical (same list contents) but the clock advances.
      // Pre-fix the dedup skipped the rebuild and nowMillis froze at 1000.
      clock.nowMillis = 2000;
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(
        progress!.nowMillis,
        2000,
        reason:
            'dedup must not skip the rebuild when nowMillis advances, '
            'so time-derived state (due, consumers rendering nowMillis) refreshes',
      );
    });
  });
}
