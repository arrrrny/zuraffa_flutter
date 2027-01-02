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
// The facade barrel re-exports the zorphy predicate surface (including
// ZorphyField) in dev.70, so the annotation package is reached through the
// facade and no direct import is needed.
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

/// The bridge classes the facade emits, derived from the bridge files in
/// lib/src/bridges/ so a newly emitted bridge cannot slip in untested.
Set<String> _emittedBridgeClasses([Directory? bridgesDir]) {
  // The harness is a sibling package, so '../lib/src/bridges/' reaches the
  // facade's bridge directory from this test file's location.
  final dir = bridgesDir ?? Directory('../lib/src/bridges');
  if (!dir.existsSync()) {
    throw StateError(
      'lib/src/bridges/ not found — run from verification/ root',
    );
  }
  return dir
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

String _snakeCase(String pascal) => pascal
    .replaceAllMapped(
      RegExp('([a-z0-9])([A-Z])'),
      (match) => '${match[1]}_${match[2]}',
    )
    .toLowerCase();

/// The bridge classes this harness exercises behaviourally. A bridge emitted
/// by zuraffa_codegen must fail `covers every emitted bridge` until it is
/// added here (and to tools/flutter_smoke_gate.sh).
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

const ZfaMarketContext _testMarket = ZfaMarketContext(
  languageTag: 'en-US',
  countryCode: 'US',
  currencyCode: 'USD',
  timeZoneId: 'UTC',
  isRtl: false,
);

/// Walks the binding through legal lifecycle transitions to `paused`, so an
/// [AppLifecycleListener] sees exactly one pause no matter what state the
/// shared test binding starts in. The path never passes through `detached`:
/// the bridge flushes on detach too, and this helper is used to prove the
/// pause flush.
void _driveToPaused(WidgetsBinding binding) {
  switch (binding.lifecycleState) {
    case null || AppLifecycleState.resumed:
      break;
    case AppLifecycleState.inactive:
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    case AppLifecycleState.hidden:
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    case AppLifecycleState.paused:
      _restoreLifecycle(binding);
    case AppLifecycleState.detached:
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

/// Returns the shared binding to `resumed` after [_driveToPaused], again
/// without a `detached` hop.
void _restoreLifecycle(WidgetsBinding binding) {
  if (binding.lifecycleState != AppLifecycleState.paused) {
    return;
  }
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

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
  Future<void> Function()? closeStorageOverride,
}) {
  return ZuraffaBootstrap.run(
    descriptors: const <ZorphyEntityDescriptor>[],
    modules: modules,
    persistence: ZfaPersistenceDescriptor.inMemory(),
    closeStorageOverride: closeStorageOverride,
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

/// A module whose stop throws, so a bootstrap's dispose has a failing
/// component to isolate.
final class _ThrowingStopModule extends ZfaModule {
  _ThrowingStopModule(this.id);

  @override
  final String id;

  int stops = 0;

  @override
  Future<Result<void, AppFailure>> start(ZfaContext context) async {
    return const Result<void, AppFailure>.ok(null);
  }

  @override
  Future<void> stop() async {
    stops++;
    throw StateError('module stop failed');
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

/// A marker entity: [ZorphyEntityBase] carries no behaviour, so a bridge test
/// can name an entity type without generated code.
final class _TestEntity implements ZorphyEntityBase<String> {
  const _TestEntity(this.id);

  final String id;
}

/// The one field descriptor [_TestEntity] exposes, so a store-query test can
/// build real value predicates (`_testEntityId.equals('a')`) without
/// generated `<Entity>Fields` code.
const ZorphyField<_TestEntity, String> _testEntityId =
    ZorphyField<_TestEntity, String>(
      name: 'id',
      jsonKey: 'id',
      pointer: '/id',
      get: _readTestEntityId,
      set: _writeTestEntityId,
    );

String _readTestEntityId(_TestEntity entity) => entity.id;

_TestEntity _writeTestEntityId(_TestEntity entity, String value) =>
    _TestEntity(value);

/// The outbox codec for [_TestEntity]. The bridge tests only read pending
/// counts, so the wire members are never called; each would throw loudly if
/// one started being needed without being defined.
final class _TestOutboxCodec implements ZfaOutboxCodec<_TestEntity, String> {
  @override
  Map<String, Object?> encodeKey(String key) => <String, Object?>{'id': key};

  @override
  Map<String, Object?> encodePatch(ZorphyPatch<_TestEntity> patch) =>
      patch.toWire();

  @override
  ZorphyBoundaryResult<String> decodeKey(Map<String, Object?> wire) =>
      BoundaryOk<String>(wire['id']! as String);

  @override
  ZorphyBoundaryResult<ZorphyPatch<_TestEntity>> decodePatch(
    Map<String, Object?> wire,
  ) => throw UnimplementedError('the bridge tests never decode a patch');
}

/// A store adapter whose [watch] is the observable: it hands out one
/// controller per subscription and records the `where` it was handed. Every
/// other member is outside this bridge's contract and throws if used.
final class _FakeStoreAdapter<T extends ZorphyEntityBase<Object?>>
    implements ZfaStoreAdapter<T> {
  final List<StreamController<List<T>>> controllers =
      <StreamController<List<T>>>[];

  final List<ZorphyFilter<T>?> watchedWheres = <ZorphyFilter<T>?>[];

  @override
  Stream<List<T>> watch({ZorphyFilter<T>? where}) {
    watchedWheres.add(where);
    final controller = StreamController<List<T>>();
    controllers.add(controller);
    return controller.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A compute pool that records the context each run was handed, then defers
/// to the kernel's inline provider so the work still runs deterministically.
final class _RecordingComputePool implements ZfaComputePool {
  final List<ZfaContext?> contexts = <ZfaContext?>[];

  @override
  Future<Result<O, AppFailure>> run<I, O>(
    I input,
    O Function(I) work, {
    ZfaContext? context,
  }) {
    contexts.add(context);
    return const InlineComputePool().run(input, work, context: context);
  }
}

/// A task storage whose read always fails, so the builder's failure slot is
/// observable.
final class _FailingTaskStorage implements ZfaTaskStorage {
  @override
  Future<List<ZfaTaskRecord>> listIncompleteTasks() async {
    throw StateError('task storage down');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A task storage whose reads complete only when the test says so, so an
/// overlapping refresh can be ordered deterministically.
final class _ControllableTaskStorage implements ZfaTaskStorage {
  final List<Completer<List<ZfaTaskRecord>>> reads =
      <Completer<List<ZfaTaskRecord>>>[];

  @override
  Future<List<ZfaTaskRecord>> listIncompleteTasks() {
    final read = Completer<List<ZfaTaskRecord>>();
    reads.add(read);
    return read.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A compute pool whose runs never finish on their own: the test reads the
/// context each run was handed and observes its cancellation.
final class _PendingComputePool implements ZfaComputePool {
  final List<ZfaContext> contexts = <ZfaContext>[];

  @override
  Future<Result<O, AppFailure>> run<I, O>(
    I input,
    O Function(I) work, {
    ZfaContext? context,
  }) {
    contexts.add(context!);
    return Completer<Result<O, AppFailure>>().future;
  }
}

/// A clock the test drives, so time-dependent reads are deterministic.
final class _FakeClock implements ZfaClock {
  _FakeClock(this.nowMillis);

  @override
  int nowMillis;

  @override
  DateTime get now =>
      DateTime.fromMillisecondsSinceEpoch(nowMillis, isUtc: true);

  @override
  Timer createTimer(Duration duration, void Function() callback) =>
      Timer(duration, callback);

  @override
  Future<void> sleep(Duration duration) => Future<void>.delayed(duration);
}

/// Reads the nearest [ZfaMarketScope] in `didChangeDependencies`, counting the
/// notifications the scope actually sends.
final class _MarketProbe extends StatefulWidget {
  const _MarketProbe();

  @override
  State<_MarketProbe> createState() => _MarketProbeState();
}

final class _MarketProbeState extends State<_MarketProbe> {
  int dependencyChanges = 0;

  ZfaMarketContext? market;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    dependencyChanges++;
    market = ZfaMarketScope.maybeOf(context);
  }

  @override
  Widget build(BuildContext context) => Text(market?.countryCode ?? 'none');
}

/// Reads the nearest [ZfaWindowScope] in `didChangeDependencies`, counting the
/// notifications the scope actually sends.
final class _WindowProbe extends StatefulWidget {
  const _WindowProbe();

  @override
  State<_WindowProbe> createState() => _WindowProbeState();
}

final class _WindowProbeState extends State<_WindowProbe> {
  int dependencyChanges = 0;

  ZfaWindowScope? scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    dependencyChanges++;
    scope = ZfaWindowScope.maybeOf(context);
  }

  @override
  Widget build(BuildContext context) => Text(scope?.windowId ?? 'none');
}

/// Mounts the real [ZfaFormField] and records the violation its builder is
/// handed, so the tests below exercise the bridge instead of re-implementing
/// its resolution.
final class _FieldProbe extends StatelessWidget {
  const _FieldProbe({required this.field});

  final String field;

  static final Map<String, FieldViolation?> seenByField =
      <String, FieldViolation?>{};

  @override
  Widget build(BuildContext context) {
    return ZfaFormField(
      field: field,
      builder: (_, violation) {
        seenByField[field] = violation;
        return Text(field);
      },
    );
  }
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

      expect(ok.isOk, isTrue, reason: 'the barrel re-exports Result.ok');
      expect(
        ok.valueOrNull,
        30,
        reason: 'the ok payload survives the barrel re-export',
      );
      expect(err.isErr, isTrue);
      expect(err.errorOrNull?.message, 'missing');
    });
  });

  group('bridges', () {
    test('covers every emitted bridge', () {
      final emitted = _emittedBridgeClasses();
      final missing = emitted.difference(_coveredBridgeClasses);
      final extra = _coveredBridgeClasses.difference(emitted);
      expect(
        _coveredBridgeClasses,
        emitted,
        reason:
            'the emitted bridge set changed: exercise the new bridge here '
            'and in tools/flutter_smoke_gate.sh. '
            'Missing (emitted, not covered): '
            '${missing.isEmpty ? 'none' : missing.join(', ')}. '
            'Extra (covered, not emitted): '
            '${extra.isEmpty ? 'none' : extra.join(', ')}',
      );
    });

    test('a newly emitted bridge still fails the guard', () {
      final dir = Directory.systemTemp.createTempSync('issue-55-bridges-');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (final covered in _coveredBridgeClasses) {
        File('${dir.path}/${_snakeCase(covered)}.dart').writeAsStringSync('');
      }
      expect(
        _emittedBridgeClasses(dir),
        _coveredBridgeClasses,
        reason: 'the synthetic baseline must agree before the extra bridge',
      );

      File('${dir.path}/zfa_brand_new_bridge.dart').writeAsStringSync('');
      final emitted = _emittedBridgeClasses(dir);

      expect(emitted.difference(_coveredBridgeClasses), <String>{
        'ZfaBrandNewBridge',
      });
      expect(emitted, isNot(_coveredBridgeClasses));
    });

    test('the smoke gate composes every emitted bridge', () {
      // The zero-override gate mounts the bridges in one tree and names each
      // one with `find.byType`, so that set is its composition list. Comparing
      // it to the emitted set keeps the two gates in step: a newly emitted
      // bridge fails here until it is composed there too.
      final script = File('../tools/flutter_smoke_gate.sh').readAsStringSync();
      const begin = '// composition-list:begin';
      const end = '// composition-list:end';
      final start = script.indexOf(begin);
      final stop = script.indexOf(end);
      expect(
        start,
        isNonNegative,
        reason: 'the smoke gate must mark its composition list',
      );
      expect(
        stop,
        greaterThan(start),
        reason: 'the composition-list markers must bracket the list',
      );
      final composed = RegExp(r'find\.byType\((\w+)')
          .allMatches(script.substring(start, stop))
          .map((match) => match[1]!)
          .toSet();
      final emitted = _emittedBridgeClasses();
      final missing = emitted.difference(composed);
      final extra = composed.difference(emitted);
      expect(
        composed,
        emitted,
        reason:
            'tools/flutter_smoke_gate.sh must compose every emitted bridge. '
            'Missing (emitted, not composed): '
            '${missing.isEmpty ? 'none' : missing.join(', ')}. '
            'Extra (composed, not emitted): '
            '${extra.isEmpty ? 'none' : extra.join(', ')}',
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

      testWidgets('defers a controller write made during build', (
        tester,
      ) async {
        final controller = _StubController(Object());
        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: controller,
            builder: (_, c) {
              final value = c.state.value;
              // Writing while the tree is building must not call setState
              // synchronously; the bridge defers it to the next frame.
              if (value == 'first') {
                c.state.value = 'second';
              }
              return Text('$value');
            },
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.text('first'), findsOneWidget);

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

      testWidgets('defers a signal write made during build', (tester) async {
        final owner = Object();
        final written = ZfaSignal<int>(owner, 0);
        final driver = ZfaSignal<int>(owner, 0);
        await _pump(
          tester,
          Column(
            children: <Widget>[
              ZfaSignalBuilder<int>(
                signal: written,
                builder: (_, value) => Text('written $value'),
              ),
              ZfaSignalBuilder<int>(
                signal: driver,
                builder: (_, value) {
                  // This runs while the tree is building: the write must be
                  // deferred, not answered with a setState-during-build error.
                  written.value = value + 1;
                  return Text('driver $value');
                },
              ),
            ],
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.text('written 0'), findsOneWidget);

        await tester.pump();

        expect(find.text('written 1'), findsOneWidget);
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

      testWidgets('a retry while one is in flight is a no-op', (tester) async {
        var calls = 0;
        final pending = Completer<Result<ZuraffaBootstrap, AppFailure>>();
        late VoidCallback retry;
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () {
              calls++;
              if (calls == 1) {
                return Future<Result<ZuraffaBootstrap, AppFailure>>.value(
                  Result.err(AppFailure.notFound(message: 'first boot failed')),
                );
              }
              return pending.future;
            },
            builder: (_, _) => const Text('ready'),
            error: (_, failure, again) {
              retry = again;
              return Text(failure.message);
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('first boot failed'), findsOneWidget);

        retry();
        retry();
        await tester.pump();

        expect(calls, 2, reason: 'the second retry must not boot again');

        pending.complete(await _boot());
        await tester.pumpAndSettle();

        expect(find.text('ready'), findsOneWidget);
        expect(calls, 2);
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

      testWidgets('a module that throws on stop does not break unmount', (
        tester,
      ) async {
        final module = _ThrowingStopModule('throwing-stop');
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () => _boot(modules: <ZfaModule>[module]),
            builder: (_, _) => const Text('ready'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ready'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump();

        expect(module.stops, 1);
        expect(
          tester.takeException(),
          isNull,
          reason: 'a failing stop is isolated by the bootstrap',
        );
      });

      testWidgets('reports a throwing dispose through FlutterError', (
        tester,
      ) async {
        final original = FlutterError.onError;
        final forwarded = <FlutterErrorDetails>[];
        FlutterError.onError = forwarded.add;
        final failure = StateError('storage close failed');

        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () => ZuraffaBootstrap.run(
              descriptors: const <ZorphyEntityDescriptor>[],
              persistence: ZfaPersistenceDescriptor.inMemory(),
              closeStorageOverride: () async => throw failure,
            ),
            builder: (_, _) => const Text('ready'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ready'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await tester.pump();

        expect(forwarded, hasLength(1));
        expect(forwarded.single.exception, same(failure));
        expect(
          forwarded.single.context.toString(),
          contains('disposing the ZuraffaAppRunner bootstrap'),
        );
        // The runner catches the dispose failure: had it leaked, the test
        // binding would have failed the test with an unhandled async error.
        expect(tester.takeException(), isNull);

        // The test binding asserts the handler is back to its own before the
        // teardown runs, so restore it here, not in addTearDown.
        FlutterError.onError = original;
      });

      testWidgets('a bootstrap whose dispose throws does not break unmount', (
        tester,
      ) async {
        final module = _TrackingModule('failing-dispose');
        final bootstrap = (await _boot(
          modules: <ZfaModule>[module],
          closeStorageOverride: () async {
            throw StateError('storage close failed');
          },
        )).valueOrNull!;
        await _pump(
          tester,
          ZuraffaAppRunner(
            bootstrap: () async =>
                Result<ZuraffaBootstrap, AppFailure>.ok(bootstrap),
            builder: (_, _) => const Text('ready'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ready'), findsOneWidget);
        expect(module.starts, 1);

        await tester.pumpWidget(const SizedBox());
        await tester.pump();

        expect(module.stops, 1, reason: 'unmount still disposed the bootstrap');
        expect(
          tester.takeException(),
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'storage close failed',
          ),
          reason: 'a throwing dispose is reported, never leaked into the zone',
        );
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

    group('ZfaMarketScope', () {
      const market = ZfaMarketContext(
        languageTag: 'en-US',
        countryCode: 'US',
        currencyCode: 'USD',
        timeZoneId: 'UTC',
        isRtl: false,
      );
      const otherMarket = ZfaMarketContext(
        languageTag: 'tr-TR',
        countryCode: 'TR',
        currencyCode: 'TRY',
        timeZoneId: 'Europe/Istanbul',
        isRtl: false,
      );

      testWidgets('of resolves the scoped market and maybeOf is null outside', (
        tester,
      ) async {
        late ZfaMarketContext inside;
        ZfaMarketContext? outside = market;
        await _pump(
          tester,
          Column(
            children: [
              Builder(
                builder: (context) {
                  outside = ZfaMarketScope.maybeOf(context);
                  return const Text('outside');
                },
              ),
              ZfaMarketScope(
                market: market,
                child: Builder(
                  builder: (context) {
                    inside = ZfaMarketScope.of(context);
                    return const Text('inside');
                  },
                ),
              ),
            ],
          ),
        );

        expect(outside, isNull);
        expect(inside, same(market));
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

        expect(() => ZfaMarketScope.of(bare), throwsFlutterError);
      });

      testWidgets('notifies dependents only when the market value changes', (
        tester,
      ) async {
        await _pump(
          tester,
          const ZfaMarketScope(market: market, child: _MarketProbe()),
        );
        final probe = tester.state<_MarketProbeState>(
          find.byType(_MarketProbe),
        );
        expect(probe.market?.countryCode, 'US');
        final changes = probe.dependencyChanges;

        await _pump(
          tester,
          // A distinct instance carrying an equal value: `Element.updateChild`
          // does not short-circuit, so `updateShouldNotify` is consulted.
          ZfaMarketScope(
            market: ZfaMarketContext(
              languageTag: 'en-US',
              countryCode: 'US',
              currencyCode: 'USD',
              timeZoneId: 'UTC',
              isRtl: int.parse('0') == 1,
            ),
            child: const _MarketProbe(),
          ),
        );
        expect(
          probe.dependencyChanges,
          changes,
          reason: 'an equal market must not notify dependents',
        );

        await _pump(
          tester,
          const ZfaMarketScope(market: otherMarket, child: _MarketProbe()),
        );
        expect(probe.dependencyChanges, changes + 1);
        expect(probe.market?.countryCode, 'TR');
      });
    });

    group('ZfaWindowScope', () {
      ZfaContainer newContainer() => ZfaContainer(
        registry: ZfaTypeRegistry(),
        store: null,
        outboxStorage: InMemoryOutboxStorage(),
        reactionBus: ZfaReactionBus(),
      );

      testWidgets(
        'of resolves the window identity and maybeOf is null outside',
        (tester) async {
          final container = newContainer();
          late ZfaWindowScope inside;
          ZfaWindowScope? outside = ZfaWindowScope(
            windowId: 'stale',
            container: container,
            child: const SizedBox(),
          );
          await _pump(
            tester,
            Column(
              children: [
                Builder(
                  builder: (context) {
                    outside = ZfaWindowScope.maybeOf(context);
                    return const Text('outside');
                  },
                ),
                ZfaWindowScope(
                  windowId: 'main',
                  profileId: 'work',
                  container: container,
                  child: Builder(
                    builder: (context) {
                      inside = ZfaWindowScope.of(context);
                      return const Text('inside');
                    },
                  ),
                ),
              ],
            ),
          );

          expect(outside, isNull);
          expect(inside.windowId, 'main');
          expect(inside.profileId, 'work');
          expect(inside.container, same(container));
        },
      );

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

        expect(() => ZfaWindowScope.of(bare), throwsFlutterError);
      });

      testWidgets('notifies on window, profile or container identity change', (
        tester,
      ) async {
        final container = newContainer();
        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'main',
            container: container,
            child: const _WindowProbe(),
          ),
        );
        final probe = tester.state<_WindowProbeState>(
          find.byType(_WindowProbe),
        );
        expect(probe.scope?.windowId, 'main');
        final changes = probe.dependencyChanges;

        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'main',
            container: container,
            child: const _WindowProbe(),
          ),
        );
        expect(
          probe.dependencyChanges,
          changes,
          reason: 'an equal window identity must not notify dependents',
        );

        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'secondary',
            container: container,
            child: const _WindowProbe(),
          ),
        );
        expect(probe.dependencyChanges, changes + 1);
        expect(probe.scope?.windowId, 'secondary');

        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'secondary',
            profileId: 'work',
            container: container,
            child: const _WindowProbe(),
          ),
        );
        expect(probe.dependencyChanges, changes + 2);
        expect(probe.scope?.profileId, 'work');

        await _pump(
          tester,
          ZfaWindowScope(
            windowId: 'secondary',
            profileId: 'work',
            container: newContainer(),
            child: const _WindowProbe(),
          ),
        );
        expect(probe.dependencyChanges, changes + 3);
      });
    });

    group('ZfaFormField', () {
      setUp(_FieldProbe.seenByField.clear);

      testWidgets('resolves the violation addressing its field', (
        tester,
      ) async {
        const violations = <FieldViolation>[
          FieldViolation(path: '/email', expected: 'String', actual: 'int'),
          FieldViolation(
            path: '/name/last',
            expected: 'String',
            actual: 'null',
          ),
        ];
        await _pump(
          tester,
          const ZfaViolationScope(
            violations: violations,
            child: Column(
              children: [
                _FieldProbe(field: 'email'),
                _FieldProbe(field: 'name'),
                _FieldProbe(field: 'last'),
                _FieldProbe(field: 'phone'),
              ],
            ),
          ),
        );

        expect(_FieldProbe.seenByField['email']?.path, '/email');
        expect(
          _FieldProbe.seenByField['name']?.path,
          '/name/last',
          reason: 'a field that prefixes a nested path resolves it',
        );
        expect(
          _FieldProbe.seenByField['last'],
          isNull,
          reason: 'a leaf field does not false-attach a nested path (#2104)',
        );
        expect(_FieldProbe.seenByField['phone'], isNull);
      });

      testWidgets('matches indexed and prefixed paths', (tester) async {
        const violations = <FieldViolation>[
          FieldViolation(path: '/items[2]', expected: 'int', actual: 'null'),
          FieldViolation(
            path: '/user/email',
            expected: 'String',
            actual: 'int',
          ),
        ];
        await _pump(
          tester,
          const ZfaViolationScope(
            violations: violations,
            child: Column(
              children: [
                _FieldProbe(field: 'items'),
                _FieldProbe(field: 'email'),
                _FieldProbe(field: 'user'),
              ],
            ),
          ),
        );

        expect(_FieldProbe.seenByField['items']?.path, '/items[2]');
        expect(
          _FieldProbe.seenByField['email'],
          isNull,
          reason: 'a leaf field does not false-attach a nested path (#2104)',
        );
        expect(
          _FieldProbe.seenByField['user']?.path,
          '/user/email',
          reason: 'a field that prefixes a nested path resolves it',
        );
      });

      testWidgets('answers null outside a violation scope', (tester) async {
        await _pump(tester, const _FieldProbe(field: 'email'));

        expect(_FieldProbe.seenByField['email'], isNull);
      });

      test('updateShouldNotify only fires on a new violation list', () {
        const violations = <FieldViolation>[
          FieldViolation(path: '/email', expected: 'String', actual: 'int'),
        ];
        final scope = ZfaViolationScope(
          violations: violations,
          child: const SizedBox(),
        );

        expect(
          scope.updateShouldNotify(
            ZfaViolationScope(violations: violations, child: const SizedBox()),
          ),
          isFalse,
        );
        expect(
          scope.updateShouldNotify(
            ZfaViolationScope(
              violations: <FieldViolation>[...violations],
              child: const SizedBox(),
            ),
          ),
          isTrue,
        );
      });
    });

    group('ZfaPlatformMenuBar', () {
      testWidgets('renders its child under the platform menu host', (
        tester,
      ) async {
        await _pump(
          tester,
          ZfaPlatformMenuBar(
            entries: const <ZfaMenuEntry>[
              ZfaMenuEntry(
                label: 'File',
                items: <ZfaMenuEntry>[ZfaMenuEntry(label: 'Open')],
              ),
            ],
            child: const Text('body'),
          ),
        );

        expect(find.byType(PlatformMenuBar), findsOneWidget);
        expect(find.text('body'), findsOneWidget);
      });

      testWidgets('renders an empty box without a child', (tester) async {
        await _pump(
          tester,
          const ZfaPlatformMenuBar(entries: <ZfaMenuEntry>[]),
        );

        expect(find.byType(PlatformMenuBar), findsOneWidget);
        // Issue #198 (anti-mask): scope the finder to the menu bar so the
        // assertion cannot pass via an unrelated SizedBox. The empty/no-child
        // bar renders a single box that fills the bar — measured on this
        // commit the box, the bar and the 800x600 test surface are all equal
        // (not Size.zero, which a first reading assumed), so pin that exactly
        // one scoped box fills the bar: a dropped box, a second box, or a box
        // that stops filling it fails here.
        final menuBox = find.descendant(
          of: find.byType(PlatformMenuBar),
          matching: find.byType(SizedBox),
        );
        expect(menuBox, findsOneWidget);
        expect(
          tester.getSize(menuBox),
          tester.getSize(find.byType(PlatformMenuBar)),
        );
      });

      test('converts a leaf entry to a PlatformMenuItem', () {
        var picked = 0;
        final item = ZfaMenuEntry(
          label: 'Open',
          shortcut: const SingleActivator(LogicalKeyboardKey.keyO),
          onSelected: () => picked++,
        ).toPlatform();

        expect(item, isA<PlatformMenuItem>());
        expect(item.label, 'Open');
        expect(item.shortcut, const SingleActivator(LogicalKeyboardKey.keyO));
        item.onSelected!();
        expect(picked, 1);
      });

      test('converts a submenu entry to a PlatformMenu', () {
        final menu = const ZfaMenuEntry(
          label: 'File',
          items: <ZfaMenuEntry>[
            ZfaMenuEntry(label: 'Open'),
            ZfaMenuEntry(
              label: 'Recent',
              items: <ZfaMenuEntry>[ZfaMenuEntry(label: 'a.txt')],
            ),
          ],
        ).toPlatform();

        expect(menu, isA<PlatformMenu>());
        final platformMenu = menu as PlatformMenu;
        expect(platformMenu.label, 'File');
        expect(platformMenu.menus, hasLength(2));
        expect(platformMenu.menus[0].label, 'Open');
        expect(platformMenu.menus[1], isA<PlatformMenu>());
        expect(
          (platformMenu.menus[1] as PlatformMenu).menus.single.label,
          'a.txt',
        );
      });
    });

    group('ZfaConnectivityBanner', () {
      testWidgets(
        'shows the offline banner and hides it when the link returns',
        (tester) async {
          final service = ZfaConnectivityService(
            initial: ZfaConnectivityState.offline,
          );
          await _pump(tester, ZfaConnectivityBanner(service: service));
          expect(find.text('Offline'), findsOneWidget);

          service.update(ZfaConnectivityState.wifi);
          await tester.pump();
          expect(find.text('Offline'), findsNothing);

          service.update(ZfaConnectivityState.captivePortal);
          await tester.pump();
          expect(find.text('Waiting for network sign-in'), findsOneWidget);
        },
      );

      testWidgets('hands its custom builder the current state', (tester) async {
        final service = ZfaConnectivityService(
          initial: ZfaConnectivityState.cellular,
        );
        ZfaConnectivityState? seen;
        await _pump(
          tester,
          ZfaConnectivityBanner(
            service: service,
            builder: (_, state) {
              seen = state;
              return const Text('custom');
            },
          ),
        );
        expect(
          find.text('custom'),
          findsNothing,
          reason: 'an online link renders no banner, custom or not',
        );

        service.update(ZfaConnectivityState.offline);
        await tester.pump();
        expect(seen, ZfaConnectivityState.offline);
        expect(find.text('custom'), findsOneWidget);
      });
    });

    group('ZfaFeatureFlagBuilder', () {
      testWidgets('rebuilds with the typed value when the snapshot changes', (
        tester,
      ) async {
        final service = FeatureFlagService(
          market: _testMarket,
          defaults: const <ZfaFeatureFlag>[
            ZfaFeatureFlag(key: 'checkout', boolValue: true),
          ],
        );
        await _pump(
          tester,
          ZfaFeatureFlagBuilder(
            service: service,
            flag: 'checkout',
            builder: (_, value) => Text('$value'),
          ),
        );
        expect(find.text('true'), findsOneWidget);

        service.applySnapshot(const <ZfaFeatureFlag>[
          ZfaFeatureFlag(key: 'checkout', boolValue: false),
        ]);
        await tester.pump();

        expect(find.text('false'), findsOneWidget);
      });

      testWidgets('orElse is the value a missing flag answers', (tester) async {
        final service = FeatureFlagService(market: _testMarket);
        await _pump(
          tester,
          ZfaFeatureFlagBuilder(
            service: service,
            flag: 'absent',
            orElse: 'fallback',
            builder: (_, value) => Text('$value'),
          ),
        );

        expect(find.text('fallback'), findsOneWidget);
      });
    });

    group('ZfaAppVersionGate', () {
      testWidgets('blocks a force-upgrade app and releases it when the '
          'version passes', (tester) async {
        final gate = AppVersionGateService(
          market: _testMarket,
          currentVersion: '1.0.0',
          policy: const ZfaAppVersionPolicy(minimumSupportedVersion: '2.0.0'),
        );
        await _pump(
          tester,
          ZfaAppVersionGate(gate: gate, child: const Text('app')),
        );

        expect(find.text('app'), findsNothing);
        expect(find.text('app.version.force_upgrade'), findsOneWidget);

        gate.currentVersion = '2.0.0';
        await tester.pump();

        expect(find.text('app'), findsOneWidget);
      });

      testWidgets('renders the custom blocked slot with the status', (
        tester,
      ) async {
        final gate = AppVersionGateService(
          market: _testMarket,
          currentVersion: '1.0.0',
          policy: const ZfaAppVersionPolicy(minimumSupportedVersion: '2.0.0'),
        );
        await _pump(
          tester,
          ZfaAppVersionGate(
            gate: gate,
            blocked: (_, status) => Text('blocked: ${status.name}'),
            child: const Text('app'),
          ),
        );

        expect(find.text('blocked: forceUpgradeRequired'), findsOneWidget);
      });

      testWidgets('renders the child while the version is supported', (
        tester,
      ) async {
        final gate = AppVersionGateService(
          market: _testMarket,
          currentVersion: '2.1.0',
          policy: const ZfaAppVersionPolicy(
            minimumSupportedVersion: '2.0.0',
            latestVersion: '2.1.0',
          ),
        );
        await _pump(
          tester,
          ZfaAppVersionGate(gate: gate, child: const Text('app')),
        );

        expect(find.text('app'), findsOneWidget);
      });
    });

    group('ZfaReactionListener', () {
      testWidgets('runs the bus once per distinct intent and reports the '
          'outcome', (tester) async {
        final bus = ZfaReactionBus();
        final intents = ZfaSignal<Object?>(Object(), null);
        final handled = <Object?>[];
        final runs = <Result<ZfaReactionRun, AppFailure>>[];
        await _pump(
          tester,
          ZfaReactionListener(
            bus: bus,
            intents: intents,
            handler: (intent, _) async {
              handled.add(intent);
              return const Result<Object?, AppFailure>.ok(null);
            },
            onRun: runs.add,
            child: const Text('listener'),
          ),
        );
        expect(find.text('listener'), findsOneWidget);
        expect(handled, isEmpty, reason: 'a null intent runs nothing');

        intents.value = 'first';
        await tester.pump();

        expect(handled, <Object?>['first']);
        expect(runs, hasLength(1));
        expect(
          runs.single.isOk,
          isTrue,
          reason: 'the bus runs the reaction to completion',
        );
        expect(runs.single.valueOrNull?.fired, hasLength(1));
        expect(
          runs.single.valueOrNull?.fired.single.intent,
          'first',
          reason: 'the fired hop carries the handled intent',
        );

        intents.value = 'second';
        await tester.pump();
        // Writing the same value again is a no-op on the signal.
        intents.value = 'second';
        await tester.pump();

        expect(handled, <Object?>['first', 'second']);
      });

      testWidgets('a run failure is reported to onRun', (tester) async {
        final bus = ZfaReactionBus();
        final intents = ZfaSignal<Object?>(Object(), null);
        Result<ZfaReactionRun, AppFailure>? outcome;
        await _pump(
          tester,
          ZfaReactionListener(
            bus: bus,
            intents: intents,
            handler: (_, _) async => Result<Object?, AppFailure>.err(
              AppFailure.notFound(message: 'no handler'),
            ),
            onRun: (result) => outcome = result,
            child: const SizedBox(),
          ),
        );

        intents.value = 'go';
        await tester.pump();

        expect(outcome?.isOk, isTrue, reason: 'the bus reports a failed run');
        expect(
          outcome?.valueOrNull?.failedIntent,
          'go',
          reason: 'the reported run names the failed intent',
        );
        expect(outcome?.valueOrNull?.hasFailure, isTrue);
        expect(outcome?.valueOrNull?.failure?.message, 'no handler');
      });

      testWidgets('releases its subscription on unmount', (tester) async {
        final bus = ZfaReactionBus();
        final intents = ZfaSignal<Object?>(Object(), null);
        var runs = 0;
        await _pump(
          tester,
          ZfaReactionListener(
            bus: bus,
            intents: intents,
            handler: (_, _) async {
              runs++;
              return const Result<Object?, AppFailure>.ok(null);
            },
            child: const SizedBox(),
          ),
        );

        await tester.pumpWidget(const SizedBox());
        intents.value = 'after unmount';
        await tester.pump();

        expect(runs, 0);
      });
    });

    group('ZfaFlightRecorderTrigger', () {
      testWidgets('records a reported error, forwards it, and restores the '
          'handler', (tester) async {
        final original = FlutterError.onError;
        final forwarded = <FlutterErrorDetails>[];
        final previousHandler = forwarded.add;
        FlutterError.onError = previousHandler;

        final recorder = ZfaFlightRecorder(
          clock: const ZfaSystemClock(),
          maxEntries: 8,
          maxBytes: 4096,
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
        expect(FlutterError.onError, isNot(equals(previousHandler)));

        FlutterError.reportError(
          FlutterErrorDetails(
            exception: StateError('boom'),
            stack: StackTrace.current,
          ),
        );

        expect(forwarded, hasLength(1), reason: 'the replaced handler runs');
        expect(recorder.entryCount, 1, reason: 'the error was recorded');

        await tester.pumpWidget(const SizedBox());
        expect(FlutterError.onError, equals(previousHandler));

        // The test binding asserts its own handler is back before teardown.
        FlutterError.onError = original;
      });
    });

    group('ZfaAppLifecycleBridge', () {
      testWidgets('renders its child', (tester) async {
        final bootstrap = (await _boot()).valueOrNull!;
        await _pump(
          tester,
          ZfaAppLifecycleBridge(bootstrap: bootstrap, child: const Text('app')),
        );

        expect(find.text('app'), findsOneWidget);
      });

      testWidgets('flushes on pause', (tester) async {
        final bootstrap = (await _boot()).valueOrNull!;
        var pauses = 0;
        await _pump(
          tester,
          ZfaAppLifecycleBridge(
            bootstrap: bootstrap,
            onPause: () async => pauses++,
            child: const Text('app'),
          ),
        );

        _driveToPaused(tester.binding);
        addTearDown(() => _restoreLifecycle(tester.binding));
        await tester.pump();

        expect(pauses, 1);
      });

      testWidgets('an exit request disposes the bootstrap and allows the '
          'exit', (tester) async {
        final module = _TrackingModule('exit');
        final bootstrap = (await _boot(modules: <ZfaModule>[module]))
            .valueOrNull!;
        await _pump(
          tester,
          ZfaAppLifecycleBridge(bootstrap: bootstrap, child: const Text('app')),
        );

        final response = await tester.binding.handleRequestAppExit();

        expect(response, AppExitResponse.exit);
        expect(module.stops, 1);
      });

      testWidgets('a refused exit request cancels and keeps the bootstrap', (
        tester,
      ) async {
        final module = _TrackingModule('exit-refused');
        final bootstrap = (await _boot(modules: <ZfaModule>[module]))
            .valueOrNull!;
        await _pump(
          tester,
          ZfaAppLifecycleBridge(
            bootstrap: bootstrap,
            onExitRequested: () async => false,
            child: const Text('app'),
          ),
        );

        final response = await tester.binding.handleRequestAppExit();

        expect(response, AppExitResponse.cancel);
        expect(module.stops, 0);
      });
    });

    group('ZfaIntentShortcuts', () {
      testWidgets('dispatches a bound key through the nearest controlled '
          'widget', (tester) async {
        final controller = _StubController(Object());
        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: controller,
            builder: (_, _) => ZfaIntentShortcuts<_StubController>(
              bindings: <ShortcutActivator, ZorphyIntentBase Function()>{
                const SingleActivator(LogicalKeyboardKey.keyA): _StubIntent.new,
              },
              autofocus: true,
              child: const Text('shortcuts'),
            ),
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump();

        expect(controller.lastIntent, isA<_StubIntent>());
      });

      testWidgets('an explicit context overrides the controlled widget '
          'context', (tester) async {
        final controller = _StubController(Object());
        final scoped = ZfaContext.root(traceId: 'shortcut-trace');
        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: controller,
            builder: (_, _) => ZfaIntentShortcuts<_StubController>(
              context: scoped,
              bindings: <ShortcutActivator, ZorphyIntentBase Function()>{
                const SingleActivator(LogicalKeyboardKey.keyB): _StubIntent.new,
              },
              autofocus: true,
              child: const Text('shortcuts'),
            ),
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
        await tester.pump();

        expect(controller.lastContext?.traceId, 'shortcut-trace');
      });

      testWidgets('an unbound key dispatches nothing', (tester) async {
        final controller = _StubController(Object());
        await _pump(
          tester,
          ControlledWidget<_StubController>.value(
            controller: controller,
            builder: (_, _) => ZfaIntentShortcuts<_StubController>(
              bindings: <ShortcutActivator, ZorphyIntentBase Function()>{
                const SingleActivator(LogicalKeyboardKey.keyA): _StubIntent.new,
              },
              child: const Text('shortcuts'),
            ),
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.pump();

        expect(controller.lastIntent, isNull);
      });
    });

    group('ZfaComputeBuilder', () {
      testWidgets('runs the work and rebuilds with its result', (tester) async {
        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: const InlineComputePool(),
            input: 3,
            work: (value) => value * 2,
            builder: (_, snapshot) => Text(
              snapshot.hasData
                  ? '${snapshot.data!.valueOrNull}'
                  : snapshot.connectionState.name,
            ),
          ),
        );
        expect(find.text('waiting'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(find.text('6'), findsOneWidget);
      });

      // The input-change rerun path is not exercised here: the emitted
      // bridge's didUpdateWidget passes a Future-returning arrow to
      // setState, which asserts and skips the rebuild (arrrrny/zuraffa#2480).
      // Until the emitter is fixed, this asserts the update contract that
      // does hold: an identical configuration never reruns the work.
      testWidgets('an identical configuration does not rerun the work', (
        tester,
      ) async {
        final pool = const InlineComputePool();
        var runs = 0;
        int work(int value) {
          runs++;
          return value * 2;
        }

        late void Function() rebuildParent;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = () => setState(() {});
              return ZfaComputeBuilder<int, int>(
                pool: pool,
                input: 3,
                work: work,
                builder: (_, snapshot) => Text('${snapshot.data?.valueOrNull}'),
              );
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(runs, 1);

        rebuildParent();
        await tester.pumpAndSettle();

        expect(runs, 1, reason: 'same pool, input, work and context');
      });

      testWidgets('a throwing work lands in the failure branch', (
        tester,
      ) async {
        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: const InlineComputePool(),
            input: 1,
            work: (_) => throw StateError('bad input'),
            builder: (_, snapshot) =>
                Text(snapshot.data?.errorOrNull?.message ?? 'pending'),
          ),
        );

        await tester.pumpAndSettle();

        expect(find.textContaining('bad input'), findsOneWidget);
      });

      testWidgets('hands the ambient context to the pool', (tester) async {
        final pool = _RecordingComputePool();
        final scoped = ZfaContext.root(traceId: 'compute-trace');
        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: pool,
            input: 1,
            work: (value) => value,
            zfaContext: scoped,
            builder: (_, _) => const SizedBox(),
          ),
        );

        await tester.pumpAndSettle();

        // The builder derives a child of the ambient context (see its
        // docstring): the trace is preserved, the span is its own.
        final recorded = pool.contexts.single!;
        expect(recorded.traceId, scoped.traceId);
        expect(recorded, isNot(same(scoped)));
      });

      testWidgets('cancels a run when it is superseded and when unmounted', (
        tester,
      ) async {
        int increment(int value) => value;
        final pool = _PendingComputePool();
        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: pool,
            input: 1,
            work: increment,
            builder: (_, _) => const SizedBox(),
          ),
        );
        await tester.pump();
        expect(pool.contexts, hasLength(1));
        final first = pool.contexts.single;
        expect(first.cancellation.isCancelled, isFalse);

        await _pump(
          tester,
          ZfaComputeBuilder<int, int>(
            pool: pool,
            input: 2,
            work: increment,
            builder: (_, _) => const SizedBox(),
          ),
        );
        await tester.pump();

        expect(pool.contexts, hasLength(2));
        expect(
          first.cancellation.isCancelled,
          isTrue,
          reason: 'the superseded run must be cancelled',
        );
        final second = pool.contexts.last;
        expect(second.cancellation.isCancelled, isFalse);

        await tester.pumpWidget(const SizedBox());

        expect(
          second.cancellation.isCancelled,
          isTrue,
          reason: 'unmounting must cancel the live run',
        );
      });
    });

    group('ZfaStoreQueryBuilder', () {
      testWidgets('hands the builder the watched slices', (tester) async {
        final adapter = _FakeStoreAdapter<_TestEntity>();
        final slices = <AsyncSlice<List<_TestEntity>>>[];
        await _pump(
          tester,
          ZfaStoreQueryBuilder<_TestEntity>(
            adapter: adapter,
            builder: (_, slice) {
              slices.add(slice);
              return const Text('query');
            },
          ),
        );

        expect(slices.last, isA<AsyncSliceLoading<List<_TestEntity>>>());
        expect(adapter.watchedWheres, <ZorphyFilter<_TestEntity>?>[null]);

        adapter.controllers.single.add(<_TestEntity>[const _TestEntity('a')]);
        await tester.idle();
        await tester.pump();
        expect(slices.last, isA<AsyncSliceReady<List<_TestEntity>>>());
        expect(
          (slices.last as AsyncSliceReady<List<_TestEntity>>).data,
          hasLength(1),
        );

        adapter.controllers.single.addError(StateError('watch failed'));
        await tester.idle();
        await tester.pump();
        expect(slices.last, isA<AsyncSliceFailed<List<_TestEntity>>>());
        expect(
          (slices.last as AsyncSliceFailed<List<_TestEntity>>).failure.message,
          contains('watch failed'),
        );
      });

      testWidgets('re-subscribes when the adapter changes', (tester) async {
        final first = _FakeStoreAdapter<_TestEntity>();
        final second = _FakeStoreAdapter<_TestEntity>();
        var received = 0;
        Widget tree(ZfaStoreAdapter<_TestEntity> adapter) =>
            ZfaStoreQueryBuilder<_TestEntity>(
              adapter: adapter,
              builder: (_, slice) {
                if (slice is AsyncSliceReady<List<_TestEntity>>) {
                  received += slice.data.length;
                }
                return const SizedBox();
              },
            );

        await _pump(tester, tree(first));
        await _pump(tester, tree(second));

        expect(second.watchedWheres, hasLength(1));
        first.controllers.single.add(<_TestEntity>[const _TestEntity('stale')]);
        await tester.idle();
        await tester.pump();

        expect(
          received,
          0,
          reason: 'the first adapter subscription must be cancelled',
        );

        second.controllers.single.add(<_TestEntity>[const _TestEntity('live')]);
        await tester.idle();
        await tester.pump();

        expect(received, 1, reason: 'the replacement adapter still delivers');
      });

      testWidgets(
        'a value-equal where rebuild keeps the subscription and the slice',
        (tester) async {
          final adapter = _FakeStoreAdapter<_TestEntity>();
          final slices = <AsyncSlice<List<_TestEntity>>>[];
          var id = 'a';
          late void Function() rebuildParent;
          await _pump(
            tester,
            StatefulBuilder(
              builder: (context, setState) {
                rebuildParent = () => setState(() {});
                return ZfaStoreQueryBuilder<_TestEntity>(
                  adapter: adapter,
                  // A fresh filter instance on every parent rebuild: the
                  // inline `where: Filter(...)` shape the issue reports.
                  where: _testEntityId.equals(id),
                  builder: (_, slice) {
                    slices.add(slice);
                    return const Text('query');
                  },
                );
              },
            ),
          );

          adapter.controllers.single.add(<_TestEntity>[const _TestEntity('a')]);
          await tester.idle();
          await tester.pump();
          expect(slices.last, isA<AsyncSliceReady<List<_TestEntity>>>());

          final rebuilds = slices.length;
          rebuildParent();
          await tester.pump();
          rebuildParent();
          await tester.pump();

          expect(
            adapter.watchedWheres,
            hasLength(1),
            reason: 'a value-equal where instance must not re-subscribe',
          );
          expect(
            slices.length,
            greaterThan(rebuilds),
            reason: 'the parent rebuilds must reach the builder',
          );
          expect(
            slices.skip(rebuilds),
            everyElement(isA<AsyncSliceReady<List<_TestEntity>>>()),
            reason: 'a value-equal where must not flash AsyncSliceLoading',
          );
        },
      );

      testWidgets('a different where value re-subscribes cleanly', (
        tester,
      ) async {
        final adapter = _FakeStoreAdapter<_TestEntity>();
        final slices = <AsyncSlice<List<_TestEntity>>>[];
        var id = 'a';
        late void Function() rebuildParent;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = () => setState(() {});
              return ZfaStoreQueryBuilder<_TestEntity>(
                adapter: adapter,
                where: _testEntityId.equals(id),
                builder: (_, slice) {
                  slices.add(slice);
                  return const SizedBox();
                },
              );
            },
          ),
        );

        adapter.controllers.single.add(<_TestEntity>[const _TestEntity('a')]);
        await tester.idle();
        await tester.pump();

        id = 'b';
        rebuildParent();
        await tester.pump();

        expect(adapter.watchedWheres, hasLength(2));
        expect(
          adapter.watchedWheres.last?.toWire(),
          containsPair('value', 'b'),
        );
        expect(slices.last, isA<AsyncSliceLoading<List<_TestEntity>>>());

        adapter.controllers.first.add(<_TestEntity>[
          const _TestEntity('stale'),
        ]);
        await tester.idle();
        await tester.pump();
        expect(
          slices.last,
          isA<AsyncSliceLoading<List<_TestEntity>>>(),
          reason: 'the old subscription must be cancelled',
        );

        adapter.controllers.last.add(<_TestEntity>[const _TestEntity('b')]);
        await tester.idle();
        await tester.pump();
        final ready = slices.last as AsyncSliceReady<List<_TestEntity>>;
        expect(ready.data.single.id, 'b');
      });
    });

    group('ZfaSyncStatusBuilder', () {
      testWidgets('polls the outbox and rebuilds the status slice', (
        tester,
      ) async {
        final storage = InMemoryOutboxStorage();
        final outbox = ZfaSyncOutbox<_TestEntity, String>(
          storage: storage,
          codec: _TestOutboxCodec(),
        );
        final slices = <AsyncSlice<ZfaSyncStatus>>[];
        await _pump(
          tester,
          ZfaSyncStatusBuilder<_TestEntity, String>(
            outbox: outbox,
            interval: const Duration(seconds: 1),
            builder: (_, slice) {
              slices.add(slice);
              return const Text('sync');
            },
          ),
        );
        await tester.pump();

        expect(slices.last, isA<AsyncSliceReady<ZfaSyncStatus>>());
        expect(
          (slices.last as AsyncSliceReady<ZfaSyncStatus>).data.isDrained,
          isTrue,
        );

        await storage.upsert(
          ZfaOutboxEntry(
            entryId: 'entry-1',
            entityType: '_TestEntity',
            entityKeyWire: const <String, Object?>{'id': 'a'},
            requestId: 'req-1',
            patchWire: const <String, Object?>{},
            createdAtMillis: 0,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect((slices.last as AsyncSliceReady<ZfaSyncStatus>).data.pending, 1);

        await tester.pumpWidget(const SizedBox());
      });
    });

    group('ZfaTaskProgressBuilder', () {
      ZfaTaskRecord record(
        String id,
        ZfaTaskStatus status, {
        int? nextAttemptAtMillis,
      }) => ZfaTaskRecord(
        taskId: id,
        taskName: 'task',
        taskVersion: 1,
        status: status,
        initialWireInput: const <String, Object?>{},
        ownerId: 'owner',
        leaseExpiresAtMillis: 0,
        nextAttemptAtMillis: nextAttemptAtMillis,
      );

      testWidgets('polls the storage and hands the builder derived progress', (
        tester,
      ) async {
        final storage = InMemoryTaskStorage();
        await storage.upsertTask(record('a', ZfaTaskStatus.running));
        final slices = <AsyncSlice<ZfaTaskProgress>>[];
        await _pump(
          tester,
          ZfaTaskProgressBuilder(
            storage: storage,
            interval: const Duration(seconds: 1),
            builder: (_, slice) {
              slices.add(slice);
              return const Text('progress');
            },
          ),
        );
        await tester.pump();

        final first = (slices.last as AsyncSliceReady<ZfaTaskProgress>).data;
        expect(first.total, 1);
        expect(first.running, 1);
        expect(first.fraction, 1);

        await storage.upsertTask(record('b', ZfaTaskStatus.waiting));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        final second = (slices.last as AsyncSliceReady<ZfaTaskProgress>).data;
        expect(second.total, 2);
        expect(second.waiting, 1);
        expect(second.fraction, 0.5);

        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('reports a failing storage as a failed slice', (
        tester,
      ) async {
        final slices = <AsyncSlice<ZfaTaskProgress>>[];
        await _pump(
          tester,
          ZfaTaskProgressBuilder(
            storage: _FailingTaskStorage(),
            builder: (_, slice) {
              slices.add(slice);
              return const SizedBox();
            },
          ),
        );
        await tester.pump();

        expect(slices.last, isA<AsyncSliceFailed<ZfaTaskProgress>>());
        expect(
          (slices.last as AsyncSliceFailed<ZfaTaskProgress>).failure.message,
          contains('task storage down'),
        );

        await tester.pumpWidget(const SizedBox());
      });

      test('derives running, waiting, due and fraction from records', () {
        final progress = ZfaTaskProgress(
          records: <ZfaTaskRecord>[
            record('a', ZfaTaskStatus.running, nextAttemptAtMillis: 500),
            record('b', ZfaTaskStatus.waiting, nextAttemptAtMillis: 500),
            record('c', ZfaTaskStatus.waiting, nextAttemptAtMillis: 5000),
          ],
          nowMillis: 1000,
        );

        expect(progress.total, 3);
        expect(progress.running, 1);
        expect(progress.waiting, 2);
        // `due` counts only waiting records whose next attempt is reached
        // (zuraffa_codegen#1212, zuraffa_flutter#77): the running record and
        // the waiting record scheduled in the future are not due.
        expect(progress.due, 1);
        expect(progress.fraction, closeTo(1 / 3, 1e-9));
        expect(
          const ZfaTaskProgress(
            records: <ZfaTaskRecord>[],
            nowMillis: 0,
          ).fraction,
          0,
        );
      });

      test(
        'a waiting record without a next attempt timestamp is never due',
        () {
          final progress = ZfaTaskProgress(
            records: <ZfaTaskRecord>[record('a', ZfaTaskStatus.waiting)],
            nowMillis: 1000,
          );

          expect(progress.waiting, 1);
          expect(progress.due, 0);
          expect(progress.fraction, 0);
        },
      );

      testWidgets('reads nowMillis from an injected clock', (tester) async {
        final storage = InMemoryTaskStorage();
        await storage.upsertTask(
          record('a', ZfaTaskStatus.waiting, nextAttemptAtMillis: 1500),
        );
        final clock = _FakeClock(1000);
        final slices = <AsyncSlice<ZfaTaskProgress>>[];
        await _pump(
          tester,
          ZfaTaskProgressBuilder(
            storage: storage,
            clock: clock,
            interval: const Duration(seconds: 1),
            builder: (_, slice) {
              slices.add(slice);
              return const SizedBox();
            },
          ),
        );
        await tester.pump();

        var progress = (slices.last as AsyncSliceReady<ZfaTaskProgress>).data;
        expect(progress.nowMillis, 1000);
        expect(progress.due, 0);

        clock.nowMillis = 1600;
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        progress = (slices.last as AsyncSliceReady<ZfaTaskProgress>).data;
        expect(progress.nowMillis, 1600);
        expect(progress.due, 1, reason: 'due is judged against the clock');

        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('drops a stale poll that completes after a storage swap', (
        tester,
      ) async {
        final stale = _ControllableTaskStorage();
        final fresh = _ControllableTaskStorage();
        final slices = <AsyncSlice<ZfaTaskProgress>>[];
        Widget build(ZfaTaskStorage storage) => ZfaTaskProgressBuilder(
          storage: storage,
          interval: const Duration(seconds: 1),
          builder: (_, slice) {
            slices.add(slice);
            return const SizedBox();
          },
        );

        await _pump(tester, build(stale));
        await tester.pump();
        expect(stale.reads, hasLength(1));

        // Swap the storage while the first read is still in flight: the
        // builder bumps its generation and queues the new read.
        await _pump(tester, build(fresh));
        await tester.pump();

        stale.reads.single.complete(<ZfaTaskRecord>[
          record('stale', ZfaTaskStatus.running),
        ]);
        await tester.pump();

        expect(fresh.reads, hasLength(1), reason: 'the queued refresh runs');
        fresh.reads.single.complete(<ZfaTaskRecord>[
          record('fresh', ZfaTaskStatus.waiting),
        ]);
        // The read's continuation is a microtask flushed at the end of a
        // pump, so the frame that renders its setState is the next one.
        await tester.pump();
        await tester.pump();

        final progress = (slices.last as AsyncSliceReady<ZfaTaskProgress>).data;
        expect(progress.records.map((r) => r.taskId), <String>['fresh']);
        expect(
          slices
              .whereType<AsyncSliceReady<ZfaTaskProgress>>()
              .expand((slice) => slice.data.records)
              .map((r) => r.taskId),
          isNot(contains('stale')),
          reason: 'the older result must be dropped',
        );

        await tester.pumpWidget(const SizedBox());
      });
    });
  });
}
