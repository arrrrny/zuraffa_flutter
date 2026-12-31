import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
  MethodChannelZfaBackgroundPlatform({
    MethodChannel? channel,
    this.appDataDirectory,
  }) : _channel = channel ?? const MethodChannel(_channelName);

  /// The method channel every implementation shares.
  static const String channelName = _channelName;
  static const String _channelName = 'zuraffa_background';

  final MethodChannel _channel;

  /// The app data directory, when the platform is backed by a durable store.
  /// When set, the per-id registration epochs are persisted to
  /// `zuraffa_background_epochs.json` and restored on [initialize], so a wakeup
  /// reported after a process restart still carries the epoch its live native
  /// registration was placed with and is not dropped as stale (fix: #11).
  final String? appDataDirectory;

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
    // Restore the durable registration epochs BEFORE the report handler is
    // installed, so a late report from a registration that survived a process
    // restart is accepted instead of dropped as stale. A platform constructed
    // without [appDataDirectory] (in-memory/conformance) has nothing to restore
    // and keeps its in-memory epochs.
    await _loadEpochs();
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

  File? get _epochsFile {
    final dir = appDataDirectory;
    if (dir == null) return null;
    return File('$dir${Platform.pathSeparator}zuraffa_background_epochs.json');
  }

  Future<void> _loadEpochs() async {
    final file = _epochsFile;
    if (file == null) return;
    try {
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final key = entry.key;
          final value = entry.value;
          if (key is String && value is int) _epochs[key] = value;
        }
      }
    } on FileSystemException {
      // Corrupt or unreadable epoch file: start clean; the OS registrations
      // remain authoritative for wakeups and the next schedule re-persists.
    } on FormatException {
      // Corrupt epoch JSON: start clean; the OS registrations remain
      // authoritative for wakeups and the next schedule re-persists.
    }
  }

  /// Monotonic sequence for the atomic temp name, so two saves in the same
  /// microsecond cannot collide on the temp file.
  static int _nextTempSeq = 0;

  void _saveEpochs() {
    final file = _epochsFile;
    if (file == null) return;
    // Atomic replace: write to a unique temp in the same directory, then rename
    // over the target, so a kill mid-write cannot truncate the durable epoch
    // file (the same temp+rename [JsonFileBackgroundStorage.write] uses).
    final temp = File(
      '${file.path}.$pid.'
      '${DateTime.now().microsecondsSinceEpoch}.${_nextTempSeq++}.tmp',
    );
    try {
      file.parent.createSync(recursive: true);
      temp.writeAsStringSync(const JsonEncoder().convert(_epochs));
      temp.renameSync(file.path);
    } on FileSystemException {
      // Best-effort: a failed epoch persist must not break scheduling, and the
      // temp must not be left behind as an orphan.
      try {
        if (temp.existsSync()) temp.deleteSync();
      } on FileSystemException {
        // Best-effort cleanup.
      }
    }
  }

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) =>
      _register('registerPeriodic', schedule);

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) =>
      _register('registerOneOff', schedule);

  Future<void> _register(String method, BackgroundScheduleDesc schedule) async {
    final id = schedule.id;
    final previous = _epochs[id];
    final epoch = _bumpEpoch(id);
    try {
      await _channel.invokeMethod<void>(method, <String, Object?>{
        ...schedule.toMap(),
        'epoch': epoch,
      });
    } on Object {
      // Placement failed without changing the native registration: restore
      // the active epoch so a late report from the old registration is still
      // accepted — but only when this call still owns the current epoch, so a
      // newer overlapping registration is not clobbered (coderabbit review on
      // #140: e598398a).
      if (_epochs[id] == epoch) _restoreEpoch(id, previous);
      rethrow;
    }
    _saveEpochs();
  }

  @override
  Future<void> cancel(String id) async {
    final previous = _epochs[id];
    final tombstone = _bumpEpoch(id); // tombstone: invalidate late reports
    try {
      await _channel.invokeMethod<void>('cancel', <String, Object?>{'id': id});
    } on Object {
      // Cancellation failed without changing the native registration: restore
      // the active epoch so its legitimate outcomes are still accepted — but
      // only when this call still owns the current epoch, so a newer overlapping
      // registration is not clobbered (the #159 cancel-overlap fix; same guard
      // as the register path, coderabbit e598398a).
      if (_epochs[id] == tombstone) _restoreEpoch(id, previous);
      rethrow;
    }
    _saveEpochs();
  }

  @override
  Future<void> cancelAll() async {
    final previous = <String, int?>{};
    final tombstones = <String, int>{};
    for (final id in _epochs.keys.toList()) {
      previous[id] = _epochs[id];
      tombstones[id] = _bumpEpoch(id); // tombstone every live registration
    }
    try {
      await _channel.invokeMethod<void>('cancelAll', <String, Object?>{});
    } on Object {
      // Restore only the epochs this call still owns: an entry a newer
      // registration superseded is left at its new epoch so it is not clobbered
      // (the #159 cancelAll-overlap fix).
      tombstones.forEach((id, tombstone) {
        if (_epochs[id] == tombstone) _restoreEpoch(id, previous[id]);
      });
      rethrow;
    }
    _saveEpochs();
  }

  void _restoreEpoch(String id, int? previous) {
    if (previous == null) {
      _epochs.remove(id);
    } else {
      _epochs[id] = previous;
    }
  }

  @override
  Future<void> dispose() async {
    // Cancel OS registrations before detaching the handler so no late wakeup
    // fires after release; the interface promises dispose cancels OS
    // registrations. Best-effort: Exceptions are contained so a failed cancel
    // does not break disposal, Errors propagate, and the handler is detached
    // in a `finally` so a thrown Error cannot leak it (fix: detach in finally);
    // idempotent (a second call is a no-op).
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } on Exception {
      // Best effort: an Exception during disposal must not break it; Errors
      // propagate. Idempotent (a second call is a no-op).
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  Never _badArgs(String message) =>
      throw PlatformException(code: 'BAD_ARGS', message: message);

  /// The call's arguments as a string-keyed map, or a [PlatformException] with
  /// code `BAD_ARGS` when the payload is not a map at all.
  Map<String, Object?> _args(MethodCall call) {
    final raw = call.arguments;
    if (raw is! Map) {
      throw PlatformException(
        code: 'BAD_ARGS',
        message:
            '${call.method}: arguments must be a map, '
            'was ${raw.runtimeType}',
      );
    }
    return raw.cast<String, Object?>();
  }

  Future<Object?> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'reportOutcome':
        final args = _args(call);
        final id = args['id'];
        if (id is! String) _badArgs('reportOutcome: "id" must be a String');
        final outcome = args['outcome'];
        if (outcome is! int) {
          _badArgs('reportOutcome: "outcome" must be an int');
        }
        if (outcome < 0 || outcome >= BackgroundRunOutcomeWire.values.length) {
          _badArgs('reportOutcome: "outcome" is out of range');
        }
        final wire = BackgroundRunOutcomeWire.values[outcome];
        // mcp:88: reject a report from a superseded/cancelled registration. A
        // report carrying no epoch (legacy native) is accepted; one whose epoch
        // does not match the current registration is stale and dropped.
        final rawEpoch = args['epoch'];
        if (rawEpoch != null && _epochs[id] != rawEpoch) return null;
        onRunOutcome?.call(id, outcomeFromWire(wire));
        return null;
      case 'runWork':
        final args = _args(call);
        final id = args['id'];
        if (id is! String) _badArgs('runWork: "id" must be a String');
        final taskName = args['taskName'];
        if (taskName is! String) {
          _badArgs('runWork: "taskName" must be a String');
        }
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
