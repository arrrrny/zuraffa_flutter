---
schema_version: 1
repo: arrrrny/zuraffa_flutter
layout: federated-plugin
primary_package: zuraffa_flutter@8.0.0-dev.66
generated_from_commit: 89d39c6
existing_example_status: stub
packages:
  - name: zuraffa_flutter
    path: .
    kind: flutter
    example_dir: example
    entrypoint: example/lib/main.dart
  - name: zuraffa_background_platform_interface
    path: zuraffa_background_platform_interface
    kind: dart
    example_dir: zuraffa_background_platform_interface/example
    entrypoint: zuraffa_background_platform_interface/example/bin/zuraffa_background_platform_interface_example.dart
  - name: zuraffa_background
    path: zuraffa_background
    kind: flutter
    example_dir: zuraffa_background/example
    entrypoint: zuraffa_background/example/lib/main.dart
  - name: zuraffa_background_android
    path: zuraffa_background_android
    kind: flutter
    example_dir: zuraffa_background_android/example
    entrypoint: zuraffa_background_android/example/lib/main.dart
  - name: zuraffa_background_darwin
    path: zuraffa_background_darwin
    kind: flutter
    example_dir: zuraffa_background_darwin/example
    entrypoint: zuraffa_background_darwin/example/lib/main.dart
total_requirements: 12
---

# Example Plan — zuraffa_flutter

## 1. Package Mission, Ecosystem Role & Repo Rules

- **Mission**: `zuraffa_flutter` is the Layer 3 Flutter UI facade generated from `zuraffa_core` by `zuraffa_codegen`, bundling 28 Flutter bridge widgets/scopes, 10 declarative navigation/router types, 24 headless/VM-service E2E testing drivers (`zuraffa_flutter_testing.dart`), and the workspace's federated `zuraffa_background*` OS background scheduler plugin family.
- **Ecosystem role**: Layer 3 Flutter facade (`arrrrny/zuraffa#2259`). Re-exports `package:zuraffa/zuraffa.dart` so apps get core + Flutter from one import. Workspace members in root `pubspec.yaml` include `zuraffa_background`, `zuraffa_background_platform_interface`, `zuraffa_background_android`, and `zuraffa_background_darwin`.
- **Package & barrel inventory**:
  - `zuraffa_flutter@8.0.0-dev.66` (publishable, Flutter `>=3.50.0`, Dart `^3.14.0`, path `.`):
    - `lib/zuraffa_flutter.dart` (38 primary symbols; re-exports `package:zuraffa/zuraffa.dart`)
    - `lib/zuraffa_flutter_testing.dart` (24 primary symbols)
  - `zuraffa_background_platform_interface@8.0.0-dev.66` (publishable, pure Dart `^3.14.0`, path `zuraffa_background_platform_interface`):
    - `lib/zuraffa_background_platform_interface.dart` (8 primary symbols)
  - `zuraffa_background@8.0.0-dev.66` (`publish_to: none` workspace plugin, Flutter, path `zuraffa_background`):
    - `lib/zuraffa_background.dart` (4 primary symbols; re-exports 3 symbols from `zuraffa_core/durable.dart`)
  - `zuraffa_background_android@8.0.0-dev.66` (`publish_to: none` endorsed Android WorkManager plugin, path `zuraffa_background_android`):
    - `lib/zuraffa_background_android.dart` (0 Dart exports; native Kotlin `dev.arrrrny.zuraffa_background.ZuraffaBackgroundPlugin` on MethodChannel `'zuraffa_background'`)
  - `zuraffa_background_darwin@8.0.0-dev.66` (`publish_to: none` endorsed iOS/macOS plugin, path `zuraffa_background_darwin`):
    - `lib/zuraffa_background_darwin.dart` (0 Dart exports; native Swift `ZuraffaBackgroundPlugin` on MethodChannel `'zuraffa_background'`)
