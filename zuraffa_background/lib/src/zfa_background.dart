import 'package:flutter/services.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';

import 'json_file_storage.dart';
import 'method_channel_platform.dart';

/// The app-facing entry point for [zuraffa_background].
///
/// Opt-in: an app that does not schedule background work adds no manifest
/// entries by not depending on this plugin. An app that does schedules calls
/// [ZfaBackground.create] once with its app data directory and uses the
/// returned subject as the `zuraffa_core` background scheduler.
class ZfaBackground {
  ZfaBackground._();

  /// Creates the scheduler subject backed by the OS scheduler on the current
  /// platform and a durable JSON ledger under [appDataDirectory].
  ///
  /// Native wakeup outcomes are recorded into the ledger automatically, so a
  /// `checkpointedForForeground` or `requiresUserAuth` outcome preserves the
  /// checkpoint and never burns the retry budget, and `completed` releases
  /// them. The subject survives process termination: the registration
  /// registry and the ledger are re-read from disk on the next use.
  static Future<ZfaBackgroundSchedulerSubject> create({
    required String appDataDirectory,
    MethodChannel? channel,
  }) async {
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    final adapter = BackgroundSchedulerAdapter(
      platform: platform,
      storage: JsonFileBackgroundStorage(appDataDirectory),
    );
    // Route OS-reported wakeup outcomes into the adapter's checkpoint ledger.
    platform.onRunOutcome = adapter.recordRunOutcome;
    await platform.initialize();
    return adapter;
  }
}
