This page is your map of `zuraffa_flutter` — the package that turns the pure-Dart Zuraffa core into a working Flutter UI layer. It explains what the package contains, how its pieces fit together, and the order in which a beginner should learn them. It deliberately stops short of step-by-step generation (that lives in the Quick Start) and deep lifecycle mechanics (that live in the Controller deep-dive); instead it gives you the mental model everything else hangs from.

Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L15), [README.md](../../../../README.md#L21-L23)

## What This Package Actually Is

`zuraffa_flutter` is the **Flutter UI layer** of an "AI-first" Clean Architecture framework. The pure business core — entities, use cases, repositories, the `ZuraffaEngine`, and the `Result<T, AppFailure>` failure type — lives in a separate pure-Dart package called `zuraffa`. This package adds everything that needs a screen, a `BuildContext`, or a `Navigator`: Controllers, Presenters, Views, application Shells, the XRay debugging overlay, and a set of state widgets. Because a Flutter app should not have to juggle two dependencies, the top-level barrel **re-exports the entire core** and then layers the Flutter types on top, so a single import gives you the whole framework.

Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L7-L15), [pubspec.yaml](../../../../pubspec.yaml#L18-L33)

The design intent is "generated, not hand-written." The same `zfa` command-line tool that scaffolds your core architecture also emits the Flutter widgets that this package provides the base types for, and the package is published in **lockstep** with the core (both at version 7.6.1) so the UI layer always matches the core it wraps. As a beginner you rarely construct these types by hand — you extend the base classes that generated code already references.

Sources: [README.md](../../../../README.md#L46-L52), [pubspec.yaml](../../../../pubspec.yaml#L1-L3)

## Architecture at a Glance

The framework is organized as a stack of cooperating layers. The diagram below shows how a screen is composed, from the host application at the top down to the pure-Dart business core at the bottom. Read it top-to-bottom: each layer only knows about the layer beneath it.

```mermaid
graph TD
    subgraph Host["Host / Bootstrap"]
        AR["ZuraffaAppRunner<br/>(route resolution)"]
        P["ZuraffaFlutterPlugin<br/>(wires UI into engine)"]
        EC["ZuraffaFlutterErrorCapture<br/>(uncaught-error funnel)"]
    end
    subgraph Presentation["Presentation Layer"]
        CV["CleanView / CleanViewState<br/>(screen base)"]
        CT["Controller + StatefulController<br/>(state & events)"]
        PR["Presenter<br/>(optional orchestration)"]
        RV["Responsive / Adaptive Views<br/>(layout selection)"]
    end
    subgraph Widgets["Reactive State Widgets"]
        CWB["ControlledWidgetBuilder"]
        SB["SignalBuilder"]
        FB["FragmentBuilder"]
    end
    subgraph Shells["Shells & Platform"]
        ASR["AppShellResolver"]
        PLR["PlatformLayoutResolver"]
    end
    subgraph XRay["XRay Overlay (debug)"]
        XS["XRayScope / XRayActivation"]
    end
    subgraph Core["Pure-Dart Core (package:zuraffa)"]
        ENG["ZuraffaEngine"]
        UC["UseCases / Result / Entities"]
    end

    AR --> CV
    P --> ENG
    CV --> CT
    CT --> PR
    PR --> UC
    CT --> UC
    CV --> RV
    RV --> ASR
    ASR --> PLR
    CV --> CWB
    CT -.-> SB
    CT -.-> FB
    CV -.-> XS
    ENG --> UC
```

Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L17-L98), [app_shell_resolver.dart](../../../../lib/src/presentation/shells/app_shell_resolver.dart#L14-L79)

## The Building Blocks

Every visual element in the diagram maps to a concrete, exported type. The table below is the vocabulary you will meet in generated code and in the rest of this wiki — keep it as a reference while you read the deeper pages.

| Building block | Type / entry point | Role | Where it lives |
|---|---|---|---|
| Screen base | `CleanView` / `CleanViewState` | Stateful screen that owns a Controller and exposes lifecycle hooks | [view.dart](../../../../lib/src/presentation/view.dart#L69-L165) |
| State + events | `Controller` + `StatefulController<S>` | ChangeNotifier that runs use cases and holds typed state | [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L305) |
| Orchestration | `Presenter` | Optional multi-step coordinator over several use cases | [presenter.dart](../../../../lib/src/presentation/presenter.dart#L52-L124) |
| Fine-grained rebuild | `ControlledWidgetBuilder` | Rebuilds a subtree when the Controller notifies | [controlled_widget.dart](../../../../lib/src/presentation/controlled_widget.dart#L68-L88) |
| Signal rebuild | `SignalBuilder<T>` | Rebuilds on a pure-UI `Signal` change | [signal_builder.dart](../../../../lib/src/state/widgets/signal_builder.dart#L17-L53) |
| Slice rebuild | `FragmentBuilder<T>` | Rebuilds on a `SignalSlice` change, with loading/error/empty slots | [fragment_builder.dart](../../../../lib/src/state/widgets/fragment_builder.dart#L16-L98) |
| Responsive layout | `ResponsiveViewState` | Picks a view by screen-width breakpoint | [responsive_view.dart](../../../../lib/src/presentation/responsive_view.dart#L99-L195) |
| Adaptive layout | `AdaptiveViewState` | Picks a layout by platform + device via a fallback chain | [adaptive_view.dart](../../../../lib/src/presentation/adaptive_view.dart#L37-L93) |
| Shell selection | `AppShellResolver` | Chooses mobile/tablet/desktop/macOS chrome | [app_shell_resolver.dart](../../../../lib/src/presentation/shells/app_shell_resolver.dart#L17-L79) |
| Debugging | `XRayScope` / `XRayActivation` | Deterministic widget-identity overlay, off by default | [xray_scope.dart](../../../../lib/src/presentation/xray/xray_scope.dart#L45-L147) |
| Bootstrap host | `ZuraffaAppRunner` | Resolves the first route from the engine | [app_runner.dart](../../../../lib/src/module/app_runner.dart#L45-L86) |
| Engine wiring | `ZuraffaFlutterPlugin` | Registers theme/navigator into the engine's DI | [zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L23-L54) |

Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L19-L97)

## How a Screen Comes to Life

The most important relationship for a beginner to internalize is the handshake between a View and its Controller. A `CleanViewState` creates the Controller, hands it a `GlobalKey`, and then **wraps the whole screen in a `ChangeNotifierProvider`** so that any descendant can reach the Controller. When the Controller calls `refreshUI()`, only the `ControlledWidgetBuilder` subtrees that read it rebuild — the rest of the screen is left untouched.

```mermaid
sequenceDiagram
    participant V as CleanViewState
    participant C as Controller
    participant P as ChangeNotifierProvider
    participant W as ControlledWidgetBuilder

    V->>C: construct + initController(globalKey)
    V->>V: initState → controller.onInitState()
    V->>P: build wraps `view` in provider
    P->>W: provides Controller to subtree
    Note over C: user event / getProduct()
    C->>C: presenter.getProduct() → updateState(...)
    C->>P: refreshUI() → notifyListeners()
    P->>W: rebuild only this subtree
    V->>V: onViewStateChanged(newState)
```

Sources: [view.dart](../../../../lib/src/presentation/view.dart#L162-L167), [view.dart](../../../../lib/src/presentation/view.dart#L242-L293), [controller.dart](../../../../lib/src/presentation/controller.dart#L222-L265)

Two consequences follow directly from this design. First, the Controller is **resource-safe within limits**: `dispose()` cancels only the resources that were *enrolled*. A use case run through `execute(useCase, params)` gets a token from `createCancelToken()` that is tracked and cancelled on dispose, but a caller-supplied `CancelToken` passed as `execute(..., cancelToken: token)` is **not** added to `_activeTokens` — the caller owns its cancellation. Likewise, a `stream.listen(...)` subscription is not tracked until you pass it to `registerSubscription(...)`, and calling a use case directly (`await myUseCase(params)`) bypasses tracking entirely. A `_checkNotDisposed()` guard covers only `execute`, `createCancelToken`, and `registerSubscription`: each of those turns "use after dispose" into a clear `StateError` rather than a silent bug. `updateState()` carries no such guard — after disposal it still assigns `_internalState`, and only the notification is suppressed (`refreshUI()` is a no-op once `_isMounted` is false). Guard late completions yourself with `controller.isDisposed` / `controller.isMounted` when calling `updateState` from an async callback. Second, state changes are delivered twice — once as a widget rebuild through Provider, and once as a typed callback (`onViewStateChanged`) that you override to run side effects like navigation or dialogs.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L194-L232), [controller.dart](../../../../lib/src/presentation/controller.dart#L402-L434), [view.dart](../../../../lib/src/presentation/view.dart#L261-L267)

## Reactive State Widgets: Three Ways to Rebuild

Beyond the Provider-driven `ControlledWidgetBuilder`, the package ships two more focused rebuild widgets for the newer signal-based state model. They differ in **what** they listen to and **what** they give you for free, as the comparison below shows.

| Widget | Listens to | Built-in states | Typical use |
|---|---|---|---|
| `ControlledWidgetBuilder` | Controller `ChangeNotifier` | none (you branch manually) | Classic Controller-driven screens |
| `SignalBuilder<T>` | A single `Signal<T>` | none | Pure-UI flags (edit mode, tab index) |
| `FragmentBuilder<T>` | A `SignalSlice<T>` | loading skeleton, error, empty | Domain data slices with async states |

Sources: [controlled_widget.dart](../../../../lib/src/presentation/controlled_widget.dart#L10-L18), [signal_builder.dart](../../../../lib/src/state/widgets/signal_builder.dart#L4-L16), [fragment_builder.dart](../../../../lib/src/state/widgets/fragment_builder.dart#L4-L15)

`FragmentBuilder` is the most opinionated: it subscribes to a slice, and if the slice is loading it renders `onLoading`, if it holds an error it renders `onError`, if it is empty it renders `onEmpty`, and otherwise it renders your `builder`. It also re-subscribes automatically if the parent swaps the slice, so a changed key or parameter does not leave a stale subscription behind.

Sources: [fragment_builder.dart](../../../../lib/src/state/widgets/fragment_builder.dart#L42-L98)

## One Screen, Many Devices

Zuraffa separates "how big is the screen" from "what platform and device is this." `ResponsiveViewState` handles the first with width breakpoints (watch < 300, phone < 600, tablet < 950, desktop above), cascading from the most specific view down to `mobileView`. `AdaptiveViewState` handles the second by resolving a layout key through an ordered fallback chain: **compound** (`macos_desktop`) → **platform** (`macos`) → **device** (`desktop`) → **default**. The `AppShellResolver` applies the exact same resolution policy to pick the surrounding chrome (mobile, tablet, desktop, or macOS shell), so page layout and app chrome always agree.

Sources: [responsive_view.dart](../../../../lib/src/presentation/responsive_view.dart#L15-L28), [adaptive_view.dart](../../../../lib/src/presentation/adaptive_view.dart#L11-L19), [platform_layout_resolver.dart](../../../../lib/src/presentation/platform/platform_layout_resolver.dart#L38-L60), [app_shell_resolver.dart](../../../../lib/src/presentation/shells/app_shell_resolver.dart#L26-L78)

## Bootstrapping and the Module Layer

A running app wires three module-level pieces together. `ZuraffaFlutterPlugin` registers UI services (theme, navigator key) into the engine's dependency container; `ZuraffaAppRunner` is a minimal host that reads the engine's route map and renders the widget for the initial route; and `ZuraffaFlutterErrorCapture.install()` arms the global `FlutterError.onError` and `PlatformDispatcher.onError` handlers so uncaught errors funnel into one sink instead of vanishing in release builds. The plugin is explicitly optional — pure-Dart apps (CLIs, servers, agents) simply omit it.

Sources: [zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L11-L44), [app_runner.dart](../../../../lib/src/module/app_runner.dart#L61-L86), [flutter_error_capture.dart](../../../../lib/src/module/flutter_error_capture.dart#L14-L60)

## The XRay Debugging Overlay

XRay is a debugging aid that gives generated widgets **deterministic, compiler-verified identities** (for example `ProductView.actionButton`). You wrap a screen in an `XRayScope`, and when XRay mode is switched on — by a two-finger long-press or a shake — the scope activates an overlay and registers its node tree with a bridge. When XRay mode is off (the default, and always in release), `XRayScope` is a pure pass-through with zero overhead, so it is safe to leave in shipped code.

Sources: [xray_scope.dart](../../../../lib/src/presentation/xray/xray_scope.dart#L1-L10), [xray_scope.dart](../../../../lib/src/presentation/xray/xray_scope.dart#L99-L147), [xray_activation.dart](../../../../lib/src/presentation/xray/xray_activation.dart#L11-L26)

## Project Structure

The `lib/src` tree mirrors the conceptual layers above. This is the layout you will navigate as you move from this overview into the deeper pages.

```text
lib/
├── zuraffa_flutter.dart          # Single barrel: re-exports core + Flutter layer
└── src/
    ├── controller_access.dart    # ZuraffaControllerAccess.getController(context)
    ├── zuraffa_flutter_plugin.dart
    ├── module/                   # Host/bootstrap adapters
    │   ├── app_runner.dart
    │   ├── flutter_error_capture.dart
    │   └── route_builder.dart
    ├── presentation/             # Screens, controllers, presenters
    │   ├── view.dart  controller.dart  presenter.dart
    │   ├── responsive_view.dart  adaptive_view.dart
    │   ├── controlled_widget.dart
    │   ├── platform/             # device_class, platform_class, resolver
    │   ├── shells/               # app_shell + per-device shells
    │   └── xray/                 # debugging overlay
    ├── skin/                     # Contract-driven app shell (ZuraffaSkinApp)
    └── state/widgets/            # controlled_widget, signal_builder, fragment_builder
```

Sources: [zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L99), [get_dir_structure](../../../../lib/src)

## Where to Go Next

Follow this progression through the catalog — each page assumes the one before it:

1. [Quick Start: Installation, Setup, and the Canonical v6 Code Generation Workflow](2-quick-start-installation-setup-and-the-canonical-v6-code-generation-workflow) — get the package installed and generate your first architecture with `zfa`.
2. [Building Your First Entity Screen: From `zfa make` to `CleanView` and `Controller`](3-building-your-first-entity-screen-from-zfa-make-to-cleanview-and-controller) — turn generated output into a working screen.
3. [Repository Structure and Multi-Package Architecture (`zuraffa_flutter`, `zuraffa`, and `zuraffa_ui`)](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui) — see how the three packages relate.
4. [Unified Barrel Exports and Dependency Composition](7-unified-barrel-exports-and-dependency-composition) — understand exactly what the single import pulls in.
5. [Controller Lifecycle, Resource Management, and the `StatefulController` Mixin](8-controller-lifecycle-resource-management-and-the-statefulcontroller-mixin) — go deep on the state engine introduced above.