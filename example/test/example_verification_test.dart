import 'dart:async';
import 'dart:ui' show AppExitResponse, PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vm_service/vm_service.dart' as vm;
import 'package:zuraffa_flutter/zuraffa_flutter.dart';
import 'package:zuraffa_flutter_testing/zuraffa_flutter_testing.dart';
import 'package:zuraffa_flutter_example/main.dart' as showcase;

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

Future<Result<ZuraffaBootstrap, AppFailure>> _boot({
  List<ZfaModule> modules = const <ZfaModule>[],
}) {
  return ZuraffaBootstrap.run(
    descriptors: const <ZorphyEntityDescriptor>[],
    modules: modules,
    persistence: ZfaPersistenceDescriptor.inMemory(),
  );
}

const ZfaMarketContext _usMarket = ZfaMarketContext(
  languageTag: 'en-US',
  countryCode: 'US',
  currencyCode: 'USD',
  timeZoneId: 'UTC',
  isRtl: false,
);

const ZfaMarketContext _trMarket = ZfaMarketContext(
  languageTag: 'tr-TR',
  countryCode: 'TR',
  currencyCode: 'TRY',
  timeZoneId: 'Europe/Istanbul',
  isRtl: false,
);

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

void _restoreLifecycle(WidgetsBinding binding) {
  if (binding.lifecycleState != AppLifecycleState.paused) {
    return;
  }
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

final class _DemoEntity implements ZorphyEntityBase<String> {
  const _DemoEntity(this.id);
  final String id;
}

const ZorphyField<_DemoEntity, String> _demoEntityId =
    ZorphyField<_DemoEntity, String>(
      name: 'id',
      jsonKey: 'id',
      pointer: '/id',
      get: _readDemoId,
      set: _writeDemoId,
    );

String _readDemoId(_DemoEntity entity) => entity.id;
_DemoEntity _writeDemoId(_DemoEntity entity, String value) =>
    _DemoEntity(value);

final class _DemoOutboxCodec implements ZfaOutboxCodec<_DemoEntity, String> {
  @override
  Map<String, Object?> encodeKey(String key) => <String, Object?>{'id': key};

  @override
  Map<String, Object?> encodePatch(ZorphyPatch<_DemoEntity> patch) =>
      patch.toWire();

  @override
  ZorphyBoundaryResult<String> decodeKey(Map<String, Object?> wire) =>
      BoundaryOk<String>(wire['id']! as String);

  @override
  ZorphyBoundaryResult<ZorphyPatch<_DemoEntity>> decodePatch(
    Map<String, Object?> wire,
  ) => throw UnimplementedError('decodePatch is not needed in this example');
}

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

final class _SpyController
    extends ZfaController<Object, ZorphyIntentBase, Object> {
  _SpyController(int initial) : _state = ZfaSignal<Object>(Object(), initial);

  final ZfaSignal<Object> _state;
  bool disposed = false;
  ZorphyIntentBase? lastIntent;

  @override
  ZfaSignal<Object> get state => _state;

  @override
  Future<Result<Object?, AppFailure>> dispatch(
    ZorphyIntentBase intent,
    ZfaContext ctx,
  ) async {
    lastIntent = intent;
    _state.value = (_state.value as int) + 1;
    return Result<Object?, AppFailure>.ok(_state.value);
  }

  @override
  void dispose() {
    disposed = true;
  }
}

final class _SpyIntent implements ZorphyIntentBase {
  const _SpyIntent();
}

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

final class _FakeXrayRegistrar implements ZfaXrayUiRegistrar {
  int attaches = 0;
  int detaches = 0;

  @override
  void attach() => attaches++;

  @override
  void detach() => detaches++;
}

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

void main() {
  testWidgets(
    'REQ-01: App runner, scope, CleanView, controller, signals, store & compute',
    (tester) async {
      final Result<int, AppFailure> coreOk = const Result.ok(42);
      expect(coreOk.isOk, isTrue);

      // ZuraffaAppRunner: unmount before bootstrap completes
      final lateBoot = Completer<Result<ZuraffaBootstrap, AppFailure>>();
      await _pump(
        tester,
        ZuraffaAppRunner(
          bootstrap: () => lateBoot.future,
          loading: (_) => const Text('boot-loading'),
          builder: (_, _) => const Text('boot-ready'),
        ),
      );
      expect(find.text('boot-loading'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      final disposedLater = (await _boot()).valueOrNull!;
      lateBoot.complete(Result<ZuraffaBootstrap, AppFailure>.ok(disposedLater));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // ZuraffaAppRunner: loading -> ready normal path
      await _pump(
        tester,
        ZuraffaAppRunner(
          bootstrap: _boot,
          loading: (_) => const Text('boot-loading'),
          builder: (_, _) => Builder(
            builder: (inner) => Text(
              ZuraffaAppRunner.containerOf(inner).toString().isNotEmpty
                  ? 'boot-ready'
                  : 'missing',
            ),
          ),
        ),
      );
      expect(find.text('boot-loading'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('boot-ready'), findsOneWidget);

      // ZfaScope: of inside, maybeOf null outside
      String? outside;
      String? inside;
      await _pump(
        tester,
        Column(
          children: <Widget>[
            Builder(
              builder: (context) {
                outside = ZfaScope.maybeOf<String>(context);
                return const SizedBox.shrink();
              },
            ),
            ZfaScope<String>(
              value: 'scoped-value',
              child: Builder(
                builder: (context) {
                  inside = ZfaScope.of<String>(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ],
        ),
      );
      expect(outside, isNull);
      expect(inside, 'scoped-value');

      // CleanView: all 4 AsyncSlice states distinct
      for (final (slice, expected) in <(AsyncSlice<String>, String)>[
        (const AsyncSliceIdle<String>(), 'slice-empty'),
        (const AsyncSliceLoading<String>(), 'slice-loading'),
        (const AsyncSliceReady<String>(data: 'slice-ready'), 'slice-ready'),
        (
          AsyncSliceFailed<String>(
            failure: AppFailure.notFound(message: 'slice-error'),
          ),
          'slice-error',
        ),
      ]) {
        await _pump(
          tester,
          CleanView<String>(
            slice: slice,
            empty: (_) => const Text('slice-empty'),
            loading: (_) => const Text('slice-loading'),
            ready: (_, data) => Text(data),
            error: (_, failure) => Text(failure.message),
          ),
        );
        expect(find.text(expected), findsOneWidget);
      }

      // ControlledWidget.create disposes on unmount; .value does not
      late _SpyController owned;
      await _pump(
        tester,
        ControlledWidget<_SpyController>.create(
          create: (_) => owned = _SpyController(1),
          builder: (_, c) => Text('owned:${c.state.value}'),
        ),
      );
      expect(find.text('owned:1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(owned.disposed, isTrue);

      final borrowed = _SpyController(10);
      await _pump(
        tester,
        ControlledWidget<_SpyController>.value(
          controller: borrowed,
          builder: (_, c) => Text('borrowed:${c.state.value}'),
        ),
      );
      expect(find.text('borrowed:10'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(borrowed.disposed, isFalse);

      // ZfaSignalBuilder + ZfaSignalBuilderState: surgical rebuild
      final signal = ZfaSignal<int>(Object(), 0);
      var parentBuilds = 0;
      var childBuilds = 0;
      await _pump(
        tester,
        Builder(
          builder: (_) {
            parentBuilds++;
            return ZfaSignalBuilder<int>(
              signal: signal,
              builder: (_, value) {
                childBuilds++;
                return Text('sig:$value');
              },
            );
          },
        ),
      );
      final signalState = tester.state<ZfaSignalBuilderState<int>>(
        find.byType(ZfaSignalBuilder<int>),
      );
      expect(signalState.leakDetector().watchedCount, 1);
      expect(parentBuilds, 1);
      expect(childBuilds, 1);

      signal.value = 5;
      await tester.pump();
      expect(find.text('sig:5'), findsOneWidget);
      expect(parentBuilds, 1);
      expect(childBuilds, 2);

      // ZfaStoreQueryBuilder
      final store = _FakeStoreAdapter<_DemoEntity>();
      await _pump(
        tester,
        ZfaStoreQueryBuilder<_DemoEntity>(
          adapter: store,
          where: _demoEntityId.equals('e1'),
          builder: (_, slice) => switch (slice) {
            AsyncSliceReady<List<_DemoEntity>>(:final data) => Text(
              'store:${data.map((e) => e.id).join(',')}',
            ),
            _ => const Text('store:loading'),
          },
        ),
      );
      expect(find.text('store:loading'), findsOneWidget);
      store.controllers.single.add(const <_DemoEntity>[_DemoEntity('e1')]);
      await tester.idle();
      await tester.pump();
      expect(find.text('store:e1'), findsOneWidget);
      for (final controller in store.controllers) {
        await controller.close();
      }

      // ZfaComputeBuilder (initial run + input change)
      int doubleIt(int n) => n * 2;
      await _pump(
        tester,
        ZfaComputeBuilder<int, int>(
          pool: const InlineComputePool(),
          input: 7,
          work: doubleIt,
          builder: (_, snapshot) => Text(
            snapshot.hasData
                ? 'compute:${snapshot.data!.valueOrNull}'
                : 'compute:wait',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('compute:14'), findsOneWidget);

      await _pump(
        tester,
        ZfaComputeBuilder<int, int>(
          pool: const InlineComputePool(),
          input: 9,
          work: doubleIt,
          builder: (_, snapshot) => Text(
            snapshot.hasData
                ? 'compute:${snapshot.data!.valueOrNull}'
                : 'compute:wait',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('compute:18'), findsOneWidget);

      // WORKAROUND(zfa-app-router-never-settles): https://github.com/arrrrny/zuraffa_codegen/issues/1969 — .workarounds/zfa-app-router-never-settles/workaround.md
      // Showcase app mounts cleanly (bounded pumps: the router never settles)
      await tester.pumpWidget(const showcase.ZuraffaShowcaseApp());
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('zuraffa_flutter Showcase'), findsOneWidget);
      expect(find.text('Controller count: 0'), findsOneWidget);
      await tester.tap(find.text('Controller count: 0'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Controller count: 1'), findsOneWidget);
      if (tester.binding.hasScheduledFrame) {
        // ignore: avoid_print
        print(
          '[WORKAROUND arrrrny/zuraffa_codegen#1969] DIAG: ZuraffaShowcaseApp still hasScheduledFrame after 10 pumps',
        );
      }

      // ignore: avoid_print
      print(
        '[PASS] REQ-01: App Runner, Scope, Signals, Controller & CleanView Bridges',
      );
    },
  );

  testWidgets(
    'REQ-02: Error, lifecycle, market, window, reaction & flight recorder',
    (tester) async {
      final originalFlutterOnError = FlutterError.onError;
      final originalPlatformOnError = PlatformDispatcher.instance.onError;
      final forwarded = <FlutterErrorDetails>[];
      final previousFlutter = forwarded.add;
      bool previousPlatform(Object error, StackTrace stack) => true;

      try {
        FlutterError.onError = previousFlutter;
        PlatformDispatcher.instance.onError = previousPlatform;

        AppFailure? capturedFailure;
        await _pump(
          tester,
          FlutterUncaughtErrorBridge(
            onFailure: (failure) => capturedFailure = failure,
            child: const Text('guarded'),
          ),
        );
        expect(FlutterError.onError, isNot(same(previousFlutter)));
        expect(
          PlatformDispatcher.instance.onError,
          isNot(same(previousPlatform)),
        );

        FlutterError.reportError(
          FlutterErrorDetails(exception: StateError('synthetic-ui-error')),
        );
        expect(capturedFailure, isNotNull);
        expect(forwarded, hasLength(1));

        await tester.pumpWidget(const SizedBox.shrink());
        expect(FlutterError.onError, same(previousFlutter));
        expect(PlatformDispatcher.instance.onError, same(previousPlatform));
      } finally {
        FlutterError.onError = originalFlutterOnError;
        PlatformDispatcher.instance.onError = originalPlatformOnError;
      }

      // Out-of-order dispose probe on nested FlutterUncaughtErrorBridge
      final outerKey = GlobalKey();
      final innerKey = GlobalKey();
      var mountOuter = true;
      late void Function(VoidCallback) update;
      final nestedBaseline = FlutterError.onError;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            return mountOuter
                ? FlutterUncaughtErrorBridge(
                    key: outerKey,
                    child: FlutterUncaughtErrorBridge(
                      key: innerKey,
                      child: const SizedBox.shrink(),
                    ),
                  )
                : FlutterUncaughtErrorBridge(
                    key: innerKey,
                    child: const SizedBox.shrink(),
                  );
          },
        ),
      );
      update(() => mountOuter = false);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      final restoredAfterOutOfOrder = FlutterError.onError;
      // Restore immediately before asserting so test binding teardown stays clean.
      FlutterError.onError = originalFlutterOnError;
      PlatformDispatcher.instance.onError = originalPlatformOnError;
      // Out-of-order dispose restores the pre-mount handler: the disposed
      // outer bridge no longer leaks its closure (zuraffa_codegen#1967).
      expect(restoredAfterOutOfOrder, same(nestedBaseline));

      // ZfaAppLifecycleBridge: pause flush + exit request cancel & allow
      final module = _TrackingModule('lifecycle');
      final bootstrap = (await _boot(modules: <ZfaModule>[module]))
          .valueOrNull!;
      var pauses = 0;
      var allowExit = false;
      await _pump(
        tester,
        ZfaAppLifecycleBridge(
          bootstrap: bootstrap,
          onPause: () async => pauses++,
          onExitRequested: () async => allowExit,
          child: const Text('lifecycle-app'),
        ),
      );
      _driveToPaused(tester.binding);
      addTearDown(() => _restoreLifecycle(tester.binding));
      await tester.pump();
      expect(pauses, 1);
      _restoreLifecycle(tester.binding);

      expect(
        await tester.binding.handleRequestAppExit(),
        AppExitResponse.cancel,
      );
      expect(module.stops, 0);
      allowExit = true;
      expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
      expect(module.stops, 1);

      // ZfaMarketScope propagation
      late ZfaMarketContext seenMarket;
      Widget marketApp(ZfaMarketContext market) => ZfaMarketScope(
        market: market,
        child: Builder(
          builder: (context) {
            seenMarket = ZfaMarketScope.of(context);
            return Text(seenMarket.countryCode);
          },
        ),
      );
      await _pump(tester, marketApp(_usMarket));
      expect(seenMarket.countryCode, 'US');
      await _pump(tester, marketApp(_trMarket));
      expect(seenMarket.countryCode, 'TR');

      // ZfaWindowScope propagation
      final container = ZfaContainer(
        registry: ZfaTypeRegistry(),
        store: null,
        outboxStorage: InMemoryOutboxStorage(),
        reactionBus: ZfaReactionBus(),
      );
      late ZfaWindowScope seenWindow;
      Widget windowApp(String id, String profile) => ZfaWindowScope(
        windowId: id,
        profileId: profile,
        container: container,
        child: Builder(
          builder: (context) {
            seenWindow = ZfaWindowScope.of(context);
            return Text('${seenWindow.windowId}:${seenWindow.profileId}');
          },
        ),
      );
      await _pump(tester, windowApp('main', 'default'));
      expect(seenWindow.windowId, 'main');
      await _pump(tester, windowApp('secondary', 'work'));
      expect(seenWindow.windowId, 'secondary');
      expect(seenWindow.profileId, 'work');

      // ZfaReactionListener fires per distinct intent
      final intents = ZfaSignal<Object?>(Object(), null);
      final fired = <Object?>[];
      final runs = <Result<ZfaReactionRun, AppFailure>>[];
      await _pump(
        tester,
        ZfaReactionListener(
          bus: ZfaReactionBus(),
          intents: intents,
          handler: (intent, _) async {
            fired.add(intent);
            return const Result<Object?, AppFailure>.ok(null);
          },
          onRun: runs.add,
          child: const Text('listener'),
        ),
      );
      intents.value = 'refresh';
      await tester.pump();
      intents.value = 'refresh';
      await tester.pump();
      expect(fired, <Object?>['refresh']);
      expect(runs, hasLength(1));

      // ZfaFlightRecorderTrigger captures FlutterError into ZfaFlightRecorder
      final savedBeforeRecorder = FlutterError.onError;
      final recorderForwarded = <FlutterErrorDetails>[];
      final recorderPrev = recorderForwarded.add;
      try {
        FlutterError.onError = recorderPrev;
        final recorder = ZfaFlightRecorder(
          clock: const ZfaSystemClock(),
          maxEntries: 8,
          maxBytes: 4096,
        );
        await _pump(
          tester,
          ZfaFlightRecorderTrigger(
            recorder: recorder,
            traceId: 'trace-req02',
            spanId: 'span-req02',
            child: const Text('recorded'),
          ),
        );
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: StateError('flight-recorder-error'),
            stack: StackTrace.current,
          ),
        );
        expect(recorder.entryCount, 1);
        expect(recorderForwarded, hasLength(1));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(FlutterError.onError, same(recorderPrev));
      } finally {
        FlutterError.onError = savedBeforeRecorder;
      }

      // ignore: avoid_print
      print(
        '[PASS] REQ-02: Error, Lifecycle, Market, Window, Reaction & Flight Recorder Bridges',
      );
    },
  );

  testWidgets(
    'REQ-03: Version gate, feature flags, connectivity, sync & task progress',
    (tester) async {
      // ZfaAppVersionGate: forceUpgrade -> supported
      final gate = AppVersionGateService(
        market: _usMarket,
        currentVersion: '1.0.0',
        policy: const ZfaAppVersionPolicy(
          minimumSupportedVersion: '2.0.0',
          latestVersion: '2.1.0',
        ),
      );
      await _pump(
        tester,
        ZfaAppVersionGate(
          gate: gate,
          blocked: (_, status) => Text('blocked:${status.name}'),
          child: const Text('version-ok'),
        ),
      );
      expect(find.text('version-ok'), findsNothing);
      expect(find.text('blocked:forceUpgradeRequired'), findsOneWidget);

      gate.currentVersion = '2.0.0';
      await tester.pump();
      expect(find.text('version-ok'), findsOneWidget);

      gate.currentVersion = '2.1.0';
      await tester.pump();
      expect(find.text('version-ok'), findsOneWidget);

      // ZfaFeatureFlagBuilder: toggle & fallback
      final flags = FeatureFlagService(
        market: _usMarket,
        defaults: const <ZfaFeatureFlag>[
          ZfaFeatureFlag(key: 'fast_checkout', boolValue: true),
        ],
      );
      await _pump(
        tester,
        Column(
          children: <Widget>[
            ZfaFeatureFlagBuilder(
              service: flags,
              flag: 'fast_checkout',
              builder: (_, value) => Text('flag:$value'),
            ),
            ZfaFeatureFlagBuilder(
              service: flags,
              flag: 'missing_flag',
              orElse: 'default-val',
              builder: (_, value) => Text('fallback:$value'),
            ),
          ],
        ),
      );
      expect(find.text('flag:true'), findsOneWidget);
      expect(find.text('fallback:default-val'), findsOneWidget);
      flags.applySnapshot(const <ZfaFeatureFlag>[
        ZfaFeatureFlag(key: 'fast_checkout', boolValue: false),
      ]);
      await tester.pump();
      expect(find.text('flag:false'), findsOneWidget);

      // ZfaConnectivityBanner: offline -> online -> captivePortal
      final connectivity = ZfaConnectivityService(
        initial: ZfaConnectivityState.offline,
      );
      await _pump(tester, ZfaConnectivityBanner(service: connectivity));
      expect(find.text('Offline'), findsOneWidget);
      connectivity.update(ZfaConnectivityState.wifi);
      await tester.pump();
      expect(find.text('Offline'), findsNothing);
      connectivity.update(ZfaConnectivityState.captivePortal);
      await tester.pump();
      expect(find.text('Waiting for network sign-in'), findsOneWidget);

      // ZfaSyncStatus + ZfaSyncStatusBuilder
      final outboxStorage = InMemoryOutboxStorage();
      final outbox = ZfaSyncOutbox<_DemoEntity, String>(
        storage: outboxStorage,
        codec: _DemoOutboxCodec(),
      );
      ZfaSyncStatus? syncStatus;
      await _pump(
        tester,
        ZfaSyncStatusBuilder<_DemoEntity, String>(
          outbox: outbox,
          interval: const Duration(seconds: 1),
          builder: (_, slice) {
            if (slice case AsyncSliceReady<ZfaSyncStatus>(:final data)) {
              syncStatus = data;
            }
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pump();
      expect(syncStatus?.isDrained, isTrue);
      await outboxStorage.upsert(
        const ZfaOutboxEntry(
          entryId: 'e1',
          entityType: '_DemoEntity',
          entityKeyWire: <String, Object?>{'id': '1'},
          requestId: 'r1',
          patchWire: <String, Object?>{},
          createdAtMillis: 0,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(syncStatus?.pending, 1);

      // ZfaTaskProgress + ZfaTaskProgressBuilder (including total == 0 probe)
      expect(
        const ZfaTaskProgress(
          records: <ZfaTaskRecord>[],
          nowMillis: 0,
        ).fraction,
        0,
      );
      final taskStorage = InMemoryTaskStorage();
      final clock = _FakeClock(1000);
      ZfaTaskProgress? progress;
      await _pump(
        tester,
        ZfaTaskProgressBuilder(
          storage: taskStorage,
          clock: clock,
          interval: const Duration(seconds: 1),
          builder: (_, slice) {
            if (slice case AsyncSliceReady<ZfaTaskProgress>(:final data)) {
              progress = data;
            }
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pump();
      expect(progress?.total, 0);
      expect(progress?.fraction, 0);

      await taskStorage.upsertTask(
        const ZfaTaskRecord(
          taskId: 't1',
          taskName: 'sync',
          taskVersion: 1,
          status: ZfaTaskStatus.running,
          initialWireInput: <String, Object?>{},
          ownerId: 'owner',
          leaseExpiresAtMillis: 0,
        ),
      );
      await taskStorage.upsertTask(
        const ZfaTaskRecord(
          taskId: 't2',
          taskName: 'sync',
          taskVersion: 1,
          status: ZfaTaskStatus.waiting,
          initialWireInput: <String, Object?>{},
          ownerId: 'owner',
          leaseExpiresAtMillis: 0,
          nextAttemptAtMillis: 1500,
        ),
      );
      clock.nowMillis = 1600;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(progress?.total, 2);
      expect(progress?.running, 1);
      expect(progress?.waiting, 1);
      expect(progress?.due, 1);
      expect(progress?.fraction, 0.5);

      await tester.pumpWidget(const SizedBox.shrink());

      // ignore: avoid_print
      print(
        '[PASS] REQ-03: App Version Gate, Feature Flags, Connectivity, Sync & Task Progress',
      );
    },
  );

  testWidgets(
    'REQ-04: Forms, violations, shortcuts, platform menus & X-Ray registrar',
    (tester) async {
      // ZfaViolationScope + ZfaFormField + ZfaFieldViolationMatch (prefix collision probe)
      const violations = <FieldViolation>[
        FieldViolation(
          path: '/address/city',
          expected: 'non-empty',
          actual: 'empty',
        ),
        FieldViolation(path: '/items[2]', expected: 'int', actual: 'null'),
      ];
      final seen = <String, FieldViolation?>{};
      await _pump(
        tester,
        ZfaViolationScope(
          violations: violations,
          child: Column(
            children: <Widget>[
              for (final field in const <String>[
                '/address/city',
                'cityCode',
                'items',
              ])
                ZfaFormField(
                  field: field,
                  builder: (_, violation) {
                    seen[field] = violation;
                    return Text(field);
                  },
                ),
            ],
          ),
        ),
      );
      // Fields are addressed by full path (matching is prefix-only per #2104),
      // so an unrelated leaf field must not false-attach a nested violation.
      expect(seen['/address/city']?.path, '/address/city');
      expect(seen['cityCode'], isNull);
      expect(seen['items']?.path, '/items[2]');
      expect(violations.first.matches('/address/city'), isTrue);
      expect(violations.first.matches('cityCode'), isFalse);

      // ZfaIntentShortcuts
      final controller = _SpyController(0);
      await _pump(
        tester,
        ControlledWidget<_SpyController>.value(
          controller: controller,
          builder: (_, _) => ZfaIntentShortcuts<_SpyController>(
            bindings: <ShortcutActivator, ZorphyIntentBase Function()>{
              const SingleActivator(LogicalKeyboardKey.keyS): _SpyIntent.new,
            },
            autofocus: true,
            child: const Text('shortcut-host'),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pump();
      expect(controller.lastIntent, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pump();
      expect(controller.lastIntent, isA<_SpyIntent>());

      // ZfaMenuEntry + ZfaPlatformMenuBar
      var selected = 0;
      final menuEntry = ZfaMenuEntry(
        label: 'File',
        items: <ZfaMenuEntry>[
          ZfaMenuEntry(
            label: 'Save',
            shortcut: const SingleActivator(LogicalKeyboardKey.keyS),
            onSelected: () => selected++,
          ),
        ],
      );
      final platformMenu = menuEntry.toPlatform() as PlatformMenu;
      expect(platformMenu.label, 'File');
      platformMenu.menus.single.onSelected!();
      expect(selected, 1);

      await _pump(
        tester,
        ZfaPlatformMenuBar(
          entries: <ZfaMenuEntry>[menuEntry],
          child: const Text('menu-body'),
        ),
      );
      expect(find.byType(PlatformMenuBar), findsOneWidget);
      expect(find.text('menu-body'), findsOneWidget);

      // ZfaXrayUiRegistrar attach/detach lifecycle on ZuraffaAppRunner
      final registrar = _FakeXrayRegistrar();
      await _pump(
        tester,
        ZuraffaAppRunner(
          bootstrap: _boot,
          xrayRegistrar: registrar,
          xrayLifecycleEnabled: () => true,
          builder: (_, _) => const Text('xray-app'),
        ),
      );
      await tester.pumpAndSettle();
      expect(registrar.attaches, 1);
      expect(registrar.detaches, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(registrar.detaches, 1);

      // ignore: avoid_print
      print(
        '[PASS] REQ-04: Forms, Violations, Shortcuts, Platform Menus & X-Ray UI Registrar',
      );
    },
  );

  testWidgets(
    'REQ-05: Declarative router, route patterns, deep links & tab shell',
    (tester) async {
      // ZfaRoutePattern
      final pattern = ZfaRoutePattern('/products/:id');
      expect(pattern.match('/products/42'), <String, String>{'id': '42'});
      expect(pattern.match('/products/42/extra'), isNull);
      expect(pattern.match('zikzak://products/99'), <String, String>{
        'id': '99',
      });
      expect(pattern.expand(<String, String>{'id': '42'}), '/products/42');
      expect(pattern.expand(const <String, String>{}), isNull);

      // ZfaDeepLinkBuffer FIFO ordering & drain once
      final buffer = ZfaDeepLinkBuffer(homePath: '/');
      expect(
        buffer.park(
          const ZfaRouteState(
            location: '/a',
            path: '/a',
            matchedLocation: '/a',
          ),
        ),
        '/',
      );
      expect(
        buffer.park(
          const ZfaRouteState(location: '/', path: '/', matchedLocation: '/'),
        ),
        '/',
      );
      expect(
        buffer.park(
          const ZfaRouteState(
            location: '/b',
            path: '/b',
            matchedLocation: '/b',
          ),
        ),
        '/',
      );
      expect(buffer.take()?.location, '/a');
      expect(buffer.take()?.location, '/b');
      expect(buffer.take(), isNull);

      // ZfaRouteInformationParser query param round-trip probe
      const parser = ZfaRouteInformationParser();
      final parsed = await parser.parseRouteInformation(
        RouteInformation(uri: Uri.parse('/products/42?sort=price&dir=asc')),
      );
      expect(parsed.location, '/products/42?sort=price&dir=asc');
      expect(parsed.queryParameters['sort'], 'price');
      expect(parsed.queryParameters['dir'], 'asc');
      expect(
        parser.restoreRouteInformation(parsed).uri.toString(),
        '/products/42?sort=price&dir=asc',
      );

      // ZfaRouteInformationProvider standalone lifecycle check
      final provider = ZfaRouteInformationProvider(initialLocation: '/');
      expect(provider.value.uri.toString(), '/');
      provider.setRouteInformation(RouteInformation(uri: Uri.parse('/next')));
      expect(provider.value.uri.toString(), '/next');
      provider.dispose();

      // ZfaRouterDelegate + ZfaTabShellNavigator + ZfaPage + ZfaAppRouter
      var ready = true;
      final readiness = _SimpleListenable();
      addTearDown(readiness.dispose);
      final rootCtx = ZfaContext.root();
      late ZfaTabShellNavigator capturedShell;
      final delegate = ZfaRouterDelegate(
        context: rootCtx,
        isReady: () => ready,
        refreshListenable: readiness,
        initialLocation: '/tabs/one',
        destinations: <ZfaDestination>[
          ZfaDestination(
            name: 'home',
            path: '/',
            builder: (_) => const Text('home'),
          ),
          ZfaDestination(
            name: 'detail',
            path: '/products/:id',
            builder: (state) => Text('detail:${state.pathParameters['id']}'),
          ),
          ZfaDestination(
            name: 'tabs',
            path: '/tabs',
            tabs: <ZfaTabDestination>[
              ZfaTabDestination(
                name: 'tabOne',
                path: '/tabs/one',
                builder: (_) => const Text('tab-one-body'),
              ),
              ZfaTabDestination(
                name: 'tabTwo',
                path: '/tabs/two',
                builder: (_) => const Text('tab-two-body'),
              ),
            ],
            tabShellBuilder: (shell) {
              capturedShell = shell;
              return shell;
            },
          ),
        ],
      );
      addTearDown(delegate.dispose);
      final appRouter = ZfaAppRouter(
        routerDelegate: delegate,
        routeInformationParser: parser,
        navigationPort: delegate,
      );
      addTearDown(appRouter.dispose);

      // Verify ZfaPage is used by delegate
      await _pump(tester, Router.withConfig(config: appRouter.routerConfig));
      expect(find.text('tab-one-body'), findsOneWidget);
      final standalonePage = const ZfaPage<void>(child: Text('page-child'));
      expect(standalonePage.child, isA<Text>());

      // Push an inner route onto tabOne, switch to tabTwo, switch back, and pop
      final tabOneNav = delegate.tabNavigatorKey('tabOne').currentState!;
      unawaited(
        tabOneNav.push(
          PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => const Text('tab-one-inner'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tabOneNav.canPop(), isTrue);

      capturedShell.select(1);
      await _settle(tester);
      expect(delegate.currentTab, 1);

      capturedShell.select(0);
      await _settle(tester);
      expect(delegate.currentTab, 0);
      expect(tabOneNav.canPop(), isTrue);

      final popResult = await delegate.pop(rootCtx);
      expect(popResult.isOk, isTrue);
      await _settle(tester);
      expect(tabOneNav.canPop(), isFalse);

      // Deep link buffers before ready and replays once ready flips
      ready = false;
      final parked = await delegate.openDeepLink(
        Uri.parse('/products/77'),
        context: rootCtx,
      );
      expect(parked.isOk, isTrue);
      expect(delegate.currentState.location, '/');
      ready = true;
      readiness.fire();
      await _settle(tester);
      expect(delegate.currentState.location, '/products/77');
      expect(find.text('detail:77'), findsOneWidget);

      // ignore: avoid_print
      print(
        '[PASS] REQ-05: Declarative Navigation, Deep Links & Tab Shell Router',
      );
    },
  );

  test('REQ-06: HydrateFacet testing helpers', () async {
    var okCalls = 0;
    Future<Result<HydrateFacetSummary, AppFailure>> okRefresher(
      HydrateFacetRequest request,
      ZfaPhaseRuntime runtime,
    ) async {
      okCalls++;
      return Ok<HydrateFacetSummary, AppFailure>(
        HydrateFacetSummary(
          facetId: request.facetId,
          refreshedCount: 12,
          elapsedMillis: 4,
          ok: true,
        ),
      );
    }

    final HydrateFacetRefresher refresher = okRefresher;
    final facet = HydrateFacet(refresher: refresher);
    const request = HydrateFacetRequest(
      facetId: 'price',
      configVersion: 2,
      refreshKey: 'manual-1',
    );
    final task = facet.build(request);
    expect(task.name, 'HydrateFacet');
    expect(task.version, 1);
    expect(task.extractIdentity(request), <String, Object?>{
      'facetId': 'price',
      'configVersion': 2,
      'refreshKey': 'manual-1',
    });

    final phase = task.phases.first;
    final decodedRequest =
        phase.decodeInput(phase.encodeInput(request)) as HydrateFacetRequest;
    expect(decodedRequest.facetId, 'price');
    expect(decodedRequest.configVersion, 2);
    expect(decodedRequest.refreshKey, 'manual-1');

    // Execute the refresh phase with a test runtime and verify callback + result.
    final runtime = _FakePhaseRuntime(
      taskId: task.taskId,
      phaseName: phase.name,
    );
    final okResult = await phase.execute(decodedRequest, runtime);
    expect(okCalls, 1);
    expect(okResult.isOk, isTrue);
    final okSummary = okResult.valueOrNull! as HydrateFacetSummary;
    expect(okSummary.facetId, 'price');
    expect(okSummary.refreshedCount, 12);
    expect(okSummary.elapsedMillis, 4);
    expect(okSummary.ok, isTrue);

    final decodedSummary = phase.decodeOutput(
      phase.encodeOutput(okSummary),
    ) as HydrateFacetSummary;
    expect(decodedSummary.refreshedCount, 12);
    expect(decodedSummary.elapsedMillis, 4);
    expect(decodedSummary.ok, isTrue);

    // Execute a failing refresh phase and verify the injected failure propagates.
    var failCalls = 0;
    final failingFacet = HydrateFacet(
      refresher: (req, _) async {
        failCalls++;
        return Result<HydrateFacetSummary, AppFailure>.err(
          AppFailure.notFound(message: 'facet ${req.facetId} missing'),
        );
      },
    );
    const failRequest = HydrateFacetRequest(
      facetId: 'inventory',
      configVersion: 1,
    );
    final failTask = failingFacet.build(failRequest);
    expect(failTask.name, 'HydrateFacet');
    final failPhase = failTask.phases.first;
    final failResult = await failPhase.execute(
      failRequest,
      _FakePhaseRuntime(taskId: failTask.taskId, phaseName: failPhase.name),
    );
    expect(failCalls, 1);
    expect(failResult.isErr, isTrue);
    expect(failResult.errorOrNull, isA<NotFoundFailure>());
    expect(failResult.errorOrNull?.message, 'facet inventory missing');

    // ignore: avoid_print
    print('[PASS] REQ-06: Hydrate Facet Testing Helpers');
  });

  testWidgets(
    'REQ-07: E2E geometry, models, failures, channel & xray drivers',
    (tester) async {
      // Geometry + node tree + diff
      const before = ZfaE2eNode(
        contractId: 'root',
        children: <ZfaE2eNode>[
          ZfaE2eNode(
            contractId: 'btn.save',
            text: 'Save',
            bounds: ZfaE2eRect(left: 0, top: 0, width: 100, height: 40),
          ),
          ZfaE2eNode(contractId: 'label.old', text: 'Old'),
        ],
      );
      final parsedRect = switch (ZfaE2eRect.fromJson(
        before.children.first.bounds!.toJson(),
      )) {
        BoundaryOk<ZfaE2eRect>(:final value) => value,
        BoundaryErr<ZfaE2eRect>(:final violations) => fail(
          'bounds parse failed: $violations',
        ),
      };
      expect(parsedRect.width, 100);
      expect(parsedRect.height, 40);

      const after = ZfaE2eNode(
        contractId: 'root',
        children: <ZfaE2eNode>[
          ZfaE2eNode(
            contractId: 'btn.save',
            text: 'Saved',
            bounds: ZfaE2eRect(left: 0, top: 0, width: 100, height: 40),
          ),
          ZfaE2eNode(contractId: 'label.new', text: 'New'),
        ],
      );
      final diff = ZfaE2eWireCodec.treeDiffBetween(before, after);
      expect(diff.added, <String>['label.new']);
      expect(diff.removed, <String>['label.old']);
      expect(diff.changed, containsAll(<String>['btn.save']));
      expect(diff.changed, isNot(contains('label.old')));
      expect(
        diff.added.isEmpty && diff.removed.isEmpty && diff.changed.isEmpty,
        isFalse,
      );

      // Typed failure types produce distinct diagnostics
      const timeout = ZfaE2eTimeout(
        operation: 'ui.waitFor(x)',
        timeout: Duration(milliseconds: 50),
        route: '/home',
        visibleContractIds: <String>['btn.save'],
        pendingTasks: <String>['sync'],
      );
      const protocolError = ZfaE2eProtocolError('query', <String, Object?>{
        'bad': true,
      }, detail: 'missing records');
      const unavailable = ZfaE2eUnavailable(
        'ui.act',
        'wire ext.zuraffa.ui.act',
      );
      const failure = ZfaE2eFailure('dispatch', <String, Object?>{
        'code': 'xray.denied',
        'message': 'nope',
      });
      expect(timeout.toString(), contains('/home'));
      expect(protocolError.toString(), contains('missing records'));
      expect(unavailable.toString(), contains('wire ext.zuraffa.ui.act'));
      expect(failure.code, 'xray.denied');
      expect(failure.message, 'nope');

      // ZfaE2eStore + ZfaE2eChannelDriver + ZfaE2eExtensionUi + ZfaE2eUi + ZfaE2eDriver
      final store = ZfaE2eStore<_DemoEntity>(
        name: 'Demo',
        encode: (e) => <String, Object?>{'id': e.id},
        decode: (w) => _DemoEntity(w['id']! as String),
      );
      final ZfaE2eDriver driver = _FakeChannelDriver(after);
      final ZfaE2eUi ui = driver.ui;
      expect(ui, isA<ZfaE2eExtensionUi>());

      expect((await driver.describe())['route'], '/home');
      expect(
        await driver.seedStore(store, const <_DemoEntity>[_DemoEntity('1')]),
        1,
      );
      final queried = await driver.queryStore(store);
      expect(queried.single.id, '1');
      expect((await driver.dispatch('Ping'))['accepted'], isTrue);
      await driver.navigate('/next');
      await driver.waitForTaskIdle(taskName: 'sync');
      final node = await ui.waitFor('btn.save');
      expect(node.text, 'Saved');
      expect(await ui.readText('btn.save'), 'Saved');
      await ui.tap('btn.save');
      await ui.enterText('btn.save', 'hi');
      await ui.toggle('btn.save');
      await ui.select('btn.save', 'a');
      await ui.scrollTo('btn.save');
      await ui.waitIdle();
      final uiDiff = await ui.diff(before: before);
      expect(uiDiff.changed, contains('btn.save'));
      await driver.close();

      // ZfaFlutterXrayDriver over a live mounted tree
      var tapped = 0;
      final textController = TextEditingController();
      final focusNode = FocusNode();
      addTearDown(textController.dispose);
      addTearDown(focusNode.dispose);
      await _pump(
        tester,
        Column(
          children: <Widget>[
            GestureDetector(
              key: const ValueKey<String>('contract:xray.btn'),
              onTap: () => tapped++,
              child: const Text('Tap me'),
            ),
            EditableText(
              key: const ValueKey<String>('contract:xray.input'),
              controller: textController,
              focusNode: focusNode,
              style: const TextStyle(color: Color(0xFF000000)),
              cursorColor: const Color(0xFF000000),
              backgroundCursorColor: const Color(0xFF000000),
            ),
          ],
        ),
      );
      const xray = ZfaFlutterXrayDriver();
      final nodes = await xray.tree();
      expect(
        nodes.map((n) => n.contractId),
        containsAll(<String>['xray.btn', 'xray.input']),
      );
      // The driver awaits endOfFrame, which only completes while frames pump.
      Future<void> drive(Future<void> action) async {
        var done = false;
        unawaited(action.whenComplete(() => done = true));
        for (var i = 0; i < 20 && !done; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(done, isTrue, reason: 'xray action completed under pumping');
      }

      await drive(xray.tap('xray.btn'));
      expect(tapped, 1);
      await drive(xray.enterText('xray.input', 'hello xray'));
      expect(textController.text, 'hello xray');
      await drive(xray.waitIdle());

      // ignore: avoid_print
      print('[PASS] REQ-07: E2E Geometry, Models, Failures & Drivers');
    },
  );

  test('REQ-08: VM Service E2E driver & URI helpers', () async {
    // zfaVmServiceWebSocketUri
    expect(
      zfaVmServiceWebSocketUri(Uri.parse('http://127.0.0.1:8181/tok=/'))
          .toString(),
      'ws://127.0.0.1:8181/tok=/ws',
    );
    expect(
      zfaVmServiceWebSocketUri(Uri.parse('https://host:9999/tok')).toString(),
      'wss://host:9999/tok/ws',
    );
    expect(
      zfaVmServiceWebSocketUri(Uri.parse('ws://127.0.0.1:8181/tok=/ws'))
          .toString(),
      'ws://127.0.0.1:8181/tok=/ws',
    );
    expect(
      () => zfaVmServiceWebSocketUri(Uri.parse('file:///tmp/nope')),
      throwsArgumentError,
    );

    // zfaVmServiceUriFromFlutterRunOutput (including trailing slash + auth token)
    expect(
      zfaVmServiceUriFromFlutterRunOutput(
        'A Dart VM Service on macOS is available at: http://127.0.0.1:54321/AbCd=/',
      ),
      Uri.parse('http://127.0.0.1:54321/AbCd=/'),
    );
    expect(zfaVmServiceUriFromFlutterRunOutput('Syncing files...'), isNull);

    // selectMainFlutterIsolate
    const isolates = <ZfaVmIsolate>[
      ZfaVmIsolate(id: 'isolates/0', name: 'vm-service'),
      ZfaVmIsolate(
        id: 'isolates/1',
        name: 'worker',
        extensionRPCs: <String>['ext.zuraffa.describe'],
      ),
      ZfaVmIsolate(id: 'isolates/2', name: 'main'),
    ];
    // The generated contract selects the ext.zuraffa-registered isolate as the
    // main isolate, ahead of a main-named one.
    expect(selectMainFlutterIsolate(isolates), 'isolates/1');
    expect(
      selectMainFlutterIsolate(isolates.where((i) => i.name != 'main')),
      'isolates/1',
    );
    expect(
      selectMainFlutterIsolate(const <ZfaVmIsolate>[
        ZfaVmIsolate(id: 'isolates/0', name: 'vm-service'),
      ]),
      isNull,
    );

    // LiveVmServiceClient type reference without opening a live socket
    final Type liveClientType = LiveVmServiceClient;
    expect(liveClientType, isNotNull);
    final Type vmServiceType = vm.VmService;
    expect(vmServiceType, isNotNull);

    // ZfaVmServiceE2eDriver with fake ZfaVmServiceClient
    final fakeClient = _FakeVmServiceClient();
    final vmDriver = ZfaVmServiceE2eDriver.withClient(fakeClient);
    final described = await vmDriver.describe();
    expect(described['route'], '/vm-home');
    expect((await vmDriver.dispatch('Refresh'))['accepted'], isTrue);
    await vmDriver.close();
    expect(fakeClient.closed, isTrue);

    // ignore: avoid_print
    print('[PASS] REQ-08: VM Service E2E Driver & URI Helpers');
    // ignore: avoid_print
    print('ALL CHECKS PASSED');
  });
}

final class _FakeChannelDriver extends ZfaE2eChannelDriver {
  _FakeChannelDriver(this._tree);

  final ZfaE2eNode _tree;
  String _route = '/home';
  final List<Map<String, Object?>> _records = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> call(
    String extension, [
    Map<String, Object?> request = const <String, Object?>{},
  ]) async {
    return switch (extension) {
      'describe' => <String, Object?>{'route': _route},
      'store.seed' => () {
        final records = request['records']! as List<Object?>;
        for (final r in records) {
          _records.add(r! as Map<String, Object?>);
        }
        return <String, Object?>{'seeded': records.length};
      }(),
      'query' => <String, Object?>{
        'records': <Object?>[
          for (final r in _records)
            <String, Object?>{'key': r['id'], 'value': r},
        ],
      },
      'dispatch' => <String, Object?>{'accepted': true},
      'navigate' => () {
        _route = request['name']! as String;
        return <String, Object?>{'ok': true};
      }(),
      'task.waitIdle' => <String, Object?>{'idle': true},
      'tree' => <String, Object?>{'tree': _tree.toJson()},
      'ui.query' => <String, Object?>{
        'result': <String, Object?>{
          'text': _tree.find(request['contractId']! as String)?.text,
        },
      },
      'ui.act' => <String, Object?>{'ok': true},
      _ => throw UnsupportedError('unknown extension: $extension'),
    };
  }

  @override
  Future<void> close() async {}
}

final class _FakeVmServiceClient implements ZfaVmServiceClient {
  bool closed = false;

  @override
  Future<List<ZfaVmIsolate>> isolates() async => const <ZfaVmIsolate>[
    ZfaVmIsolate(
      id: 'isolates/main',
      name: 'main',
      extensionRPCs: <String>['ext.zuraffa.describe'],
    ),
  ];

  @override
  Future<Map<String, Object?>> callExtension(
    String isolateId,
    String method,
    Map<String, Object?> args,
  ) async {
    if (method == 'ext.zuraffa.describe') {
      return <String, Object?>{'route': '/vm-home'};
    }
    if (method == 'ext.zuraffa.dispatch') {
      return <String, Object?>{'accepted': true};
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

// WORKAROUND(zfa-app-router-never-settles): https://github.com/arrrrny/zuraffa_codegen/issues/1969 — .workarounds/zfa-app-router-never-settles/workaround.md
/// Bounded settle: the router re-reports route information after each
/// navigation, so `pumpAndSettle` never reports an idle frame queue.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

final class _SimpleListenable extends ChangeNotifier {
  void fire() => notifyListeners();
}

final class _FakePhaseRuntime implements ZfaPhaseRuntime {
  _FakePhaseRuntime({required this.taskId, required this.phaseName})
    : context = ZfaContext.root();

  @override
  final ZfaContext context;

  @override
  final String taskId;

  @override
  final String phaseName;

  @override
  int get attempt => 1;

  @override
  String idempotencyKey([String? suffix]) =>
      suffix == null ? '$taskId:$phaseName' : '$taskId:$phaseName:$suffix';

  @override
  Future<bool> renewLease() async => true;

  @override
  Future<T> memoize<T>({
    required String key,
    required Map<String, Object?> Function(T value) toWire,
    required T Function(Map<String, Object?> wire) fromWire,
    required Future<T> Function() compute,
  }) => compute();

  @override
  Future<Result<O, AppFailure>> childTask<I, O>({
    required String childKey,
    required ZfaTask<I, O> Function(String parentId, String childKey) build,
  }) async => Result<O, AppFailure>.err(
    AppFailure.unexpected(message: 'childTask unused in REQ-06'),
  );

  @override
  Future<Result<R, AppFailure>> withLeaseRenewal<R>(
    Future<Result<R, AppFailure>> Function() work, {
    Duration? interval,
  }) => work();
}
