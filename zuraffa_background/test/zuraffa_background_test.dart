import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';

/// The read()-permission regression needs a non-root POSIX user to produce a
/// real [FileSystemException]; as root (or on Windows) `chmod` cannot block
/// reads, so the test would pass vacuously there — skip it instead of masking.
final bool _posixNonRoot =
    !Platform.isWindows && Process.runSync('id', ['-u']).stdout.trim() != '0';

/// A MethodChannel that records outgoing calls and captures the incoming
/// handler, so the Dart glue can be verified on any host (no native code).
class _MockMethodChannel extends MethodChannel {
  _MockMethodChannel(super.name);

  final calls = <MethodCall>[];
  Future<Object?> Function(MethodCall)? incomingHandler;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    calls.add(MethodCall(method, arguments));
    return null;
  }

  @override
  void setMethodCallHandler(Future<Object?> Function(MethodCall)? handler) {
    incomingHandler = handler;
  }
}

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

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('zuraffa_bg_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
  });

  group('MethodChannelZfaBackgroundPlatform outgoing contract', () {
    test('registerPeriodic sends the desc map on the channel', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();
      await platform.registerPeriodic(_desc('t1'));

      final call = channel.calls.single;
      expect(call.method, 'registerPeriodic');
      final args = call.arguments! as Map<String, Object?>;
      expect(args['id'], 't1');
      expect(args['taskName'], 'sync-outbox');
      expect(args['intervalMs'], 15 * 60 * 1000);
      expect(args['initialDelayMs'], 30 * 1000);
      expect(args['requiresNetwork'], true);
      expect(
        args['backoffPolicy'],
        ZfaBackgroundBackoffPolicy.exponential.index,
      );
    });

    test('registerOneOff sends a one-off placement', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();
      await platform.registerOneOff(_desc('t1'));
      expect(channel.calls.single.method, 'registerOneOff');
    });

    test('cancel sends the id and cancelAll sends an empty map', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();
      await platform.cancel('t1');
      await platform.cancelAll();
      expect(channel.calls[0].method, 'cancel');
      expect(channel.calls[0].arguments, <String, Object?>{'id': 't1'});
      expect(channel.calls[1].method, 'cancelAll');
      expect(channel.calls[1].arguments, <String, Object?>{});
    });
  });

  group('dispose is non-destructive to durable schedules', () {
    test(
      'dispose sends no cancelAll and leaves the epoch file intact',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final platform = MethodChannelZfaBackgroundPlatform(
          channel: channel,
          appDataDirectory: tempDir.path,
        );
        await platform.initialize();
        await platform.registerPeriodic(_desc('t1'));

        // The epoch the live OS registration was placed with, before teardown.
        final epochBefore =
            (channel.calls
                        .firstWhere((c) => c.method == 'registerPeriodic')
                        .arguments!
                    as Map<String, Object?>)['epoch']
                as int;

        await platform.dispose();

        // dispose() releases the Dart/channel seam only — it must not erase
        // the durable OS wakeup...
        expect(
          channel.calls.map((c) => c.method),
          isNot(contains('cancelAll')),
        );
        // ...and the epoch file the restart-restore path reads must still
        // carry the live registration's epoch.
        final epochsFile = File(
          '${tempDir.path}/zuraffa_background_epochs.json',
        );
        expect(epochsFile.existsSync(), true);
        final epochs =
            jsonDecode(epochsFile.readAsStringSync()) as Map<String, Object?>;
        expect(epochs['t1'], epochBefore);
      },
    );
  });

  group('MethodChannelZfaBackgroundPlatform incoming outcomes', () {
    test('a native reportOutcome invokes the ledger callback with the typed outcome', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final seen = <({String id, ZfaBackgroundRunOutcome outcome})>[];
      platform.onRunOutcome = (id, outcome) =>
          seen.add((id: id, outcome: outcome));
      await platform.initialize();

      await channel.incomingHandler!(
        MethodCall('reportOutcome', {
          'id': 't1',
          'outcome': 1,
        }), // checkpointedForForeground
      );
      await channel.incomingHandler!(
        MethodCall('reportOutcome', {
          'id': 't1',
          'outcome': 3,
        }), // failedRetryable
      );

      expect(seen, hasLength(2));
      expect(seen[0].id, 't1');
      expect(
        seen[0].outcome,
        ZfaBackgroundRunOutcome.checkpointedForForeground,
      );
      expect(seen[1].outcome, ZfaBackgroundRunOutcome.failedRetryable);
    });

    test('an unknown method is a no-op, not a throw', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();
      await channel.incomingHandler!(
        MethodCall('somethingElse', <String, Object?>{}),
      );
    });
  });

  group('ZfaBackground.create wiring (mock channel + real JSON ledger)', () {
    test(
      'a native completed outcome releases the checkpoint and retries',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final subject = await ZfaBackground.create(
          appDataDirectory: tempDir.path,
          channel: channel,
        );
        await subject.schedulePeriodic(
          ZfaBackgroundSchedule(
            id: 't1',
            taskName: 'sync-outbox',
            interval: const Duration(minutes: 15),
          ),
          ZfaContext.root(),
        );
        subject.saveCheckpoint('t1', {'step': 'work'});
        subject.recordRunOutcome('t1', ZfaBackgroundRunOutcome.failedRetryable);
        expect(subject.attemptCountOf('t1'), 1);

        // The OS reports the wakeup finished; the channel carries it back and
        // the factory wired it into the ledger.
        await channel.incomingHandler!(
          MethodCall('reportOutcome', {'id': 't1', 'outcome': 0}), // completed
        );

        expect(subject.checkpointOf('t1'), isNull);
        expect(subject.attemptCountOf('t1'), 0);
        expect(subject.isParkedForForeground('t1'), false);
      },
    );

    test(
      'a native checkpointedForForeground report parks without burning retries',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final subject = await ZfaBackground.create(
          appDataDirectory: tempDir.path,
          channel: channel,
        );
        await subject.schedulePeriodic(
          ZfaBackgroundSchedule(
            id: 't2',
            taskName: 'sync-outbox',
            interval: const Duration(minutes: 15),
          ),
          ZfaContext.root(),
        );
        subject.saveCheckpoint('t2', {'step': 'needs-ui'});
        await channel.incomingHandler!(
          MethodCall('reportOutcome', {'id': 't2', 'outcome': 1}),
        );
        expect(subject.checkpointOf('t2'), {'step': 'needs-ui'});
        expect(subject.attemptCountOf('t2'), 0);
        expect(subject.isParkedForForeground('t2'), true);
      },
    );

    test('the ledger survives a new subject over the same directory', () async {
      final first = await ZfaBackground.create(
        appDataDirectory: tempDir.path,
        channel: _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        ),
      );
      await first.schedulePeriodic(
        ZfaBackgroundSchedule(
          id: 'persist',
          taskName: 'sync-outbox',
          interval: const Duration(minutes: 15),
        ),
        ZfaContext.root(),
      );
      first.saveCheckpoint('persist', {'step': 'before-kill'});

      // "Process restart": a fresh subject over the same app data directory.
      final second = await ZfaBackground.create(
        appDataDirectory: tempDir.path,
        channel: _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        ),
      );
      final listed = await second.listScheduled(ZfaContext.root());
      expect(
        listed.isOk,
        isTrue,
        reason:
            'listScheduled returns Ok after a restart over the same directory',
      );
      expect(listed.valueOrNull!.single.id, 'persist');
      expect(listed.valueOrNull!.single.taskName, 'sync-outbox');
      expect(second.checkpointOf('persist'), {'step': 'before-kill'});
    });

    test('epochs restore across a restart so a late report with the live epoch '
        'is accepted and a stale epoch is still rejected', () async {
      final channel1 = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final first = await ZfaBackground.create(
        appDataDirectory: tempDir.path,
        channel: channel1,
      );
      await first.schedulePeriodic(
        ZfaBackgroundSchedule(
          id: 't1',
          taskName: 'sync-outbox',
          interval: const Duration(minutes: 15),
        ),
        ZfaContext.root(),
      );
      first.saveCheckpoint('t1', {'step': 'work'});
      final liveEpoch =
          (channel1.calls
                      .firstWhere((c) => c.method == 'registerPeriodic')
                      .arguments!
                  as Map<String, Object?>)['epoch']
              as int;

      // "Process restart": a fresh platform over the same app data directory
      // restores the durable epoch for t1 before handling reports.
      final channel2 = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final second = await ZfaBackground.create(
        appDataDirectory: tempDir.path,
        channel: channel2,
      );

      // A late report from the still-live native registration, carrying the
      // restored epoch, is accepted (it parks — not dropped as stale).
      second.saveCheckpoint('t1', {'step': 'live'});
      await channel2.incomingHandler!(
        MethodCall('reportOutcome', {
          'id': 't1',
          'outcome': 1,
          'epoch': liveEpoch,
        }),
      );
      expect(second.isParkedForForeground('t1'), true);

      // A report with a wrong epoch is still rejected as stale (dropped: the
      // checkpoint and the attempt count are untouched).
      second.saveCheckpoint('t1', {'step': 'wrong'});
      await channel2.incomingHandler!(
        MethodCall('reportOutcome', {
          'id': 't1',
          'outcome': 3, // failedRetryable
          'epoch': liveEpoch + 999,
        }),
      );
      expect(second.checkpointOf('t1'), {'step': 'wrong'});
      expect(second.attemptCountOf('t1'), 0);
    });
  });

  group('JsonFileBackgroundStorage', () {
    test('round-trips a document and starts empty when absent', () async {
      final storage = JsonFileBackgroundStorage(tempDir.path);
      expect(storage.read(), <String, Object?>{});
      storage.write(<String, Object?>{
        'registrations': {
          't1': {'id': 't1'},
        },
        'ledger': <String, Object?>{},
      });
      expect(storage.read(), {
        'registrations': {
          't1': {'id': 't1'},
        },
        'ledger': <String, Object?>{},
      });
    });

    test('a corrupt document reads as empty instead of throwing', () async {
      final storage = JsonFileBackgroundStorage(tempDir.path);
      File('${tempDir.path}/zuraffa_background.json')
          .writeAsStringSync('not json{');
      expect(storage.read(), <String, Object?>{});
    });

    test('20 rapid back-to-back writes leave no temp files and the last reads back', () async {
      final storage = JsonFileBackgroundStorage(tempDir.path);
      for (var i = 0; i < 20; i++) {
        storage.write(<String, Object?>{'seq': i, 'payload': 'x' * 64});
      }
      expect(storage.read(), {'seq': 19, 'payload': 'x' * 64});
      expect(
        tempDir.listSync().where((f) => f.path.endsWith('.tmp')),
        isEmpty,
        reason: 'no leftover .tmp files after rapid writes',
      );
    });

    test(
      'a write whose rename fails removes the temp file and rethrows',
      () async {
        // _file.path is an existing directory, so the final renameSync over it
        // cannot succeed: the temp must still be cleaned up and the original
        // failure rethrown.
        Directory('${tempDir.path}/zuraffa_background.json').createSync();
        final storage = JsonFileBackgroundStorage(tempDir.path);
        expect(
          () => storage.write(<String, Object?>{'a': 1}),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          tempDir.listSync().where((f) => f.path.endsWith('.tmp')),
          isEmpty,
          reason: 'the failed write left a temp file behind',
        );
      },
    );

    test(
      'read() returns empty instead of throwing when the document exists but is '
      'unreadable (FileSystemException)',
      // A permission FileSystemException needs a non-root POSIX user; as root or
      // on Windows chmod cannot block reads, so the test would pass vacuously.
      skip: _posixNonRoot
          ? null
          : 'POSIX non-root required to produce the error',
      () async {
        final storage = JsonFileBackgroundStorage(tempDir.path);
        final doc = File('${tempDir.path}/zuraffa_background.json')
          ..writeAsStringSync('{"keep": 1}');
        Process.runSync('chmod', ['000', doc.path]);
        expect(
          storage.read(),
          <String, Object?>{},
          reason: 'an existing-but-unreadable document must not throw',
        );
      },
    );
  });

  group('malformed _handleCall payloads throw PlatformException(BAD_ARGS) without invoking handlers', () {
    test(
      'reportOutcome with non-map arguments throws BAD_ARGS, no onRunOutcome',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
        var invoked = 0;
        platform.onRunOutcome = (id, outcome) => invoked++;
        await platform.initialize();

        await expectLater(
          channel.incomingHandler!(MethodCall('reportOutcome', 'not-a-map')),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'BAD_ARGS'),
          ),
        );
        expect(invoked, 0);
      },
    );

    test('reportOutcome missing id throws BAD_ARGS, no onRunOutcome', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      var invoked = 0;
      platform.onRunOutcome = (id, outcome) => invoked++;
      await platform.initialize();

      await expectLater(
        channel.incomingHandler!(MethodCall('reportOutcome', {'outcome': 0})),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'BAD_ARGS'),
        ),
      );
      expect(invoked, 0);
    });

    test(
      'reportOutcome out-of-range outcome throws BAD_ARGS, no onRunOutcome',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
        var invoked = 0;
        platform.onRunOutcome = (id, outcome) => invoked++;
        await platform.initialize();

        await expectLater(
          channel.incomingHandler!(
            MethodCall('reportOutcome', {'id': 't1', 'outcome': -1}),
          ),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'BAD_ARGS'),
          ),
        );
        await expectLater(
          channel.incomingHandler!(
            MethodCall('reportOutcome', {'id': 't1', 'outcome': 999}),
          ),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'BAD_ARGS'),
          ),
        );
        expect(invoked, 0);
      },
    );

    test('runWork missing taskName throws BAD_ARGS, no onRunWork', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      var invoked = 0;
      platform.onRunWork = (id, name) => invoked++;
      await platform.initialize();

      await expectLater(
        channel.incomingHandler!(MethodCall('runWork', {'id': 't1'})),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'BAD_ARGS'),
        ),
      );
      expect(invoked, 0);
    });

    test(
      'runWork with non-map arguments throws BAD_ARGS, no onRunWork',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
        var invoked = 0;
        platform.onRunWork = (id, name) => invoked++;
        await platform.initialize();

        await expectLater(
          channel.incomingHandler!(MethodCall('runWork', ['not', 'a', 'map'])),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'BAD_ARGS'),
          ),
        );
        expect(invoked, 0);
      },
    );

    test('a valid reportOutcome invokes onRunOutcome (control)', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final seen = <String>[];
      platform.onRunOutcome = (id, outcome) => seen.add('$id/${outcome.name}');
      await platform.initialize();

      await channel.incomingHandler!(
        MethodCall('reportOutcome', {'id': 't1', 'outcome': 0}), // completed
      );
      expect(seen, ['t1/completed']);
    });

    test('a valid runWork invokes onRunWork (control)', () async {
      final channel = _MockMethodChannel(
        MethodChannelZfaBackgroundPlatform.channelName,
      );
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      final seen = <String>[];
      platform.onRunWork = (id, name) {
        seen.add('$id/$name');
        return 0;
      };
      await platform.initialize();

      await channel.incomingHandler!(
        MethodCall('runWork', {'id': 't1', 'taskName': 'sync-outbox'}),
      );
      expect(seen, ['t1/sync-outbox']);
    });
  });

  group('epoch file atomicity (temp+rename leaves zero orphan .tmp)', () {
    test(
      'scheduling leaves zero orphan .tmp files and a valid epochs file',
      () async {
        final channel = _MockMethodChannel(
          MethodChannelZfaBackgroundPlatform.channelName,
        );
        final subject = await ZfaBackground.create(
          appDataDirectory: tempDir.path,
          channel: channel,
        );
        for (var i = 0; i < 3; i++) {
          await subject.schedulePeriodic(
            ZfaBackgroundSchedule(
              id: 't$i',
              taskName: 'sync-outbox',
              interval: const Duration(minutes: 15),
            ),
            ZfaContext.root(),
          );
        }

        final tmpFiles = tempDir
            .listSync()
            .where((f) => f.path.endsWith('.tmp'))
            .toList();
        expect(tmpFiles, isEmpty, reason: 'no orphan .tmp after scheduling');

        final epochsFile = File(
          '${tempDir.path}/zuraffa_background_epochs.json',
        );
        expect(epochsFile.existsSync(), true);
        final decoded =
            jsonDecode(epochsFile.readAsStringSync()) as Map<String, Object?>;
        expect(decoded.keys.toSet(), {'t0', 't1', 't2'});
      },
    );
  });
}