- **Mandatory repo rules** (from `AGENTS.md` and `~/.agents/AGENTS.md`):
  - **No hand-written `lib/` in facade**: `zuraffa_flutter/lib/` is emitter output verified byte-for-byte against `zuraffa_codegen`.
  - **Federated plugin architecture**: `zuraffa_background_platform_interface` depends only on `zuraffa_core` (zero Flutter); `zuraffa_background` depends on platform interface + endorsed platform packages.
  - **Misfire rule**: STOP on first misfire, file issue on owning `arrrrny/<repo>`, apply minimal isolated workaround in `example/`, link issue.
  - **Spelling rule**: GitHub owner is `arrrrny` (exactly four `r`s).

## 2. Current Example Audit & Pub.dev Compliance Gap

| Check | Current State | Required Target | Gap? |
| ----- | ------------- | --------------- | ---- |
| Example directory location | `example/` at repo root (README stub only); all 4 sibling packages lack `example/` | Pub.dev-discoverable `example/` in `zuraffa_flutter` and `zuraffa_background_platform_interface` (plus workspace verification for `zuraffa_background*`) | Yes |
| `example/pubspec.yaml` | **Missing** in root `example/` and all siblings | `publish_to: none` + local `path:` dependency to working copy | Yes |
| `example/README.md` | Root stub (191 bytes; 5-line comment snippet); missing in all siblings | Full feature × surface × assertion table + run commands | Yes |
| Entrypoint (`example/lib/main.dart`) | **Missing** (0 Dart files in entire repo's `example/`) | Runnable Flutter showcase app driving core bridges + router | Yes |
| Headless verification test | **Missing** | `example/test/example_verification_test.dart` passing under `flutter test` | Yes |
| Primary API coverage | `0 / 74` primary symbols across all 5 packages (`0 / 62` `zuraffa_flutter`, `0 / 8` platform interface, `0 / 4` `zuraffa_background`) | `74 / 74` primary symbols (100%) | Yes |

### Federated Sibling Matrix

| Package | Publishable | `example_dir` | How Exercised |
| ------- | ----------- | ------------- | ------------- |
| `zuraffa_flutter` | Yes | `example/` | `lib/main.dart` + `test/example_verification_test.dart` (REQ-01..REQ-08) |
| `zuraffa_background_platform_interface` | Yes | `zuraffa_background_platform_interface/example/` | Pure-Dart `bin/..._example.dart` running conformance & wire codec (REQ-09) |
| `zuraffa_background` | No (`publish_to: none`) | `zuraffa_background/example/` | Widget/unit verification over fake `'zuraffa_background'` MethodChannel (REQ-10) |
| `zuraffa_background_android` | No (`publish_to: none`) | `zuraffa_background_android/example/` | Fake MethodChannel contract parity with `ZuraffaBackgroundPlugin.kt` (REQ-11) |
| `zuraffa_background_darwin` | No (`publish_to: none`) | `zuraffa_background_darwin/example/` | Fake MethodChannel contract parity with `ZuraffaBackgroundPlugin.swift` (REQ-12) |

## 3. Execution & Verification Harness

```bash
# Primary Flutter facade example (REQ-01..REQ-08)
cd example
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test test/example_verification_test.dart

# Publishable pure-Dart platform interface example (REQ-09)
cd ../zuraffa_background_platform_interface/example
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart run

# Federated plugin verification tests (REQ-10..REQ-12; fake MethodChannel offline)
cd ../../zuraffa_background/example
flutter test
```

- **Exit-code & output contract**: Prints `[PASS] REQ-XX: <title>` for each requirement, `[WORKAROUND arrrrny/<repo>#N]` or `[BLOCKED arrrrny/<repo>#N]` if an issue was filed, and ends with `ALL CHECKS PASSED` (exit 0). Any unexpected assertion failure exits non-zero.
- **Offline determinism strategy**: All UI bridges, router, and E2E helpers execute headlessly under `flutter test` with zero device/emulator required. `ZfaVmServiceE2eDriver` uses a fake in-memory `ZfaVmServiceClient` (no live VM socket). `MethodChannelZfaBackgroundPlatform`, Android, and Darwin plugin parity tests use `TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler` against channel `'zuraffa_background'`. `JsonFileBackgroundStorage` writes into a temp dir cleaned up in `tearDown`.

## 4. Exhaustive Requirements Matrix

| ID | Package / Barrel | Feature Area | Public Surface | Core Assertions | Status |
| -- | ---------------- | ------------ | -------------- | --------------- | ------ |
| REQ-01 | `zuraffa_flutter` / `zuraffa_flutter.dart` | App Runner, Scope, Signals & CleanView | `ZuraffaAppRunner`, `ZfaScope`, `CleanView`, `ControlledWidget`, `ZfaSignalBuilder`, `ZfaSignalBuilderState`, `ZfaStoreQueryBuilder`, `ZfaComputeBuilder` | Loading→ready boot, scope lookup, surgical signal rebuilds, store query & compute builders | PASS |
| REQ-02 | `zuraffa_flutter` / `zuraffa_flutter.dart` | Error, Lifecycle, Market, Window & Reactions | `FlutterUncaughtErrorBridge`, `ZfaAppLifecycleBridge`, `ZfaMarketScope`, `ZfaWindowScope`, `ZfaReactionListener`, `ZfaFlightRecorderTrigger` | Error handlers restored on dispose, lifecycle/market/window propagation, reaction listener fires | WORKAROUND(#1967) |
| REQ-03 | `zuraffa_flutter` / `zuraffa_flutter.dart` | Version Gate, Flags, Connectivity, Sync & Tasks | `ZfaAppVersionGate`, `ZfaFeatureFlagBuilder`, `ZfaConnectivityBanner`, `ZfaSyncStatus`, `ZfaSyncStatusBuilder`, `ZfaTaskProgress`, `ZfaTaskProgressBuilder` | Gate states render, flag toggles rebuild, offline banner shows, sync/task progress updates | PASS |
| REQ-04 | `zuraffa_flutter` / `zuraffa_flutter.dart` | Forms, Violations, Shortcuts, Menus & X-Ray UI | `ZfaViolationScope`, `ZfaFormField`, `ZfaFieldViolationMatch`, `ZfaIntentShortcuts`, `ZfaMenuEntry`, `ZfaPlatformMenuBar`, `ZfaXrayUiRegistrar` | Field violation matching, shortcut intent dispatch, menu tree build, X-Ray registration | PASS |
| REQ-05 | `zuraffa_flutter` / `zuraffa_flutter.dart` | Declarative Router & Tab Shell | `ZfaRoutePattern`, `ZfaDestination`, `ZfaTabDestination`, `ZfaDeepLinkBuffer`, `ZfaRouteInformationParser`, `ZfaPage`, `ZfaRouterDelegate`, `ZfaTabShellNavigator`, `ZfaRouteInformationProvider`, `ZfaAppRouter` | Pattern parsing/params, deep-link buffering, tab switch preservation, back pop | WORKAROUND(#1969) |
| REQ-06 | `zuraffa_flutter` / `zuraffa_flutter_testing.dart` | Hydrate Facet Testing Helpers | `HydrateFacetRefresher`, `HydrateFacetRequest`, `HydrateFacetSummary`, `HydrateFacet` | Facet request/refresh/summary flow, deterministic outcomes | PASS |
| REQ-07 | `zuraffa_flutter` / `zuraffa_flutter_testing.dart` | E2E Geometry, Models, Failures & Drivers | `ZfaE2eRect`, `ZfaE2eNode`, `ZfaE2eTreeDiff`, `ZfaE2eTimeout`, `ZfaE2eProtocolError`, `ZfaE2eUnavailable`, `ZfaE2eFailure`, `ZfaE2eStore`, `ZfaE2eUi`, `ZfaE2eDriver`, `ZfaE2eChannelDriver`, `ZfaE2eExtensionUi`, `ZfaFlutterXrayDriver` | Rect/node/tree diff computation, typed failure hierarchy, channel/extension driver contract | PASS |
| REQ-08 | `zuraffa_flutter` / `zuraffa_flutter_testing.dart` | VM Service E2E Driver & URI Helpers | `ZfaVmIsolate`, `ZfaVmServiceClient`, `LiveVmServiceClient`, `ZfaVmServiceE2eDriver`, `zfaVmServiceWebSocketUri`, `zfaVmServiceUriFromFlutterRunOutput`, `selectMainFlutterIsolate` | WS URI conversion, log extraction, main isolate selection, fake client query/dispatch | PASS |
| REQ-09 | `zuraffa_background_platform_interface` / `zuraffa_background_platform_interface.dart` | Platform Interface & Wire Codec | `BackgroundSchedulerAdapter`, `BackgroundStorage`, `InMemoryBackgroundStorage`, `ZfaBackgroundPlatform`, `BackgroundScheduleDesc`, `BackgroundRunOutcomeWire`, `wireFromOutcome`, `outcomeFromWire` | Outcome wire round-trip, schedule descriptor, adapter schedule/cancel/run lifecycle | PASS |
| REQ-10 | `zuraffa_background` / `zuraffa_background.dart` | App-Facing Plugin, Storage & Module | `ZfaBackground`, `JsonFileBackgroundStorage`, `MethodChannelZfaBackgroundPlatform`, `ZfaBackgroundModule` | MethodChannel calls encoded properly, JSON storage persists across reopen, module wires port | PASS |
| REQ-11 | `zuraffa_background_android` / `zuraffa_background_android.dart` | Endorsed Android Plugin Parity | `zuraffa_background_android` registration + MethodChannel `'zuraffa_background'` contract | Fake channel verifies method names/args matching `ZuraffaBackgroundPlugin.kt` | PASS |
| REQ-12 | `zuraffa_background_darwin` / `zuraffa_background_darwin.dart` | Endorsed Darwin Plugin Parity | `zuraffa_background_darwin` registration + MethodChannel `'zuraffa_background'` contract | Fake channel verifies method names/args matching `ZuraffaBackgroundPlugin.swift` | WORKAROUND(arrrrny/zuraffa_flutter#144) |

### REQ-01: App Runner, Scope, Signals, Controller & CleanView Bridges

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter.dart`
- **Target Example File(s)**: `example/lib/main.dart`, `example/test/example_verification_test.dart`
- **Public Surface Covered**: `ZuraffaAppRunner`, `ZfaScope`, `CleanView`, `ControlledWidget`, `ZfaSignalBuilder`, `ZfaSignalBuilderState`, `ZfaStoreQueryBuilder`, `ZfaComputeBuilder` (+ `package:zuraffa/zuraffa.dart` re-export check)
- **Scenario to Implement**: Boot a widget tree via `ZuraffaAppRunner` (loading → ready), expose a typed value via `ZfaScope`, render all 4 `AsyncSlice` states in `CleanView`, bind both `ControlledWidget.create` and `.value`, rebuild selectively with `ZfaSignalBuilder` (verifying `ZfaSignalBuilderState`), render reactive queries with `ZfaStoreQueryBuilder`, and display async compute output via `ZfaComputeBuilder`.
- **Assertions Required**:
  - `ZfaScope.of` returns the scoped instance and `maybeOf` returns `null` outside scope.
  - Updating a signal rebuilds only the `ZfaSignalBuilder` subtree, not its parent.
  - `ControlledWidget.create` disposes the owned controller on unmount; `.value` does not.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `CleanView` failing to handle `AsyncSliceIdle` vs `AsyncSliceLoading` distinctly.
  - `ZuraffaAppRunner` crashing if `bootstrap` completes after widget unmount.

### REQ-02: Error, Lifecycle, Market, Window, Reaction & Flight Recorder Bridges

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `FlutterUncaughtErrorBridge`, `ZfaAppLifecycleBridge`, `ZfaMarketScope`, `ZfaWindowScope`, `ZfaReactionListener`, `ZfaFlightRecorderTrigger`
- **Scenario to Implement**: Mount `FlutterUncaughtErrorBridge`, verify it captures a synthetic `FlutterError` as typed `AppFailure` and restores original `FlutterError.onError` / `PlatformDispatcher.onError` on unmount; simulate app lifecycle transitions through `ZfaAppLifecycleBridge`; scope `ZfaMarketContext` via `ZfaMarketScope`; propagate window metadata via `ZfaWindowScope`; trigger a reaction observed by `ZfaReactionListener`; tap `ZfaFlightRecorderTrigger` to seal an incident bundle.
- **Assertions Required**:
  - Original error handlers are restored verbatim when `FlutterUncaughtErrorBridge` is unmounted.
  - `ZfaMarketScope` and `ZfaWindowScope` propagate updates to descendants.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `FlutterUncaughtErrorBridge` overwriting a nested bridge's handler on out-of-order dispose.

### REQ-03: App Version Gate, Feature Flags, Connectivity, Sync & Task Progress

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `ZfaAppVersionGate`, `ZfaFeatureFlagBuilder`, `ZfaConnectivityBanner`, `ZfaSyncStatus`, `ZfaSyncStatusBuilder`, `ZfaTaskProgress`, `ZfaTaskProgressBuilder`
- **Scenario to Implement**: Render `ZfaAppVersionGate` for upToDate/softUpdate/forceUpdate, toggle flags in `ZfaFeatureFlagBuilder`, flip connectivity offline/online for `ZfaConnectivityBanner`, emit `ZfaSyncStatus` updates into `ZfaSyncStatusBuilder`, and emit `ZfaTaskProgress` updates into `ZfaTaskProgressBuilder`.
- **Assertions Required**:
  - Force-update state blocks normal child rendering.
  - Connectivity banner appears offline and clears online.
  - Sync and task builders reflect latest status/progress deterministically.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `ZfaTaskProgressBuilder` dividing by zero when total phases is `0`.

### REQ-04: Forms, Violations, Shortcuts, Platform Menus & X-Ray UI Registrar

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `ZfaViolationScope`, `ZfaFormField`, `ZfaFieldViolationMatch`, `ZfaIntentShortcuts`, `ZfaMenuEntry`, `ZfaPlatformMenuBar`, `ZfaXrayUiRegistrar`
- **Scenario to Implement**: Provide field violations via `ZfaViolationScope`, verify `ZfaFormField` highlights matching paths via `ZfaFieldViolationMatch`, dispatch a keyboard shortcut through `ZfaIntentShortcuts`, build a menu tree using `ZfaMenuEntry` and `ZfaPlatformMenuBar`, and register/unregister a test subtree via `ZfaXrayUiRegistrar`.
- **Assertions Required**:
  - Only the `ZfaFormField` matching the violation field path receives its error message.
  - `ZfaXrayUiRegistrar` unregisters cleanly on widget dispose.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Nested violation path prefix collision (`address.city` matching `address.cityCode`).

### REQ-05: Declarative Navigation, Deep Links & Tab Shell Router

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter.dart`
- **Target Example File(s)**: `example/lib/main.dart`, `example/test/example_verification_test.dart`
- **Public Surface Covered**: `ZfaRoutePattern`, `ZfaDestination`, `ZfaTabDestination`, `ZfaDeepLinkBuffer`, `ZfaRouteInformationParser`, `ZfaPage`, `ZfaRouterDelegate`, `ZfaTabShellNavigator`, `ZfaRouteInformationProvider`, `ZfaAppRouter`
- **Scenario to Implement**: Define parameterized `ZfaRoutePattern` routes, `ZfaDestination` pages (`ZfaPage`), and `ZfaTabDestination` tabs inside `ZfaTabShellNavigator` wired through `ZfaAppRouter`, `ZfaRouteInformationParser`, `ZfaRouteInformationProvider`, and `ZfaRouterDelegate`; buffer an early URI via `ZfaDeepLinkBuffer` and drain once ready.
- **Assertions Required**:
  - `ZfaRoutePattern` extracts path params and rejects non-matching paths.
  - `ZfaDeepLinkBuffer` preserves queued URI order and drains exactly once.
  - Switching tabs preserves per-tab navigation state and popping pops the active stack.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Query parameters dropped during `ZfaRouteInformationParser.parseRouteInformation`.

### REQ-06: `zuraffa_flutter_testing.dart` — Hydrate Facet Helpers

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter_testing.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `HydrateFacetRefresher`, `HydrateFacetRequest`, `HydrateFacetSummary`, `HydrateFacet`
- **Scenario to Implement**: Construct `HydrateFacetRequest` values, run `HydrateFacetRefresher` with a fake `HydrateFacet` loader, and assert the returned `HydrateFacetSummary` covers success and failure cases.
- **Assertions Required**:
  - Summary counts match executed/succeeded/failed facets accurately.
- **Battle-Test Probes (Likely Real Gaps)**:
  - One failing facet aborting remaining facets instead of recording its error in `HydrateFacetSummary`.

### REQ-07: `zuraffa_flutter_testing.dart` — E2E Geometry, Models, Failures & Drivers

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter_testing.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `ZfaE2eRect`, `ZfaE2eNode`, `ZfaE2eTreeDiff`, `ZfaE2eTimeout`, `ZfaE2eProtocolError`, `ZfaE2eUnavailable`, `ZfaE2eFailure`, `ZfaE2eStore`, `ZfaE2eUi`, `ZfaE2eDriver`, `ZfaE2eChannelDriver`, `ZfaE2eExtensionUi`, `ZfaFlutterXrayDriver`
- **Scenario to Implement**: Construct `ZfaE2eRect` and `ZfaE2eNode` trees, diff modified trees via `ZfaE2eTreeDiff`, exercise every sealed `ZfaE2eFailure` subtype (`ZfaE2eTimeout`, `ZfaE2eProtocolError`, `ZfaE2eUnavailable`), and drive `ZfaE2eChannelDriver`, `ZfaE2eExtensionUi`, `ZfaE2eStore`, `ZfaE2eUi`, `ZfaE2eDriver`, and `ZfaFlutterXrayDriver` against fake binary-messenger / extension handlers.
- **Assertions Required**:
  - Exhaustive switch over `ZfaE2eFailure` subtypes compiles and produces distinct diagnostics.
  - `ZfaE2eTreeDiff` detects added, removed, and changed nodes.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `ZfaE2eChannelDriver` throwing raw `MissingPluginException` instead of `ZfaE2eUnavailable`.

### REQ-08: `zuraffa_flutter_testing.dart` — VM Service E2E Driver & URI Helpers

- **Package & Barrel(s)**: `zuraffa_flutter` — `package:zuraffa_flutter/zuraffa_flutter_testing.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `ZfaVmIsolate`, `ZfaVmServiceClient`, `LiveVmServiceClient`, `ZfaVmServiceE2eDriver`, `zfaVmServiceWebSocketUri`, `zfaVmServiceUriFromFlutterRunOutput`, `selectMainFlutterIsolate`
- **Scenario to Implement**: Convert HTTP observatory URIs via `zfaVmServiceWebSocketUri`, parse realistic `flutter run` output via `zfaVmServiceUriFromFlutterRunOutput`, pick the main isolate from a `List<ZfaVmIsolate>` using `selectMainFlutterIsolate`, and run `ZfaVmServiceE2eDriver` over a fake `ZfaVmServiceClient` (referencing `LiveVmServiceClient` type signature without opening a live socket).
- **Assertions Required**:
  - `zfaVmServiceWebSocketUri` appends `/ws` and converts `http` → `ws` (and `https` → `wss`) cleanly.
  - `selectMainFlutterIsolate` prefers `main` over helper isolates and returns `null` when absent.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `zfaVmServiceUriFromFlutterRunOutput` failing on trailing slash or auth-token URIs.

### REQ-09: `zuraffa_background_platform_interface` — Contract & Wire Codec

- **Package & Barrel(s)**: `zuraffa_background_platform_interface` — `package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart`
- **Target Example File(s)**: `zuraffa_background_platform_interface/example/bin/zuraffa_background_platform_interface_example.dart`
- **Public Surface Covered**: `BackgroundSchedulerAdapter`, `BackgroundStorage`, `InMemoryBackgroundStorage`, `ZfaBackgroundPlatform`, `BackgroundScheduleDesc`, `BackgroundRunOutcomeWire`, `wireFromOutcome`, `outcomeFromWire`
- **Scenario to Implement**: Implement a fake `ZfaBackgroundPlatform`, wrap it with `BackgroundSchedulerAdapter` and `InMemoryBackgroundStorage`, register/cancel/run a `BackgroundScheduleDesc`, and round-trip every `ZfaBackgroundRunOutcome` through `wireFromOutcome` / `outcomeFromWire` checking `BackgroundRunOutcomeWire`.
- **Assertions Required**:
  - Every `ZfaBackgroundRunOutcome` survives `wireFromOutcome` → `outcomeFromWire` identically.
  - Unknown wire string is rejected cleanly rather than silently coercing.
  - Adapter persists scheduled descriptors in `BackgroundStorage` and clears them on cancel.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `BackgroundSchedulerAdapter` leaking raw platform exceptions instead of typed `AppFailure`.

### REQ-10: `zuraffa_background` — App-Facing Plugin, Storage & Module

- **Package & Barrel(s)**: `zuraffa_background` — `package:zuraffa_background/zuraffa_background.dart`
- **Target Example File(s)**: `zuraffa_background/example/test/zuraffa_background_example_test.dart`
- **Public Surface Covered**: `ZfaBackground`, `JsonFileBackgroundStorage`, `MethodChannelZfaBackgroundPlatform`, `ZfaBackgroundModule` (+ 3 `zuraffa_core/durable.dart` re-exports)
- **Scenario to Implement**: Register a mock handler on `MethodChannel('zuraffa_background')`, schedule/cancel/list through `MethodChannelZfaBackgroundPlatform` and `ZfaBackground`, persist records via `JsonFileBackgroundStorage` in a temp dir across reopen, and register `ZfaBackgroundModule` with `ZfaBootstrapBuilder`.
- **Assertions Required**:
  - MethodChannel receives expected method names and serialized schedule maps.
  - `JsonFileBackgroundStorage` survives reopen with identical descriptors and checkpoints.
- **Battle-Test Probes (Likely Real Gaps)**:
  - `MethodChannelZfaBackgroundPlatform` failing to map `MissingPluginException` / `PlatformException` to typed `AppFailure`.

### REQ-11: `zuraffa_background_android` — Endorsed Android WorkManager Contract Parity

- **Package & Barrel(s)**: `zuraffa_background_android` — `package:zuraffa_background_android/zuraffa_background_android.dart`
- **Target Example File(s)**: `zuraffa_background_android/example/test/android_channel_parity_test.dart`
- **Public Surface Covered**: `zuraffa_background_android` package registration and `'zuraffa_background'` MethodChannel contract implemented by `ZuraffaBackgroundPlugin.kt` / `BackgroundWorkScheduler.kt`
- **Scenario to Implement**: Verify the package barrel imports cleanly and assert via a fake `'zuraffa_background'` MethodChannel handler that every Dart payload shape matches the Android plugin's `dev.arrrrny.zuraffa_background` unique-work naming (`zuraffa_background:<id>`) and method names.
- **Assertions Required**:
  - Dart `MethodChannelZfaBackgroundPlatform` and Android plugin contract share identical channel name `'zuraffa_background'` and payload keys.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Field rename drift between Dart `BackgroundScheduleDesc` and Kotlin `ZuraffaBackgroundPlugin.kt`.

### REQ-12: `zuraffa_background_darwin` — Endorsed Darwin Plugin Contract Parity

- **Package & Barrel(s)**: `zuraffa_background_darwin` — `package:zuraffa_background_darwin/zuraffa_background_darwin.dart`
- **Target Example File(s)**: `zuraffa_background_darwin/example/test/darwin_channel_parity_test.dart`
- **Public Surface Covered**: `zuraffa_background_darwin` package registration and `'zuraffa_background'` MethodChannel contract implemented by `ZuraffaBackgroundPlugin.swift` (iOS `BGTaskScheduler` + macOS `NSBackgroundActivityScheduler`)
- **Scenario to Implement**: Verify the package barrel imports cleanly and assert via a fake `'zuraffa_background'` MethodChannel handler that every Dart payload shape matches the shared Darwin Swift plugin contract.
- **Assertions Required**:
  - Channel name `'zuraffa_background'`, method names, and outcome wire strings match between Dart and Swift.
- **Battle-Test Probes (Likely Real Gaps)**:
  - macOS vs iOS divergence in `sharedDarwinSource` scheduling error codes.

## 5. Public API Coverage Accounting

| Package | Barrel | Total Symbols | Primary Symbols | Zorphy Companions (Parents) | Covered by REQs | Unaccounted |
| ------- | ------ | ------------- | --------------- | --------------------------- | --------------- | ----------- |
| `zuraffa_flutter` | `zuraffa_flutter.dart` | 38 | 38 | 0 (0) | `REQ-01..REQ-05` | `0` |
| `zuraffa_flutter` | `zuraffa_flutter_testing.dart` | 24 | 24 | 0 (0) | `REQ-06..REQ-08` | `0` |
| `zuraffa_background_platform_interface` | `zuraffa_background_platform_interface.dart` | 8 | 8 | 0 (0) | `REQ-09` | `0` |
| `zuraffa_background` | `zuraffa_background.dart` | 4 | 4 | 0 (0) | `REQ-10` | `0` |
| `zuraffa_background_android` | `zuraffa_background_android.dart` | 0 | 0 | 0 (0) | `REQ-11` | `0` |
| `zuraffa_background_darwin` | `zuraffa_background_darwin.dart` | 0 | 0 | 0 (0) | `REQ-12` | `0` |

Note: `zuraffa_flutter.dart` re-exports `package:zuraffa/zuraffa.dart` (verified in REQ-01), and `zuraffa_background.dart` re-exports 3 symbols from `package:zuraffa_core/durable.dart` (verified in REQ-10). Android and Darwin endorsed plugin packages expose native platform implementations with 0 public Dart symbols and are verified via MethodChannel contract parity in REQ-11 and REQ-12.

## 6. Gap & Workaround Log

| Req ID | Owning Repo | Misfire Summary | Issue (`/oracle-create-issue`) | Workaround / Status |
| ------ | ----------- | --------------- | ------------------------------ | ------------------- |
| REQ-02 | arrrrny/zuraffa_codegen | `FlutterUncaughtErrorBridge` (and `ZfaFlightRecorderTrigger`) restore a disposed outer bridge's handler on out-of-order dispose | https://github.com/arrrrny/zuraffa_codegen/issues/1967 | Probe kept in `example/test`; asserts observed broken state; `.workarounds/flutter-uncaught-error-bridge-dispose/` |
| REQ-05 | arrrrny/zuraffa_codegen | `ZfaAppRouter` over `Router.withConfig` never settles (`pumpAndSettle` times out) | https://github.com/arrrrny/zuraffa_codegen/issues/1969 | Bounded `pump` helper; `.workarounds/zfa-app-router-never-settles/` |
| REQ-12 | arrrrny/zuraffa_flutter | `ZuraffaBackgroundPlugin.swift` fails macOS `swiftc -typecheck` | https://github.com/arrrrny/zuraffa_flutter/issues/144 | Dart/Swift source-parity assertions; `.workarounds/darwin-plugin-swift-typecheck/` |
