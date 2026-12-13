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

/// Boots a real [ZuraffaBootstrap] over in-memory persistence, so the runner
/// tests exercise the production artifact instead of a mock (the class is
/// `final` and has a private constructor, so there is nothing to fake).
Future<Result<ZuraffaBootstrap, AppFailure>> _boot({
  List<ZfaModule> modules = const <ZfaModule>[],
}) {
  return ZuraffaBootstrap.run(
    descriptors: const <ZorphyEntityDescriptor>[],
    modules: modules,
    persistence: ZfaPersistenceDescriptor.inMemory(),
  );
}

/// A module whose start/stop calls are observable, so a runner test can prove
/// the bootstrap it owns is started and disposed.
final class _TrackingModule extends ZfaModule {
  _TrackingModule(this.id);

  @override
  final String id;

  int starts = 0;

  int stops = 0;

  @override
  Future<Result<void, AppFailure>> start(ZfaContext context) async {
    starts++;
    return const Result<void, AppFailure>.ok(null);
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

/// A controller that answers `dispatch` with `Ok(null)` and owns one signal,
/// so the harness never needs a generated feature to prove the bridge hands a
/// controller down and rebuilds on its state. It records what it was asked to
/// do, so ownership and dispatch tests can assert on it.
final class _StubController
    extends ZfaController<Object, ZorphyIntentBase, Object> {
  _StubController(Object owner) : _state = ZfaSignal<Object>(owner, 'first');

  final ZfaSignal<Object> _state;

  bool disposed = false;

  ZfaContext? lastContext;

  ZorphyIntentBase? lastIntent;

  @override
  ZfaSignal<Object> get state => _state;

  @override
  Future<Result<Object?, AppFailure>> dispatch(
    ZorphyIntentBase intent,
    ZfaContext ctx,
  ) async {
    lastIntent = intent;
    lastContext = ctx;
    return const Result<Object?, AppFailure>.ok(null);
  }

  @override
  void dispose() {
    disposed = true;
  }
}

final class _StubIntent implements ZorphyIntentBase {
  @override
  String intentDigest() => 'stub-intent';
}

/// Reads the nearest [CleanView] context in `didChangeDependencies`, so a
/// parent rebuild that does NOT notify dependents leaves
/// [dependencyChanges] unchanged.
final class _ContextProbe extends StatefulWidget {
  const _ContextProbe();

  @override
  State<_ContextProbe> createState() => _ContextProbeState();
}

final class _ContextProbeState extends State<_ContextProbe> {
  int dependencyChanges = 0;

  String? traceId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    dependencyChanges++;
    traceId = CleanView.of(context).traceId;
  }

  @override
  Widget build(BuildContext context) => const Text('probe');
}

/// Reads the nearest [ZfaScope] int in `didChangeDependencies`, counting the
/// notifications the scope actually sends.
final class _ScopeProbe extends StatefulWidget {
  const _ScopeProbe();

  @override
  State<_ScopeProbe> createState() => _ScopeProbeState();
}

final class _ScopeProbeState extends State<_ScopeProbe> {
  int dependencyChanges = 0;

  int? value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    dependencyChanges++;
    value = ZfaScope.of<int>(context);
  }

  @override
  Widget build(BuildContext context) => Text('$value');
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

      testWidgets(
        'inherits the ancestor context without churning the scope on rebuild',
        (tester) async {
          final outer = ZfaContext.root(traceId: 'outer-trace');
          late void Function() rebuildParent;
          await _pump(
            tester,
            StatefulBuilder(
              builder: (context, setState) {
                rebuildParent = () => setState(() {});
                return CleanView<String>(
                  context: outer,
                  slice: const AsyncSliceReady<String>(data: 'outer'),
                  ready: (_, _) => CleanView<String>(
                    slice: const AsyncSliceReady<String>(data: 'inner'),
                    ready: (_, _) => const _ContextProbe(),
                  ),
                );
              },
            ),
          );

          final probe = tester.state<_ContextProbeState>(
            find.byType(_ContextProbe),
          );
          expect(probe.traceId, 'outer-trace');
          final changes = probe.dependencyChanges;

          rebuildParent();
          await tester.pump();

          expect(probe.traceId, 'outer-trace');
          expect(
            probe.dependencyChanges,
            changes,
            reason:
                'the _ZfaContextScope must not notify dependents when the '
                'context identity is unchanged',
          );
        },
      );

