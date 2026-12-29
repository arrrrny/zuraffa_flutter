import 'package:flutter/widgets.dart';
import 'package:zuraffa_background/zuraffa_background.dart';

/// Minimal showcase entrypoint for `zuraffa_background`.
///
/// The offline verification harness lives in
/// `test/zuraffa_background_example_test.dart` and exercises
/// [ZfaBackground], [JsonFileBackgroundStorage],
/// [MethodChannelZfaBackgroundPlatform], and [ZfaBackgroundModule] over a mock
/// `'zuraffa_background'` method channel.
void main() {
  final ZfaBackgroundSchedule sample = const ZfaBackgroundSchedule(
    id: 'sync-job',
    taskName: 'sync-outbox',
    interval: Duration(minutes: 15),
  );
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Text('zuraffa_background sample schedule: ${sample.id}'),
    ),
  );
}
