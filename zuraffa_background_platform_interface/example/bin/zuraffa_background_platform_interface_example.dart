import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';

final class _FakePlatform implements ZfaBackgroundPlatform {
  final Set<String> scheduledIds = <String>{};
  int initialized = 0;
  int disposed = 0;

  @override
  Future<void> initialize() async => initialized++;

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) async {
    scheduledIds.add(schedule.id);
  }

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) async {
    scheduledIds.add(schedule.id);
  }

  @override
  Future<void> cancel(String id) async => scheduledIds.remove(id);

  @override
  Future<void> cancelAll() async => scheduledIds.clear();

  @override
  Future<void> dispose() async {
    disposed++;
    scheduledIds.clear();
  }
}

void _expect(bool condition, String message) {
  if (!condition) {
    throw StateError('Assertion failed: $message');
  }
}

Future<void> main() async {
  // 1. Wire enum round-trip for every ZfaBackgroundRunOutcome
  for (final outcome in ZfaBackgroundRunOutcome.values) {
    final wire = wireFromOutcome(outcome);
    final roundTripped = outcomeFromWire(wire);
    _expect(
      roundTripped == outcome,
      'outcome $outcome round-tripped to $roundTripped via $wire',
    );
  }
  _expect(
    BackgroundRunOutcomeWire.values.length ==
        ZfaBackgroundRunOutcome.values.length,
    'wire enum length matches ZfaBackgroundRunOutcome length',
  );
  // Unknown wire value check (matching index lookup contract)
  var rejectedUnknown = false;
  try {
    final _ = BackgroundRunOutcomeWire.values[99];
  } on RangeError {
    rejectedUnknown = true;
  }
  _expect(rejectedUnknown, 'unknown wire index must be rejected');

  // 2. BackgroundScheduleDesc wire map round-trip
  const desc = BackgroundScheduleDesc(
    id: 'sync-job',
    taskName: 'sync-outbox',
    interval: Duration(minutes: 15),
    initialDelay: Duration(seconds: 30),
    requiresNetwork: true,
    requiresUnmetered: false,
    requiresCharging: true,
    backoffPolicy: ZfaBackgroundBackoffPolicy.exponential,
  );
  final rebuilt = BackgroundScheduleDesc.fromMap(desc.toMap());
  _expect(rebuilt.id == desc.id, 'desc.id round-trip');
  _expect(rebuilt.taskName == desc.taskName, 'desc.taskName round-trip');
  _expect(rebuilt.interval == desc.interval, 'desc.interval round-trip');
  _expect(
    rebuilt.initialDelay == desc.initialDelay,
    'desc.initialDelay round-trip',
  );
  _expect(
    rebuilt.requiresNetwork == desc.requiresNetwork,
    'desc.requiresNetwork round-trip',
  );
  _expect(
    rebuilt.requiresUnmetered == desc.requiresUnmetered,
    'desc.requiresUnmetered round-trip',
  );
  _expect(
    rebuilt.requiresCharging == desc.requiresCharging,
    'desc.requiresCharging round-trip',
  );
  _expect(
    rebuilt.backoffPolicy == desc.backoffPolicy,
    'desc.backoffPolicy round-trip',
  );

  // 3. BackgroundSchedulerAdapter + InMemoryBackgroundStorage lifecycle
  final platform = _FakePlatform();
  await platform.initialize();
  final storage = InMemoryBackgroundStorage();
  final adapter = BackgroundSchedulerAdapter(
    platform: platform,
    storage: storage,
  );
  final ctx = ZfaContext.root();

  final schedule = ZfaBackgroundSchedule(
    id: 'job-1',
    taskName: 'sync-outbox',
    interval: const Duration(minutes: 15),
    initialDelay: const Duration(seconds: 10),
    requiresNetwork: true,
    backoffPolicy: ZfaBackgroundBackoffPolicy.linear,
  );
  final scheduled = await adapter.schedulePeriodic(schedule, ctx);
  _expect(scheduled.isOk, 'schedulePeriodic succeeded');
  _expect(platform.scheduledIds.contains('job-1'), 'platform holds job-1');

  final listed = await adapter.listScheduled(ctx);
  _expect(listed.isOk, 'listScheduled succeeded');
  _expect(listed.valueOrNull!.length == 1, 'exactly one scheduled job');
  _expect(listed.valueOrNull!.single.id == 'job-1', 'listed id matches');

  adapter.saveCheckpoint('job-1', <String, Object?>{'cursor': 7});
  adapter.recordRunOutcome(
    'job-1',
    ZfaBackgroundRunOutcome.checkpointedForForeground,
  );
  _expect(adapter.checkpointOf('job-1')?['cursor'] == 7, 'checkpoint saved');
  _expect(adapter.isParkedForForeground('job-1'), 'job parked for foreground');
  _expect(adapter.attemptCountOf('job-1') == 0, 'no retry burned on park');

  adapter.recordRunOutcome('job-1', ZfaBackgroundRunOutcome.failedRetryable);
  _expect(adapter.attemptCountOf('job-1') == 1, 'retry incremented');

  adapter.recordRunOutcome('job-1', ZfaBackgroundRunOutcome.completed);
  _expect(adapter.checkpointOf('job-1') == null, 'checkpoint cleared');
  _expect(adapter.attemptCountOf('job-1') == 0, 'attempts reset');

  final cancelled = await adapter.cancel('job-1', ctx);
  _expect(cancelled.isOk, 'cancel succeeded');
  _expect(platform.scheduledIds.isEmpty, 'platform cleared on cancel');
  final afterCancel = await adapter.listScheduled(ctx);
  _expect(afterCancel.valueOrNull!.isEmpty, 'storage cleared on cancel');

  // 4. Platform exceptions map to typed AppFailure instead of raw throws
  final failingAdapter = BackgroundSchedulerAdapter(
    platform: _FailingPlatform(),
    storage: InMemoryBackgroundStorage(),
  );
  final failedResult = await failingAdapter.schedulePeriodic(schedule, ctx);
  _expect(failedResult.isErr, 'failing platform returns typed Err');
  _expect(failedResult.errorOrNull != null, 'Err carries AppFailure');

  await platform.dispose();
  _expect(platform.disposed == 1, 'platform disposed');

  // ignore: avoid_print
  print('[PASS] REQ-09: Platform Interface & Wire Codec');
  // ignore: avoid_print
  print('ALL CHECKS PASSED');
}

final class _FailingPlatform implements ZfaBackgroundPlatform {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) async {
    throw StateError('platform failure');
  }

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) async {
    throw StateError('platform failure');
  }

  @override
  Future<void> cancel(String id) async {
    throw StateError('platform failure');
  }

  @override
  Future<void> cancelAll() async {
    throw StateError('platform failure');
  }

  @override
  Future<void> dispose() async {}
}
