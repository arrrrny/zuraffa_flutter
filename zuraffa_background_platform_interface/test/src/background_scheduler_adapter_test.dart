import 'package:test/test.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';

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

  /// The stored document, for assertions on the durable wire form.
  Map<String, Object?> document() => _doc;

  @override
  Map<String, Object?> read() => _doc;

  @override
  Map<String, Object?>? readOrNull() => _doc;

  @override
  void write(Map<String, Object?> document) => _doc = document;
}

/// A storage whose reads fail on demand (unreadable/corrupt document), so the
/// adapter's mutation gate can be exercised in isolation. Its [read] still
/// mimics the old swallowing behavior (empty map) — the adapter must use
/// [readOrNull] to see the failure and refuse to write.
class _FailingReadStorage implements BackgroundStorage {
  _FailingReadStorage(this._doc);

  Map<String, Object?> _doc;
  bool failReads = false;

  /// The backing document, independent of the read failure mode — the test
  /// inspects this to prove the adapter did not rewrite it.
  Map<String, Object?> backing() => _doc;

  @override
  Map<String, Object?> read() => failReads ? <String, Object?>{} : _doc;

  @override
  Map<String, Object?>? readOrNull() => failReads ? null : _doc;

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
      // and PRESERVES the parked flag: a retryable failure must not silently
      // unpark a task parked for the foreground (issue #180 — the ledger clears
      // the park only on a completing outcome, never on a non-completing one).
      subject.recordRunOutcome('t1', ZfaBackgroundRunOutcome.failedRetryable);
      expect(subject.checkpointOf('t1'), <String, Object?>{'step': 1});
      expect(subject.attemptCountOf('t1'), 1);
      expect(subject.isParkedForForeground('t1'), isTrue);
    });
  });

  group(
    'a failed read must not erase the document (issue #220, adapter gate)',
    () {
      late _FailingReadStorage storage;
      late BackgroundSchedulerAdapter subject;
      final context = ZfaContext.root();

      setUp(() {
        storage = _FailingReadStorage(<String, Object?>{
          'registrations': <String, Object?>{
            'keep': <String, Object?>{'id': 'keep', 'taskName': 'keep_task'},
          },
          'ledger': <String, Object?>{},
        });
        subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: storage,
        );
      });

      test(
        'scheduleOneOff after a failed read returns Err and keeps the document',
        () async {
          storage.failReads = true;
          final result = await subject.scheduleOneOff(
            const ZfaBackgroundSchedule(
              id: 'new',
              taskName: 'new_task',
              interval: Duration(minutes: 1),
            ),
            context,
          );
          expect(result.isErr, isTrue);
          final registrations =
              storage.backing()['registrations'] as Map<String, Object?>;
          expect(registrations.containsKey('keep'), isTrue);
          expect(
            registrations.containsKey('new'),
            isFalse,
            reason: 'nothing may be written after a failed read',
          );
        },
      );

      test(
        'cancel after a failed read returns Err and keeps the document',
        () async {
          storage.failReads = true;
          final result = await subject.cancel('keep', context);
          expect(result.isErr, isTrue);
          final registrations =
              storage.backing()['registrations'] as Map<String, Object?>;
          expect(registrations.containsKey('keep'), isTrue);
        },
      );

      test('saveCheckpoint after a failed read skips the write', () {
        storage.failReads = true;
        subject.saveCheckpoint('keep', {'step': 1});
        final ledger = storage.backing()['ledger'] as Map<String, Object?>;
        expect(
          ledger.containsKey('keep'),
          isFalse,
          reason:
              'a checkpoint write derived from a failed read must not '
              'erase the document',
        );
        expect(
          (storage.backing()['registrations'] as Map<String, Object?>)
              .containsKey('keep'),
          isTrue,
        );
      });

      test(
        'recordRunOutcome after a failed read throws and skips the write',
        () {
          storage.failReads = true;
          expect(
            () => subject.recordRunOutcome(
              'keep',
              ZfaBackgroundRunOutcome.failedRetryable,
            ),
            throwsA(isA<StateError>()),
          );
          final ledger = storage.backing()['ledger'] as Map<String, Object?>;
          expect(ledger.containsKey('keep'), isFalse);
          expect(
            (storage.backing()['registrations'] as Map<String, Object?>)
                .containsKey('keep'),
            isTrue,
          );
        },
      );

      test('when reads succeed the gate does not block: a schedule writes and '
          'keeps the existing registration', () async {
        final result = await subject.scheduleOneOff(
          const ZfaBackgroundSchedule(
            id: 'new',
            taskName: 'new_task',
            interval: Duration(minutes: 1),
          ),
          context,
        );
        expect(result.isOk, isTrue);
        final registrations =
            storage.backing()['registrations'] as Map<String, Object?>;
        expect(registrations.containsKey('new'), isTrue);
        expect(
          registrations.containsKey('keep'),
          isTrue,
          reason: 'a successful read-modify-write must preserve existing data',
        );
      });
    },
  );

  group('schedule codec reuse through BackgroundScheduleDesc (issue #192)', () {
    late _MemoryStorage storage;
    late BackgroundSchedulerAdapter subject;
    final context = ZfaContext.root();

    setUp(() {
      storage = _MemoryStorage();
      subject = BackgroundSchedulerAdapter(
        platform: _OkPlatform(),
        storage: storage,
      );
    });

    Map<String, Object?> registration(String id) =>
        (storage.document()['registrations'] as Map<String, Object?>)[id]
            as Map<String, Object?>;

    test(
      'a periodic round-trips every desc field through register/listScheduled',
      () async {
        const schedule = ZfaBackgroundSchedule(
          id: 'periodic-1',
          taskName: 'sync',
          interval: Duration(minutes: 7),
          initialDelay: Duration(seconds: 30),
          requiresNetwork: true,
          requiresUnmetered: true,
          requiresCharging: true,
          backoffPolicy: ZfaBackgroundBackoffPolicy.exponential,
        );
        expect(
          (await subject.schedulePeriodic(schedule, context)).isOk,
          isTrue,
        );

        final listed = await subject.listScheduled(context);
        expect(listed.isOk, isTrue);
        final found = listed.valueOrNull!.singleWhere(
          (s) => s.id == 'periodic-1',
        );
        expect(found.taskName, 'sync');
        expect(found.interval, schedule.interval);
        expect(found.initialDelay, schedule.initialDelay);
        expect(found.requiresNetwork, isTrue);
        expect(found.requiresUnmetered, isTrue);
        expect(found.requiresCharging, isTrue);
        expect(found.backoffPolicy, schedule.backoffPolicy);
      },
    );

    test('the durable registration is exactly the BackgroundScheduleDesc wire form', () async {
      const schedule = ZfaBackgroundSchedule(
        id: 'wire-1',
        taskName: 'upload',
        interval: Duration(minutes: 2),
        initialDelay: Duration(seconds: 5),
        requiresNetwork: true,
        requiresUnmetered: false,
        requiresCharging: false,
        backoffPolicy: ZfaBackgroundBackoffPolicy.linear,
      );
      await subject.schedulePeriodic(schedule, context);
      // The adapter must serialize through BackgroundScheduleDesc.toMap(): the
      // durable document equals the desc wire form field for field, with no
      // field dropped or renamed by a dedup.
      expect(
        registration('wire-1'),
        BackgroundScheduleDesc(
          id: 'wire-1',
          taskName: 'upload',
          interval: Duration(minutes: 2),
          initialDelay: Duration(seconds: 5),
          requiresNetwork: true,
          requiresUnmetered: false,
          requiresCharging: false,
          backoffPolicy: ZfaBackgroundBackoffPolicy.linear,
        ).toMap(),
      );
    });

    test('listScheduled rejects a doc the desc codec rejects (backoffPolicy out of range)', () async {
      storage.write(<String, Object?>{
        'registrations': <String, Object?>{
          'bad': <String, Object?>{
            'id': 'bad',
            'taskName': 'bad_task',
            'intervalMs': 60000,
            'initialDelayMs': 0,
            'requiresNetwork': false,
            'requiresUnmetered': false,
            'requiresCharging': false,
            'backoffPolicy': 99,
          },
        },
        'ledger': <String, Object?>{},
      });
      // Same rejection the old in-adapter codec produced, now coming from
      // BackgroundScheduleDesc.fromMap — still an Err on the port, never a raw
      // TypeError/RangeError (error_containment parity).
      expect((await subject.listScheduled(context)).isErr, isTrue);
    });
  });
}