      testWidgets('scopes its explicit context for the subtree', (
        tester,
      ) async {
        final scoped = ZfaContext.root(traceId: 'explicit-trace');
        late ZfaContext seen;
        await _pump(
          tester,
          CleanView<String>(
            context: scoped,
            slice: const AsyncSliceReady<String>(data: 'x'),
            ready: (_, _) => Builder(
              builder: (context) {
                seen = CleanView.of(context);
                return const Text('scoped');
              },
            ),
          ),
        );

        expect(seen.traceId, 'explicit-trace');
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

      testWidgets('create builds once and disposes its controller on unmount', (
        tester,
      ) async {
        final created = <_StubController>[];
        late void Function() rebuildParent;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = () => setState(() {});
              return ControlledWidget<_StubController>.create(
                create: (_) {
                  final controller = _StubController(Object());
                  created.add(controller);
                  return controller;
                },
                builder: (_, _) => const Text('owned'),
              );
            },
          ),
        );

        expect(created, hasLength(1));
        expect(created.single.disposed, isFalse);

        rebuildParent();
        await tester.pump();
        expect(created, hasLength(1), reason: 'create must run exactly once');

        await tester.pumpWidget(const SizedBox());
        expect(created.single.disposed, isTrue);
      });

      testWidgets('create may read inherited widgets', (tester) async {
        late int seen;
        await _pump(
          tester,
          ZfaScope<int>(
            value: 11,
            child: ControlledWidget<_StubController>.create(
              create: (context) {
                // `initState` forbids this call; `didChangeDependencies`
                // allows it, which is where the bridge builds the controller.
                seen = ZfaScope.of<int>(context);
                return _StubController(Object());
              },
              builder: (_, _) => const Text('ok'),
            ),
          ),
        );

        expect(seen, 11);
      });

      testWidgets('value never disposes the parent controller on unmount', (
        tester,
      ) async {
        final controller = _StubController(Object());
        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: controller,
            builder: (_, _) => const Text('borrowed'),
          ),
        );

        await tester.pumpWidget(const SizedBox());

        expect(controller.disposed, isFalse);
      });

      testWidgets('value never disposes the parent controller on a swap', (
        tester,
      ) async {
        final first = _StubController(Object());
        final second = _StubController(Object());
        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: first,
            builder: (_, _) => const Text('first'),
          ),
        );

        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: second,
            builder: (_, _) => const Text('second'),
          ),
        );
        await tester.pumpWidget(const SizedBox());

        expect(first.disposed, isFalse);
        expect(second.disposed, isFalse);
      });

      testWidgets('dispatch defaults to the CleanView context', (tester) async {
        final scoped = ZfaContext.root(traceId: 'dispatch-trace');
        final controller = _StubController(Object());
        late BuildContext inner;
        await _pump(
          tester,
          CleanView<String>(
            context: scoped,
            slice: const AsyncSliceReady<String>(data: 'x'),
            ready: (_, _) => ControlledWidget<_StubController>.value(
              controller: controller,
              builder: (_, _) => Builder(
                builder: (context) {
                  inner = context;
                  return const Text('inner');
                },
              ),
            ),
          ),
        );

        final intent = _StubIntent();
        await ControlledWidget.dispatch<_StubController>(inner, intent);

        expect(controller.lastIntent, same(intent));
        expect(controller.lastContext?.traceId, 'dispatch-trace');
        expect(
          identical(controller.lastContext?.cancellation, scoped.cancellation),
          isTrue,
          reason: 'dispatch must propagate the scoped cancellation token',
        );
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

      testWidgets('of throws FlutterError with no scope', (tester) async {
        late BuildContext bare;
        await _pump(
          tester,
          Builder(
            builder: (context) {
              bare = context;
              return const SizedBox();
            },
          ),
        );

        expect(() => ZfaScope.of<String>(bare), throwsFlutterError);
      });

      testWidgets('updateShouldNotify only fires on a value change', (
        tester,
      ) async {
        await _pump(
          tester,
          const ZfaScope<int>(value: 1, child: _ScopeProbe()),
        );
        final probe = tester.state<_ScopeProbeState>(find.byType(_ScopeProbe));
        expect(probe.value, 1);
        final changes = probe.dependencyChanges;

        await _pump(
          tester,
          // Non-const outer scope: a *distinct* instance carrying an equal
          // value, so `Element.updateChild` does not short-circuit on widget
          // identity and `updateShouldNotify` is actually consulted. A
          // canonicalized const widget would never reach it.
          ZfaScope<int>(value: int.parse('1'), child: const _ScopeProbe()),
        );
        expect(
          probe.dependencyChanges,
          changes,
          reason: 'an equal value must not notify dependents',
        );

        await _pump(
          tester,
          const ZfaScope<int>(value: 2, child: _ScopeProbe()),
        );
        expect(probe.dependencyChanges, changes + 1);
        expect(probe.value, 2);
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

      testWidgets('isolates its rebuild to exactly one builder call', (
        tester,
      ) async {
        final signal = ZfaSignal<int>(Object(), 0);
        var builds = 0;
        await _pump(
          tester,
          ZfaSignalBuilder<int>(
            signal: signal,
            builder: (_, value) {
              builds++;
              return Text('$value');
            },
          ),
        );
        expect(builds, 1);

        signal.value = 1;
        await tester.pump();

        expect(builds, 2, reason: 'one write must rebuild exactly once');
      });

      testWidgets('watches its effect and releases it on unmount', (
        tester,
      ) async {
        final signal = ZfaSignal<int>(Object(), 0);
        await _pump(
          tester,
          ZfaSignalBuilder<int>(
            signal: signal,
            builder: (_, value) => Text('$value'),
          ),
        );
        final state = tester.state<ZfaSignalBuilderState<int>>(
          find.byType(ZfaSignalBuilder<int>),
        );
        final detector = state.leakDetector();
        expect(detector.watchedCount, 1);

        final whileMounted = await detector.verify(() async {});
        expect(whileMounted.watchedCount, 1);
        expect(whileMounted.retainedCount, 1, reason: 'the effect is alive');

        await tester.pumpWidget(const SizedBox());

        expect(detector.watchedCount, 0);
        // A write after unmount must not reach a disposed effect: if the
        // effect were still subscribed, its callback would `setState` on the
        // disposed state and throw.
        expect(
          () => signal.value = 1,
          returnsNormally,
          reason: 'a write after unmount must not reach disposed state',
        );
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

      testWidgets('funnels FlutterError and restores the handler', (
        tester,
      ) async {
        final original = FlutterError.onError;
        final forwarded = <FlutterErrorDetails>[];
        final previousHandler = forwarded.add;
        FlutterError.onError = previousHandler;

        AppFailure? seen;
        await _pump(
          tester,
          FlutterUncaughtErrorBridge(
            onFailure: (failure) => seen = failure,
            child: const Text('leaf'),
          ),
        );
        expect(FlutterError.onError, isNot(same(previousHandler)));

        FlutterError.reportError(
          FlutterErrorDetails(exception: StateError('boom')),
        );

        expect(seen, isNotNull);
        expect(forwarded, hasLength(1));

        await tester.pumpWidget(const SizedBox());
        expect(FlutterError.onError, same(previousHandler));

        // The test binding asserts the handler is back to its own before the
        // teardown runs, so restore it here, not in addTearDown.
        FlutterError.onError = original;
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

      testWidgets('mounts a router without a builder', (tester) async {
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: _boot,
            router: (_, _) => const Text('routed'),
            loading: (_) => const Text('loading'),
          ),
        );

        expect(find.text('loading'), findsOneWidget);
        await tester.pumpAndSettle();

        expect(find.text('routed'), findsOneWidget);
      });

      testWidgets('retry boots again after a failed bootstrap', (tester) async {
        var calls = 0;
        final module = _TrackingModule('retry');
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () async {
              calls++;
              if (calls == 1) {
                return Result.err(
                  AppFailure.notFound(message: 'first boot failed'),
                );
              }
              return _boot(modules: <ZfaModule>[module]);
            },
            builder: (_, _) => const Text('ready'),
            error: (_, failure, retry) =>
                GestureDetector(onTap: retry, child: Text(failure.message)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('first boot failed'), findsOneWidget);

        await tester.tap(find.text('first boot failed'));
        await tester.pumpAndSettle();

        expect(calls, 2);
        expect(find.text('ready'), findsOneWidget);
        expect(module.starts, 1);
      });

      testWidgets('disposes its bootstrap on unmount', (tester) async {
        final module = _TrackingModule('unmount');
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () => _boot(modules: <ZfaModule>[module]),
            builder: (_, _) => const Text('ready'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ready'), findsOneWidget);
        expect(module.starts, 1);

        await tester.pumpWidget(const SizedBox());
        await tester.pump();

        expect(module.stops, 1);
      });

      test('bootstrap dispose is idempotent', () async {
        final module = _TrackingModule('dispose');
        final bootstrap = (await _boot(
          modules: <ZfaModule>[module],
        )).valueOrNull!;

        await bootstrap.dispose();
        await bootstrap.dispose();

        expect(module.stops, 1);
      });
    });
  });
}
