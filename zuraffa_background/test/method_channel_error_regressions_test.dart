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
}
