import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';

BackgroundScheduleDesc _desc(String id) => BackgroundScheduleDesc(
  id: id,
  taskName: 'sync-outbox',
  interval: const Duration(minutes: 15),
  initialDelay: const Duration(seconds: 30),
  requiresNetwork: true,
  requiresUnmetered: false,
  requiresCharging: false,
  backoffPolicy: ZfaBackgroundBackoffPolicy.exponential,
);

/// A channel whose `cancelAll` throws an [Error]; every other method succeeds.
/// Captures the incoming handler so detachment can be asserted (fix #140 F3).
class _ThrowingCancelAllChannel extends MethodChannel {
  _ThrowingCancelAllChannel(super.name);
  Future<Object?> Function(MethodCall)? incomingHandler;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'cancelAll') throw Error();
    return null;
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

/// A channel that succeeds the first invocation and throws an [Error] after —
/// so the second placement of an id fails with an [Error] (fix #140 F4).
class _ScriptedChannel extends MethodChannel {
  _ScriptedChannel(super.name);
  Future<Object?> Function(MethodCall)? incomingHandler;
  int _invocations = 0;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    _invocations++;
    if (_invocations > 1) throw Error();
    return null;
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

/// A channel that serves the first placement (epoch 1), holds the second
/// (epoch 2, call A) open until the third (epoch 3, call B) has landed, then
/// fails A — the overlapping-registration window of coderabbit e598398a, where
/// A's catch must not clobber B's epoch.
class _GatedOverlapChannel extends MethodChannel {
  _GatedOverlapChannel(super.name);
  Future<Object?> Function(MethodCall)? incomingHandler;
  final Completer<void> releaseA = Completer<void>();

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final epoch = (arguments as Map)['epoch'] as int;
    if (epoch == 2) {
      await releaseA.future;
      throw Error();
    }
    return null; // epoch 1 and 3 succeed
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

/// A channel that gates the first `cancel`/`cancelAll` on a completer and then
/// fails it with an [Error]; every other method (registrations) succeeds. Holds
/// the native call open so a newer registration can bump an id's epoch after
/// cancel/cancelAll tombstoned it but before the call fails — the overlap
/// window where an unconditional rollback would clobber the newer epoch.
class _GatedFailChannel extends MethodChannel {
  _GatedFailChannel(super.name);
  Future<Object?> Function(MethodCall)? incomingHandler;
  final Completer<void> release = Completer<void>();

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'cancel' || method == 'cancelAll') {
      await release.future; // hold until a newer registration has landed
      throw Error(); // then fail the cancel/cancelAll
    }
    return null; // registrations succeed
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

void main() {
  test(
    'dispose detaches the handler when cancelAll throws an Error (F3)',
    () async {
      final channel = _ThrowingCancelAllChannel('zuraffa_background_f3');
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize(); // installs the handler
      expect(channel.incomingHandler, isNotNull);

      // The Error still propagates (not suppressed) ...
      await expectLater(platform.dispose(), throwsA(isA<Error>()));
      // ... but the handler is detached in the `finally` (the F3 fix).
      expect(channel.incomingHandler, isNull);
    },
  );

  test(
    'a failed register restores the epoch so late reports are accepted (F4)',
    () async {
      final channel = _ScriptedChannel('zuraffa_background_f4');
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final accepted = <String>[];
      platform.onRunOutcome = (id, outcome) => accepted.add(id);
      await platform.initialize();

      await platform.registerOneOff(_desc('X')); // succeeds: epoch X -> 1
      // Second placement for X fails with an Error; the epoch must be restored
      // to 1 (not left at the bumped 2).
      await expectLater(
        platform.registerOneOff(_desc('X')),
        throwsA(isA<Error>()),
      );

      // A late report carrying the restored epoch 1 must be accepted.
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 1}),
      );
      expect(accepted, contains('X'));
    },
  );

  test(
    'a failed overlapping register does not clobber the newer epoch (e598398a)',
    () async {
      final channel = _GatedOverlapChannel('zuraffa_background_e598398a');
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final accepted = <String>[];
      platform.onRunOutcome = (id, outcome) => accepted.add(id);
      await platform.initialize();

      await platform.registerOneOff(_desc('X')); // epoch 1 lands
      final a = platform.registerOneOff(_desc('X')); // epoch 2, held pending
      await platform.registerOneOff(_desc('X')); // epoch 3 lands (B)
      channel.releaseA.complete(); // A now fails with an Error
      await expectLater(a, throwsA(isA<Error>()));

      // B's epoch 3 must still be current: its report is accepted and A's
      // stale epoch 2 is dropped — the old catch restored 1 and dropped both.
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 3}),
      );
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 2}),
      );
      expect(accepted, ['X']);
    },
  );

  test(
    'a failed overlapping cancel does not clobber the newer registration epoch',
    () async {
      final channel = _GatedFailChannel('zuraffa_bg_cancel_overlap');
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final accepted = <String>[];
      platform.onRunOutcome = (id, outcome) => accepted.add(id);
      await platform.initialize();

      await platform.registerOneOff(_desc('X')); // epoch 1
      final cancelFuture = platform.cancel(
        'X',
      ); // tombstone 2, gated in channel
      await platform.registerOneOff(
        _desc('X'),
      ); // epoch 3 lands while cancel held
      channel.release.complete(); // the held cancel now fails
      await expectLater(cancelFuture, throwsA(isA<Error>()));

      // X must still be at epoch 3: its report is accepted, the tombstone 2 and
      // stale 1 are dropped. The old unconditional restore would reset X to 1
      // and drop epoch 3.
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 3}),
      );
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 2}),
      );
      expect(accepted, ['X']);
    },
  );

  test('a failed overlapping cancelAll does not clobber the newer registration epoch', () async {
    final channel = _GatedFailChannel('zuraffa_bg_cancelall_overlap');
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    final accepted = <String>[];
    platform.onRunOutcome = (id, outcome) => accepted.add(id);
    await platform.initialize();

    await platform.registerOneOff(_desc('X')); // epoch 1
    final cancelAllFuture = platform.cancelAll(); // tombstones X to 2, gated
    await platform.registerOneOff(
      _desc('X'),
    ); // epoch 3 lands while cancelAll held
    channel.release.complete(); // the held cancelAll now fails
    await expectLater(cancelAllFuture, throwsA(isA<Error>()));

    // X must still be at epoch 3; the old cancelAll restore would reset it to
    // 1 and drop epoch 3.
    await channel.incomingHandler!(
      MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 3}),
    );
    await channel.incomingHandler!(
      MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 2}),
    );
    expect(accepted, ['X']);
  });
}
