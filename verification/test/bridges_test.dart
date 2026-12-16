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

import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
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

/// The bridge classes this harness exercises. A newly emitted bridge fails
/// `covers every emitted bridge` until it is added here (and to
/// tools/flutter_smoke_gate.sh).
const Set<String> _coveredBridgeClasses = <String>{
  'CleanView',
  'ControlledWidget',
  'FlutterUncaughtErrorBridge',
  'ZfaAppLifecycleBridge',
  'ZfaAppVersionGate',
  'ZfaComputeBuilder',
  'ZfaConnectivityBanner',
  'ZfaFeatureFlagBuilder',
  'ZfaFlightRecorderTrigger',
  'ZfaFormField',
  'ZfaIntentShortcuts',
  'ZfaMarketScope',
  'ZfaPlatformMenuBar',
  'ZfaReactionListener',
  'ZfaScope',
  'ZfaSignalBuilder',
  'ZfaStoreQueryBuilder',
  'ZfaSyncStatusBuilder',
  'ZfaTaskProgressBuilder',
  'ZfaWindowScope',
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

final class _StubIntent implements ZorphyIntentBase {}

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

/// A market value the scope and service bridges share.
ZfaMarketContext _market({String countryCode = 'US'}) => ZfaMarketContext(
  languageTag: 'en-US',
  countryCode: countryCode,
  currencyCode: 'USD',
  timeZoneId: 'UTC',
  isRtl: false,
);

/// Reads the nearest [ZfaMarketScope] in `didChangeDependencies`, counting the
/// notifications the scope actually sends.
final class _MarketProbe extends StatefulWidget {
  const _MarketProbe();

  @override
  State<_MarketProbe> createState() => _MarketProbeState();
}

final class _MarketProbeState extends State<_MarketProbe> {
  int dependencyChanges = 0;

  String? countryCode;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    dependencyChanges++;
    countryCode = ZfaMarketScope.of(context).countryCode;
  }

  @override
  Widget build(BuildContext context) => Text('$countryCode');
}

/// Reads the nearest [ZfaWindowScope] in `didChangeDependencies`.
final class _WindowProbe extends StatefulWidget {
  const _WindowProbe();

  @override
  State<_WindowProbe> createState() => _WindowProbeState();
}

final class _WindowProbeState extends State<_WindowProbe> {
  int dependencyChanges = 0;

  String? windowId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    dependencyChanges++;
    windowId = ZfaWindowScope.of(context).windowId;
  }

  @override
  Widget build(BuildContext context) => Text('$windowId');
}

