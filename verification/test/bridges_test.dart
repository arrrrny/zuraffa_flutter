// Behaviour contract for the emitted Layer 3 bridges (issue #36).
//
// `lib/` is emitted by zuraffa_codegen, so this harness is the facade's
// behavioural gate: it asserts what the emitted bridges DO (delegate to their
// builder with their own BuildContext, compose, rebuild on a new builder,
// propagate builder exceptions) rather than how the generator writes them.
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

Widget _leaf(BuildContext _) => const Text('leaf');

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

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

/// Every emitted bridge, keyed by the class name the barrel exports.
final Map<String, Widget Function(WidgetBuilder)> _bridges =
    <String, Widget Function(WidgetBuilder)>{
      'CleanView': (builder) => CleanView(builder: builder),
      'ControlledWidget': (builder) => ControlledWidget(builder: builder),
      'ZfaSignalBuilder': (builder) => ZfaSignalBuilder(builder: builder),
      'ZuraffaAppRunner': (builder) => ZuraffaAppRunner(builder: builder),
      'FlutterUncaughtErrorBridge': (builder) =>
          FlutterUncaughtErrorBridge(builder: builder),
    };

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
      // A sixth bridge emitted by zuraffa_codegen must fail this harness
      // until it is added to `_bridges` (and tools/flutter_smoke_gate.sh):
      // every per-bridge test below iterates the map, so an uncovered bridge
      // would otherwise pass silently (review of PR #39).
      final emitted = _emittedBridgeClasses();
      expect(
        _bridges.keys.toSet(),
        emitted,
        reason:
            'the emitted bridge set changed: add the new bridge to '
            '`_bridges` here and to tools/flutter_smoke_gate.sh',
      );
    });

    for (final entry in _bridges.entries) {
      final name = entry.key;
      final create = entry.value;

      testWidgets('$name delegates to its builder exactly once', (
        tester,
      ) async {
        var calls = 0;
        late BuildContext seen;
        await _pump(
          tester,
          create((context) {
            calls++;
            seen = context;
            return const Text('leaf');
          }),
        );

        expect(find.text('leaf'), findsOneWidget);
        expect(calls, 1);
        // The builder runs with the bridge's own element context, not an
        // outer one: that is what lets a future bridge read or scope state.
        expect(seen.widget.runtimeType.toString(), name);
        expect(seen.mounted, isTrue);
      });

      testWidgets('$name rebuilds when handed a new builder', (tester) async {
        await _pump(tester, create((_) => const Text('one')));
        expect(find.text('one'), findsOneWidget);

        await _pump(tester, create((_) => const Text('two')));
        expect(find.text('two'), findsOneWidget);
        expect(find.text('one'), findsNothing);
      });

      testWidgets('$name propagates a builder exception out of the frame', (
        tester,
      ) async {
        await _pump(tester, create((_) => throw StateError('builder failed')));

        expect(tester.takeException(), isStateError);
      });

      test('$name is a StatelessWidget', () {
        expect(create(_leaf), isA<StatelessWidget>());
      });
    }

    testWidgets('all five bridges compose in one tree', (tester) async {
      await _pump(
        tester,
        CleanView(
          builder: (_) => ControlledWidget(
            builder: (_) => ZfaSignalBuilder(
              builder: (_) => ZuraffaAppRunner(
                builder: (_) => FlutterUncaughtErrorBridge(builder: _leaf),
              ),
            ),
          ),
        ),
      );

      expect(find.text('leaf'), findsOneWidget);
      expect(find.byType(CleanView), findsOneWidget);
      expect(find.byType(ControlledWidget), findsOneWidget);
      expect(find.byType(ZfaSignalBuilder), findsOneWidget);
      expect(find.byType(ZuraffaAppRunner), findsOneWidget);
      expect(find.byType(FlutterUncaughtErrorBridge), findsOneWidget);
    });

    test('every bridge is const-constructible', () {
      const bridges = <Widget>[
        CleanView(builder: _leaf),
        ControlledWidget(builder: _leaf),
        ZfaSignalBuilder(builder: _leaf),
        ZuraffaAppRunner(builder: _leaf),
        FlutterUncaughtErrorBridge(builder: _leaf),
      ];

      expect(bridges, hasLength(5));
    });
  });
}
