import 'package:test/test.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';

/// An in-memory platform that succeeds, so the adapter's storage path is what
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

/// Storage whose every read/write throws an [Error] (not an [Exception]) — the
/// class the old `on Exception` storage catches did not contain (fix #140 F1).
class _ThrowingErrorStorage implements BackgroundStorage {
  @override
  Map<String, Object?> read() => throw Error();
  @override
  // Delegates to the throwing [read] so the adapter's Error-containment path
  // (fix #140 F1) is exercised, not the null-return branch (CodeRabbit, PR #231).
  Map<String, Object?>? readOrNull() => read();
  @override
  void write(Map<String, Object?> document) => throw Error();
}

/// Storage whose [readOrNull] reports a failed read (null) while [read] would
/// succeed — covers the adapter's null-return fail-closed branch distinctly
/// from the throwing-Error branch. [write] records instead of succeeding so a
/// test can prove the document was not replaced (CodeRabbit, PR #231).
class _FailingReadStorage implements BackgroundStorage {
  final List<Map<String, Object?>> writes = <Map<String, Object?>>[];

  @override
  Map<String, Object?> read() => <String, Object?>{
    'registrations': <String, Object?>{},
    'ledger': <String, Object?>{},
  };

  @override
  Map<String, Object?>? readOrNull() => null;

  @override
  void write(Map<String, Object?> document) => writes.add(document);
}

/// Storage holding a syntactically valid document with a wrongly typed entry
/// (`registrations.t1` is an int, not a map) — the shape that used to throw a
/// [TypeError] out of the port (fix #140 F2).
class _WrongShapeStorage implements BackgroundStorage {
  @override
  Map<String, Object?> read() => <String, Object?>{
    'registrations': <String, Object?>{'t1': 7},
    'ledger': <String, Object?>{},
  };

  @override
  Map<String, Object?>? readOrNull() => read(); // readable, merely malformed

  @override
  void write(Map<String, Object?> document) {}
}

/// Storage whose cancel removal write fails ONCE (a transient blip) and then
/// lands — models the OS-cancel-ok / durable-remove-failed window of
/// coderabbit e3d565c4, which the adapter's single retry must absorb.
class _RemovalBlipStorage implements BackgroundStorage {
  Map<String, Object?> _doc = <String, Object?>{
    'registrations': <String, Object?>{},
    'ledger': <String, Object?>{},
  };
  int _removalWrites = 0;

  @override
  Map<String, Object?> read() => <String, Object?>{
    'registrations': Map<String, Object?>.of(
      _doc['registrations'] as Map<String, Object?>,
    ),
    'ledger': Map<String, Object?>.of(_doc['ledger'] as Map<String, Object?>),
  };

  @override
  Map<String, Object?>? readOrNull() => read();

  @override
  void write(Map<String, Object?> document) {
    final registrations = document['registrations'] as Map<String, Object?>;
    if (!registrations.containsKey('t1')) {
      // The cancel's removal write: fail the first one, land the retry.
      _removalWrites++;
      if (_removalWrites == 1) throw Exception('transient storage blip');
    }
    _doc = <String, Object?>{
      'registrations': Map<String, Object?>.of(registrations),
      'ledger': Map<String, Object?>.of(
        document['ledger'] as Map<String, Object?>,
      ),
    };
  }
}

/// A platform whose placement always throws, forcing
/// [BackgroundSchedulerAdapter] through its rollback path (fix #161).
class _FailingPlacementPlatform implements ZfaBackgroundPlatform {
  @override
  Future<void> initialize() async {}
  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc s) =>
      throw StateError('placement failed for ${s.id}');
  @override
  Future<void> registerOneOff(BackgroundScheduleDesc s) =>
      throw StateError('placement failed for ${s.id}');
  @override
  Future<void> cancel(String id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> dispose() async {}
}

/// Storage that returns every registration entry with its keys REVERSED on read
/// while storing them in normal order (fix #161: the rollback guard must compare
/// JSON structurally, not by encoder string, or a faithful round-trip whose key
/// order differs looks like a different registration and skips the rollback).
class _ReversedKeyOrderStorage implements BackgroundStorage {
  Map<String, Object?> _doc = <String, Object?>{
    'registrations': <String, Object?>{},
    'ledger': <String, Object?>{},
  };

  @override
  Map<String, Object?> read() => <String, Object?>{
    'registrations': <String, Object?>{
      for (final entry
          in (_doc['registrations'] as Map<String, Object?>).entries)
        entry.key: _reversedEntryKeys(entry.value),
    },
    'ledger': Map<String, Object?>.of(_doc['ledger'] as Map<String, Object?>),
  };

