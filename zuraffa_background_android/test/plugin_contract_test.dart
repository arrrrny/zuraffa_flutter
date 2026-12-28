import 'dart:io';

import 'package:test/test.dart';

/// The Android implementation is native-only (its Dart entrypoint is a bare
/// `library;`), so its Dart-side gate pins the plugin contract the Flutter
/// tooling resolves: the pubspec's declared plugin class and package must
/// exist in the Kotlin source, bind the family's method channel, and keep the
/// native unit suite in place.
void main() {
  final pluginSource = File(
    'android/src/main/kotlin/dev/arrrrny/zuraffa_background/'
    'ZuraffaBackgroundPlugin.kt',
  );
  final nativeTest = File(
    'android/src/test/kotlin/dev/arrrrny/zuraffa_background/'
    'BackgroundWorkSchedulerTest.kt',
  );

  test('pubspec endorses the Android plugin class and package', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('package: dev.arrrrny.zuraffa_background'));
    expect(pubspec, contains('pluginClass: ZuraffaBackgroundPlugin'));
  });

  test('entrypoint library file exists', () {
    expect(File('lib/zuraffa_background_android.dart').existsSync(), isTrue);
  });

  test('native plugin defines the class and binds the family channel', () {
    expect(pluginSource.existsSync(), isTrue);
    final source = pluginSource.readAsStringSync();
    expect(source, contains('class ZuraffaBackgroundPlugin'));
    expect(source, contains('MethodChannel(messenger, "zuraffa_background")'));
    expect(source, contains('override fun onMethodCall'));
  });

  test('native unit suite exists', () {
    expect(nativeTest.existsSync(), isTrue);
  });
}
