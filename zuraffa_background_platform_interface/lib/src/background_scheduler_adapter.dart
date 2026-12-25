// ignore_for_file: prefer_initializing_formals — the public constructor
// parameter names (platform/storage) differ from the private fields so the
// conformance suite and embedders construct the adapter with readable names.

import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';

import 'background_storage.dart';
import 'zfa_background_platform.dart';

/// The pure-Dart implementation of [ZfaBackgroundSchedulerSubject] —
/// the scheduling port plus the checkpoint ledger — over an OS
/// [ZfaBackgroundPlatform] and a durable [BackgroundStorage].
///
/// It holds the same semantics as the kernel's `InMemoryBackgroundScheduler`
/// (the reference every OS adapter is held to), with two additions the
/// in-memory model cannot express:
///
/// - the authoritative registration registry and the checkpoint/retry ledger
///   live in [BackgroundStorage] and are read before every operation and
///   written back after every mutation, so a process termination loses
///   nothing the OS did not lose;
/// - the actual OS placement and cancellation is delegated to
///   [ZfaBackgroundPlatform], which a platform package implements over
///   WorkManager / BGTaskScheduler / NSBackgroundActivityScheduler.
///
/// Validation, id-keying, replacement, cancellation bookkeeping and the
/// checkpoint-preserving outcome semantics are identical to the kernel's
/// reference, so `ZfaBackgroundSchedulerConformanceSuite` passes against this
/// adapter with any conforming platform + storage pair.
class BackgroundSchedulerAdapter implements ZfaBackgroundSchedulerSubject {
  BackgroundSchedulerAdapter({
    required ZfaBackgroundPlatform platform,
    required BackgroundStorage storage,
  }) : _platform = platform,
       _storage = storage;

  final ZfaBackgroundPlatform _platform;
  final BackgroundStorage _storage;

  // ------------------------------------------------------------------------
  // Durable document: { 'registrations': {id: scheduleJson}, 'ledger': {id: {...}} }
  // ------------------------------------------------------------------------

  Map<String, Object?> _load() => _copyMap(_storage.read());

  void _save(Map<String, Object?> document) =>
      _storage.write(_copyMap(document));

  static Map<String, Object?> _copyMap(Map<String, Object?> source) =>
      <String, Object?>{
        for (final entry in source.entries) entry.key: _copyValue(entry.value),
      };