/// A minimal entity for the store/outbox bridges: they only ever hold it as
/// the type parameter, so `noSuchMethod` carries the rest of the zorphy
/// contract instead of a hand-written implementation of every member.
final class _FakeEntity implements ZorphyEntityBase<Object?> {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The only member [ZfaStoreQueryBuilder] uses is [watch]; the rest of the
/// adapter contract is unreachable from the bridge.
final class _FakeStoreAdapter<T extends ZorphyEntityBase<Object?>>
    implements ZfaStoreAdapter<T> {
  // Synchronous delivery keeps the harness deterministic: a listener's
  // setState lands before `add` returns, so one pump renders it.
  final StreamController<List<T>> changes = StreamController<List<T>>.broadcast(
    sync: true,
  );

  @override
  Stream<List<T>> watch({ZorphyFilter<T>? where}) => changes.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The outbox bridge only reads the queue length, so the codec is never asked
/// to encode or decode; each member fails loudly if that ever changes.
final class _FakeOutboxCodec implements ZfaOutboxCodec<_FakeEntity, Object?> {
  @override
  Map<String, Object?> encodeKey(Object? key) => throw UnimplementedError();

  @override
  Map<String, Object?> encodePatch(ZorphyPatch<_FakeEntity> patch) =>
      throw UnimplementedError();

  @override
  ZorphyBoundaryResult<Object?> decodeKey(Map<String, Object?> wire) =>
      throw UnimplementedError();

  @override
  ZorphyBoundaryResult<ZorphyPatch<_FakeEntity>> decodePatch(
    Map<String, Object?> wire,
  ) => throw UnimplementedError();
}

/// A storage whose only exercised read fails, so the builder's failure slice
/// is provable.
final class _ThrowingTaskStorage implements ZfaTaskStorage {
  @override
  Future<List<ZfaTaskRecord>> listIncompleteTasks() async {
    throw StateError('store down');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One pending outbox row, the shape [InMemoryOutboxStorage] queues.
ZfaOutboxEntry _outboxEntry(String id, int key) => ZfaOutboxEntry(
  entryId: id,
  entityType: 'FakeEntity',
  entityKeyWire: <String, Object?>{'id': key},
  requestId: 'request-$id',
  patchWire: const <String, Object?>{},
  createdAtMillis: 0,
);

/// A durable task row in [status], enough for the progress derivation.
ZfaTaskRecord _taskRecord(String id, ZfaTaskStatus status) => ZfaTaskRecord(
  taskId: id,
  taskName: 'job',
  taskVersion: 1,
  status: status,
  initialWireInput: const <String, Object?>{},
  ownerId: 'owner',
  leaseExpiresAtMillis: 0,
);

String _sliceLabel(AsyncSlice<List<_FakeEntity>> slice) {
  if (slice is AsyncSliceReady<List<_FakeEntity>>) {
    return 'ready:${slice.data.length}';
  }
  if (slice is AsyncSliceFailed<List<_FakeEntity>>) {
    return 'failed:${slice.failure.message}';
  }
  return 'loading';
}

String _syncLabel(AsyncSlice<ZfaSyncStatus> slice) {
  if (slice is AsyncSliceReady<ZfaSyncStatus>) {
    return 'pending:${slice.data.pending}';
  }
  if (slice is AsyncSliceFailed<ZfaSyncStatus>) {
    return 'failed:${slice.failure.message}';
  }
  return 'loading';
}

String _progressLabel(AsyncSlice<ZfaTaskProgress> slice) {
  if (slice is AsyncSliceReady<ZfaTaskProgress>) {
    final progress = slice.data;
    return 'total:${progress.total} running:${progress.running} '
        'waiting:${progress.waiting} fraction:${progress.fraction}';
  }
  if (slice is AsyncSliceFailed<ZfaTaskProgress>) {
    return 'failed:${slice.failure.message}';
  }
  return 'loading';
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
        final bootstrap = (await _boot(modules: <ZfaModule>[module]))
            .valueOrNull!;

        await bootstrap.dispose();
        await bootstrap.dispose();

        expect(module.stops, 1);
      });
    });

