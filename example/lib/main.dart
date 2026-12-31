import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

/// Interactive showcase app for `zuraffa_flutter` using only
/// `package:flutter/widgets.dart` (matching the Layer 3 facade's no-Material
/// boundary).
///
/// Exercises:
/// - `ZuraffaAppRunner` with `ZuraffaBootstrap.run` (in-memory persistence)
/// - `ZfaScope` dependency lookup
/// - `CleanView` across `AsyncSlice` states
/// - `ControlledWidget.create` / `.value` with `ZfaIntentShortcuts`
/// - `ZfaSignalBuilder` and `ZfaComputeBuilder`
/// - `ZfaMarketScope`, `ZfaWindowScope`, `FlutterUncaughtErrorBridge`,
///   `ZfaAppLifecycleBridge`, `ZfaReactionListener`, `ZfaFlightRecorderTrigger`
/// - `ZfaAppVersionGate`, `ZfaFeatureFlagBuilder`, `ZfaConnectivityBanner`
/// - `ZfaViolationScope`, `ZfaFormField`, `ZfaPlatformMenuBar`, `ZfaMenuEntry`
/// - `ZfaAppRouter`, `ZfaRouterDelegate`, `ZfaRouteInformationParser`,
///   `ZfaTabShellNavigator`, `ZfaDestination`, `ZfaTabDestination`
void main() {
  runApp(const ZuraffaShowcaseApp());
}

/// Simple showcase controller demonstrating `ControlledWidget` ownership and
/// signal-driven rebuilds without generated feature code.
final class CounterController
    extends ZfaController<Object, ZorphyIntentBase, Object> {
  CounterController(int initial)
    : _state = ZfaSignal<Object>(Object(), initial);

  final ZfaSignal<Object> _state;
  int get count => _state.value as int;

  @override
  ZfaSignal<Object> get state => _state;

  @override
  Future<Result<Object?, AppFailure>> dispatch(
    ZorphyIntentBase intent,
    ZfaContext ctx,
  ) async {
    if (intent is IncrementIntent) {
      _state.value = count + intent.delta;
      return Result<Object?, AppFailure>.ok(_state.value);
    }
    return Result<Object?, AppFailure>.err(
      AppFailure.notFound(message: 'unknown intent: $intent'),
    );
  }

  @override
  void dispose() {}
}

final class IncrementIntent implements ZorphyIntentBase {
  const IncrementIntent({this.delta = 1});
  final int delta;
}

/// Application composition object exposed via [ZfaScope].
final class ShowcaseConfig {
  const ShowcaseConfig({required this.title});
  final String title;
}

final class ZuraffaShowcaseApp extends StatefulWidget {
  const ZuraffaShowcaseApp({super.key, this.bootstrapOverride});

  /// Optional test hook for deterministic bootstrap testing.
  final Future<Result<ZuraffaBootstrap, AppFailure>> Function()?
  bootstrapOverride;

  @override
  State<ZuraffaShowcaseApp> createState() => _ZuraffaShowcaseAppState();
}

final class _ZuraffaShowcaseAppState extends State<ZuraffaShowcaseApp> {
  final ZfaContext _rootContext = ZfaContext.root(traceId: 'showcase-root');
  final ZfaSignal<int> _signalCount = ZfaSignal<int>(Object(), 0);
  final ZfaSignal<Object?> _reactionIntent = ZfaSignal<Object?>(Object(), null);
  final ZfaReactionBus _reactionBus = ZfaReactionBus();
  final ZfaFlightRecorder _recorder = ZfaFlightRecorder(
    clock: const ZfaSystemClock(),
    maxEntries: 16,
    maxBytes: 8192,
  );
  final ZfaConnectivityService _connectivity = ZfaConnectivityService(
    initial: ZfaConnectivityState.wifi,
  );
  final FeatureFlagService _flags = FeatureFlagService(
    market: _defaultMarket,
    defaults: const <ZfaFeatureFlag>[
      ZfaFeatureFlag(key: 'showcase_banner', boolValue: true),
    ],
  );
  final AppVersionGateService _versionGate = AppVersionGateService(
    market: _defaultMarket,
    currentVersion: '8.0.0',
    policy: const ZfaAppVersionPolicy(
      minimumSupportedVersion: '7.0.0',
      latestVersion: '8.0.0',
    ),
  );

