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

/// A channel that records outgoing calls and captures the incoming handler.
class _RecordingChannel extends MethodChannel {
  _RecordingChannel(super.name);
  final calls = <MethodCall>[];
  int cancelAllCalls = 0;
  Future<Object?> Function(MethodCall)? incomingHandler;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'cancelAll') cancelAllCalls++;
    calls.add(MethodCall(method, arguments));
    return null;
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

/// Holds a cancel open until a newer register has landed, then fails it — the
/// overlap window where a naive epoch restore would drop the live epoch.
class _OverlapChannel extends MethodChannel {
  _OverlapChannel(super.name);
  Future<Object?> Function(MethodCall)? incomingHandler;
  final Completer<void> releaseCancel = Completer<void>();

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'cancel') {
      await releaseCancel.future; // hold until a newer register lands
      throw Error(); // then fail the cancel
    }
    return null; // registrations succeed
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

/// Direct 1:1 mirrored unit tests for the handwritten
/// `zuraffa_background/lib/src/method_channel_platform.dart`
/// (`MethodChannelZfaBackgroundPlatform`), per issue #196.
void main() {
  test('rejects malformed reportOutcome map and out-of-range outcome index '
      'without crashing', () async {
    final channel = _RecordingChannel('zuraffa_bg_malformed');
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    await platform.initialize(); // installs the handler

    // Non-map arguments -> PlatformException BAD_ARGS, not an uncaught crash.
    await expectLater(
      channel.incomingHandler!(MethodCall('reportOutcome', 'not a map')),
      throwsA(isA<PlatformException>()),
    );
    // Missing / wrongly-typed outcome -> PlatformException.
    await expectLater(
      channel.incomingHandler!(
        MethodCall('reportOutcome', <String, Object?>{'id': 'X'}),
      ),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      channel.incomingHandler!(
        MethodCall('reportOutcome', <String, Object?>{
          'id': 'X',
          'outcome': 'zero',
        }),
      ),
      throwsA(isA<PlatformException>()),
    );
    // Out-of-range outcome index (negative and >= length) -> PlatformException.
    await expectLater(
      channel.incomingHandler!(
        MethodCall('reportOutcome', <String, Object?>{
          'id': 'X',
          'outcome': -1,
        }),
      ),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      channel.incomingHandler!(
        MethodCall('reportOutcome', <String, Object?>{
          'id': 'X',
          'outcome': 9999,
        }),
      ),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'overlapping failed cancel does not clobber newer register epoch',
    () async {
      final channel = _OverlapChannel('zuraffa_bg_overlap');
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final accepted = <String>[];
      platform.onRunOutcome = (id, outcome) => accepted.add(id);
      await platform.initialize();

      await platform.registerOneOff(_desc('X')); // epoch 1 lands (live)
      final cancelFuture = platform.cancel('X'); // tombstone 2, gated
      await platform.registerOneOff(
        _desc('X'),
      ); // epoch 3 lands while cancel held
      channel.releaseCancel.complete(); // the held cancel now fails
      await expectLater(cancelFuture, throwsA(isA<Error>()));

      // X must still be at epoch 3: its report is accepted; the tombstone 2 and
      // stale 1 are dropped (a naive restore would reset X to 1 and drop epoch 3).
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 3}),
      );
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 2}),
      );
      expect(accepted, ['X']);
    },
  );

  test('double dispose invokes cancelAll at most once', () async {
    final channel = _RecordingChannel('zuraffa_bg_dispose');
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    await platform.initialize();
    await platform.registerOneOff(_desc('X')); // a live registration

    await platform.dispose();
    await platform.dispose(); // second dispose must be a no-op

    // The #158 contract: dispose detaches the handler and never cancels the
    // durable OS registrations, so two disposes issue at most one cancelAll
    // (in practice zero) and never re-enter the handler.
    expect(channel.cancelAllCalls, lessThanOrEqualTo(1));
    expect(channel.incomingHandler, isNull);
  });
}