    group('ZfaAppLifecycleBridge', () {
      testWidgets('flushes on pause and runs the exit request', (tester) async {
        var pauses = 0;
        var exits = 0;
        final bootstrap = (await _boot()).valueOrNull!;
        await _pump(
          tester,
          ZfaAppLifecycleBridge(
            bootstrap: bootstrap,
            onPause: () async {
              pauses++;
            },
            onExitRequested: () async {
              exits++;
              return true;
            },
            child: const Text('leaf'),
          ),
        );
        expect(find.text('leaf'), findsOneWidget);

        if (tester.binding.lifecycleState != null) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
        }
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();

        expect(pauses, 1);

        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
        expect(exits, 1);

        await tester.pumpWidget(const SizedBox());
      });
    });

    group('ZfaAppVersionGate', () {
      testWidgets('renders the blocked slot until the version is supported', (
        tester,
      ) async {
        final gate = AppVersionGateService(
          market: _market(),
          currentVersion: '1.0.0',
          policy: const ZfaAppVersionPolicy(minimumSupportedVersion: '2.0.0'),
        );
        await _pump(
          tester,
          ZfaAppVersionGate(
            gate: gate,
            blocked: (_, status) => Text('blocked:${status.name}'),
            child: const Text('app'),
          ),
        );
        expect(find.text('blocked:forceUpgradeRequired'), findsOneWidget);

        gate.currentVersion = '2.0.0';
        await tester.pump();

        expect(find.text('app'), findsOneWidget);
      });
    });

    group('ZfaComputeBuilder', () {
      testWidgets('runs the work on the pool and rebuilds with its result', (
        tester,
      ) async {
        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: const InlineComputePool(),
            input: 2,
            work: (input) => input * 21,
            builder: (_, snapshot) => Text(
              snapshot.hasData
                  ? 'value:${snapshot.data!.valueOrNull}'
                  : 'loading',
            ),
          ),
        );
        expect(find.text('loading'), findsOneWidget);

        await tester.pump();

        expect(find.text('value:42'), findsOneWidget);
      });

      testWidgets('normalizes a throwing work callback into a failure', (
        tester,
      ) async {
        Result<int, AppFailure>? seen;
        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: const InlineComputePool(),
            input: 1,
            work: (_) => throw StateError('boom'),
            builder: (_, snapshot) {
              seen = snapshot.data;
              return const SizedBox();
            },
          ),
        );

        await tester.pump();

        expect(seen, isNotNull);
        expect(seen!.isErr, isTrue);
        expect(seen!.errorOrNull?.message, contains('boom'));
      });
    });

    group('ZfaConnectivityBanner', () {
      testWidgets('shows the offline banner and clears it when back online', (
        tester,
      ) async {
        final service = ZfaConnectivityService(
          initial: ZfaConnectivityState.offline,
        );
        await _pump(tester, ZfaConnectivityBanner(service: service));
        expect(find.text('Offline'), findsOneWidget);

        service.update(ZfaConnectivityState.wifi);
        await tester.pump();

        expect(find.text('Offline'), findsNothing);
      });

      testWidgets('builder overrides the default banner with the state', (
        tester,
      ) async {
        final service = ZfaConnectivityService(
          initial: ZfaConnectivityState.captivePortal,
        );
        await _pump(
          tester,
          ZfaConnectivityBanner(
            service: service,
            builder: (_, state) => Text('link:${state.name}'),
          ),
        );

        expect(find.text('link:captivePortal'), findsOneWidget);
      });
    });

    group('ZfaFeatureFlagBuilder', () {
      testWidgets('evaluates the flag and rebuilds on a new snapshot', (
        tester,
      ) async {
        final service = FeatureFlagService(
          market: _market(),
          defaults: const <ZfaFeatureFlag>[
            ZfaFeatureFlag(key: 'checkout', boolValue: true),
          ],
        );
        await _pump(
          tester,
          ZfaFeatureFlagBuilder(
            service: service,
            flag: 'checkout',
            orElse: false,
            builder: (_, value) => Text('checkout:$value'),
          ),
        );
        expect(find.text('checkout:true'), findsOneWidget);

        service.applySnapshot(const <ZfaFeatureFlag>[
          ZfaFeatureFlag(key: 'checkout', boolValue: false),
        ]);
        await tester.pump();

        expect(find.text('checkout:false'), findsOneWidget);
      });
    });

    group('ZfaFlightRecorderTrigger', () {
      testWidgets('records the error and restores the previous handler', (
        tester,
      ) async {
        final original = FlutterError.onError;
        final forwarded = <FlutterErrorDetails>[];
        final previousHandler = forwarded.add;
        FlutterError.onError = previousHandler;

        final recorder = ZfaFlightRecorder(
          clock: const ZfaSystemClock(),
          maxEntries: 8,
          maxBytes: 1 << 20,
        );
        await _pump(
          tester,
          ZfaFlightRecorderTrigger(
            recorder: recorder,
            traceId: 'trace-1',
            spanId: 'span-1',
            child: const Text('leaf'),
          ),
        );
        expect(find.text('leaf'), findsOneWidget);
        expect(FlutterError.onError, isNot(same(previousHandler)));

        FlutterError.reportError(
          FlutterErrorDetails(exception: StateError('boom')),
        );

        expect(forwarded, hasLength(1));
        expect(recorder.records, hasLength(1));
        expect(recorder.records.single.traceId, 'trace-1');
        expect(recorder.records.single.spanId, 'span-1');

        await tester.pumpWidget(const SizedBox());
        expect(FlutterError.onError, same(previousHandler));

        // The test binding asserts its own handler is back before teardown.
        FlutterError.onError = original;
      });
    });

    group('ZfaFormField', () {
      testWidgets('resolves the violation addressing its field', (
        tester,
      ) async {
        await _pump(
          tester,
          ZfaViolationScope(
            violations: const <FieldViolation>[
              FieldViolation(
                path: '/email/format',
                expected: 'email',
                actual: 'nope',
              ),
              FieldViolation(
                path: '/items[2]/price',
                expected: 'double',
                actual: 'free',
              ),
            ],
            child: Column(
              children: [
                ZfaFormField(
                  field: 'email',
                  builder: (_, violation) =>
                      Text('email:${violation?.expected ?? 'none'}'),
                ),
                ZfaFormField(
                  field: 'items',
                  builder: (_, violation) =>
                      Text('items:${violation?.path ?? 'none'}'),
                ),
                ZfaFormField(
                  field: 'missing',
                  builder: (_, violation) =>
                      Text('missing:${violation?.expected ?? 'none'}'),
                ),
              ],
            ),
          ),
        );

        expect(find.text('email:email'), findsOneWidget);
        expect(find.text('items:/items[2]/price'), findsOneWidget);
        expect(find.text('missing:none'), findsOneWidget);
      });
    });

    group('ZfaIntentShortcuts', () {
      testWidgets(
        'dispatches the bound intent through the nearest controller',
        (tester) async {
          final controller = _StubController(Object());
          await _pump(
            tester,
            ControlledWidget<_StubController>.value(
              controller: controller,
              builder: (_, _) => ZfaIntentShortcuts<_StubController>(
                bindings: <ShortcutActivator, ZorphyIntentBase Function()>{
                  const SingleActivator(LogicalKeyboardKey.keyK):
                      _StubIntent.new,
                },
                child: const Text('shortcuts'),
              ),
            ),
          );
          expect(find.text('shortcuts'), findsOneWidget);

          await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
          await tester.pump();

          expect(controller.lastIntent, isA<_StubIntent>());
        },
      );
    });

    group('ZfaMarketScope', () {
      testWidgets('of reads the scoped market and notifies on a change', (
        tester,
      ) async {
        await _pump(
          tester,
          ZfaMarketScope(market: _market(), child: const _MarketProbe()),
        );
        final probe = tester.state<_MarketProbeState>(
          find.byType(_MarketProbe),
        );
        expect(probe.countryCode, 'US');
        final changes = probe.dependencyChanges;

        await _pump(
          tester,
          // A distinct instance carrying equal fields: the scope must compare
          // the market value, not the instance.
          ZfaMarketScope(market: _market(), child: const _MarketProbe()),
        );
        expect(
          probe.dependencyChanges,
          changes,
          reason: 'an equal market must not notify dependents',
        );

        await _pump(
          tester,
          ZfaMarketScope(
            market: _market(countryCode: 'TR'),
            child: const _MarketProbe(),
          ),
        );
        expect(probe.dependencyChanges, changes + 1);
        expect(probe.countryCode, 'TR');
      });

      testWidgets('maybeOf answers null outside a scope subtree', (
        tester,
      ) async {
        String? outside = 'unset';
        await _pump(
          tester,
          Builder(
            builder: (context) {
              outside = ZfaMarketScope.maybeOf(context)?.countryCode;
              return const SizedBox();
            },
          ),
        );

        expect(outside, isNull);
      });
    });

    group('ZfaPlatformMenuBar', () {
      test('ZfaMenuEntry maps leaves and submenus to platform items', () {
        var selected = 0;
        final leaf = ZfaMenuEntry(label: 'Quit', onSelected: () => selected++);
        final item = leaf.toPlatform();
        expect(item, isA<PlatformMenuItem>());
        item.onSelected!();
        expect(selected, 1);

        final menu = ZfaMenuEntry(
          label: 'File',
          items: [
            leaf,
            const ZfaMenuEntry(label: 'New'),
          ],
        ).toPlatform();
        expect(menu, isA<PlatformMenu>());
        expect((menu as PlatformMenu).menus.map((item) => item.label), [
          'Quit',
          'New',
        ]);
      });

      testWidgets('installs the menu bar and renders the child', (
        tester,
      ) async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.menu,
          (call) async => null,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(SystemChannels.menu, null),
        );

        await _pump(
          tester,
          ZfaPlatformMenuBar(
            entries: const <ZfaMenuEntry>[
              ZfaMenuEntry(
                label: 'File',
                items: <ZfaMenuEntry>[ZfaMenuEntry(label: 'New')],
              ),
            ],
            child: const Text('body'),
          ),
        );

        expect(find.byType(PlatformMenuBar), findsOneWidget);
        expect(find.text('body'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
      });
    });

    group('ZfaReactionListener', () {
      testWidgets('runs the bus once per distinct intent and reports it', (
        tester,
      ) async {
        final bus = ZfaReactionBus();
        final intents = ZfaSignal<Object?>(Object(), null);
        final handled = <Object?>[];
        final runs = <Result<ZfaReactionRun, AppFailure>>[];

        await _pump(
          tester,
          ZfaReactionListener(
            bus: bus,
            intents: intents,
            handler: (intent, context) async {
              handled.add(intent);
              return const Result<Object?, AppFailure>.ok(null);
            },
            onRun: runs.add,
            child: const Text('child'),
          ),
        );

        expect(find.text('child'), findsOneWidget);
        expect(handled, isEmpty, reason: 'a null intent is not a reaction');

        final intent = _StubIntent();
        intents.value = intent;
        await tester.pump();

        expect(handled.single, same(intent));
        expect(runs.single.isOk, isTrue);

        intents.value = intent;
        await tester.pump();

        expect(
          handled,
          hasLength(1),
          reason: 'an equal intent must not re-run the bus',
        );
      });
    });

    group('ZfaStoreQueryBuilder', () {
      testWidgets('subscribes to the adapter and renders each slice', (
        tester,
      ) async {
        final adapter = _FakeStoreAdapter<_FakeEntity>();
        await _pump(
          tester,
          ZfaStoreQueryBuilder<_FakeEntity>(
            adapter: adapter,
            builder: (_, slice) => Text(_sliceLabel(slice)),
          ),
        );
        expect(find.text('loading'), findsOneWidget);

        adapter.changes.add(<_FakeEntity>[_FakeEntity()]);
        await tester.pump();
        expect(find.text('ready:1'), findsOneWidget);

        adapter.changes.add(<_FakeEntity>[_FakeEntity(), _FakeEntity()]);
        await tester.pump();
        expect(find.text('ready:2'), findsOneWidget);

        adapter.changes.addError(StateError('store down'));
        await tester.pump();
        expect(find.textContaining('failed:'), findsOneWidget);
      });
    });

    group('ZfaSyncStatusBuilder', () {
      testWidgets('polls the outbox and rebuilds with its pending count', (
        tester,
      ) async {
        final storage = InMemoryOutboxStorage();
        await storage.upsert(_outboxEntry('e1', 1));
        final outbox = ZfaSyncOutbox<_FakeEntity, Object?>(
          storage: storage,
          codec: _FakeOutboxCodec(),
        );

        await _pump(
          tester,
          ZfaSyncStatusBuilder<_FakeEntity, Object?>(
            outbox: outbox,
            interval: const Duration(seconds: 1),
            builder: (_, slice) => Text(_syncLabel(slice)),
          ),
        );
        expect(find.text('loading'), findsOneWidget);

        await tester.pump();
        expect(find.text('pending:1'), findsOneWidget);

        await storage.upsert(_outboxEntry('e2', 2));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(find.text('pending:2'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
      });
    });

    group('ZfaTaskProgressBuilder', () {
      testWidgets('polls the task storage and derives its progress', (
        tester,
      ) async {
        final storage = InMemoryTaskStorage();
        await storage.upsertTask(_taskRecord('t1', ZfaTaskStatus.running));

        await _pump(
          tester,
          ZfaTaskProgressBuilder(
            storage: storage,
            interval: const Duration(seconds: 1),
            builder: (_, slice) => Text(_progressLabel(slice)),
          ),
        );
        expect(find.text('loading'), findsOneWidget);

        await tester.pump();
        expect(
          find.text('total:1 running:1 waiting:0 fraction:1.0'),
          findsOneWidget,
        );

        await storage.upsertTask(_taskRecord('t2', ZfaTaskStatus.waiting));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(
          find.text('total:2 running:1 waiting:1 fraction:0.5'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('renders the failure slice when the read fails', (
        tester,
      ) async {
        await _pump(
          tester,
          ZfaTaskProgressBuilder(
            storage: _ThrowingTaskStorage(),
            interval: const Duration(seconds: 1),
            builder: (_, slice) => Text(_progressLabel(slice)),
          ),
        );

        await tester.pump();

        expect(find.textContaining('failed:'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
      });
    });

    group('ZfaWindowScope', () {
      testWidgets('of exposes the window identity and notifies on a change', (
        tester,
      ) async {
        final container = ZfaContainer(
          registry: ZfaTypeRegistry(),
          store: null,
          outboxStorage: InMemoryOutboxStorage(),
          reactionBus: ZfaReactionBus(),
        );
        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'w1',
            profileId: 'p1',
            container: container,
            child: const _WindowProbe(),
          ),
        );
        final probe = tester.state<_WindowProbeState>(
          find.byType(_WindowProbe),
        );
        expect(probe.windowId, 'w1');
        final changes = probe.dependencyChanges;

        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'w2',
            profileId: 'p1',
            container: container,
            child: const _WindowProbe(),
          ),
        );
        expect(probe.dependencyChanges, changes + 1);
        expect(probe.windowId, 'w2');
      });

      testWidgets('maybeOf answers null outside a scope subtree', (
        tester,
      ) async {
        ZfaWindowScope? outside;
        await _pump(
          tester,
          Builder(
            builder: (context) {
              outside = ZfaWindowScope.maybeOf(context);
              return const SizedBox();
            },
          ),
        );

        expect(outside, isNull);
      });
    });
  });
}
