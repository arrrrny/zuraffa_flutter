import 'package:test/test.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';
import 'package:zuraffa_core/testing.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';

/// An in-memory [ZfaBackgroundPlatform]: records what the adapter placed and
/// answers immediately, so the conformance suite exercises the adapter's
/// validation, keying, replacement, cancellation bookkeeping and ledger
/// without any OS. The real platform packages swap in behind the same seam.
class _InMemoryBackgroundPlatform implements ZfaBackgroundPlatform {
  final Set<String> scheduled = <String>{};
  int periodicPlacements = 0;
  int oneOffPlacements = 0;
  int cancels = 0;
  int cancelAllCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) async {
    periodicPlacements++;
    scheduled.add(schedule.id);
  }

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) async {
    oneOffPlacements++;
    scheduled.add(schedule.id);
  }

  @override
  Future<void> cancel(String id) async {
    cancels++;
    scheduled.remove(id);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    scheduled.clear();
  }

  @override
  Future<void> dispose() async => scheduled.clear();
}

ZfaContext _liveContext() => ZfaContext.root();

ZfaBackgroundSchedule _schedule(
  String id, {
  String taskName = 'sync-outbox',
  Duration interval = const Duration(minutes: 15),
}) => ZfaBackgroundSchedule(
  id: id,
  taskName: taskName,
  interval: interval,
  initialDelay: const Duration(seconds: 30),
  requiresNetwork: true,
  backoffPolicy: ZfaBackgroundBackoffPolicy.exponential,
);