  @override
  Map<String, Object?>? readOrNull() => read();

  static Object? _reversedEntryKeys(Object? value) {
    if (value is Map<String, Object?>) {
      return <String, Object?>{
        for (final entry in value.entries.toList().reversed)
          entry.key: entry.value,
      };
    }
    return value;
  }

  @override
  void write(Map<String, Object?> document) {
    _doc = <String, Object?>{
      'registrations': Map<String, Object?>.of(
        document['registrations'] as Map<String, Object?>,
      ),
      'ledger': Map<String, Object?>.of(
        document['ledger'] as Map<String, Object?>,
      ),
    };
  }
}

/// Plain in-memory storage in normal key order — the negative control for the
/// rollback guard (fix #161).
class _MemoryStorage implements BackgroundStorage {
  Map<String, Object?> _doc = <String, Object?>{
    'registrations': <String, Object?>{},
    'ledger': <String, Object?>{},
  };

  @override
  Map<String, Object?> read() => _doc;

  @override
  Map<String, Object?>? readOrNull() => read();

  @override
  void write(Map<String, Object?> document) => _doc = document;
}

/// Storage holding one fixed document (read-only).
class _FixedDocumentStorage implements BackgroundStorage {
  _FixedDocumentStorage(this._document);

  final Map<String, Object?> _document;

  @override
  Map<String, Object?> read() => _document;

  @override
  Map<String, Object?>? readOrNull() => read();

  @override
  void write(Map<String, Object?> document) {}
}

/// A well-formed schedule document with overridable field types, so a test can
/// inject a wrong-typed `intervalMs` / out-of-range `backoffPolicy` (fix #161).
Map<String, Object?> _scheduleJson({
  String id = 't1',
  Object? intervalMs = 60000,
  Object? backoffPolicy = 0,
}) => <String, Object?>{
  'id': id,
  'taskName': 'sync-outbox',
  'intervalMs': intervalMs,
  'initialDelayMs': 0,
  'requiresNetwork': false,
  'requiresUnmetered': false,
  'requiresCharging': false,
  'backoffPolicy': backoffPolicy,
};

ZfaContext _liveContext() => ZfaContext.root();

ZfaBackgroundSchedule _schedule(String id) => ZfaBackgroundSchedule(
  id: id,
  taskName: 'sync-outbox',
  interval: const Duration(minutes: 15),
  initialDelay: const Duration(seconds: 30),
  requiresNetwork: true,
  requiresUnmetered: false,
  requiresCharging: false,
  backoffPolicy: ZfaBackgroundBackoffPolicy.exponential,
);

