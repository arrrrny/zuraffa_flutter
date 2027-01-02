import 'dart:io';

import 'package:test/test.dart';

/// `android/build.gradle` is the Android package's published manifest. Its
/// version must equal the package version in `pubspec.yaml`, or the published
/// artifact drifts from the source package (issue #164).
void main() {
  final pubspecVersion = _firstMatch(
    File('pubspec.yaml').readAsStringSync(),
    RegExp(r'^version:\s*(\S+)', multiLine: true),
  );
  final gradle = File('android/build.gradle').readAsStringSync();
  final gradleVersion = _firstMatch(
    gradle,
    RegExp(r'^version\s*=\s*"([^"]+)"', multiLine: true),
  );

  test('android/build.gradle version equals the package version', () {
    expect(
      gradleVersion,
      isNotNull,
      reason: 'android/build.gradle must declare a version',
    );
    expect(
      gradleVersion,
      equals(pubspecVersion),
      reason: 'build.gradle version $gradleVersion != pubspec $pubspecVersion',
    );
  });
}

String? _firstMatch(String text, RegExp re) {
  final match = re.firstMatch(text);
  return match?.group(1);
}
