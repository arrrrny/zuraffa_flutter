import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_core/runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(MethodChannelZfaBackgroundPlatform.channelName);
  late Directory tempDir;
  late List<MethodCall> calls;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('zuraffa_bg_example_');
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'REQ-10: ZfaBackground, JsonFileBackgroundStorage, MethodChannel & Module',
    () async {
      // Re-exports from zuraffa_core/durable.dart compile and work cleanly.
      const schedule = ZfaBackgroundSchedule(
        id: 'job-sync',
        taskName: 'sync-outbox',
        interval: Duration(minutes: 15),
        initialDelay: Duration(seconds: 30),
        requiresNetwork: true,
      );
      expect(ZfaBackgroundRunOutcome.values, isNotEmpty);

      // ZfaBackground.create wires MethodChannelZfaBackgroundPlatform + JsonFileBackgroundStorage
      final subject = await ZfaBackground.create(
        appDataDirectory: tempDir.path,
        channel: channel,
        onRunWork: (taskId, taskName) =>
            BackgroundRunOutcomeWire.completed.index,
      );
      final ZfaBackgroundSchedulerSubject typedSubject = subject;
      final ctx = ZfaContext.root();

      final scheduled = await typedSubject.schedulePeriodic(schedule, ctx);
      expect(scheduled.isOk, isTrue);
      expect(calls.single.method, 'registerPeriodic');
      final payload = (calls.single.arguments! as Map<Object?, Object?>)
          .cast<String, Object?>();
      expect(payload['id'], 'job-sync');
      expect(payload['taskName'], 'sync-outbox');
      expect(payload['intervalMs'], 15 * 60 * 1000);
      expect(payload['initialDelayMs'], 30 * 1000);
      expect(payload['requiresNetwork'], isTrue);
      expect(payload['epoch'], isA<int>());

      typedSubject.saveCheckpoint('job-sync', const <String, Object?>{
        'page': 3,
      });

      // Reopen JsonFileBackgroundStorage and verify persistence across restart
      final reopened = JsonFileBackgroundStorage(tempDir.path);
      final doc = reopened.read();
      expect(
        ((doc['registrations']! as Map<Object?, Object?>)['job-sync']!
            as Map<Object?, Object?>)['taskName'],
        'sync-outbox',
      );
      expect(
        (((doc['ledger']! as Map<Object?, Object?>)['job-sync']!
                as Map<Object?, Object?>)['checkpoint']!
            as Map<Object?, Object?>)['page'],
        3,
      );

      // ZfaBackgroundModule registers with ZfaBootstrapBuilder and disposes platform
      final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
      await platform.initialize();
      final module = ZfaBackgroundModule(platform);
      expect(module.id, 'zuraffa_background');
      final builder = ZfaBootstrapBuilder();
      module.configure(builder);
      await module.start(ctx);
      // dispose() stays non-destructive: module.stop() detaches the channel
      // handler without invoking cancelAll, so stop() adds no method calls and
      // the live registration (registerPeriodic) is untouched.
      final callsBeforeStop = List<MethodCall>.of(calls);
      await module.stop();
      expect(calls.length, callsBeforeStop.length);
      expect(calls.last.method, 'registerPeriodic');

      // Also test MissingPluginException behavior via ZfaBackground.create wrapper
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final failingResult = await typedSubject.schedulePeriodic(schedule, ctx);
      expect(failingResult.isErr, isTrue);

      // ignore: avoid_print
      print('[PASS] REQ-10: App-Facing Plugin, Storage & Module');
      // ignore: avoid_print
      print('ALL CHECKS PASSED');
    },
  );
}
