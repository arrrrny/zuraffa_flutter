// ignore_for_file: prefer_initializing_formals — the public constructor
// parameter names (platform/storage) differ from the private fields so the
// conformance suite and embedders construct the adapter with readable names.

import 'dart:convert';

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
    if (value is List) {
      return <Object?>[for (final item in value) _copyValue(item)];
    }
    return value;
  }

  /// Deep equality for JSON-ish maps (`Map` `==` is identity).
  static bool _sameJson(Object? a, Object? b) =>
      const JsonEncoder().convert(a) == const JsonEncoder().convert(b);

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
    final Map<String, Object?> document;
    final Map<String, Object?> registrations;
    final Map<String, Object?>? previous;
    try {
      document = _load();
      registrations = _registrations(document);
      // Keep the previous descriptor so a failed replacement restores it
      // instead of dropping the id (fix: restore the previous registration).
      previous = registrations[schedule.id] as Map<String, Object?>?;
      // Atomic replace: an existing id is overwritten, never duplicated.
      registrations[schedule.id] = _scheduleToJson(schedule);
      document['registrations'] = registrations;
      _save(document);
    } catch (error) {
      // A storage failure is an Err on the port, not a raw exception.
      return Err<void, AppFailure>(
        AppFailure.unexpected(message: 'background storage failed: $error'),
      );
    }
    try {
      if (isPeriodic) {
        await _platform.registerPeriodic(_desc(schedule));
      } else {
        await _platform.registerOneOff(_desc(schedule));
      }
    } catch (error) {
      // Roll back from a FRESH document (never the pre-await snapshot, which
      // could erase a checkpoint saved while placement was pending) and change
      // only the failed operation's registration: restore the previous
      // descriptor when the id existed, remove it only when this call created
      // it, and skip the rollback when the id now holds a newer registration.
      try {
        final fresh = _load();
        final freshRegistrations = _registrations(fresh);
        if (_sameJson(
          freshRegistrations[schedule.id],
          _scheduleToJson(schedule),
        )) {
          if (previous != null) {
            freshRegistrations[schedule.id] = previous;
          } else {
            freshRegistrations.remove(schedule.id);
          }
          fresh['registrations'] = freshRegistrations;
          _save(fresh);
        }
      } catch (_) {
        // Placement already failed; a failed rollback must not mask it.
      }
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
    try {
      final document = _load();
      final registrations = _registrations(document);
      registrations.remove(taskId);
      document['registrations'] = registrations;
      final ledger = _ledger(document);
      ledger.remove(taskId);
      document['ledger'] = ledger;
      _save(document);
    } catch (error) {
      // The OS wakeup is gone; the registry must not keep listing the id, and
      // the caller gets an Err instead of a raw storage exception (fix: map
      // storage failures to the port's error channel).
      return Err<void, AppFailure>(
        AppFailure.unexpected(message: 'background storage failed: $error'),
      );
    }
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
    try {
      _save(<String, Object?>{
        'registrations': <String, Object?>{},
        'ledger': <String, Object?>{},
      });
    } catch (error) {
      return Err<void, AppFailure>(
        AppFailure.unexpected(message: 'background storage failed: $error'),
      );
    }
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
    final Map<String, Object?> document;
    try {
      document = _load();
    } catch (error) {
      return Err<List<ZfaBackgroundSchedule>, AppFailure>(
        AppFailure.unexpected(message: 'background storage failed: $error'),
      );
    }
    final registrations = _registrations(document);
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
