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
  void write(Map<String, Object?> document) => throw Error();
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
        );
        final cancelled = await subject.cancel('t1', _liveContext());
        // The OS cancel landed; the retry must land the durable removal so no
        // spurious Err and no stale id in listScheduled (e3d565c4).
        expect(cancelled.isOk, isTrue);
        final listed = await subject.listScheduled(_liveContext());
        expect(listed.isOk, isTrue);
        expect(listed.valueOrNull, isEmpty);
      },
    );
  });
}
