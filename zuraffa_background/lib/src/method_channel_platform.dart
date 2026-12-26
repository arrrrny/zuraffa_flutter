import 'dart:async';

import 'package:flutter/services.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';

/// The [ZfaBackgroundPlatform] implementation over a Flutter method channel.
///
/// The native implementations (`zuraffa_background_android`,
/// `zuraffa_background_darwin`) register a handler on the same channel and
/// report finished wakeups back to [onRunOutcome], which the app-facing factory
/// wires to the adapter's checkpoint ledger.
class MethodChannelZfaBackgroundPlatform implements ZfaBackgroundPlatform {
  MethodChannelZfaBackgroundPlatform({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  /// The method channel every implementation shares.
  static const String channelName = _channelName;
  static const String _channelName = 'zuraffa_background';

  final MethodChannel _channel;

  /// Invoked when the OS reports a finished wakeup, so the ledger can record
  /// the outcome. Null when the embedder drives outcomes itself.
  void Function(String taskId, ZfaBackgroundRunOutcome outcome)? onRunOutcome;

  /// Runs the app's background work for a wakeup and answers the outcome wire
  /// index. Set by the app through [ZfaBackground.create]'s onRunWork; null
  /// means the plugin is used for scheduling only, and a wakeup then parks for
  /// the foreground tier without invoking application work (fix: the work hook
  /// is reachable from Dart instead of a native closure nothing sets).
  /// Returns `BackgroundRunOutcomeWire.checkpointedForForeground.index` when no
  /// handler is installed.
  FutureOr<int> Function(String taskId, String taskName)? onRunWork;

  @override
  Future<void> initialize() async {
    // Register the incoming-outcome handler. The native side is attached by
    // the plugin before Dart runs, so no handshake call is needed here.
    _channel.setMethodCallHandler(_handleCall);
  }

  /// Per-id registration epoch (mcp:88). Bumped on every register and on
  /// cancel/cancelAll so a late report from a superseded or cancelled
  /// registration is rejected instead of updating the new registration's
  /// ledger state.
  final Map<String, int> _epochs = <String, int>{};

  int _bumpEpoch(String id) {
    final next = (_epochs[id] ?? 0) + 1;
    _epochs[id] = next;
    return next;
  }

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) =>
      _channel.invokeMethod<void>('registerPeriodic', <String, Object?>{
        ...schedule.toMap(),
        'epoch': _bumpEpoch(schedule.id),
      });

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) =>
      _channel.invokeMethod<void>('registerOneOff', <String, Object?>{
        ...schedule.toMap(),
        'epoch': _bumpEpoch(schedule.id),
      });

  @override
  Future<void> cancel(String id) async {
    _epochs[id] = (_epochs[id] ?? 0) + 1; // tombstone: invalidate late reports
    await _channel.invokeMethod<void>('cancel', <String, Object?>{'id': id});
  }

  @override
  Future<void> cancelAll() async {
    for (final id in _epochs.keys.toList()) {
      _epochs[id] = (_epochs[id] ?? 0) + 1; // tombstone every live registration
    }
    await _channel.invokeMethod<void>('cancelAll', <String, Object?>{});
  }

  @override
  Future<void> dispose() async {
    // Cancel OS registrations before detaching the handler so no late wakeup
    // fires after release; the interface promises dispose cancels OS
    // registrations. Best-effort and nonthrowing (a failed cancel must not
    // break disposal); idempotent (a second call is a no-op).
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } catch (_) {
      // Best effort: disposal must not throw.
    }
    _channel.setMethodCallHandler(null);
  }

  Future<Object?> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'reportOutcome':
        final args = (call.arguments as Map).cast<String, Object?>();
        final id = args['id']! as String;
        final wire = BackgroundRunOutcomeWire.values[args['outcome']! as int];
        // mcp:88: reject a report from a superseded/cancelled registration. A
        // report carrying no epoch (legacy native) is accepted; one whose epoch
        // does not match the current registration is stale and dropped.
        final rawEpoch = args['epoch'];
        if (rawEpoch != null && _epochs[id] != rawEpoch) return null;
        onRunOutcome?.call(id, outcomeFromWire(wire));
        return null;
      case 'runWork':
        // The native side asks Dart to run a wakeup's application work (fix:
        // reachable work entrypoint). Answers the outcome wire index.
        final args = (call.arguments as Map).cast<String, Object?>();
        final id = args['id']! as String;
        final taskName = args['taskName']! as String;
        final handler = onRunWork;
        if (handler == null) {
          // Scheduling-only usage: park, matching the native fallback.
          return BackgroundRunOutcomeWire.checkpointedForForeground.index;
        }
        // Await the callback so an async onRunWork completes before the native
        // task is reported done (fix: `int Function` returned the outcome
        // before asynchronous work finished).
        return await handler(id, taskName);
      default:
        // An unhandled method: answer null rather than throwing, so a native
        // probe never surfaces as a raw channel error.
        return null;
    }
  }
}
