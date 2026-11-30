In `zuraffa_flutter`, the presentation layer bridges Flutter's widget lifecycle with Clean Architecture's deterministic execution model through two core constructs: the abstract `Controller` base class and the `StatefulController<S>` mixin. While the controller coordinates UseCases, manages asynchronous resources, and observes both widget and application lifecycles, `CleanViewState<P, Con, S>` orchestrates a strict initialization and teardown handshake that prevents memory leaks, unmounted `setState` calls, and post-disposal state mutations. This page examines the internal mechanics of controller initialization, `CancelToken` and `StreamSubscription` resource tracking, route and app lifecycle propagation, and type-safe state transitions via `StatefulController<S>`.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L1-L160), [view.dart](../../../../lib/src/presentation/view.dart#L1-L167)

## Architectural Topology and Mixin Composition
The `Controller` abstraction is defined as an `abstract class` that composes four core Dart and Flutter mixins: `WidgetsBindingObserver`, `RouteAware`, `ChangeNotifier`, and `Loggable`. Each mixin contributes a distinct capability boundary: `ChangeNotifier` turns the controller into an observable state source consumable by `package:provider`; `WidgetsBindingObserver` subscribes the controller to global application lifecycle transitions; `RouteAware` enables navigation event callbacks when bound to a `RouteObserver<ModalRoute<void>>`; and `Loggable` supplies a structured `logger` instance for diagnostic tracing. Optional type-safe state management is layered on top via `mixin StatefulController<S> on Controller`, whose `on Controller` constraint ensures that state initialization hooks (`initListeners`) can override and extend the base controller constructor without breaking lifecycle contracts.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L75), [controller.dart](../../../../lib/src/presentation/controller.dart#L141-L154)

The diagram below illustrates the inheritance and composition topology between `CleanView`, `CleanViewState<P, Con, S>`, `Controller`, `StatefulController<S>`, and `Presenter`.

```mermaid
classDiagram
    class CleanView {
        <<StatefulWidget>>
        +RouteObserver~ModalRoute~ routeObserver
    }

    class CleanViewState~P, Con, S~ {
        <<abstract State>>
        +Con controller
        +GlobalKey~State~ globalKey
        +Widget get view
        +onInitState()
        +onViewStateChanged(S state)
        +dispose()
    }

    class Controller {
        <<abstract ChangeNotifier>>
        -GlobalKey~State~ _globalKey
        -bool _isMounted
        -bool _isDisposed
        -List~CancelToken~ _activeTokens
        -List~StreamSubscription~ _subscriptions
        +initController(GlobalKey key)
        +execute(UseCase, P params)
        +registerSubscription(StreamSubscription)
        +refreshUI()
        +schedulePostFrame(VoidCallback)
        +onDisposed()
        +dispose()
    }

    class StatefulController~S~ {
        <<mixin on Controller>>
        -S? _internalState
        +S get viewState
        +S createInitialState()
        +void updateState(S newState)
        +void resetState()
    }

    class Presenter {
        <<abstract Loggable>>
        -List~CancelToken~ _activeTokens
        -List~StreamSubscription~ _subscriptions
        +registerUseCase(T useCase)
        +dispose()
    }

    CleanView <|-- CleanViewState : creates & drives
    CleanViewState --> Controller : owns & initializes
    Controller ..|> StatefulController : mixed with
    Controller o-- Presenter : optional orchestration
```

### Core Capabilities and Responsibilities
Understanding the separation of concerns across the base `Controller` and the `StatefulController<S>` mixin clarifies when to use state updates versus direct imperative notifications. The table below summarizes the core responsibilities, visibility modifiers, and corresponding source locations.

| Component / Member | Type / Visibility | Responsibility | Source Reference |
| :--- | :--- | :--- | :--- |
| `Controller` | `abstract class` | Base lifecycle controller with `ChangeNotifier`, `WidgetsBindingObserver`, `RouteAware`, `Loggable` | [controller.dart](../../../../lib/src/presentation/controller.dart#L141-L154) |
| `StatefulController<S>` | `mixin on Controller` | Adds typed `viewState`, `createInitialState()`, `updateState()`, `resetState()` | [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L75) |
| `initController` | `@internal void` | Binds `CleanViewState.globalKey` to the controller during `CleanViewState` construction | [controller.dart](../../../../lib/src/presentation/controller.dart#L286-L292) |
| `execute<T, P>` | `@protected Future<Result<T, AppFailure>>` | Executes a `UseCase` with an auto-registered `CancelToken` | [controller.dart](../../../../lib/src/presentation/controller.dart#L222-L232) |
| `registerSubscription` | `@protected void` | Tracks a `StreamSubscription` for automatic cancellation on disposal | [controller.dart](../../../../lib/src/presentation/controller.dart#L245-L250) |
| `refreshUI` | `@protected void` | Notifies listeners (`notifyListeners()`) if and only if `_isMounted && !_isDisposed` | [controller.dart](../../../../lib/src/presentation/controller.dart#L256-L265) |
| `schedulePostFrame` | `@protected void` | Executes a `VoidCallback` after the current frame with dual mount/dispose guards | [controller.dart](../../../../lib/src/presentation/controller.dart#L267-L280) |
| `onDisposed` | `@mustCallSuper void` | Pre-disposal hook; `context`/`state` may already be `null` (descendant elements unmount first), and it invokes `dispose()` | [controller.dart](../../../../lib/src/presentation/controller.dart#L333-L342) |

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L154), [controller.dart](../../../../lib/src/presentation/controller.dart#L222-L292)

## The Controller Lifecycle: Two-Phase Initialization and Teardown
Controller initialization in `zuraffa_flutter` is deliberately split across two distinct phases—**constructor-time listener/state setup** and **`CleanViewState`-driven key binding and widget mounting**—because a `Controller` is instantiated in the `super(...)` call of a `CleanViewState` constructor before Flutter has created the widget's `Element` or mounted the `Scaffold`. Attempting to access `BuildContext` or `State` during the controller's constructor would fail because `_globalKey` has not yet been assigned and no `Element` exists in the widget tree. By separating `initListeners()` (called inside `Controller()`) from `initController(globalKey)` (called inside `CleanViewState(...)`), the framework guarantees that domain listeners and initial `StatefulController<S>` state are ready synchronously at object creation, while `BuildContext` resolution via `_globalKey.currentContext` remains deferred until the widget tree is mounted.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L143-L188), [controller.dart](../../../../lib/src/presentation/controller.dart#L289-L308), [view.dart](../../../../lib/src/presentation/view.dart#L159-L165)

### Phase-by-Phase Lifecycle Breakdown
When a screen extending `CleanViewState<P, Con, S>` is instantiated and inserted into the Flutter widget tree, it progresses through five sequential phases. In **Phase 1**, evaluating the `controller` argument in `super(MyController())` executes `Controller()`, which immediately calls `initListeners()`. If `StatefulController<S>` is applied, `StatefulController.initListeners()` executes `super.initListeners()` and sets `_internalState = createInitialState()`, ensuring `viewState` is never `null` during early calls. In **Phase 2**, the `CleanViewState` constructor body executes `controller.initController(globalKey)`, storing the `GlobalKey<State<StatefulWidget>>` inside the controller. In **Phase 3**, Flutter calls `CleanViewState.initState()`, which registers the controller with `WidgetsBinding.instance.addObserver(controller)`, triggers `controller.onInitState()`, attaches `_handleStateChange` via `controller.addListener(_handleStateChange)`, and finally invokes the view's overridable `onInitState()`.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L68-L74), [controller.dart](../../../../lib/src/presentation/controller.dart#L151-L154), [view.dart](../../../../lib/src/presentation/view.dart#L163-L165), [view.dart](../../../../lib/src/presentation/view.dart#L242-L259)

The sequence diagram below traces the exact call order from `CleanViewState` instantiation through `initState`, `didChangeDependencies`, `build` (where `globalKey` attaches to the widget tree), and `dispose`.

```mermaid
sequenceDiagram
    participant Flutter as Flutter Framework
    participant View as CleanViewState<P, Con, S>
    participant Ctrl as Controller (+ StatefulController<S>)
    participant Provider as ChangeNotifierProvider<Con>
    participant Tree as Widget Tree (Scaffold key=globalKey)

    Flutter->>View: createState()
    View->>Ctrl: new Con() -> initListeners() -> createInitialState()
    View->>Ctrl: initController(globalKey)
    Flutter->>View: initState()
    View->>Flutter: WidgetsBinding.addObserver(controller)
    View->>Ctrl: onInitState()
    View->>Ctrl: addListener(_handleStateChange)
    View->>View: onInitState() (user override)
    Flutter->>View: didChangeDependencies()
    View->>Ctrl: routeObserver.subscribe(controller, route)
    View->>Ctrl: onDidChangeDependencies()
    Flutter->>View: build(context)
    View->>Provider: ChangeNotifierProvider.value(controller, view)
    Provider->>Tree: mounts Scaffold(key: globalKey)
```

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L68-L74), [controller.dart](../../../../lib/src/presentation/controller.dart#L151-L165), [view.dart](../../../../lib/src/presentation/view.dart#L163-L165), [view.dart](../../../../lib/src/presentation/view.dart#L242-L293)

### Safe Context, State, and Post-Frame Access
Once `CleanViewState.build` mounts the root widget with `key: globalKey` (typically on a `Scaffold`), `_globalKey.currentContext` and `_globalKey.currentState` become populated. The `Controller` exposes `context` (`BuildContext?`), `state` (`State<StatefulWidget>?`), `hasContext` (`bool`), and `hasState` (`bool`) so controller methods can safely inspect whether a valid element tree is currently attached before accessing UI state. For actions that must wait until the current frame finishes rendering—such as showing a `SnackBar`, opening a dialog, or triggering navigation—`schedulePostFrame(VoidCallback callback)` wraps `WidgetsBinding.instance.addPostFrameCallback` with a double guard: it checks `if (_isMounted && !_isDisposed)` both when scheduling the callback and again inside the callback closure before invoking `callback()`.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L166-L188), [controller.dart](../../../../lib/src/presentation/controller.dart#L267-L280), [view.dart](../../../../lib/src/presentation/view.dart#L147-L160)

## Resource Management and Asynchronous Safety
Asynchronous operations in Clean Architecture controllers introduce two primary lifecycle hazards: **in-flight `UseCase` executions** that complete after a route has been popped, and **active stream subscriptions** that continue emitting into a disposed `ChangeNotifier`. The `Controller` base class reduces both hazards through centralized resource registries (`_activeTokens` and `_subscriptions`) and automatic teardown during `dispose()`. Rather than requiring developers to manually track and cancel every `Future` or `StreamSubscription` in `onDisposed()`, the controller keeps two registries: any `UseCase` executed via `execute<T, P>(...)` **without** a caller-supplied token is paired with a `CancelToken` created by `createCancelToken()` and registered in `_activeTokens`, and any stream passed to `registerSubscription(...)` is added to `_subscriptions`. Enrollment is explicit — an `execute` call given a caller-owned token, or a bare `stream.listen(...)`, is not tracked.

Crucially, cancellation is a **request**, not a guarantee. `dispose()` cancels the tracked tokens, but a use case that ignores its token — or one called with none — can still complete, and `updateState()` carries no disposal guard: after `dispose()` it still assigns `_internalState` while `refreshUI()` becomes a no-op. So a late completion can mutate state with nothing left to rebuild, and the guard after every `await` (below) stays necessary even for tracked calls.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L148-L149), [controller.dart](../../../../lib/src/presentation/controller.dart#L194-L250), [presenter.dart](../../../../lib/src/presentation/presenter.dart#L52-L56)

### UseCase Execution, Parallelism, and Stream Tracking
The `execute<T, P>(UseCase<T, P> useCase, P params, {CancelToken? cancelToken})` method first invokes `_checkNotDisposed()` to throw an explicit `StateError` if a stale controller reference is used after disposal. It then obtains a cancellation token — **from `createCancelToken()` only when the caller does not supply one** — and passes it to `useCase(params, cancelToken: token)`.

The distinction matters for disposal. A token from `createCancelToken()` is added to `_activeTokens`, so `dispose()` cancels it (`token.cancel('Controller disposed')`) along with every other tracked token. A **caller-supplied** token passed as `execute(..., cancelToken: token)` is *not* added to `_activeTokens`: the controller forwards it but does not own it, so `dispose()` will **not** cancel it and the caller must cancel or dispose it. Likewise, calling a use case directly (`await myUseCase(params, cancelToken: token)`) bypasses `execute()` entirely, so nothing is tracked. Similarly, `registerSubscription(StreamSubscription<dynamic> subscription)` is the enrollment point for streams — a bare `stream.listen(...)` is not tracked — and `dispose()` cancels every registered subscription and clears the list.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L194-L250), [controller.dart](../../../../lib/src/presentation/controller.dart#L410-L420)

### Disposal Sequence and Presenter Coordination
Teardown begins when Flutter unmounts the `CleanView` widget and calls `CleanViewState.dispose()`. `CleanViewState.dispose()` first unregisters `_handleStateChange` via `controller.removeListener(_handleStateChange)`, removes the controller from `WidgetsBinding.instance` via `removeObserver(controller)`, and unsubscribes from `widget.routeObserver` via `unsubscribe(controller)` if a route observer was configured. Crucially, `controller.onDisposed()` runs *during* `CleanViewState.dispose()`, **before** `super.dispose()` completes. Do not rely on `controller.context` or `controller.state` being available there: Flutter unmounts descendant elements before the parent state, so for a `Scaffold` keyed with `globalKey` the key is already unregistered when `onDisposed()` runs, and both getters can return `null`. Cleanup in `onDisposed()` (cancelling tokens, closing streams, disposing presenters) must not touch context or state — treat the widget tree as gone. Inside the base implementation, `onDisposed()` calls `dispose()`, which is `@mustCallSuper` and idempotent (`if (_isDisposed) return;`), sets `_isDisposed = true` and `_isMounted = false`, cancels all `_activeTokens` and `_subscriptions`, logs the disposal event, and calls `super.dispose()`. When a controller delegates complex flows to an optional `Presenter`, overriding `onDisposed()` allows the controller to call `presenter.dispose()` while context is still valid, which in turn cancels the presenter's tokens, subscriptions, and registered `StreamUseCase` instances.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L333-L342), [controller.dart](../../../../lib/src/presentation/controller.dart#L402-L425), [presenter.dart](../../../../lib/src/presentation/presenter.dart#L182-L213), [view.dart](../../../../lib/src/presentation/view.dart#L311-L330)

## The `StatefulController<S>` Mixin and Reactive State Transitions
The `StatefulController<S>` mixin introduces type-safe, immutable state management directly into the `Controller` lifecycle without coupling the domain or controller to external reactive frameworks. Internally, the mixin holds a nullable private field `S? _internalState` which is initialized during `initListeners()` by calling the abstract `@protected S createInitialState()` method. Accessing `viewState` returns `_internalState!`, or throws a descriptive `StateError` if accessed prior to initialization. State mutations are performed exclusively through `@protected void updateState(S newState)`, which assigns `_internalState = newState` and immediately calls `refreshUI()`, and `void resetState()`, which restores the initial state by calling `updateState(createInitialState())`.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L75), [stateful_controller_test.dart](../../../../test/presentation/stateful_controller_test.dart#L30-L89)

### Decoupling Declarative UI Rebuilds from Imperative Side Effects
A key architectural advantage of pairing `StatefulController<S>` with `CleanViewState<P, Con, S>` is the strict separation between **declarative UI rendering** and **imperative navigation/side effects**. When `updateState(newState)` calls `refreshUI()`, `notifyListeners()` propagates the update along two parallel paths:
1. **Declarative Subtree Rebuilds**: Any `ControlledWidgetBuilder<Con>`, `ControlledWidgetBuilderWithChild<Con>`, or `ControlledWidgetSelector<Con, T>` in the widget tree that reads `controller.viewState` rebuilds in isolation via `Consumer<Con>` / `Selector<Con, T>` without rebuilding static siblings like `AppBar` widgets.
2. **Imperative View Hooks**: `CleanViewState._handleStateChange` checks `if (controller is StatefulController<S>)` and invokes `onViewStateChanged((controller as StatefulController<S>).viewState)`, allowing developers to execute one-way side effects (such as `context.go('/success')` or showing a `SnackBar` on error) strictly in response to typed state transitions.

Sources: [controlled_widget.dart](../../../../lib/src/presentation/controlled_widget.dart#L68-L176), [view.dart](../../../../lib/src/presentation/view.dart#L208-L236), [view.dart](../../../../lib/src/presentation/view.dart#L255-L267)

The table below contrasts `StatefulController<S>` controllers (where `S` is a concrete immutable state class) with stateless `Controller` subclasses (where `CleanViewState` uses `void` for `S`).

| Feature | With `StatefulController<S>` (`S != void`) | Plain `Controller` (`S == void`) |
| :--- | :--- | :--- |
| **Declaration** | `class MyController extends Controller with StatefulController<MyState>` | `class MyController extends Controller` |
| **View State Base** | `extends CleanViewState<MyPage, MyController, MyState>` | `extends CleanViewState<MyPage, MyController, void>` |
| **Initial State** | Required override of `createInitialState() => const MyState()` | Not applicable |
| **State Mutation** | `updateState(viewState.copyWith(...))` triggers `refreshUI()` | Manual field mutation + `refreshUI()` |
| **State Reset** | `resetState()` re-invokes `createInitialState()` | Manual reset + `refreshUI()` |
| **Side-Effect Hook** | `onViewStateChanged(MyState state)` fires on every `refreshUI()` **after `initState` has run** | `onViewStateChanged` is never invoked (`controller is StatefulController<void>` is false) |

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L75), [view.dart](../../../../lib/src/presentation/view.dart#L98-L137), [view.dart](../../../../lib/src/presentation/view.dart#L261-L267)

Two ordering details decide whether the hook actually fires, and a third governs what it can safely do. First, `CleanViewState.initState()` calls `controller.onInitState()` **before** it attaches `controller.addListener(_handleStateChange)`. A `refreshUI()` (and therefore an `updateState()`) issued from `onInitState()` notifies zero listeners, so `onViewStateChanged` does not run for it — the first state the view sees is whatever `onInitState` left behind when the view's own `onInitState()` override runs. Defer the first notification with `schedulePostFrame`, or start the load from the view's `onInitState()` (which runs after the listener is attached). Second, disposal suppresses **notifications**, not mutations: after `dispose()`, `refreshUI()` is a no-op because `_isMounted` is false, but `updateState()` still assigns `_internalState` — a late async completion can change the stored state without anything rebuilding. Guard late completions with `controller.isDisposed` / `controller.isMounted` when the result no longer matters.

Third, a load started from the view's `onInitState()` can call `updateState()` **synchronously**, and the already-attached listener then invokes `onViewStateChanged` during `initState` — before the first build. At that moment `globalKey` is not attached and `controller.context` is `null`, so a hook that reaches for `ScaffoldMessenger.of(context)`, navigation, or any inherited widget throws. Defer context-dependent work until after the first frame with `schedulePostFrame` (or start the load itself post-frame) rather than doing it inline in `onViewStateChanged`.

## Lifecycle Callbacks and Troubleshooting Reference
Beyond standard Flutter widget hooks (`onInitState`, `onDidChangeDependencies`, `onDeactivated`, `onReassembled`, `onDisposed`), `Controller` acts as a `WidgetsBindingObserver` and translates `AppLifecycleState` changes into dedicated `@protected` overrides (`onInActive`, `onPaused`, `onResumed`, `onDetached`, `onHidden`). All app lifecycle dispatches are guarded by `if (!_isMounted) return;` so background events arriving during teardown are ignored. The reference table below catalogs common lifecycle and state pitfalls encountered when building screens with `Controller` and `StatefulController<S>`.

| Symptom / Scenario | Root Cause | Resolution |
| :--- | :--- | :--- |
| `StateError: Controller ... has not been initialized` when reading `viewState` | `createInitialState()` returned `null` or `initListeners()` was overridden without calling `super.initListeners()` | Ensure `createInitialState()` returns a non-null `S` and mark `initListeners()` overrides with `@mustCallSuper` `super.initListeners()` |
| `controller.context` or `controller.state` is `null` inside `onInitState()` | `globalKey` has not yet been attached to a widget in `view` (the `Element` tree is not mounted yet) | Attach `key: globalKey` to the root widget in `view` **and** defer context access with `schedulePostFrame` — attaching the key alone is not enough, because `onInitState()` runs before the first build |
| `StateError: Cannot use ... after dispose` | An async callback or external reference invoked `execute`, `createCancelToken`, or `registerSubscription` after `dispose()` | Check `controller.isDisposed` or `controller.isMounted` before invoking controller methods from external callbacks |
| `onViewStateChanged(S state)` is never called | `CleanViewState` type parameter `S` is `void` or does not match the controller's `StatefulController<S>` type | Align the `S` type parameter across `CleanViewState<P, Con, S>` and `with StatefulController<S>` |
| Pending HTTP/stream updates after route pop | Bypassed `execute()` / `registerSubscription()`, or passed a caller-owned `CancelToken` that was never tracked | Route all UseCase calls through `execute()` with a controller-created token, and register stream listeners via `registerSubscription()`; tokens you create yourself are yours to cancel |

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L31-L49), [controller.dart](../../../../lib/src/presentation/controller.dart#L68-L74), [controller.dart](../../../../lib/src/presentation/controller.dart#L166-L188), [controller.dart](../../../../lib/src/presentation/controller.dart#L348-L396), [controller.dart](../../../../lib/src/presentation/controller.dart#L427-L434), [view.dart](../../../../lib/src/presentation/view.dart#L261-L267)

## Next Steps
Now that you have mastered the internal mechanics of the `Controller` lifecycle, `CancelToken` resource tracking, and `StatefulController<S>` state transitions, you can explore how these presentation primitives are packaged and composed across the monorepo or put them into practice building entity screens:
- [Unified Barrel Exports and Dependency Composition](7-unified-barrel-exports-and-dependency-composition) — see how `controller.dart`, `view.dart`, and `presenter.dart` are exported through `lib/zuraffa_flutter.dart` and wired with `provider`.
- [Building Your First Entity Screen: From `zfa make` to `CleanView` and `Controller`](3-building-your-first-entity-screen-from-zfa-make-to-cleanview-and-controller) — apply these lifecycle and state management patterns to code generated by the `zfa make` CLI workflow.
- [Running the Test Suite, VPC Code Generation Integration Tests, and Troubleshooting](5-running-the-test-suite-vpc-code-generation-integration-tests-and-troubleshooting) — verify controller generation and stateful mixin assertions using the `flutter_test` suite.