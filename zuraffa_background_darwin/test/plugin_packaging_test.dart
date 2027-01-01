import 'dart:io';

import 'package:test/test.dart';

/// `darwin/zuraffa_background_darwin.podspec` is the CocoaPods manifest. It
/// must carry the package version, tag the source with the v-prefixed tag, and
/// declare per-platform Flutter dependencies (`Flutter` for iOS,
/// `FlutterMacOS` for macOS) instead of the shared `Flutter/Flutter` and
/// `Flutter/Plugin` subspecs (issue #164).
void main() {
  final pubspecVersion = _firstMatch(
    File('pubspec.yaml').readAsStringSync(),
    RegExp(r'^version:\s*(\S+)', multiLine: true),
  );
  final podspec = File('darwin/zuraffa_background_darwin.podspec')
      .readAsStringSync();

  test('podspec version equals the package version', () {
    final version = _firstMatch(podspec, RegExp(r"s\.version\s*=\s*'([^']+)'"));
    expect(version, isNotNull, reason: 'podspec must declare s.version');
    expect(
      version,
      equals(pubspecVersion),
      reason: 'podspec version $version != pubspec $pubspecVersion',
    );
  });

  test('podspec tags the source with the v-prefixed version', () {
    // The `#` here is Ruby interpolation in the podspec, not Dart; the literal
    // text the manifest must carry is: tag: "v#{s.version}"
    expect(podspec, contains('tag: "v#{s.version}"'));
    expect(podspec, isNot(contains('tag: s.version.to_s')));
  });

  test('podspec declares per-platform Flutter dependencies', () {
    expect(podspec, contains("s.ios.dependency 'Flutter'"));
    expect(podspec, contains("s.osx.dependency 'FlutterMacOS'"));
    expect(podspec, isNot(contains("s.dependency 'Flutter/Flutter'")));
    expect(podspec, isNot(contains("s.dependency 'Flutter/Plugin'")));
  });

  test('podspec keeps its platforms and swift version', () {
    expect(podspec, contains(r"s.platforms = { ios: '13.0', osx: '10.15' }"));
    expect(podspec, contains(r"s.swift_version = '5.0'"));
  });
}

String? _firstMatch(String text, RegExp re) {
  final match = re.firstMatch(text);
  return match?.group(1);
}
