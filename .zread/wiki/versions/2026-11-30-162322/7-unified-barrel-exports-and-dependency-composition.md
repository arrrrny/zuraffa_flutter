In the Zuraffa multi-package architecture, `zuraffa_flutter` functions as both the **Flutter UI implementation layer** and the **unified composition root** for Flutter applications. Rather than forcing application code to manage separate dependencies and imports across the pure-Dart core (`zuraffa`), the UI component library (`zuraffa_ui`), and Flutter widgets, `zuraffa_flutter` consolidates them behind a single canonical barrel file (`lib/zuraffa_flutter.dart`) and a strictly governed dependency graph (`pubspec.yaml`). This page dissects the structural mechanics of the unified barrel exports, the web-safe sub-barrel isolation strategy, compile-time package dependency constraints, and runtime dependency composition across the engine container and the Flutter widget tree.
Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L15)
Sources: [pubspec.yaml](../../../../pubspec.yaml#L1-L34)

## Architectural Topology of the Unified Barrel

At the root of the package lies `lib/zuraffa_flutter.dart`, a single `library;` directive file that re-exports the pure-Dart core (`package:zuraffa/zuraffa.dart`), re-exports `package:go_router/go_router.dart` for declarative routing, and exposes fifteen internal Flutter implementation modules organized into five functional domains: **Presentation & State Management**, **Platform-Aware Resolution**, **Adaptive Application Shells**, **Module Adapters & Error Capture**, and **XRay Tooling & Skin Contracts**. Historically, earlier versions of the core package shipped duplicate widget stubs that collided with `zuraffa_flutter`'s Flutter implementations; issue `#1179` resolved this on the core side by removing core widget exports, eliminating the need for `hide` clauses on the core barrel re-export and establishing `zuraffa_flutter` as the single canonical source of Flutter widgets.
Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L16)
Sources: [CHANGELOG.md](../../../../CHANGELOG.md#L99-L100)

The diagram below illustrates the dependency and export topology anchored at `lib/zuraffa_flutter.dart`, showing how external packages, internal sub-barrels, and platform-isolated modules converge into a single import surface for application code and `zfa make` generated View-Presenter-Controller (VPC) layers.

```mermaid
graph TD
    App["Consumer App / Generated VPC Layer"]
    Barrel["lib/zuraffa_flutter.dart (Root Barrel)"]

    Core["package:zuraffa/zuraffa.dart (Pure-Dart Core)"]
    GoRouter["package:go_router/go_router.dart (Routing)"]
    MaterialUI["package:material_ui (Flutter Widgets & Theme)"]
    Provider["package:provider (Inherited ChangeNotifier DI)"]
    Responsive["package:responsive_builder (Breakpoints)"]
    ZuraffaUI["package:zuraffa_ui (Skin & Contract App)"]

    subgraph InternalModules["zuraffa_flutter Internal Modules (lib/src)"]
        Pres["Presentation Layer (Controller, Presenter, CleanView, Adaptive/Responsive Views)"]
        State["State Widgets (ControlledWidget, SignalBuilder, FragmentBuilder)"]
        Platform["Platform & Shells (PlatformContext, PlatformLayoutResolver, AppShellResolver)"]
        Module["Module Adapters (ZuraffaFlutterPlugin, AppRunner, ErrorCapture, RouteBuilder)"]
        XRayBarrel["XRay Sub-Barrel (lib/src/presentation/xray/xray.dart)"]
        Skin["Skin App (ZuraffaSkinApp, SkinRouteContractObserver)"]
        Access["Controller Access (ZuraffaControllerAccess)"]
    end

    XRayServer["xray_bridge_server.dart (dart:io — Native Only, Excluded from Barrel)"]

    App -->|"import 'package:zuraffa_flutter/zuraffa_flutter.dart'"| Barrel
    Barrel --> Core
    Barrel --> GoRouter
    Barrel --> Pres
    Barrel --> State
    Barrel --> Platform
    Barrel --> Module
    Barrel --> XRayBarrel
    Barrel --> Skin
    Barrel --> Access

    Pres --> MaterialUI
    Pres --> Provider
    Pres --> Core
    State --> Core
    Platform --> MaterialUI
    Module --> Core
    XRayBarrel -.->|"Explicit native import only"| XRayServer
    Skin --> ZuraffaUI
    Access --> Provider
```

### Complete Export Surface Reference

Every export in `lib/zuraffa_flutter.dart` is categorized by architectural responsibility. Intermediate developers integrating or extending the framework can use the table below to locate the exact file path and primary symbols surfaced by the root barrel without inspecting internal `src/` directories.

| Export Domain | Exported Symbols / Types | Source URI in Root Barrel | Purpose & Composition Role |
| :--- | :--- | :--- | :--- |
| **Pure-Dart Core** | `ZuraffaEngine`, `ZuraffaPlugin`, `ZuraffaDIContainer`, `Controller` (base), `UseCase`, `Signal`, `SignalSlice`, `Result`, `AppFailure`, `Loggable` | `package:zuraffa/zuraffa.dart` | Re-exports the entire platform-agnostic domain/data/engine core |
| **Presentation Core** | `StatefulController<S>`, `Presenter`, `CleanView`, `CleanViewState<P, Con, S>` | `src/presentation/{controller,presenter,view}.dart` | Base lifecycle classes for Clean Architecture screens |
| **Reactive View Variants** | `ResponsiveViewState`, `AdaptiveViewState`, `ControlledWidgetBuilder`, `ControlledWidgetBuilderWithChild`, `ControlledWidgetSelector` | `src/presentation/{responsive_view,adaptive_view,controlled_widget}.dart` | Screen-size breakpoint and platform-aware view state mixins |
| **Platform Resolution** | `DeviceClass`, `PlatformClass`, `PlatformContext`, `PlatformLayoutResolver<T>` | `src/presentation/platform/*.dart` | Immutable platform/device descriptors and 4-tier fallback layout resolver |
| **Application Shells** | `AppShell`, `AppShellResolver`, `MobileAppShell`, `TabletAppShell`, `DesktopAppShell`, `MacosAppShell` | `src/presentation/shells/*.dart` | Adaptive scaffold shells resolved via `PlatformLayoutResolver` |
| **State Widgets** | `ControlledWidget<C>`, `SignalBuilder<T>`, `FragmentBuilder<T>` | `src/state/widgets/*.dart` | Lightweight reactive widgets for v6 Signal and SignalSlice state |
| **Module & Routing** | `ZuraffaRouteBuilder`, `adaptRouteBuilder`, `ZuraffaAppRunner`, `ZuraffaFlutterErrorCapture`, `GoRouter`, `GoRoute`, `ShellRoute` | `src/module/*.dart` + `package:go_router/go_router.dart` | Engine route bridging, global error capture, and `go_router` re-export |
| **XRay Overlay** | `XRayScope`, `XRayNode`, `XRayMode`, `XRayControlDeck`, `XRayBridgeScopeHolder`, `XRayMockParser` | `src/presentation/xray/xray.dart` | Deterministic widget identity and debugging sub-barrel (the sub-barrel omits the `dart:io` bridge server) |
| **Plugin, Access & Skin** | `ZuraffaFlutterPlugin`, `ZuraffaControllerAccess`, `ZuraffaSkinApp`, `SkinRouteContractObserver` | `src/zuraffa_flutter_plugin.dart`, `src/controller_access.dart`, `src/skin/skin_app.dart` | Engine plugin registration, Provider context lookup, and contract-driven app shell |

Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L17-L99)
Sources: [controller_access.dart](../../../../lib/src/controller_access.dart#L1-L42)
Sources: [zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L1-L55)

## Web-Safe Barrel Composition and Native Isolation

A critical architectural constraint in Flutter package design is preventing `dart:io` from leaking into web-compatible import graphs. Inside `lib/src/presentation/xray/`, the X-Ray bridge server (`xray_bridge_server.dart`) relies on `dart:io` to host an HTTP/WebSocket endpoint for external AI agents, which is incompatible with Flutter Web compilation. To resolve this without fragmenting the root barrel, the X-Ray module employs a **two-file separation pattern**: `xray_bridge_holder.dart` holds the static `_scopeStack` of active `XRayScopeState` objects using only `package:flutter/foundation.dart`, while `xray.dart` acts as a web-safe sub-barrel exporting fifteen X-Ray files and explicitly omitting `xray_bridge_server.dart`. That two-file split keeps **this sub-barrel** free of `dart:io`, but it does **not** make the root library web-compatible in this version: `xray.dart` exports `xray_mode.dart`, which imports `dart:io` on the shared path with no conditional guard. Flutter web rejects `dart:io` imports, so an app importing `package:zuraffa_flutter/zuraffa_flutter.dart` cannot compile for web today. Treat the root library as **native-only (mobile/desktop)** until `xray_mode.dart` stops importing `dart:io`; native developers needing the bridge server still import `xray_bridge_server.dart` directly.
Sources: [xray.dart](../../../../lib/src/presentation/xray/xray.dart#L1-L32)
Sources: [xray_bridge_holder.dart](../../../../lib/src/presentation/xray/xray_bridge_holder.dart#L1-L19)

## Compile-Time Dependency Composition

Dependency composition in `pubspec.yaml` is governed by two principles: **direct declaration of non-transitive call edges** and **mono-version lockstep alignment** across the Zuraffa package family. Rather than relying on transitive resolution from `zuraffa`, `zuraffa_flutter` explicitly declares `logging: ^1.3.0` because `ZuraffaFlutterErrorCapture` calls `logging.Logger.root.severe` directly, and declares `go_router: ^18.0.2` because the root barrel re-exports `package:go_router/go_router.dart` as part of its public API surface. Similarly, `responsive_builder` and `meta` are declared directly because `ResponsiveViewState` and `@visibleForTesting` / `@immutable` annotations are used in public library code.
Sources: [pubspec.yaml](../../../../pubspec.yaml#L18-L34)
Sources: [flutter_error_capture.dart](../../../../lib/src/module/flutter_error_capture.dart#L1-L4)
Sources: [responsive_view.dart](../../../../lib/src/presentation/responsive_view.dart#L1-L6)

### Dependency Classification and Resolution Table

The table below contrasts every declared dependency in `pubspec.yaml` and `pubspec.lock`, distinguishing between SDK dependencies, direct runtime packages, development-time packages, and fleet-wide version overrides.

| Dependency | Classification | Declared Constraint | Resolved Version | Architectural Rationale |
| :--- | :--- | :--- | :--- | :--- |
| `flutter` | Direct Main (SDK) | `sdk: flutter` | `0.0.0` (SDK) | Provides `material_ui` / Flutter widget primitives |
| `zuraffa` | Direct Main | `^7.6.1` | `7.6.1` | Pure-Dart core re-exported via root barrel |
| `zuraffa_ui` | Direct Main | `^7.6.1` | `7.6.1` | Certified `ZuraffaApp` and skin contract runtime consumed by `ZuraffaSkinApp` |
| `material_ui` | Direct Main | `^1.11.1` | `1.11.1` | Unified Material/Cupertino widget and `ThemeData` library |
| `provider` | Direct Main | `^6.1.5+1` | `6.1.5+1` | InheritedWidget DI bridge between `CleanViewState` and `Controller` |
| `go_router` | Direct Main | `^18.0.2` | `18.1.4` | Declarative routing re-exported through the root barrel |
| `responsive_builder` | Direct Main | `^0.7.1` | `0.7.1` | Breakpoint detection powering `ResponsiveViewState` |
| `logging` | Direct Main | `^1.3.0` | `1.3.0` | Direct call target for `Logger.root.severe` in `ZuraffaFlutterErrorCapture` |
| `yaml` | Direct Main | `^3.1.4` | `3.1.4` | YAML parsing support for module/skin tooling |
| `meta` | Direct Main | `^1.19.0` | `1.19.0` | Annotations (`@protected`, `@visibleForTesting`, `@immutable`) on public APIs |
| `flutter_test` | Direct Dev (SDK) | `sdk: flutter` | `0.0.0` (SDK) | Widget and unit testing harness |
| `flutter_lints` | Direct Dev | `^6.0.0` | `6.0.0` | Static lint ruleset |
| `analyzer` | Direct Dev | `^14.0.0` | `14.7.0` | Parses generated VPC output in integration tests (issues `#431` / `#435`) |
| `path` | Direct Dev | `^1.9.1` | `1.9.1` | Cross-platform path construction in VPC test fixtures |
| `xml` | Dependency Override | `7.1.0` | `7.1.0` | Fleet-wide override pinning `xml` to `7.1.0` for transitive graph resolution |

Sources: [pubspec.yaml](../../../../pubspec.yaml#L14-L49)
Sources: [pubspec.lock](../../../../pubspec.lock#L220-L295)
Sources: [pubspec.lock](../../../../pubspec.lock#L432-L479)
Sources: [pubspec.lock](../../../../pubspec.lock#L600-L640)
Sources: [pubspec.lock](../../../../pubspec.lock#L837-L888)

## Runtime Dependency Composition

At runtime, `zuraffa_flutter` composes dependencies across two complementary scopes: **Engine-level Dependency Injection** via `ZuraffaDIContainer` and `ZuraffaPlugin`, and **Widget-tree Dependency Injection** via `package:provider` and `CleanViewState`. Understanding how these two scopes interact is essential for wiring both application-wide services (such as themes, navigation keys, and repositories) and screen-local controllers.
Sources: [zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L23-L54)
Sources: [view.dart](../../../../lib/src/presentation/view.dart#L288-L293)

### Engine-Level Composition with `ZuraffaFlutterPlugin`

When bootstrapping a `ZuraffaEngine`, `ZuraffaFlutterPlugin` (`pluginId: 'zuraffa.flutter'`) bridges Flutter-specific constructs into the engine's platform-agnostic `ZuraffaDIContainer`. During `registerDependencies(ZuraffaDIContainer di)`, the plugin conditionally registers an optional `ThemeData` instance and an optional `GlobalKey<NavigatorState>` so that feature plugins and route handlers can resolve them from the container without tight coupling. Furthermore, because the core engine stores routes as platform-agnostic `ZuraffaRouteHandler` functions (`Object? Function(Object?)`), `ZuraffaRouteBuilder` (`Widget Function(BuildContext, Object?)`) and `adaptRouteBuilder` adapt Flutter widget builders into engine handlers by extracting `BuildContext` from the `'_context'` key of the payload map, allowing `ZuraffaAppRunner` to resolve and render widgets directly from `engine.masterRouteMap`.
Sources: [zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L35-L54)
Sources: [route_builder.dart](../../../../lib/src/module/route_builder.dart#L21-L51)
Sources: [app_runner.dart](../../../../lib/src/module/app_runner.dart#L61-L85)

### Widget-Tree Composition via `Provider` and `CleanViewState`

For screen-level state and event handling, `CleanViewState<P extends CleanView, Con extends Controller, S>` composes a `Controller` with the Flutter element tree through `package:provider`. When `CleanViewState` initializes, it binds its `globalKey` to the controller via `controller.initController(globalKey)` and registers a `WidgetsBindingObserver` alongside a state listener (`_handleStateChange`). In its `@nonVirtual` `build` method, `CleanViewState` wraps the overridden `view` getter inside `ChangeNotifierProvider<Con>.value(value: controller, child: view)`, propagating the controller down the subtree. Descendant widgets then resolve the controller through one of three composed mechanisms: `ControlledWidgetBuilder<Con>` (which wraps `Consumer<Con>` for full subtree rebuilds), `ControlledWidgetSelector<Con, T>` (which wraps `Selector<Con, T>` for fine-grained value filtering), or `ZuraffaControllerAccess.getController<Con>(context, listen: false)` (which calls `Provider.of<Con>` without registering a rebuild dependency for imperative callbacks).
Sources: [view.dart](../../../../lib/src/presentation/view.dart#L138-L166)
Sources: [view.dart](../../../../lib/src/presentation/view.dart#L242-L293)
Sources: [controlled_widget.dart](../../../../lib/src/presentation/controlled_widget.dart#L68-L176)
Sources: [controller_access.dart](../../../../lib/src/controller_access.dart#L35-L41)

### Reactive Signal and Slice Composition

In addition to `ChangeNotifier`-based controller composition, the barrel exports standalone state widgets in `lib/src/state/widgets/` that compose directly with pure-Dart reactive primitives from the core (`Signal<T>` and `SignalSlice<T>`). `SignalBuilder<T>` subscribes eagerly in `initState` to a `Signal<T>` and cancels its `SignalSubscription` in `dispose`, while `FragmentBuilder<T>` subscribes to a `SignalSlice<T>` (handling `didUpdateWidget` slice swaps, loading skeletons, `AppFailure` error boundaries, and empty states) and `ControlledWidget<C>` provides lifecycle hooks (`onInit`, `onDispose`) around a typed controller instance.
Sources: [signal_builder.dart](../../../../lib/src/state/widgets/signal_builder.dart#L17-L53)
Sources: [fragment_builder.dart](../../../../lib/src/state/widgets/fragment_builder.dart#L16-L99)
Sources: [controlled_widget.dart](../../../../lib/src/state/widgets/controlled_widget.dart#L24-L62)

The sequence diagram below traces dependency resolution and event flow from engine bootstrap through `ZuraffaFlutterPlugin` and `CleanViewState` into `ControlledWidgetBuilder` and `ZuraffaControllerAccess`.

```mermaid
sequenceDiagram
    participant Engine as ZuraffaEngine
    participant Plugin as ZuraffaFlutterPlugin
    participant DI as ZuraffaDIContainer
    participant View as CleanViewState<P, Con, S>
    participant Provider as ChangeNotifierProvider<Con>
    participant Widget as ControlledWidgetBuilder<Con>
    participant Access as ZuraffaControllerAccess

    Engine->>Plugin: register(ZuraffaFlutterPlugin)
    Engine->>Plugin: registerDependencies(di)
    Plugin->>DI: registerInstance<ThemeData>(theme)
    Plugin->>DI: registerInstance<GlobalKey<NavigatorState>>(navigatorKey)
    Engine->>Engine: bootstrap()

    View->>View: constructor(controller) -> initController(globalKey)
    View->>View: initState() -> addObserver(controller) & addListener
    View->>Provider: build() wraps view in ChangeNotifierProvider.value
    Provider->>Widget: mounts child subtree
    Widget->>Provider: Provider.of<Con>(context, listen: true)
    Access->>Provider: Provider.of<Con>(context, listen: false)
```

## Integration with Code Generation and Best Practices

Code generators invoked via `zfa make` target `package:zuraffa_flutter/zuraffa_flutter.dart` as the single framework dependency for emitted VPC files, relying on the barrel to supply `Controller`, `StatefulController<S>`, `Presenter`, `CleanView`, `CleanViewState`, and X-Ray primitives without cluttering generated files with multiple framework imports. When an entity name collides with a Flutter symbol (such as `Feedback` in regression issue `#337`), the generator applies targeted `hide` directives at the generated file level while preserving the clean, unqualified barrel export at the package root.
Sources: [view_plugin_flutter_collision_test.dart](../../../../test/vpc/plugins/view_plugin_flutter_collision_test.dart#L29-L78)
Sources: [vpc_test_utils.dart](../../../../test/vpc/helpers/vpc_test_utils.dart#L81-L109)

To continue building on this foundation, proceed to [Controller Lifecycle, Resource Management, and the `StatefulController` Mixin](8-controller-lifecycle-resource-management-and-the-statefulcontroller-mixin) for an in-depth examination of controller initialization, `CancelToken` resource tracking, and state transitions. For broader context on how `zuraffa_flutter`, `zuraffa`, and `zuraffa_ui` are versioned and separated across the monorepo, consult [Repository Structure and Multi-Package Architecture (`zuraffa_flutter`, `zuraffa`, and `zuraffa_ui`)](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui).
Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L99)