void main() {
  group('storage Errors are contained on the port (fix #140 F1)', () {
    test(
      'a storage read/write Error surfaces as Err, not a thrown Error',
      () async {
        final subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: _ThrowingErrorStorage(),
        );
        final scheduled = await subject.schedulePeriodic(
          _schedule('t1'),
          _liveContext(),
        );
        expect(scheduled.isErr, isTrue);
        expect(scheduled.errorOrNull, isNotNull);

        final cancelled = await subject.cancel('t1', _liveContext());
        expect(cancelled.isErr, isTrue);

        final listed = await subject.listScheduled(_liveContext());
        expect(listed.isErr, isTrue);
      },
    );

    test(
      'a null-returning readOrNull fails closed and writes nothing',
      () async {
        final storage = _FailingReadStorage();
        final subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: storage,
        );
        final scheduled = await subject.schedulePeriodic(
          _schedule('t1'),
          _liveContext(),
        );
        expect(scheduled.isErr, isTrue);
        expect(storage.writes, isEmpty);
      },
    );
  });

  group('malformed documents are contained on the port (fix #140 F2)', () {
    test(
      'a wrong-shape registrations entry returns Err, not a TypeError',
      () async {
        final subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: _WrongShapeStorage(),
        );
        final listed = await subject.listScheduled(_liveContext());
        expect(listed.isErr, isTrue);

        final scheduled = await subject.schedulePeriodic(
          _schedule('t2'),
          _liveContext(),
        );
        expect(scheduled.isErr, isTrue);

        final cancelled = await subject.cancel('t1', _liveContext());
        expect(cancelled.isErr, isTrue);
      },
    );
  });

  group('cancel retries the durable removal once (fix #140 F5)', () {
    test(
      'a transient removal failure still returns Ok and drops the id',
      () async {
        final subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: _RemovalBlipStorage(),
        );
        expect(
          (await subject.schedulePeriodic(
            _schedule('t1'),
            _liveContext(),
          )).isOk,
          isTrue,
          reason: 'schedulePeriodic registers t1 before the cancel',
        );
        final cancelled = await subject.cancel('t1', _liveContext());
        // The OS cancel landed; the retry must land the durable removal so no
        // spurious Err and no stale id in listScheduled (e3d565c4).
        expect(
          cancelled.isOk,
          isTrue,
          reason: 'cancel returns Ok after the retryable removal blip',
        );
        final listed = await subject.listScheduled(_liveContext());
        expect(
          listed.isOk,
          isTrue,
          reason: 'listScheduled returns Ok after the cancel retry',
        );
        expect(listed.valueOrNull, isEmpty);
      },
    );
  });

  group('fix #161: rollback guard is key-order independent', () {
    test('a failed registerPeriodic rolls back when storage returns reversed key order', () async {
      final subject = BackgroundSchedulerAdapter(
        platform: _FailingPlacementPlatform(),
        storage: _ReversedKeyOrderStorage(),
      );
      final scheduled = await subject.schedulePeriodic(
        _schedule('t2'),
        _liveContext(),
      );
      expect(scheduled.isErr, isTrue); // the OS placement failed
      final listed = await subject.listScheduled(_liveContext());
      expect(
        listed.isOk,
        isTrue,
        reason: 'listScheduled returns Ok after the rollback',
      );
      // The rollback must drop the registration the failed placement wrote.
      // Under encoder-based equality the reversed key order made the guard
      // skip the rollback and the id survived in storage.
      expect(listed.valueOrNull, isEmpty);
    });

    test(
      'the same failure still rolls back with normal key order (control)',
      () async {
        final subject = BackgroundSchedulerAdapter(
          platform: _FailingPlacementPlatform(),
          storage: _MemoryStorage(),
        );
        final scheduled = await subject.schedulePeriodic(
          _schedule('t2'),
          _liveContext(),
        );
        expect(scheduled.isErr, isTrue);
        final listed = await subject.listScheduled(_liveContext());
        expect(
          listed.isOk,
          isTrue,
          reason: 'listScheduled returns Ok after the rollback control',
        );
        expect(listed.valueOrNull, isEmpty);
      },
    );
  });

  group(
    'fix #161: malformed schedule fields return Err, not TypeError/RangeError',
    () {
      test('a wrong-typed intervalMs returns Err from listScheduled', () async {
        final subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: _FixedDocumentStorage(<String, Object?>{
            'registrations': <String, Object?>{
              't1': _scheduleJson(intervalMs: '60000'),
            },
            'ledger': <String, Object?>{},
          }),
        );
        final listed = await subject.listScheduled(_liveContext());
        expect(listed.isErr, isTrue);
        // The rejection is a FormatException from the typed reader, not the
        // Bad cast the unchecked `as int` used to raise.
        expect(listed.errorOrNull?.message, contains('FormatException'));
        expect(listed.errorOrNull?.message, contains('intervalMs'));
      });

      test(
        'an out-of-range backoffPolicy returns Err from listScheduled',
        () async {
          final subject = BackgroundSchedulerAdapter(
            platform: _OkPlatform(),
            storage: _FixedDocumentStorage(<String, Object?>{
              'registrations': <String, Object?>{
                't1': _scheduleJson(backoffPolicy: 99),
              },
              'ledger': <String, Object?>{},
            }),
          );
          final listed = await subject.listScheduled(_liveContext());
          expect(listed.isErr, isTrue);
          expect(listed.errorOrNull?.message, contains('FormatException'));
          expect(listed.errorOrNull?.message, contains('backoffPolicy'));
        },
      );
    },
  );

  group('fix #161: wrong-typed ledger fields raise FormatException, never TypeError', () {
    test('attemptCountOf throws FormatException for a string attempts', () {
      final subject = BackgroundSchedulerAdapter(
        platform: _OkPlatform(),
        storage: _FixedDocumentStorage(<String, Object?>{
          'registrations': <String, Object?>{},
          'ledger': <String, Object?>{
            't1': <String, Object?>{
              'checkpoint': null,
              'attempts': 'three',
              'parked': false,
            },
          },
        }),
      );
      expect(() => subject.attemptCountOf('t1'), throwsFormatException);
    });

    test(
      'isParkedForForeground throws FormatException for a numeric parked',
      () {
        final subject = BackgroundSchedulerAdapter(
          platform: _OkPlatform(),
          storage: _FixedDocumentStorage(<String, Object?>{
            'registrations': <String, Object?>{},
            'ledger': <String, Object?>{
              't1': <String, Object?>{
                'checkpoint': null,
                'attempts': 0,
                'parked': 1,
              },
            },
          }),
        );
        expect(
          () => subject.isParkedForForeground('t1'),
          throwsFormatException,
        );
      },
    );
  });
}
