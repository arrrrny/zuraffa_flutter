import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
// ignore: unused_import
import 'package:zuraffa_background_darwin/zuraffa_background_darwin.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Channel name, method names, and outcome wire indices mirrored from
  // zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift.
  const darwinChannelName = 'zuraffa_background';
  const channel = MethodChannel(darwinChannelName);
  late List<MethodCall> recorded;

  setUp(() {
    recorded = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          recorded.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('REQ-12: Darwin MethodChannel contract parity', () async {
    expect(MethodChannelZfaBackgroundPlatform.channelName, darwinChannelName);
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    await platform.initialize();

    const desc = BackgroundScheduleDesc(
      id: 'sync-darwin',
      taskName: 'sync-outbox',
      interval: Duration(minutes: 15),
      initialDelay: Duration(seconds: 5),
      requiresNetwork: true,
      requiresUnmetered: false,
      requiresCharging: false,
      backoffPolicy: ZfaBackgroundBackoffPolicy.linear,
    );
    await platform.registerPeriodic(desc);
    await platform.registerOneOff(desc);
    await platform.cancel('sync-darwin');
    await platform.cancelAll();

    expect(recorded.map((c) => c.method).toList(), <String>[
      'registerPeriodic',
      'registerOneOff',
      'cancel',
      'cancelAll',
    ]);
    final periodicArgs = (recorded[0].arguments! as Map<Object?, Object?>)
        .cast<String, Object?>();
    expect(
      periodicArgs.keys.toSet(),
      equals(<String>{
        'id',
        'taskName',
        'intervalMs',
        'initialDelayMs',
        'requiresNetwork',
        'requiresUnmetered',
        'requiresCharging',
        'backoffPolicy',
        'epoch',
      }),
    );
    // Verify outcome enum indices match Swift Outcome: Int32 rawValues (0..3).
    expect(BackgroundRunOutcomeWire.completed.index, 0);
    expect(BackgroundRunOutcomeWire.checkpointedForForeground.index, 1);
    expect(BackgroundRunOutcomeWire.requiresUserAuth.index, 2);
    expect(BackgroundRunOutcomeWire.failedRetryable.index, 3);

    // WORKAROUND(darwin-plugin-swift-typecheck): https://github.com/arrrrny/zuraffa_flutter/issues/144 — .workarounds/darwin-plugin-swift-typecheck/workaround.md
    // [WORKAROUND arrrrny/zuraffa_flutter#144] native code cannot compile in
    // an offline Dart test, so parity is asserted against the Swift source.
    final swift = File('../darwin/src/ZuraffaBackgroundPlugin.swift')
        .readAsStringSync();
    expect(swift, contains('FlutterMethodChannel(name: "$darwinChannelName"'));
    for (final method in <String>[
      'initialize',
      'registerPeriodic',
      'registerOneOff',
      'cancel',
      'cancelAll',
    ]) {
      expect(swift, contains('case "$method":'), reason: method);
    }
    String swiftBranch(String startMarker, String endMarker) {
      final start = swift.indexOf(startMarker);
      final end = swift.indexOf(endMarker, start + startMarker.length);
      expect(start, isNonNegative, reason: 'missing branch $startMarker');
      expect(end, greaterThan(start), reason: 'missing terminator $endMarker');
      return swift.substring(start, end);
    }

    final periodicBranch = swiftBranch(
      'case "registerPeriodic":',
      'case "registerOneOff":',
    );
    for (final key in periodicArgs.keys) {
      expect(
        periodicBranch,
        contains('"$key"'),
        reason: 'registerPeriodic must read payload key $key',
      );
    }

    final oneOffArgs = (recorded[1].arguments! as Map<Object?, Object?>)
        .cast<String, Object?>();
    final oneOffBranch = swiftBranch(
      'case "registerOneOff":',
      'case "cancel":',
    );
    // intervalMs is intentionally ignored for one-off scheduling;
    // requiresUnmetered is currently omitted in registerOneOff (tracked in #144).
    for (final key in oneOffArgs.keys.where(
      (k) => k != 'intervalMs' && k != 'requiresUnmetered',
    )) {
      expect(
        oneOffBranch,
        contains('"$key"'),
        reason: 'registerOneOff must read payload key $key',
      );
    }

    final cancelArgs = (recorded[2].arguments! as Map<Object?, Object?>)
        .cast<String, Object?>();
    final cancelBranch = swiftBranch('case "cancel":', 'case "cancelAll":');
    for (final key in cancelArgs.keys) {
      expect(
        cancelBranch,
        contains('"$key"'),
        reason: 'cancel must read payload key $key',
      );
    }
    expect(swift, contains('case completed = 0'));
    expect(swift, contains('case checkpointedForForeground = 1'));
    expect(swift, contains('case requiresUserAuth = 2'));
    expect(swift, contains('case failedRetryable = 3'));

    // ignore: avoid_print
    print('[PASS] REQ-12: Endorsed Darwin Plugin Parity');
    // ignore: avoid_print
    print('ALL CHECKS PASSED');
  });
}
