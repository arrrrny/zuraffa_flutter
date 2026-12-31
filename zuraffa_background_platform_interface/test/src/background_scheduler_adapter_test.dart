import 'package:test/test.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';

/// An in-memory platform that succeeds, so the adapter's ledger path is what
/// the assertions exercise.
class _OkPlatform implements ZfaBackgroundPlatform {
  @override
  Future<void> initialize() async {}
  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc s) async {}
  @override
  Future<void> registerOneOff(BackgroundScheduleDesc s) async {}
  @override
  Future<void> cancel(String id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> dispose() async {}
}

/// Plain in-memory storage in normal key order.
class _MemoryStorage implements BackgroundStorage {
  Map<String, Object?> _doc = <String, Object?>{
    'registrations': <String, Object?>{},
    'ledger': <String, Object?>{},
  };

  @override
  Map<String, Object?> read() => _doc;

  @override
  void write(Map<String, Object?> document) => _doc = document;
}

/// Direct 1:1 mirrored unit tests for the handwritten
/// `zuraffa_background_platform_interface/lib/src/background_scheduler_adapter.dart`
/// (`BackgroundSchedulerAdapter`), per issue #196.
void main() {
  group('checkpoint/retry ledger semantics (mirrored)', () {
    late BackgroundSchedulerAdapter subject;

    setUp(() {
      subject = BackgroundSchedulerAdapter(
        platform: _OkPlatform(),
        storage: _MemoryStorage(),
      );
    });

    test('preserves checkpoint on requiresUserAuth without incrementing retry count', () {
      subject.saveCheckpoint('t1', <String, Object?>{
        'step': 1,
        'cursor': 'abc',
      });

      subject.recordRunOutcome('t1', ZfaBackgroundRunOutcome.requiresUserAuth);

      // The checkpoint survives (the task pauses with it until re-auth)...
      expect(subject.checkpointOf('t1'), <String, Object?>{
        'step': 1,
        'cursor': 'abc',
      });
      // ...and the retry budget is not charged.
      expect(subject.attemptCountOf('t1'), 0);
    });

    test('preserves parked state semantics on failedRetryable', () {
      subject.saveCheckpoint('t1', <String, Object?>{'step': 1});

      // Park for the foreground: checkpoint kept, no attempt burned, parked.
      subject.recordRunOutcome('t1', ZfaBackgroundRunOutcome.requiresUserAuth);
      expect(subject.isParkedForForeground('t1'), isTrue);
      expect(subject.attemptCountOf('t1'), 0);

      // A transient failure keeps the checkpoint and burns exactly one attempt,
      // and clears the parked flag (the task is retryable in the background).
      subject.recordRunOutcome('t1', ZfaBackgroundRunOutcome.failedRetryable);
      expect(subject.checkpointOf('t1'), <String, Object?>{'step': 1});
      expect(subject.attemptCountOf('t1'), 1);
      expect(subject.isParkedForForeground('t1'), isFalse);
    });
  });
}
