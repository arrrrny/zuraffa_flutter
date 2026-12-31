import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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

/// A channel that holds the first `cancel` (A, tombstone 2) and a later
/// register (B, epoch 3 — which captures A's tombstone as its previous) open
/// on separate gates, then fails both: A first (its guard skips because B owns
/// epoch 3), then B (which must restore the last ACCEPTED epoch 1, not the
/// tombstone 2). Models the #207 finding-3 overlap: a failed cancel followed
/// by a failed replacement register must not drop the live registration's
/// outcomes.
class _GatedFailBothChannel extends MethodChannel {
  _GatedFailBothChannel(super.name);
  Future<Object?> Function(MethodCall)? incomingHandler;
  final Completer<void> releaseCancel = Completer<void>();
  final Completer<void> releaseRegister = Completer<void>();
  final Completer<void> cancelEntered = Completer<void>();
  final Completer<void> registerEntered = Completer<void>();

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'cancel') {
      cancelEntered.complete();
      await releaseCancel.future;
      throw Error(); // A fails after B bumped past its tombstone
    }
    if (method == 'registerOneOff') {
      final epoch = (arguments as Map)['epoch'] as int;
      if (epoch == 3) {
        registerEntered.complete();
        await releaseRegister.future; // B holds, capturing tombstone 2
        throw Error(); // B fails
      }
      return null; // epoch 1 (the live registration) succeeds
    }
    return null;
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) =>
      incomingHandler = handler;
}

/// A channel that succeeds every invocation and records outgoing calls, so the
/// persistence/dispose behaviour can be asserted on the fix boundary.
class _RecordingChannel extends MethodChannel {
  _RecordingChannel(super.name);

  final calls = <MethodCall>[];
  Future<Object?> Function(MethodCall)? incomingHandler;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    calls.add(MethodCall(method, arguments));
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

  test('a failed cancel then failed register restores the last accepted epoch, not the tombstone (#207)', () async {
    final channel = _GatedFailBothChannel('zuraffa_bg_cancel_register_overlap');
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    final accepted = <ZfaBackgroundRunOutcome>[];
    platform.onRunOutcome = (id, outcome) => accepted.add(outcome);
    await platform.initialize();

    await platform.registerOneOff(_desc('X')); // epoch 1 lands (live, accepted)
    final cancelFuture = platform.cancel('X'); // tombstone 2, gated (A)
    await channel.cancelEntered.future; // A in flight; epoch X == 2
    final registerFuture = platform.registerOneOff(
      _desc('X'),
    ); // epoch 3, gated (B), captures previous 2
    await channel.registerEntered.future; // B in flight; epoch X == 3

    channel.releaseCancel
        .complete(); // A fails first; guard skips (B owns epoch 3)
    await expectLater(cancelFuture, throwsA(isA<Error>()));
    channel.releaseRegister
        .complete(); // B fails; restores to accepted epoch 1, not tombstone 2
    await expectLater(registerFuture, throwsA(isA<Error>()));

    // The live epoch-1 registration must still be accepted; the tombstone 2
    // and the failed register's epoch 3 are dropped. Using distinct wire
    // outcomes per report reveals which epoch survived: only epoch 1's
    // outcome may arrive. The old restore-to-previous would leave epoch 2
    // current and drop epoch 1 (this test fails on the old code).
    await channel.incomingHandler!(
      MethodCall('reportOutcome', {'id': 'X', 'outcome': 0, 'epoch': 1}),
    );
    await channel.incomingHandler!(
      MethodCall('reportOutcome', {'id': 'X', 'outcome': 1, 'epoch': 2}),
    );
    await channel.incomingHandler!(
      MethodCall('reportOutcome', {'id': 'X', 'outcome': 2, 'epoch': 3}),
    );
    expect(accepted, [ZfaBackgroundRunOutcome.completed]);
  });

