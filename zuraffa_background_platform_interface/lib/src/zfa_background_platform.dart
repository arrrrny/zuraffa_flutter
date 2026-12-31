import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';

/// The OS-tier seam the [BackgroundSchedulerAdapter] drives.
///
/// One implementation per platform: Android `WorkManager`
/// (`zuraffa_background_android`), iOS `BGTaskScheduler` and macOS
/// `NSBackgroundActivityScheduler` (`zuraffa_background_darwin`), or a Dart
/// in-memory handler for tests. The interface is pure Dart — the platform
/// packages implement it over their native APIs and a method channel.
///
/// The adapter owns the authoritative registration registry and the checkpoint
/// ledger (durable through [BackgroundStorage]); this seam only places and
/// removes the OS-side wakeups. A schedule is keyed by [BackgroundScheduleDesc.id]
/// — the `ZfaBackgroundSchedule.id` — never by task name.
abstract interface class ZfaBackgroundPlatform implements ZfaPlatformPort {
  /// Releases the platform seam: cancels the method-channel handler and any
  /// OS registration. Idempotent and safe after a partial setup, per the
  /// [ZfaPlatformPort] lifecycle contract.
  @override
  Future<void> dispose();

  /// Prepares the platform (resolves the OS scheduler singleton, ensures the
  /// headless callback entrypoint is registered). Idempotent.
  Future<void> initialize();

  /// Places a periodic wakeup, replacing an existing registration with the same
  /// id. The caller has already validated the schedule (positive interval,
  /// non-empty id/taskName).
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule);

  /// Places a one-off wakeup, replacing an existing registration with the same
  /// id. The caller has already validated the schedule (non-empty id/taskName);
  /// the interval is ignored by the OS placement.
  Future<void> registerOneOff(BackgroundScheduleDesc schedule);

  /// Cancels the OS registration [id] first; the adapter then removes the
  /// durable bookkeeping (registration and ledger) for it. Unknown ids succeed
  /// (idempotent). The OS cancel happens before the durable removal — not the
  /// reverse, and not something the caller does ahead of time.
  Future<void> cancel(String id);

  /// Cancels every OS registration first; the adapter then clears the durable
  /// bookkeeping (registrations and ledger). The OS cancel-all happens before
  /// the durable clearing.
  Future<void> cancelAll();
}

/// The OS-facing description of one [ZfaBackgroundSchedule], with the interval
/// carried in milliseconds (the wire/native form) and the backoff policy as an
/// index. Built by [BackgroundSchedulerAdapter] from a
/// [ZfaBackgroundSchedule] and rebuilt back by [BackgroundSchedulerAdapter].
class BackgroundScheduleDesc {
  const BackgroundScheduleDesc({
    required this.id,
    required this.taskName,
    required this.interval,
    required this.initialDelay,
    required this.requiresNetwork,
    required this.requiresUnmetered,
    required this.requiresCharging,
    required this.backoffPolicy,
  });

  /// Stable identity of the registration: the `ZfaBackgroundSchedule.id`.
  final String id;

  /// The task the wakeup runs.
  final String taskName;

  /// Periodic cadence (ignored for a one-off placement).
  final Duration interval;

  /// Delay before the first wakeup.
  final Duration initialDelay;

  /// Whether the wakeup needs network connectivity.
  final bool requiresNetwork;

  /// Whether the wakeup needs an unmetered connection.
  final bool requiresUnmetered;

  /// Whether the wakeup needs the device to be charging.
  final bool requiresCharging;

  /// The retry curve the OS applies after a retryable failure.
  final ZfaBackgroundBackoffPolicy backoffPolicy;

  /// The wire form: milliseconds for the two durations, the enum index for the
  /// policy.
  Map<String, Object?> toMap() => <String, Object?>{
    'id': id,
    'taskName': taskName,
    'intervalMs': interval.inMilliseconds,
    'initialDelayMs': initialDelay.inMilliseconds,
    'requiresNetwork': requiresNetwork,
    'requiresUnmetered': requiresUnmetered,
    'requiresCharging': requiresCharging,
    'backoffPolicy': backoffPolicy.index,
  };

  static BackgroundScheduleDesc fromMap(Map<String, Object?> map) =>
      BackgroundScheduleDesc(
        id: map['id']! as String,
        taskName: map['taskName']! as String,
        interval: Duration(milliseconds: map['intervalMs']! as int),
        initialDelay: Duration(milliseconds: map['initialDelayMs']! as int),
        requiresNetwork: map['requiresNetwork']! as bool,
        requiresUnmetered: map['requiresUnmetered']! as bool,
        requiresCharging: map['requiresCharging']! as bool,
        backoffPolicy:
            ZfaBackgroundBackoffPolicy.values[map['backoffPolicy']! as int],
      );
}

/// What one OS wakeup reported back, for the adapter's checkpoint ledger.
enum BackgroundRunOutcomeWire {
  /// Finished inside the OS background budget.
  completed,

  /// The run met work needing a foreground surface; parked, no retry burned.
  checkpointedForForeground,

  /// The session expired; parked for re-authentication, no retry burned.
  requiresUserAuth,

  /// A transient failure eligible for backoff; one attempt burned.
  failedRetryable,
}

BackgroundRunOutcomeWire wireFromOutcome(ZfaBackgroundRunOutcome outcome) =>
    switch (outcome) {
      ZfaBackgroundRunOutcome.completed => BackgroundRunOutcomeWire.completed,
      ZfaBackgroundRunOutcome.checkpointedForForeground =>
        BackgroundRunOutcomeWire.checkpointedForForeground,
      ZfaBackgroundRunOutcome.requiresUserAuth =>
        BackgroundRunOutcomeWire.requiresUserAuth,
      ZfaBackgroundRunOutcome.failedRetryable =>
        BackgroundRunOutcomeWire.failedRetryable,
    };

ZfaBackgroundRunOutcome outcomeFromWire(BackgroundRunOutcomeWire wire) =>
    switch (wire) {
      BackgroundRunOutcomeWire.completed => ZfaBackgroundRunOutcome.completed,
      BackgroundRunOutcomeWire.checkpointedForForeground =>
        ZfaBackgroundRunOutcome.checkpointedForForeground,
      BackgroundRunOutcomeWire.requiresUserAuth =>
        ZfaBackgroundRunOutcome.requiresUserAuth,
      BackgroundRunOutcomeWire.failedRetryable =>
        ZfaBackgroundRunOutcome.failedRetryable,
    };
