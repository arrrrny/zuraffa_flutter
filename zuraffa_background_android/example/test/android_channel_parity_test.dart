import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: unused_import
import 'package:zuraffa_background_android/zuraffa_background_android.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
import 'package:zuraffa_core/durable.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Channel name and payload keys mirrored from
  // zuraffa_background_android/android/src/main/kotlin/dev/arrrrny/zuraffa_background/
  // ZuraffaBackgroundPlugin.kt and BackgroundWorkScheduler.kt.
  const androidChannelName = 'zuraffa_background';
  const expectedWorkPrefix = 'zuraffa_background:';
  const channel = MethodChannel(androidChannelName);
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

  test('REQ-11: Android MethodChannel contract parity', () async {
    expect(MethodChannelZfaBackgroundPlatform.channelName, androidChannelName);
    final platform = MethodChannelZfaBackgroundPlatform(channel: channel);
    await platform.initialize();

    const desc = BackgroundScheduleDesc(
      id: 'sync-android',
      taskName: 'sync-outbox',
      interval: Duration(minutes: 15),
      initialDelay: Duration(seconds: 5),
      requiresNetwork: true,
      requiresUnmetered: false,
      requiresCharging: true,
      backoffPolicy: ZfaBackgroundBackoffPolicy.exponential,
    );
    await platform.registerPeriodic(desc);
    await platform.registerOneOff(desc);
    await platform.cancel('sync-android');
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
    expect(
      '$expectedWorkPrefix${periodicArgs['id']}',
      'zuraffa_background:sync-android',
    );
    expect(periodicArgs['backoffPolicy'], 2);
    expect(recorded[2].arguments, <String, Object?>{'id': 'sync-android'});
    expect(recorded[3].arguments, <String, Object?>{});

    // Source-level parity with the Kotlin plugin (not executable offline).
    const kotlinDir =
        '../android/src/main/kotlin/dev/arrrrny/zuraffa_background';
    final plugin = File('$kotlinDir/ZuraffaBackgroundPlugin.kt')
        .readAsStringSync();
    final scheduler = File('$kotlinDir/BackgroundWorkScheduler.kt')
        .readAsStringSync();
    expect(plugin, contains('MethodChannel(messenger, "$androidChannelName")'));
    for (final method in <String>[
      'initialize',
      'registerPeriodic',
      'registerOneOff',
      'cancel',
      'cancelAll',
    ]) {
      expect(plugin, contains('"$method" ->'), reason: method);
    }
    String kotlinBranch(String startMarker, String endMarker) {
      final start = plugin.indexOf(startMarker);
      final end = plugin.indexOf(endMarker, start + startMarker.length);
      expect(start, isNonNegative, reason: 'missing branch $startMarker');
      expect(end, greaterThan(start), reason: 'missing terminator $endMarker');
      return plugin.substring(start, end);
    }

    final periodicBranch = kotlinBranch(
      '"registerPeriodic" ->',
      '"registerOneOff" ->',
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
    final oneOffBranch = kotlinBranch('"registerOneOff" ->', '"cancel" ->');
    for (final key in oneOffArgs.keys.where((k) => k != 'intervalMs')) {
      expect(
        oneOffBranch,
        contains('"$key"'),
        reason: 'registerOneOff must read payload key $key',
      );
    }

    final cancelArgs = (recorded[2].arguments! as Map<Object?, Object?>)
        .cast<String, Object?>();
    final cancelBranch = kotlinBranch('"cancel" ->', '"cancelAll" ->');
    for (final key in cancelArgs.keys) {
      expect(
        cancelBranch,
        contains('"$key"'),
        reason: 'cancel must read payload key $key',
      );
    }
    expect(scheduler, contains('WORK_TAG = "zuraffa_background"'));
    expect(scheduler, contains(r'"$WORK_TAG:$id"'));
    expect(scheduler, contains('OUTCOME_COMPLETED = 0'));
    expect(scheduler, contains('OUTCOME_FAILED_RETRYABLE = 3'));

    // ignore: avoid_print
    print('[PASS] REQ-11: Endorsed Android Plugin Parity');
    // ignore: avoid_print
    print('ALL CHECKS PASSED');
  });
}
