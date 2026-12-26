/// zuraffa_background — the app-facing entry point for OS background wakeups.
///
/// Apps opt in by depending on this plugin and calling [ZfaBackground.create]
/// with their app data directory; the returned subject is a
/// [ZfaBackgroundSchedulerSubject] (the `zuraffa_core` scheduling port plus
/// the checkpoint ledger) backed by the platform's OS scheduler (WorkManager /
/// BGTaskScheduler / NSBackgroundActivityScheduler) and a durable JSON
/// ledger under that directory. Native wakeup outcomes are recorded into the
/// ledger automatically, so `checkpointedForForeground` / `requiresUserAuth`
/// preserve the checkpoint and never burn the retry budget.
library;

export 'package:zuraffa_core/durable.dart'
    show
        ZfaBackgroundSchedule,
        ZfaBackgroundSchedulerSubject,
        ZfaBackgroundRunOutcome;

export 'src/zfa_background.dart';
export 'src/json_file_storage.dart';
export 'src/method_channel_platform.dart';
export 'src/zfa_background_module.dart';