  group('#184 epoch persistence atomicity and dispose idempotence', () {
    test(
      'epoch save is atomic: an atomic replace does not write through a '
      'symlinked epochs file (fix #184)',
      skip: Platform.isWindows ? 'rename-over-symlink is POSIX' : null,
      () async {
        final dir = await Directory.systemTemp.createTemp('zuraffa_epochs_');
        addTearDown(() => dir.delete(recursive: true));
        final target = File('${dir.path}/target.json')
          ..writeAsStringSync('{"t1": 1}');
        // The epochs path is a symlink to the target. A direct (non-atomic)
        // write would follow the link and mutate the target; an atomic replace
        // must leave the target untouched and replace the path itself.
        Link('${dir.path}/zuraffa_background_epochs.json')
            .createSync(target.path);

        final channel = _RecordingChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final platform = MethodChannelZfaBackgroundPlatform(
          channel: channel,
          appDataDirectory: dir.path,
        );
        await platform.initialize(); // loads {t1: 1} through the symlink
        await platform.registerPeriodic(_desc('t1')); // bumps to 2, saves

        final targetJson =
            jsonDecode(target.readAsStringSync()) as Map<String, Object?>;
        expect(
          targetJson['t1'],
          1,
          reason:
              'atomic replace must not write through the symlink '
              '(a direct write would have updated the target to 2)',
        );
        final pathJson = jsonDecode(
          File('${dir.path}/zuraffa_background_epochs.json').readAsStringSync(),
        ) as Map<String, Object?>;
        expect(
          pathJson['t1'],
          2,
          reason: 'the epochs path must carry the new epoch after the replace',
        );
        final leftovers = (await dir.list().toList())
            .where((e) => e.path.endsWith('.tmp'))
            .toList();
        expect(
          leftovers,
          isEmpty,
          reason: 'no temp file should linger after a clean save',
        );
      },
    );

    test('a second dispose() is a no-op and does not re-invoke cancelAll (fix #184)', () async {
      final channel = _RecordingChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();
      await platform.registerOneOff(_desc('t1'));

      await platform.dispose();
      await platform.dispose(); // must be a no-op, not a second cancelAll

      expect(
        channel.calls.where((c) => c.method == 'cancelAll').length,
        1,
        reason: 'dispose() is idempotent: two calls must cancel exactly once',
      );
    });

    test(
      'a failed atomic epoch replace cleans up the temp and keeps the prior '
      'state (fix #184)',
      skip: Platform.isWindows ? 'rename-over-directory is POSIX' : null,
      () async {
        final dir = await Directory.systemTemp.createTemp('zuraffa_epochs_');
        addTearDown(() => dir.delete(recursive: true));
        // Make the destination a directory so the rename-over fails after the
        // temp has been written; the fixed implementation must delete the temp.
        final epochsPath = '${dir.path}/zuraffa_background_epochs.json';
        Directory(epochsPath).createSync();

        final channel = _RecordingChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final platform = MethodChannelZfaBackgroundPlatform(
          channel: channel,
          appDataDirectory: dir.path,
        );
        await platform.initialize(); // nothing durable to load (path is a dir)
        await platform.registerPeriodic(
          _desc('t1'),
        ); // temp written, rename fails

        final leftovers = (await dir.list().toList())
            .where((e) => e.path.endsWith('.tmp'))
            .toList();
        expect(
          leftovers,
          isEmpty,
          reason: 'a failed replace must not leave a temp file behind',
        );
        expect(
          Directory(epochsPath).existsSync(),
          isTrue,
          reason: 'the prior destination must be left untouched',
        );
      },
    );
  });
  test('a throwing onRunWork is contained, reported, and answers checkpointedForForeground (#179)', () async {
    final channel = _ScriptedChannel('zuraffa_background_179');
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    await platform.initialize(); // installs the handler

    final reported = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) => reported.add(details);
    addTearDown(() => FlutterError.onError = previous);

    platform.onRunWork = (id, taskName) async => throw ArgumentError('boom');

    final result = await channel.incomingHandler!(
      MethodCall('runWork', {'id': 'X', 'taskName': 'sync'}),
    );

    expect(result, BackgroundRunOutcomeWire.checkpointedForForeground.index);
    expect(reported, hasLength(1));
    expect(reported.single.exception, isA<ArgumentError>());
  });

  test(
    'a successful onRunWork still returns its outcome (#179 guard)',
    () async {
      final channel = _ScriptedChannel('zuraffa_background_179_ok');
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();

      platform.onRunWork = (id, taskName) async =>
          BackgroundRunOutcomeWire.completed.index;

      final result = await channel.incomingHandler!(
        MethodCall('runWork', {'id': 'X', 'taskName': 'sync'}),
      );
      expect(result, BackgroundRunOutcomeWire.completed.index);
    },
  );
}