void main() {
  // The suite registers its cases at declaration time (it calls group/test),
  // so it runs in main, not inside a test. One shared subject: every case
  // starts by cancelAll-ing it, so the cases are independent.
  final subject = BackgroundSchedulerAdapter(
    platform: _InMemoryBackgroundPlatform(),
    storage: InMemoryBackgroundStorage(),
  );
  final harness = ZfaConformanceHarness(
    group: group,
    test: test,
    expectEqual: expect,
    fail: fail,
    addTearDown: addTearDown,
  );
  ZfaBackgroundSchedulerConformanceSuite(
    harness: harness,
    subject: subject,
  ).run();

  // Explicit regression for the corrected parked ledger (fix #180, #895):
  // a retryable failure that arrives AFTER a park must PRESERVE the park and
  // the checkpoint while burning exactly one attempt. The conformance suite
  // above carries the same contract through the core suite; this pins it at
  // the adapter boundary in this repository.
  test(
    'corrected contract (fix #180, #895): failedRetryable after a park '
    'preserves parked==true and the checkpoint, burning one attempt',
    () async {
      final storage = InMemoryBackgroundStorage();
      final subject = BackgroundSchedulerAdapter(
        platform: _InMemoryBackgroundPlatform(),
        storage: storage,
      );
      await subject.schedulePeriodic(_schedule('parked-task'), _liveContext());
      subject.saveCheckpoint('parked-task', <String, Object?>{
        'step': 'resume',
      });
      subject.recordRunOutcome(
        'parked-task',
        ZfaBackgroundRunOutcome.checkpointedForForeground,
      );
      expect(subject.isParkedForForeground('parked-task'), isTrue);
      subject.recordRunOutcome(
        'parked-task',
        ZfaBackgroundRunOutcome.failedRetryable,
      );
      expect(
        subject.isParkedForForeground('parked-task'),
        isTrue,
        reason: 'failedRetryable must preserve the park (fix #180, #895)',
      );
      expect(subject.attemptCountOf('parked-task'), 1);
      expect(subject.checkpointOf('parked-task'), <String, Object?>{
        'step': 'resume',
      });
    },
  );

  test('the adapter survives a process restart: a new adapter over the same '
      'durable document sees the registrations and the ledger', () async {
    final storage = InMemoryBackgroundStorage();
    final first = BackgroundSchedulerAdapter(
      platform: _InMemoryBackgroundPlatform(),
      storage: storage,
    );
    expect(
      (await first.schedulePeriodic(
        _schedule('persist-me'),
        _liveContext(),
      )).isOk,
      isTrue,
      reason: 'schedulePeriodic persists the descriptor so a restart sees it',
    );
    first.saveCheckpoint('persist-me', <String, Object?>{
      'step': 'before-kill',
    });
    first.recordRunOutcome(
      'persist-me',
      ZfaBackgroundRunOutcome.failedRetryable,
    );

    // "Process termination": a fresh adapter over the same durable document.
    final restarted = BackgroundSchedulerAdapter(
      platform: _InMemoryBackgroundPlatform(),
      storage: storage,
    );
    final listed = await restarted.listScheduled(_liveContext());
    expect(
      listed.isOk,
      isTrue,
      reason: 'listScheduled returns Ok after a restart',
    );
    expect(listed.valueOrNull!.single.id, 'persist-me');
    expect(listed.valueOrNull!.single.taskName, 'sync-outbox');
    expect(restarted.checkpointOf('persist-me'), <String, Object?>{
      'step': 'before-kill',
    });
    expect(restarted.attemptCountOf('persist-me'), 1);
  });

  test('a failed replacement restores the previous registration '
      '(fix: roll back to the previous descriptor, not a delete)', () async {
    final storage = InMemoryBackgroundStorage();
    final subject = BackgroundSchedulerAdapter(
      platform: _ReplacingPlatform(),
      storage: storage,
    );
    expect(
      (await subject.schedulePeriodic(_schedule('t1'), _liveContext())).isOk,
      isTrue,
      reason: 'schedulePeriodic registers t1 before the rejected replacement',
    );
    // The same id with a different taskName: the platform rejects it.
    final rejected = await subject.schedulePeriodic(
      _schedule('t1', taskName: 'other'),
      _liveContext(),
    );
    expect(rejected.isErr, true);
    // The registry still shows the ORIGINAL descriptor, and the id is kept.
    final listed = await subject.listScheduled(_liveContext());
    expect(
      listed.isOk,
      isTrue,
      reason: 'listScheduled returns Ok with the original descriptor after a rejected replacement',
    );
    expect(listed.valueOrNull!.single.id, 't1');
    expect(listed.valueOrNull!.single.taskName, 'sync-outbox');
  });

  test('platform errors are typed through the taxonomy '
      'ZfaPlatformConformanceSuite pins (adapter platform boundary)', () {
    // The adapter never lets a raw platform/channel exception cross its port:
    // the same ZfaPlatformFailureMapper ZfaPlatformConformanceSuite classifies
    // with maps every channel/missing-plugin/native shape to a typed
    // AppFailure. The mapper matches on exact runtime type name, so
    // same-named stand-ins exercise it here without a Flutter import in this
    // zuraffa_core-only package.
    const mapper = ZfaPlatformFailureMapper();
    final channelError = mapper.map<Object?>(PlatformException('boom'));
    expect(channelError.isErr, true);
    expect(channelError.errorOrNull?.code, zfaPlatformChannelErrorCode);

    final missingPlugin = mapper.map<Object?>(MissingPluginException());
    expect(missingPlugin.errorOrNull?.code, zfaPlatformMissingPluginCode);

    final native = mapper.map<Object?>('a raw native trap');
    expect(native.errorOrNull?.code, zfaPlatformNativeErrorCode);
  });
}

/// An in-memory platform that rejects re-registering an existing id, to pin
/// the adapter's rollback: a failed replacement must restore the previous
/// descriptor rather than drop the id (review thread on
/// background_scheduler_adapter.dart:184).
class _ReplacingPlatform implements ZfaBackgroundPlatform {
  final Set<String> scheduled = <String>{};

  @override
  Future<void> initialize() async {}

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) async {
    if (scheduled.contains(schedule.id)) {
      throw StateError('rejected replacement for ${schedule.id}');
    }
    scheduled.add(schedule.id);
  }

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) async {
    if (scheduled.contains(schedule.id)) {
      throw StateError('rejected replacement for ${schedule.id}');
    }
    scheduled.add(schedule.id);
  }

  @override
  Future<void> cancel(String id) async => scheduled.remove(id);

  @override
  Future<void> cancelAll() async => scheduled.clear();

  @override
  Future<void> dispose() async => scheduled.clear();
}

/// The taxonomy keys on the exact runtime type name (`PlatformException`,
/// `MissingPluginException`), so these same-named stand-ins exercise the real
/// mapping without importing Flutter into a package whose lib/ must stay
/// zuraffa_core-only.
class PlatformException implements Exception {
  PlatformException(this.message);
  final String message;
  @override
  String toString() => 'PlatformException($message)';
}

class MissingPluginException implements Exception {
  @override
  String toString() => 'MissingPluginException';
}
