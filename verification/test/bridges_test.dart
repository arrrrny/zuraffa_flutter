// Behaviour contract for the emitted Layer 3 bridges (issue #36).
//
// `lib/` is emitted by zuraffa_codegen, so this harness is the facade's
// behavioural gate: it asserts what the emitted bridges DO (render the slot the
// slice is in, hand their controller to the builder, rebuild on a signal write,
// compose, surface a failed bootstrap) rather than how the generator writes
// them.
//
// It is a sibling package because the root pubspec is emitter-owned: the
// emitter drops `dev_dependencies` on every emit, so `flutter_test` cannot be
// declared in the facade package itself.
//
// Deliberately `flutter/widgets.dart` only, matching the emitted bridges: the
// v8 facade has no Material dependency, so the gate must not acquire one.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

/// The bridge classes the facade emits, derived from the bridge files in
/// lib/src/bridges/ so a newly emitted bridge cannot slip in untested.
Set<String> _emittedBridgeClasses() {
  // The harness is a sibling package, so '../lib/src/bridges/' reaches the
  // facade's bridge directory from this test file's location.
  final bridgesDir = Directory('../lib/src/bridges');
  if (!bridgesDir.existsSync()) {
    throw StateError(
      'lib/src/bridges/ not found — run from verification/ root',
    );
  }
  return bridgesDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) {
        final base = f.uri.pathSegments.last.replaceFirst('.dart', '');
        return _pascalCase(base);
      })
      .toSet();
}

String _pascalCase(String snake) => snake
    .split('_')
    .map((part) => part[0].toUpperCase() + part.substring(1))
    .join();

/// The bridge classes this harness exercises. A sixth bridge emitted by
/// zuraffa_codegen must fail `covers every emitted bridge` until it is added
/// here (and to tools/flutter_smoke_gate.sh).
const Set<String> _coveredBridgeClasses = <String>{
  'CleanView',
  'ControlledWidget',
  'FlutterUncaughtErrorBridge',
  'ZfaScope',
  'ZfaSignalBuilder',
  'ZuraffaAppRunner',
};

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

/// A controller that answers `dispatch` with `Ok(null)` and owns one signal,
/// so the harness never needs a generated feature to prove the bridge hands a
/// controller down and rebuilds on its state.
final class _StubController
    extends ZfaController<Object, ZorphyIntentBase, Object> {
  _StubController(Object owner) : _state = ZfaSignal<Object>(owner, 'first');

  final ZfaSignal<Object> _state;

  @override
  ZfaSignal<Object> get state => _state;

  @override
  Future<Result<Object?, AppFailure>> dispatch(
    ZorphyIntentBase intent,
    ZfaContext ctx,
  ) async => const Result<Object?, AppFailure>.ok(null);

  @override
  void dispose() {}
}

