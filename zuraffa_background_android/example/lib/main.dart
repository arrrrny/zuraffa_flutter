import 'package:flutter/widgets.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
// ignore: unused_import
import 'package:zuraffa_background_android/zuraffa_background_android.dart';

/// Minimal showcase entrypoint for `zuraffa_background_android`.
///
/// The offline MethodChannel contract parity verification lives in
/// `test/android_channel_parity_test.dart`.
void main() {
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        'zuraffa_background_android channel: '
        '${MethodChannelZfaBackgroundPlatform.channelName}',
      ),
    ),
  );
}
