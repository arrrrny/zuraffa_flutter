# zuraffa_flutter example

Offline, deterministic example (no credentials, no network).

## Run

```bash
cd example
flutter pub get
flutter analyze
flutter test --concurrency=2
```

To launch the interactive showcase app (`lib/main.dart`), generate a platform
runner first (none is committed so the example stays lightweight):

```bash
cd example
flutter create --platforms=macos .
flutter run -d macos
```

`flutter create` also generates a default `test/widget_test.dart` whose
template references `MyApp`, but this example defines `ZuraffaShowcaseApp`
instead — delete the generated `test/widget_test.dart` after creating the
runner so `flutter analyze` and `flutter test --concurrency=2` stay green.

Output ends with `[PASS] REQ-XX` lines (`ALL CHECKS PASSED` for the plugin examples).

## Coverage

| Req | Feature | Public surface | Assertions |
| --- | --- | --- | --- |
| REQ-01 | Runner, scope, CleanView, controller, signals, store, compute | ZuraffaAppRunner, ZfaScope, CleanView, ControlledWidget, ZfaSignalBuilder(+State), ZfaStoreQueryBuilder, ZfaComputeBuilder | scope lookup, 4 slice states, controller ownership, surgical rebuild |
| REQ-02 | Error, lifecycle, market, window, reaction, flight recorder | FlutterUncaughtErrorBridge, ZfaAppLifecycleBridge, ZfaMarketScope, ZfaWindowScope, ZfaReactionListener, ZfaFlightRecorderTrigger | handlers restored, propagation, one run per intent |
| REQ-03 | Version gate, flags, connectivity, sync, tasks | ZfaAppVersionGate, ZfaFeatureFlagBuilder, ZfaConnectivityBanner, ZfaSyncStatus(Builder), ZfaTaskProgress(Builder) | blocked states, rebuilds, zero-total progress |
| REQ-04 | Forms, shortcuts, menus, X-Ray | ZfaViolationScope, ZfaFormField, ZfaFieldViolationMatch, ZfaIntentShortcuts, ZfaMenuEntry, ZfaPlatformMenuBar, ZfaXrayUiRegistrar | path matching, key dispatch, attach/detach |
| REQ-05 | Router, deep links, tab shell | ZfaRoutePattern, ZfaDestination, ZfaTabDestination, ZfaDeepLinkBuffer, ZfaRouteInformationParser, ZfaPage, ZfaRouterDelegate, ZfaTabShellNavigator, ZfaRouteInformationProvider, ZfaAppRouter | params, FIFO buffer, tab state, pop |
| REQ-06 | Hydrate facet | HydrateFacetRefresher/Request/Summary, HydrateFacet | identity + wire round-trip |
| REQ-07 | E2E geometry, failures, drivers | ZfaE2eRect/Node/TreeDiff/Timeout/ProtocolError/Unavailable/Failure/Store/Ui/Driver/ChannelDriver/ExtensionUi, ZfaFlutterXrayDriver | diff, diagnostics, fake channel, live tree |
| REQ-08 | VM service driver | ZfaVmIsolate, ZfaVmServiceClient, LiveVmServiceClient, ZfaVmServiceE2eDriver, zfaVmServiceWebSocketUri, zfaVmServiceUriFromFlutterRunOutput, selectMainFlutterIsolate | URI conversion, isolate selection, fake client |

## Known Gaps & Workarounds

- REQ-02: [arrrrny/zuraffa_codegen#1967](https://github.com/arrrrny/zuraffa_codegen/issues/1967)
- REQ-05: [arrrrny/zuraffa_codegen#1969](https://github.com/arrrrny/zuraffa_codegen/issues/1969)