void main() {
  group('barrel', () {
    test('re-exports the zuraffa core surface', () {
      final Result<int, AppFailure> ok = const Result.ok(30);
      final Result<int, AppFailure> err = Result.err(
        AppFailure.notFound(message: 'missing'),
      );

      expect(ok.isOk, isTrue);
      expect(err.isErr, isTrue);
      expect(err.errorOrNull?.message, 'missing');
    });
  });

  group('bridges', () {
    test('covers every emitted bridge', () {
      expect(
        _coveredBridgeClasses,
        _emittedBridgeClasses(),
        reason:
            'the emitted bridge set changed: exercise the new bridge here '
            'and in tools/flutter_smoke_gate.sh',
      );
    });

    group('CleanView', () {
      testWidgets('renders the ready slot for a ready slice', (tester) async {
        await _pump(
          tester,
          CleanView<String>(
            slice: const AsyncSliceReady<String>(data: 'payload'),
            ready: (_, data) => Text(data),
          ),
        );

        expect(find.text('payload'), findsOneWidget);
      });

      testWidgets('renders the loading slot while loading', (tester) async {
        await _pump(
          tester,
          CleanView<String>(
            slice: const AsyncSliceLoading<String>(),
            ready: (_, data) => Text(data),
            loading: (_) => const Text('loading'),
          ),
        );

        expect(find.text('loading'), findsOneWidget);
      });

      testWidgets('renders the empty slot for an idle slice', (tester) async {
        await _pump(
          tester,
          CleanView<String>(
            slice: const AsyncSliceIdle<String>(),
            ready: (_, data) => Text(data),
            empty: (_) => const Text('empty'),
          ),
        );

        expect(find.text('empty'), findsOneWidget);
      });

      testWidgets('renders the error slot for a failed slice', (tester) async {
        await _pump(
          tester,
          CleanView<String>(
            slice: AsyncSliceFailed<String>(
              failure: AppFailure.notFound(message: 'gone'),
            ),
            ready: (_, data) => Text(data),
            error: (_, failure) => Text(failure.message),
          ),
        );

        expect(find.text('gone'), findsOneWidget);
      });
    });

    group('ControlledWidget', () {
      testWidgets('hands its controller to the builder', (tester) async {
        final owner = Object();
        final controller = _StubController(owner);
        Object? seen;
        await _pump(
          tester,
          ControlledWidget<
            ZfaController<Object, ZorphyIntentBase, Object>
          >.value(
            controller: controller,
            builder: (_, c) {
              seen = c;
              return const Text('controlled');
            },
          ),
        );

        expect(find.text('controlled'), findsOneWidget);
        expect(seen, same(controller));
      });

      testWidgets('rebuilds the builder when the controller state changes', (
        tester,
      ) async {
        final owner = Object();
        final controller = _StubController(owner);
        await _pump(
          tester,
          ControlledWidget<
            ZfaController<Object, ZorphyIntentBase, Object>
          >.value(
            controller: controller,
            builder: (_, c) => Text('${c.state.value}'),
          ),
        );
        expect(find.text('first'), findsOneWidget);

        controller.state.value = 'second';
        await tester.pump();

        expect(find.text('second'), findsOneWidget);
      });
    });

    group('ZfaScope', () {
      testWidgets('of reads the value the nearest scope carries', (
        tester,
      ) async {
        late String seen;
        await _pump(
          tester,
          ZfaScope<String>(
            value: 'scoped',
            child: Builder(
              builder: (context) {
                seen = ZfaScope.of<String>(context);
                return const Text('scope');
              },
            ),
          ),
        );

        expect(seen, 'scoped');
        expect(find.text('scope'), findsOneWidget);
      });

      testWidgets('maybeOf answers null outside a scope subtree', (
        tester,
      ) async {
        String? outside = 'unset';
        String? inside;
        await _pump(
          tester,
          Column(
            children: [
              Builder(
                builder: (context) {
                  outside = ZfaScope.maybeOf<String>(context);
                  return const Text('outside');
                },
              ),
              ZfaScope<int>(
                value: 7,
                child: Builder(
                  builder: (context) {
                    inside = ZfaScope.of<int>(context).toString();
                    return const Text('inside');
                  },
                ),
              ),
            ],
          ),
        );

        expect(outside, isNull);
        expect(inside, '7');
      });
    });

    group('ZfaSignalBuilder', () {
      testWidgets('rebuilds its subtree when the signal changes', (
        tester,
      ) async {
        final owner = Object();
        final signal = ZfaSignal<int>(owner, 0);
        await _pump(
          tester,
          ZfaSignalBuilder<int>(
            signal: signal,
            builder: (_, value) => Text('$value'),
          ),
        );
        expect(find.text('0'), findsOneWidget);

        signal.value = 40;
        await tester.pump();

        expect(find.text('40'), findsOneWidget);
      });
    });

    group('FlutterUncaughtErrorBridge', () {
      testWidgets('renders its child', (tester) async {
        await _pump(
          tester,
          const FlutterUncaughtErrorBridge(child: Text('leaf')),
        );

        expect(find.text('leaf'), findsOneWidget);
      });
    });

    group('ZuraffaAppRunner', () {
      testWidgets('shows the loading slot then the error slot', (tester) async {
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () async =>
                Result.err(AppFailure.notFound(message: 'no backend')),
            builder: (_, _) => const Text('ready'),
            loading: (_) => const Text('loading'),
            error: (_, failure, _) => Text(failure.message),
          ),
        );

        expect(find.text('loading'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(find.text('no backend'), findsOneWidget);
      });
    });
  });
}
