// Regression test for the long-press hold path (zuraffa_flutter#110 / review F4).
//
// `ZfaFlutterXrayDriver.longPress` holds the pointer down through
// `kLongPressTimeout` (500 ms) before release. Under `flutter test`'s fake
// async the clock is frozen, so the `Future.delayed` hold only completes when
// the test advances it — an explicit timed `tester.pump` is required. This
// test holds, advances the clock past the hold, releases, and asserts the
// long-press recognizer fired exactly once.
//
// `package:flutter/material.dart` is deprecated in favour of `material_ui` on
// this SDK line; this test drives the driver through the MaterialApp/Scaffold
// harness and imports `package:material_ui/material_ui.dart` (the SDK's
// replacement entrypoint — already a dev_dependency and the import the emitted
// E2E test uses) instead, so no file-level suppression is needed.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter_testing.dart';

void main() {
  testWidgets('longPress holds through kLongPressTimeout then releases', (
    tester,
  ) async {
    var longPressCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('contract:host.longpress'),
              onPressed: () {},
              onLongPress: () => longPressCount++,
              child: const Text('hold'),
            ),
          ),
        ),
      ),
    );
    final driver = const ZfaFlutterXrayDriver();
    final future = driver.longPress('host.longpress');
    // Advance the fake-async clock past the hold so the driver's
    // Future.delayed(kLongPressTimeout) completes and the release fires.
    await tester.pump(const Duration(milliseconds: 700));
    await future;
    expect(
      longPressCount,
      1,
      reason: 'longPress should fire once after the hold',
    );
  });
}