  late final ZfaRouterDelegate _delegate;
  late final ZfaAppRouter _router;

  static const ZfaMarketContext _defaultMarket = ZfaMarketContext(
    languageTag: 'en-US',
    countryCode: 'US',
    currencyCode: 'USD',
    timeZoneId: 'UTC',
    isRtl: false,
  );

  @override
  void initState() {
    super.initState();
    _delegate = ZfaRouterDelegate(
      context: _rootContext,
      initialLocation: '/tabs/overview',
      destinations: <ZfaDestination>[
        ZfaDestination(
          name: 'home',
          path: '/',
          builder: (_) => const Text('Home'),
        ),
        ZfaDestination(
          name: 'itemDetail',
          path: '/items/:id',
          builder: (state) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Item ${state.pathParameters['id'] ?? 'unknown'}'),
              GestureDetector(
                onTap: () => unawaited(_delegate.pop(_rootContext)),
                child: const Text('Back'),
              ),
            ],
          ),
        ),
        ZfaDestination(
          name: 'tabs',
          path: '/tabs',
          tabs: <ZfaTabDestination>[
            ZfaTabDestination(
              name: 'overviewTab',
              path: '/tabs/overview',
              builder: (_) => _OverviewTab(
                signalCount: _signalCount,
                reactionIntent: _reactionIntent,
                connectivity: _connectivity,
                flags: _flags,
                onOpenItem: () => unawaited(
                  _delegate.pushNamed(
                    'itemDetail',
                    pathParameters: const <String, String>{'id': '42'},
                    context: _rootContext,
                  ),
                ),
              ),
            ),
            ZfaTabDestination(
              name: 'formsTab',
              path: '/tabs/forms',
              builder: (_) => const _FormsTab(),
            ),
          ],
          tabShellBuilder: (shell) => Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  GestureDetector(
                    onTap: () => shell.select(0),
                    child: Text(
                      shell.currentIndex == 0 ? '[Overview]' : 'Overview',
                    ),
                  ),
                  const SizedBox(width: 16),
                  GestureDetector(
                    onTap: () => shell.select(1),
                    child: Text(shell.currentIndex == 1 ? '[Forms]' : 'Forms'),
                  ),
                ],
              ),
              Expanded(child: shell),
            ],
          ),
        ),
      ],
    );
    _router = ZfaAppRouter(
      routerDelegate: _delegate,
      routeInformationParser: const ZfaRouteInformationParser(),
      navigationPort: _delegate,
    );
  }

  @override
  void dispose() {
    _router.dispose();
    unawaited(_delegate.dispose());
    super.dispose();
  }

  Future<Result<ZuraffaBootstrap, AppFailure>> _bootstrap() {
    final override = widget.bootstrapOverride;
    if (override != null) {
      return override();
    }
    return ZuraffaBootstrap.run(
      descriptors: const <ZorphyEntityDescriptor>[],
      persistence: ZfaPersistenceDescriptor.inMemory(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: FlutterUncaughtErrorBridge(
        onFailure: (_) {},
        child: ZfaFlightRecorderTrigger(
          recorder: _recorder,
          traceId: _rootContext.traceId,
          child: ZuraffaAppRunner(
            bootstrap: _bootstrap,
            loading: (_) => const Text('Bootstrapping zuraffa_flutter...'),
            error: (_, failure, retry) => GestureDetector(
              onTap: retry,
              child: Text('Boot failed: ${failure.message} (tap to retry)'),
            ),
            router: (_, bootstrap) => ZfaAppLifecycleBridge(
              bootstrap: bootstrap,
              child: ZfaScope<ShowcaseConfig>(
                value: const ShowcaseConfig(title: 'zuraffa_flutter Showcase'),
                child: ZfaMarketScope(
                  market: _defaultMarket,
                  child: ZfaWindowScope(
                    windowId: 'main',
                    container: bootstrap.container,
                    child: ZfaAppVersionGate(
                      gate: _versionGate,
                      child: ZfaReactionListener(
                        bus: _reactionBus,
                        intents: _reactionIntent,
                        handler: (intent, _) async =>
                            const Result<Object?, AppFailure>.ok(null),
                        child: ZfaPlatformMenuBar(
                          entries: const <ZfaMenuEntry>[
                            ZfaMenuEntry(
                              label: 'App',
                              items: <ZfaMenuEntry>[
                                ZfaMenuEntry(label: 'About'),
                              ],
                            ),
                          ],
                          child: WidgetsApp.router(
                            color: const Color(0xFFFFFFFF),
                            routerConfig: _router.routerConfig,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.signalCount,
    required this.reactionIntent,
    required this.connectivity,
    required this.flags,
    required this.onOpenItem,
  });

  final ZfaSignal<int> signalCount;
  final ZfaSignal<Object?> reactionIntent;
  final ZfaConnectivityService connectivity;
  final FeatureFlagService flags;
  final VoidCallback onOpenItem;

  @override
  Widget build(BuildContext context) {
    final config = ZfaScope.of<ShowcaseConfig>(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(config.title),
          ZfaConnectivityBanner(service: connectivity),
          ZfaFeatureFlagBuilder(
            service: flags,
            flag: 'showcase_banner',
            builder: (_, enabled) => Text('Flag showcase_banner: $enabled'),
          ),
          CleanView<String>(
            slice: const AsyncSliceReady<String>(data: 'Ready slice'),
            ready: (_, data) => Text(data),
            loading: (_) => const Text('Loading slice'),
            empty: (_) => const Text('Idle slice'),
            error: (_, failure) => Text('Error: ${failure.message}'),
          ),
          ZfaSignalBuilder<int>(
            signal: signalCount,
            builder: (_, value) => GestureDetector(
              onTap: () {
                signalCount.value = value + 1;
                reactionIntent.value = 'tap-${value + 1}';
              },
              child: Text('Signal count: $value'),
            ),
          ),
          ZfaComputeBuilder<int, int>(
            pool: const InlineComputePool(),
            input: 21,
            work: (n) => n * 2,
            builder: (_, snapshot) => Text(
              snapshot.hasData
                  ? 'Computed: ${snapshot.data!.valueOrNull}'
                  : 'Computing...',
            ),
          ),
          ControlledWidget<CounterController>.create(
            create: (_) => CounterController(0),
            builder: (_, controller) => Builder(
              builder: (innerContext) => ZfaIntentShortcuts<CounterController>(
                bindings: <ShortcutActivator, ZorphyIntentBase Function()>{
                  const SingleActivator(LogicalKeyboardKey.keyI):
                      IncrementIntent.new,
                },
                autofocus: true,
                child: GestureDetector(
                  onTap: () => unawaited(
                    ControlledWidget.dispatch<CounterController>(
                      innerContext,
                      const IncrementIntent(),
                    ),
                  ),
                  child: Text('Controller count: ${controller.count}'),
                ),
              ),
            ),
          ),
          GestureDetector(onTap: onOpenItem, child: const Text('Open Item 42')),
        ],
      ),
    );
  }
}

final class _FormsTab extends StatelessWidget {
  const _FormsTab();

  @override
  Widget build(BuildContext context) {
    return ZfaViolationScope(
      violations: const <FieldViolation>[
        FieldViolation(
          path: '/address/city',
          expected: 'non-empty String',
          actual: 'empty',
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            ZfaFormField(
              field: 'city',
              builder: (_, violation) =>
                  Text('city error: ${violation?.expected ?? 'none'}'),
            ),
            ZfaFormField(
              field: 'cityCode',
              builder: (_, violation) =>
                  Text('cityCode error: ${violation?.expected ?? 'none'}'),
            ),
          ],
        ),
      ),
    );
  }
}