  static Object? _copyValue(Object? value) {
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries)
          entry.key.toString(): _copyValue(entry.value),
      };
    }
    if (value is List)
      return <Object?>[for (final item in value) _copyValue(item)];
    return value;
  }

  Map<String, Object?> _registrations(Map<String, Object?> document) =>
      (document['registrations'] as Map<String, Object?>? ??
              <String, Object?>{})
          .map(
            (key, value) =>
                MapEntry(key, _copyMap(value as Map<String, Object?>)),
          );

  Map<String, Object?> _ledger(Map<String, Object?> document) =>
      (document['ledger'] as Map<String, Object?>? ?? <String, Object?>{}).map(
        (key, value) => MapEntry(key, _copyMap(value as Map<String, Object?>)),
      );

  // -- schedule (de)serialization -------------------------------------------

  static Map<String, Object?> _scheduleToJson(ZfaBackgroundSchedule schedule) =>
      <String, Object?>{
        'id': schedule.id,
        'taskName': schedule.taskName,
        'intervalMs': schedule.interval.inMilliseconds,
        'initialDelayMs': schedule.initialDelay.inMilliseconds,
        'requiresNetwork': schedule.requiresNetwork,
        'requiresUnmetered': schedule.requiresUnmetered,
        'requiresCharging': schedule.requiresCharging,
        'backoffPolicy': schedule.backoffPolicy.index,
      };

  static ZfaBackgroundSchedule _scheduleFromJson(Map<String, Object?> json) =>
      ZfaBackgroundSchedule(
        id: json['id']! as String,
        taskName: json['taskName']! as String,
        interval: Duration(milliseconds: json['intervalMs']! as int),
        initialDelay: Duration(milliseconds: json['initialDelayMs']! as int),
        requiresNetwork: json['requiresNetwork']! as bool,
        requiresUnmetered: json['requiresUnmetered']! as bool,
        requiresCharging: json['requiresCharging']! as bool,
        backoffPolicy:
            ZfaBackgroundBackoffPolicy.values[json['backoffPolicy']! as int],
      );

  BackgroundScheduleDesc _desc(ZfaBackgroundSchedule schedule) =>
      BackgroundScheduleDesc(
        id: schedule.id,
        taskName: schedule.taskName,
        interval: schedule.interval,
        initialDelay: schedule.initialDelay,
        requiresNetwork: schedule.requiresNetwork,
        requiresUnmetered: schedule.requiresUnmetered,
        requiresCharging: schedule.requiresCharging,
        backoffPolicy: schedule.backoffPolicy,
      );

  // -- the port --------------------------------------------------------------

  @override
  Future<Result<void, AppFailure>> schedulePeriodic(
    ZfaBackgroundSchedule schedule,
    ZfaContext context,
  ) async {
    final abort = context.abortFailure;
    if (abort != null) return Err<void, AppFailure>(abort);
    if (schedule.interval <= Duration.zero) {
      return Err<void, AppFailure>(
        AppFailure.policyDenied(
          message:
              'a periodic ZfaBackgroundSchedule needs a positive interval '
              '(received ${schedule.interval})',
        ),
      );
    }
    return _register(schedule, isPeriodic: true);
  }

  @override
  Future<Result<void, AppFailure>> scheduleOneOff(
    ZfaBackgroundSchedule schedule,
    ZfaContext context,
  ) async {
    final abort = context.abortFailure;
    if (abort != null) return Err<void, AppFailure>(abort);
    // scheduleOneOff ignores the interval; only id/taskName are validated.
    return _register(schedule, isPeriodic: false);
  }

  Future<Result<void, AppFailure>> _register(
    ZfaBackgroundSchedule schedule, {
    required bool isPeriodic,
  }) async {
    if (schedule.id.isEmpty) {
      return Err<void, AppFailure>(
        AppFailure.policyDenied(
          message: 'a ZfaBackgroundSchedule needs a non-empty id',
        ),
      );
    }
    if (schedule.taskName.isEmpty) {
      return Err<void, AppFailure>(
        AppFailure.policyDenied(
          message: 'a ZfaBackgroundSchedule needs a non-empty taskName',
        ),
      );
    }
    final document = _load();
    final registrations = _registrations(document);
    // Atomic replace: an existing id is overwritten, never duplicated.
    registrations[schedule.id] = _scheduleToJson(schedule);
    document['registrations'] = registrations;
    _save(document);
    try {
      if (isPeriodic) {
        await _platform.registerPeriodic(_desc(schedule));
      } else {
        await _platform.registerOneOff(_desc(schedule));
      }
    } catch (error) {
      // Roll back the durable registration so the registry never claims a
      // wakeup the OS does not hold.
      registrations.remove(schedule.id);
      document['registrations'] = registrations;
      _save(document);
      return Err<void, AppFailure>(
        AppFailure.unexpected(message: 'background scheduling failed: $error'),
      );
    }
    return const Ok<void, AppFailure>(null);
  }

  @override
  Future<Result<void, AppFailure>> cancel(
    String taskId,
    ZfaContext context,
  ) async {
    final abort = context.abortFailure;
    if (abort != null) return Err<void, AppFailure>(abort);
    try {
      await _platform.cancel(taskId);
    } catch (error) {
      return Err<void, AppFailure>(
        AppFailure.unexpected(
          message: 'background cancellation failed: $error',
        ),
      );
    }
    final document = _load();
    final registrations = _registrations(document);
    registrations.remove(taskId);
    document['registrations'] = registrations;
    final ledger = _ledger(document);
    ledger.remove(taskId);
    document['ledger'] = ledger;
    _save(document);
    return const Ok<void, AppFailure>(null);
  }

  @override
  Future<Result<void, AppFailure>> cancelAll(ZfaContext context) async {
    final abort = context.abortFailure;
    if (abort != null) return Err<void, AppFailure>(abort);
    try {
      await _platform.cancelAll();
    } catch (error) {
      return Err<void, AppFailure>(
        AppFailure.unexpected(
          message: 'background cancellation failed: $error',
        ),
      );
    }
    _save(<String, Object?>{
      'registrations': <String, Object?>{},
      'ledger': <String, Object?>{},
    });
    return const Ok<void, AppFailure>(null);
  }

  @override
  Future<Result<List<ZfaBackgroundSchedule>, AppFailure>> listScheduled(
    ZfaContext context,
  ) async {
    final abort = context.abortFailure;
    if (abort != null) {
      return Err<List<ZfaBackgroundSchedule>, AppFailure>(abort);
    }
    final registrations = _registrations(_load());
    final schedules =
        registrations.values
            .map((json) => _scheduleFromJson(json as Map<String, Object?>))
            .toList()
          ..sort((left, right) => left.id.compareTo(right.id));
    return Ok<List<ZfaBackgroundSchedule>, AppFailure>(
      List<ZfaBackgroundSchedule>.unmodifiable(schedules),
    );
  }

  // -- the checkpoint ledger --------------------------------------------------

  @override
  void saveCheckpoint(String taskId, Map<String, Object?> payload) {
    final document = _load();
    final ledger = _ledger(document);
    // Deep snapshot: nested maps/lists are copied so a caller mutating the
    // payload afterwards cannot change what the ledger holds.
    ledger[taskId] = <String, Object?>{
      'checkpoint': _copyValue(payload),
      'attempts': _attemptsOf(ledger, taskId),
      'parked': _parkedOf(ledger, taskId),
    };
    document['ledger'] = ledger;
    _save(document);
  }

  @override
  Map<String, Object?>? checkpointOf(String taskId) {
    final entry = _ledger(_load())[taskId];
    final checkpoint = entry is Map<String, Object?>
        ? entry['checkpoint']
        : null;
    return checkpoint is Map<String, Object?>
        ? Map<String, Object?>.unmodifiable(_copyMap(checkpoint))
        : null;
  }

  @override
  int attemptCountOf(String taskId) => _attemptsOf(_ledger(_load()), taskId);

  @override
  bool isParkedForForeground(String taskId) =>
      _parkedOf(_ledger(_load()), taskId);

  @override
  void recordRunOutcome(String taskId, ZfaBackgroundRunOutcome outcome) {
    final document = _load();
    final ledger = _ledger(document);
    final entry = <String, Object?>{
      'checkpoint': _ledgerCheckpoint(ledger, taskId),
      'attempts': _attemptsOf(ledger, taskId),
      'parked': _parkedOf(ledger, taskId),
    };
    if (!outcome.preservesCheckpoint) {
      // completed: release the checkpoint, the attempts and the park.
      entry['checkpoint'] = null;
      entry['attempts'] = 0;
      entry['parked'] = false;
    } else if (outcome.consumesRetryBudget) {
      entry['attempts'] = _attemptsOf(ledger, taskId) + 1;
    }
    if (outcome.parksForForeground) {
      entry['parked'] = true;
    } else {
      entry['parked'] = false;
    }
    ledger[taskId] = entry;
    document['ledger'] = ledger;
    _save(document);
  }

  static Object? _ledgerCheckpoint(
    Map<String, Object?> ledger,
    String taskId,
  ) => ledger[taskId] is Map<String, Object?>
      ? (ledger[taskId] as Map<String, Object?>)['checkpoint']
      : null;

  static int _attemptsOf(Map<String, Object?> ledger, String taskId) {
    final entry = ledger[taskId];
    if (entry is! Map<String, Object?>) return 0;
    return (entry['attempts'] as int?) ?? 0;
  }

  static bool _parkedOf(Map<String, Object?> ledger, String taskId) {
    final entry = ledger[taskId];
    if (entry is! Map<String, Object?>) return false;
    return (entry['parked'] as bool?) ?? false;
  }
}
