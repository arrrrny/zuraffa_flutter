import 'dart:io';

import 'package:test/test.dart';

/// The Darwin implementation is native-only (its Dart entrypoint is a bare
/// `library;`), so its Dart-side gate pins the plugin contract the Flutter
/// tooling resolves: the pubspec's declared plugin class and shared Darwin
/// source must exist in the Swift source, bind the family's method channel,
/// and keep the native unit suite in place.
void main() {
  final pluginSource = File('darwin/src/ZuraffaBackgroundPlugin.swift');
  final nativeTest = File('darwin/test/ZuraffaBackgroundPluginTests.swift');

  test('pubspec endorses the Darwin plugin class for iOS and macOS', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('ios:'));
    expect(pubspec, contains('macos:'));
    expect(pubspec, contains('pluginClass: ZuraffaBackgroundPlugin'));
    expect(pubspec, contains('sharedDarwinSource: true'));
  });

  test('entrypoint library file exists', () {
    expect(File('lib/zuraffa_background_darwin.dart').existsSync(), isTrue);
  });

  test('native plugin defines the class and binds the family channel', () {
    expect(pluginSource.existsSync(), isTrue);
    final source = pluginSource.readAsStringSync();
    expect(source, contains('class ZuraffaBackgroundPlugin'));
    expect(source, contains('static func register(with registrar'));
    expect(source, contains('FlutterMethodChannel(name: "zuraffa_background"'));
  });

  test('native unit suite exists', () {
    expect(nativeTest.existsSync(), isTrue);
  });

  test('issue #174: pre-launch hook and UNREGISTERED_ID gate present, lazy register gone', () {
    final source = pluginSource.readAsStringSync();
    // The fix exposes the pre-launch registration hook (AppDelegate.didFinishLaunchingWithOptions) ...
    expect(source, contains('registerTaskIdentifiers'));
    // ... and the channel returns a typed UNREGISTERED_ID instead of lazily
    // calling BGTaskScheduler.register after launch (the bug: the old
    // ensureHandlerRegistered registered on every schedule call).
    expect(source, contains('UNREGISTERED_ID'));
    expect(source, isNot(contains('ensureHandlerRegistered')));
  });
}
