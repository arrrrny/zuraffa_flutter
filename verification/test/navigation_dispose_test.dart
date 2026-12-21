// Pins the amended acceptance item of arrrrny/zuraffa_flutter#83 (the
// upstream decision recorded on arrrrny/zuraffa_core#470):
//
// `ZfaRouterDelegate.dispose()` is `Future<void>`, matching
// `ZfaNavigationPort` (which `ChangeNotifier.dispose()` cannot express), and
// it disposes the `ChangeNotifier` synchronously BEFORE it awaits the state
// stream's close. A caller that cannot await (Flutter's `Router` disposes its
// delegate from a synchronous `State.dispose`) therefore still observes a
// fully disposed notifier the moment `dispose()` returns its future.
//
// The facade is emitted, so this contract is verified here, in the
// hand-written harness, rather than in the generated `test/` tree.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

void main() {
  ZfaDestination home() => ZfaDestination(
    name: 'home',
    path: '/',
    builder: (state) => const Text('home'),
  );

  ZfaRouterDelegate buildDelegate() => ZfaRouterDelegate(
    context: ZfaContext.root(),
    destinations: <ZfaDestination>[home()],
  );

  // A disposed ChangeNotifier rejects addListener by throwing: the current
  // `listen`-backed implementation raises a StateError, older Flutter
  // foundations raised a FlutterError. Either is proof of synchronous
  // disposal, so match the shared supertype rather than one message.
  final Matcher throwsDisposed = throwsA(isA<Error>());

  test('dispose returns Future<void> and disposes the notifier synchronously', () async {
    final delegate = buildDelegate();
    // The declared return type is the `ZfaNavigationPort` contract: the
    // assignment fails to compile if dispose ever narrows back to `void`.
    final Future<void> pending = delegate.dispose();
    expect(
      () => delegate.addListener(() {}),
      throwsDisposed,
      reason:
          'ChangeNotifier invariants must hold before the awaited stream close',
    );
    await pending;
  });

  test('a synchronous caller may discard the dispose future', () async {
    final delegate = buildDelegate();
    unawaited(delegate.dispose());
    expect(() => delegate.addListener(() {}), throwsDisposed);
    // Let the awaited stream close finish so the test leaves no pending work.
    await delegate.stateStream.drain<void>();
  });
}
