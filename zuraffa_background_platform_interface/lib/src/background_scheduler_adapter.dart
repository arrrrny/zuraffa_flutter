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
  late final ZfaBackgroundPlatform _platform;
  late final BackgroundStorage _storage;

  BackgroundSchedulerAdapter({
    required ZfaBackgroundPlatform platform,
    required BackgroundStorage storage,
  }) {
    _platform = platform;
    _storage = storage;
  }

  // ------------------------------------------------------------------------
  // Durable document: { 'registrations': {id: scheduleJson}, 'ledger': {id: {...}} }
  // ------------------------------------------------------------------------

  Map<String, Object?> _load() => _copyMap(_storage.read());

  /// Reads the durable document, or null when the read failed (unreadable or
  /// corrupt). A mutation must never write over a document it could not read:
  /// the write would erase the existing registrations/checkpoint. An absent
  /// document reads as an empty map (not null) and stays mutable.
  Map<String, Object?>? _loadOrNull() {
    final document = _storage.readOrNull();
    return document == null ? null : _copyMap(document);
  }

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

  /// Structural equality for JSON-ish values: order-independent over `Map` and
  /// `List`, so a registration read back from disk with identical content in a
  /// different key order still compares equal (fix #161 — the rollback guard
  /// must not skip a rollback over an encoder's key order).
  static bool _sameJson(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key) || !_sameJson(a[key], b[key])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_sameJson(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  Map<String, Object?> _registrations(Map<String, Object?> document) =>
      _copyIdMap(document, 'registrations');

  Map<String, Object?> _ledger(Map<String, Object?> document) =>
      _copyIdMap(document, 'ledger');

  /// Reads the durable `[key]` sub-map, deep-copying it. A present-but-wrongly
  /// typed document (valid JSON, wrong shape — e.g.
  /// `{"registrations":{"t1":7}}`) throws [FormatException] here so the port's
  /// typed handlers turn it into an [Err] instead of letting a Dart `Error`
  /// escape (coderabbit review on #140).
  Map<String, Object?> _copyIdMap(Map<String, Object?> document, String key) {
    final raw = document[key];
    if (raw == null) return <String, Object?>{};
    if (raw is! Map<String, Object?>) {
      throw FormatException('"$key" must be a map, got ${raw.runtimeType}');
    }
    return <String, Object?>{
      for (final entry in raw.entries)
        entry.key: _copyMap(
          _requireMapEntry(entry.value, '$key[${entry.key}]'),
        ),
    };
  }

  Map<String, Object?> _requireMapEntry(Object? value, String where) {
    if (value is! Map<String, Object?>) {
      throw FormatException('"$where" must be a map, got ${value.runtimeType}');
    }
    return value;
  }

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

  static ZfaBackgroundSchedule _scheduleFromJson(Map<String, Object?> json) {
    final backoffIndex = _requireInt(json, 'backoffPolicy');
    if (backoffIndex < 0 ||
        backoffIndex >= ZfaBackgroundBackoffPolicy.values.length) {
      throw FormatException(
        'field "backoffPolicy" must be an index in '
        '0..${ZfaBackgroundBackoffPolicy.values.length - 1}, '
        'got $backoffIndex',
      );
    }
    return ZfaBackgroundSchedule(
      id: _requireString(json, 'id'),
      taskName: _requireString(json, 'taskName'),
      interval: Duration(milliseconds: _requireInt(json, 'intervalMs')),
      initialDelay: Duration(milliseconds: _requireInt(json, 'initialDelayMs')),
      requiresNetwork: _requireBool(json, 'requiresNetwork'),
      requiresUnmetered: _requireBool(json, 'requiresUnmetered'),
      requiresCharging: _requireBool(json, 'requiresCharging'),
      backoffPolicy: ZfaBackgroundBackoffPolicy.values[backoffIndex],
    );
  }

  static String _requireString(Map<String, Object?> json, String key) {
    final raw = json[key];
    if (raw is! String) {
      throw FormatException(
        'field "$key" must be a String, '
        'got ${raw?.runtimeType.toString() ?? 'null'}',
      );
    }
    return raw;
  }

  static int _requireInt(Map<String, Object?> json, String key) {
    final raw = json[key];
    if (raw is! int) {
      throw FormatException(
        'field "$key" must be an int, '
        'got ${raw?.runtimeType.toString() ?? 'null'}',
      );
    }
    return raw;
  }

  static bool _requireBool(Map<String, Object?> json, String key) {
    final raw = json[key];
    if (raw is! bool) {
      throw FormatException(
        'field "$key" must be a bool, '
        'got ${raw?.runtimeType.toString() ?? 'null'}',
      );
    }
    return raw;
  }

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
      final loaded = _loadOrNull();
      if (loaded == null) {
        // The read failed (unreadable/corrupt document): writing here would
        // erase the existing registrations/checkpoint. Fail closed instead.
        return Err<void, AppFailure>(
          AppFailure.unexpected(
            message:
                'background storage unreadable; refusing to overwrite '
                'the existing document',
          ),
        );
      }
      document = loaded;
      registrations = _registrations(document);
      // Keep the previous descriptor so a failed replacement restores it
      // instead of dropping the id (fix: restore the previous registration).
      // `_copyIdMap` guarantees every registration value is a map, so this is
      // the same result as the removed cast, without asserting on it.
      final previousRaw = registrations[schedule.id];
      previous = previousRaw is Map<String, Object?> ? previousRaw : null;
      // Atomic replace: an existing id is overwritten, never duplicated.
      registrations[schedule.id] = _scheduleToJson(schedule);
      document['registrations'] = registrations;
      _save(document);
    } on Object catch (error) {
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
    } on Object catch (error) {
      // Roll back from a FRESH document (never the pre-await snapshot, which
      // could erase a checkpoint saved while placement was pending) and change
      // only the failed operation's registration: restore the previous
      // descriptor when the id existed, remove it only when this call created
      // it, and skip the rollback when the id now holds a newer registration.
      try {
        final fresh = _loadOrNull();
        if (fresh == null) {
          // Cannot restore safely over a failed read; skipping the rollback
          // keeps the existing document intact. The placement error is still
          // reported below.
        } else {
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
        }
      } on Object {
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
    } on Object catch (error) {
      return Err<void, AppFailure>(
        AppFailure.unexpected(
          message: 'background cancellation failed: $error',
        ),
      );
    }
    try {
      final document = _loadOrNull();
      if (document == null) {
        // The read failed: writing here would erase the document. Fail closed.
        return Err<void, AppFailure>(
          AppFailure.unexpected(
            message:
                'background storage unreadable; refusing to overwrite '
                'the existing document',
          ),
        );
      }
      final registrations = _registrations(document);
      registrations.remove(taskId);
      document['registrations'] = registrations;
      final ledger = _ledger(document);
      ledger.remove(taskId);
      document['ledger'] = ledger;
      _save(document);
    } on Object catch (_) {
      // The OS wakeup is gone; the registry must not keep listing the id.
      // Retry the durable removal once so a transient storage failure does not
      // surface Err while the durable registration still shows the id
      // (coderabbit review on #140: e3d565c4). Cancel stays idempotent —
      // cancelling an unknown id is clean — so a persistent failure keeps the
      // Err contract and self-heals on the caller's retry.
      try {
        final retryDocument = _loadOrNull();
        if (retryDocument == null) {
          // The retry read failed: do not rewrite the document over it.
          return Err<void, AppFailure>(
            AppFailure.unexpected(
              message:
                  'background storage unreadable; refusing to overwrite '
                  'the existing document',
            ),
          );
        }
        final retryRegistrations = _registrations(retryDocument);
        retryRegistrations.remove(taskId);
        retryDocument['registrations'] = retryRegistrations;
        final retryLedger = _ledger(retryDocument);
        retryLedger.remove(taskId);
        retryDocument['ledger'] = retryLedger;
        _save(retryDocument);
      } on Object catch (retryError) {
        return Err<void, AppFailure>(
          AppFailure.unexpected(
            message: 'background storage failed: $retryError',
          ),
        );
      }
    }
    return const Ok<void, AppFailure>(null);
  }

  @override
  Future<Result<void, AppFailure>> cancelAll(ZfaContext context) async {
    final abort = context.abortFailure;
    if (abort != null) return Err<void, AppFailure>(abort);
    try {
      await _platform.cancelAll();
    } on Object catch (error) {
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
    } on Object catch (error) {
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
    try {
      final document = _load();
      final registrations = _registrations(document);
      final schedules =
          registrations.values
              .map(
                (json) => _scheduleFromJson(
                  _requireMapEntry(json, 'registrations entry'),
                ),
              )
              .toList()
            ..sort((left, right) => left.id.compareTo(right.id));
      return Ok<List<ZfaBackgroundSchedule>, AppFailure>(
        List<ZfaBackgroundSchedule>.unmodifiable(schedules),
      );
    } on Object catch (error) {
      // A storage failure or a malformed document is an Err on the port, never
      // a raw exception (fix: contain the storage path and its parse).
      return Err<List<ZfaBackgroundSchedule>, AppFailure>(
        AppFailure.unexpected(message: 'background storage failed: $error'),
      );
    }
  }

  // -- the checkpoint ledger --------------------------------------------------

  @override
  void saveCheckpoint(String taskId, Map<String, Object?> payload) {
    final loaded = _loadOrNull();
    if (loaded == null) {
      // The read failed: writing would erase the existing document. Skip the
      // checkpoint write (fail closed) rather than replace the whole document.
      return;
    }
    final document = loaded;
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
    final loaded = _loadOrNull();
    if (loaded == null) {
      // The read failed: writing would erase the existing document. Fail
      // closed instead of returning success — the channel surfaces the throw
      // as a failed reply so native code retries the outcome instead of
      // acking it (CodeRabbit, PR #231). The no-write guard is unchanged.
      throw StateError(
        'background storage unreadable; refusing to record run outcome',
      );
    }
    final document = loaded;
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
    } else if (!outcome.preservesCheckpoint) {
      // completed: release the park (the checkpoint and attempts were cleared
      // above). Only `completed` releases the park — a non-completing,
      // non-parking outcome (e.g. failedRetryable) must not silently unpark a
      // task that is already parked for the foreground.
      entry['parked'] = false;
    }
    // else: the outcome neither parks nor completes (e.g. failedRetryable);
    // a parked task stays parked.
    ledger[taskId] = entry;
    document['ledger'] = ledger;
    _save(document);
  }

  static Object? _ledgerCheckpoint(Map<String, Object?> ledger, String taskId) {
    final entry = ledger[taskId];
    if (entry is! Map<String, Object?>) return null;
    return entry['checkpoint'];
  }

  static int _attemptsOf(Map<String, Object?> ledger, String taskId) {
    final entry = ledger[taskId];
    if (entry is! Map<String, Object?>) return 0;
    final raw = entry['attempts'];
    if (raw == null) return 0;
    if (raw is int) return raw;
    throw FormatException(
      'field "attempts" must be an int, got ${raw.runtimeType}',
    );
  }

  static bool _parkedOf(Map<String, Object?> ledger, String taskId) {
    final entry = ledger[taskId];
    if (entry is! Map<String, Object?>) return false;
    final raw = entry['parked'];
    if (raw == null) return false;
    if (raw is bool) return raw;
    throw FormatException(
      'field "parked" must be a bool, got ${raw.runtimeType}',
    );
  }
}
