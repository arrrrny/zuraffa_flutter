This page is a hands-on tutorial that walks you through creating your very first entity screen in a Zuraffa v6 Flutter app. You will start from an empty project, define a `Product` entity, run the canonical `zfa make` generator, and end up with a working screen built on the `CleanView` and `Controller` base classes that `zuraffa_flutter` provides. By the end you will understand not just *which* files were generated, but *why* each one exists and how the pieces fit together at runtime.

The scope is deliberately narrow: one entity, one screen, the presentation layer. Domain purity, multi-package architecture, and the test suite are covered on their own pages, linked at the bottom.

Sources: [README.md](../../../../README.md#L92-L126)

## The Mental Model: Three Commands, One Screen

Zuraffa v6 organizes all code generation around a fixed three-step pipeline. You never hand-write the architecture skeleton — you describe an entity, ask the generator to build the layers around it, then run the build step to finalize generated code. This pipeline is the single most important concept to internalize before you write a line of Dart, because every generated screen you will ever create follows it.

```mermaid
flowchart TD
    A["zfa entity create -n Product"] --> B["zfa make Product --preset=crud --with=vpc --state"]
    B --> C["zfa build"]
    C --> D["Generated Product screen\n(CleanView + Controller + Presenter + State)"]
    D --> E["You customize the\nUI composition & business logic"]
```

The three commands map to three distinct responsibilities, and the official guidance is explicit about which command owns what. `zfa entity create` defines or updates the Zorphy entity; `zfa make` is the canonical architecture generator; `zfa build` runs the codegen/build step. A useful rule of thumb for beginners: if a new entity must exist, use `zfa entity create`; if the architecture skeleton must exist or change, use `zfa make`; if generated annotations or build outputs must be finalized, use `zfa build`.

Sources: [README.md](../../../../README.md#L130-L142), [README.md](../../../../README.md#L224-L242)

## Step 1 — Create the Entity

Every screen is anchored to an entity, and entities always live under `lib/src/domain/entities` in v6. The `zfa entity create` command declares the entity's fields using `--field name:Type` pairs. For our first screen we will model a `Product` with an `id`, a `name`, a `price`, and an optional `description`.

```bash
zfa entity create -n Product \
  --field id:String \
  --field name:String \
  --field price:double \
  --field 'description:String?'
```

The `?` in a nullable type is a filename pattern to zsh, so quote the field — an unquoted `description:String?` aborts the command in a fresh project before `zfa` starts.

The field list is not cosmetic — the generator reads it to decide which named parameters the view constructor accepts, which fields the presenter filters on, and which id field the routes reference. Getting the fields right up front saves you from contract mismatches later.

Sources: [README.md](../../../../README.md#L92-L102)

## Step 2 — Generate the Architecture with `zfa make`

With the entity in place, `zfa make` builds the full architecture around it. The command below is the canonical CRUD preset: it generates the domain, data, presentation, and test layers, and the presentation layer is precisely the part that `zuraffa_flutter` supplies the runtime types for.

```bash
zfa make Product \
  --preset=crud \
  --methods=get,getList,create,update,delete \
  --with=vpc \
  --state \
  --di \
  --test
```

The flags you pass to `zfa make` directly control what the presentation generators emit, so it pays to understand the common ones. The table below summarizes the options that matter for building your first screen.

| Flag | What it controls | Effect on your screen |
| --- | --- | --- |
| `--preset=crud` | Selects the data layers: use cases, repositories, datasources, mocks, and DI | Generates the data + DI layers; presentation and tests need `--with=vpc`, `--state`, and `--test` |
| `--methods=...` | Which UseCases (and therefore screen actions) exist | `get`/`getList` produce a detail + list view pair |
| `--with=vpc` | Enables the View / Presenter / Controller generators | Emits the `*_view.dart`, `*_presenter.dart`, `*_controller.dart` trio |
| `--state` | Adds the `StatefulController` state type | Emits `*_state.dart` and typed `viewState` access |
| `--di` | Dependency-injection wiring | Emits `di/` files so the screen can be constructed |
| `--test` | Test scaffolding | Emits tests alongside the generated layers |

Sources: [README.md](../../../../README.md#L104-L118), [full_entity_workflow_vpc_test.dart](../../../../test/vpc/full_entity_workflow_vpc_test.dart#L42-L58)

A note on `make` versus `feature`: prefer `zfa make` for explicit control; `zfa feature scaffold` is a wrapper over the normalized `feature` preset. Their **defaults differ** in exactly one layer: `zfa feature scaffold` excludes `test` — `--test` is opt-in and off by default. The rest of the layer set (`repository`, `datasource`, `vpcs` — i.e. view/presenter/controller/state — and `di`) defaults to **true** in the scaffold, and each is excluded only when you disable it with `--no-repository`, `--no-datasource`, `--no-vpcs`, or `--no-di`. The bare `feature` preset includes them all, tests included. To make the two plans match, pass `--test`:

```bash
# feature preset: everything
zfa make Product --preset=feature

# scaffold: same plan requires --test (the layer flags already default on)
zfa feature scaffold Product --test
```

Sources: [README.md](../../../../README.md#L205-L220)

## Step 3 — Run the Build Step

After generation, run `zfa build` to finalize generated annotations and build outputs. In documentation and agent workflows you should always call `zfa build` rather than invoking `build_runner` directly, because `zfa build` is the supported entrypoint that knows about the v6 project layout.

```bash
zfa build
```

Sources: [README.md](../../../../README.md#L120-L126)

## Anatomy of the Generated Screen

When `zfa make` finishes, the presentation layer for `Product` lives under a fixed path: `lib/src/presentation/pages/product/`. The full-layout regression test asserts exactly which files appear, and the presentation quartet is the heart of what you will work with.

```text
lib/src/
└── presentation/
    └── pages/
        └── product/
            ├── product_view.dart        # CleanView subclass — the screen
            ├── product_controller.dart  # Controller (+ StatefulController)
            ├── product_presenter.dart   # Presenter (optional orchestration)
            └── product_state.dart       # Immutable UI state + copyWith
```

The integration test confirms that a full `zfa make` run produces all four of these files for a Flutter target, and the VPC layer is emitted precisely because the fixture (like your real app) declares a `flutter:` SDK dependency. If you are ever confused about which file does what, the diagram below shows how the four types relate.

```mermaid
classDiagram
    class CleanView {
        <<StatefulWidget>>
        +RouteObserver routeObserver
    }
    class CleanViewState~P, Con, S~ {
        +Con controller
        +GlobalKey globalKey
        +Widget get view
        +onInitState()
        +onViewStateChanged(S)
    }
    class Controller {
        <<ChangeNotifier>>
        +BuildContext context
        +refreshUI()
        +execute(useCase, params)
    }
    class StatefulController~S~ {
        <<mixin>>
        +S viewState
        +updateState(S)
        +createInitialState()
    }
    class Presenter {
        <<optional>>
        +registerUseCase()
        +execute()
    }
    CleanView <|-- CleanViewState : creates
    CleanViewState --> Controller : owns
    Controller ..|> StatefulController : mixes in
    Controller --> Presenter : delegates to
```

The generated `ProductView` extends `CleanView`, its state class extends `CleanViewState<ProductView, ProductController, ProductState>`, and the `ProductController` extends `Controller` with the `StatefulController<ProductState>` mixin. The `ProductPresenter` is optional — for simple CRUD you can call UseCases straight from the controller — but `zfa make` generates it so the wiring is ready when your flows grow complex.

Sources: [file_structure_test.dart](../../../../test/vpc/regression/file_structure_test.dart#L21-L33), [full_entity_workflow_vpc_test.dart](../../../../test/vpc/integration/full_entity_workflow_test.dart#L85-L108), [presenter.dart](../../../../lib/src/presentation/presenter.dart#L52-L64)

## Understanding `CleanView` and `CleanViewState`

`CleanView` is the base `StatefulWidget` for every screen, and `CleanViewState` is where the integration with Flutter's lifecycle, Provider, and routing happens. When you subclass it, you supply the controller instance to the `super` constructor and override the `view` getter to build your UI. The base state takes care of the rest: it initializes the controller, wires up the `ChangeNotifierProvider` that `ControlledWidgetBuilder` reads from, and forwards lifecycle events.

```dart
class ProductPage extends CleanView {
  const ProductPage({
    super.key,
    super.routeObserver,
    required this.productId,
  });

  final String productId;

  @override
  State<ProductPage> createState() => _ProductPageState();
}

class _ProductPageState
    extends CleanViewState<ProductPage, ProductController, ProductState> {
  // ProductController takes the generated Presenter, and the Presenter takes
  // the domain repository. (The generated di/ wiring builds this chain for you;
  // here it is spelled out so the example compiles on its own.)
  _ProductPageState()
      : super(ProductController(
          ProductPresenter(
            productRepository: DataProductRepository(ProductRemoteDataSource()),
          ),
        ));

  @override
  void onInitState() {
    super.onInitState();
    // onInitState runs while initState is still executing, and the base state
    // attaches its listener before this override is called, so starting the
    // load here is safe. A refreshUI issued from the *controller's*
    // onInitState would be too early — that hook runs before the listener.
    controller.getProduct(widget.productId);
    // ...but the load completes synchronously enough that onViewStateChanged
    // can fire before the first build, when globalKey is not attached yet.
    // Anything that needs controller.context must be deferred:
    //   controller.schedulePostFrame(() => ...);
  }

  @override
  Widget get view {
    return Scaffold(
      key: globalKey, // required — see below
      appBar: AppBar(title: const Text('Product')),
      body: ControlledWidgetBuilder<ProductController>(
        builder: (context, controller) {
          if (controller.viewState.isLoading) {
            return const CircularProgressIndicator();
          }
          return ProductDetails(product: controller.viewState.product);
        },
      ),
    );
  }
}
```

Generated constructors are not parameterless: `ProductController(ProductPresenter presenter, {Product? initialProduct})`, `ProductPresenter({required ProductRepository productRepository})`, and `DataProductRepository(ProductDataSource dataSource)`. Pass the chain the generator emitted under `lib/src/data/`, or resolve it from the generated `di/` wiring. Note also that the generated controller exposes per-method actions (`getProduct`, `getProductList`, `createProduct`, …) — there is no hand-written `loadProduct` unless you add one.

**Implement the datasource before you load anything.** The generated remote datasource is a set of stubs: each method body is `throw UnimplementedError('Implement remote get')` (and likewise for `getList`, `create`, …), because the generator cannot know your transport. Opening this page against the raw generated chain throws on the first `getProduct`. Fill in `ProductRemoteDataSource.get` (and any other method you call) with the real call, or point the repository at a working datasource — e.g. the generated mock data source (`zfa mock data Product`) or a hand-written in-memory one — before following the sample below.

```dart
// lib/src/data/datasources/product/product_remote_datasource.dart
// The class extends Loggable and implements ProductDataSource; the generator
// emits the method stub below. Replace the body with your transport call.
@override
Future<Product> get(QueryParams<Product> params) async {
  throw UnimplementedError('Implement remote get'); // ← generated stub
}
```

The generated class carries no HTTP client of its own — it declares `Loggable` and `FailureHandler` mixins and the datasource interface, nothing more — so the transport (an `http`/`dio` client, GraphQL, or a fake) is yours to introduce, typically as a constructor field:

```dart
class ProductRemoteDataSource extends ... with Loggable, FailureHandler
    implements ProductDataSource {
  ProductRemoteDataSource(this._client);
  final ApiClient _client;

  @override
  Future<Product> get(QueryParams<Product> params) async {
    final json = await _client.getJson('/products/${params.filter}');
    return Product.fromJson(json);
  }
}
```

The same applies to `getList` and the mutating methods; an `UnimplementedError` at runtime from the datasource means the generated stub was never replaced.

One rule trips up every beginner at least once: you must place `globalKey` on your root widget (usually the `Scaffold`). The controller reaches the `BuildContext` and `State` through that key, so without it the controller's `context` and `state` getters return `null`. The base state creates the key for you and passes it to the controller during construction.

Sources: [view.dart](../../../../lib/src/presentation/view.dart#L69-L77), [view.dart](../../../../lib/src/presentation/view.dart#L138-L188)

The lifecycle wiring is automatic but worth understanding, because it explains *when* your code runs. During `initState` the base state registers the controller as a `WidgetsBindingObserver`, calls `controller.onInitState()`, and subscribes to state changes; `didChangeDependencies` subscribes to route events when a `routeObserver` is supplied; `build` wraps your `view` in a `ChangeNotifierProvider`; and `dispose` unsubscribes everything and disposes the controller.

```mermaid
sequenceDiagram
    participant F as Flutter
    participant S as CleanViewState
    participant C as Controller
    F->>S: initState()
    S->>C: onInitState()
    S->>S: addListener(_handleStateChange)
    S->>S: onInitState() (your override)
    F->>S: didChangeDependencies()
    S->>C: onDidChangeDependencies()
    F->>S: build()
    S->>F: ChangeNotifierProvider(child: view)
    C->>S: refreshUI() → onViewStateChanged(state)
    F->>S: dispose()
    S->>C: onDisposed() → dispose()
```

The `onViewStateChanged` callback is your hook for side effects — navigation, dialogs, snackbars — and it fires only when your controller uses `StatefulController<S>`. This is why the `--state` flag matters: without it, the state type is `void` and `onViewStateChanged` is never called.

Sources: [view.dart](../../../../lib/src/presentation/view.dart#L242-L331)

## Understanding `Controller` and `StatefulController`

The generated `ProductController` extends `Controller`, which is a `ChangeNotifier` with `WidgetsBindingObserver`, `RouteAware`, and `Loggable` mixed in. It gives you safe access to `context` and `state` (via the global key), automatic cancellation of in-flight operations on dispose, and lifecycle callbacks like `onInitState`, `onResumed`, and `onPaused`. To run a UseCase you call `execute`, which creates a `CancelToken` that is cancelled automatically if the controller is disposed mid-flight.

```dart
// Shape of the generated controller (abridged from product_controller.dart).
class ProductController extends Controller
    with StatefulController<ProductState> {
  ProductController(this._presenter, {this.initialProduct});

  final ProductPresenter _presenter;
  final Product? initialProduct;

  @override
  ProductState createInitialState() => ProductState(product: initialProduct);

  Future<void> getProduct(String id, [CancelToken? cancelToken]) async {
    // The generated state carries per-method flags — isLoading is a derived
    // getter over them, so it is not a copyWith parameter.
    updateState(viewState.copyWith(isGetting: true));
    // The presenter forwards this token to the use case but does not enroll
    // it: a null (no token) means the call is NOT cancelled on dispose.
    final result = await _presenter.getProduct(id, cancelToken);
    // Disposal does not block state assignment — guard a late completion
    // or it writes state after the route is gone.
    if (isDisposed) return;
    result.fold(
      (entity) => updateState(viewState.copyWith(isGetting: false, product: entity)),
      (failure) => updateState(viewState.copyWith(isGetting: false, error: failure)),
    );
  }

  // Callers who want dispose-cancellation pass a tracked token.
  CancelToken trackedToken() => createCancelToken();

  @override
  void onDisposed() {
    _presenter.dispose();
    super.onDisposed();
  }
}
```

The generated action takes an **optional** `CancelToken`, and the presenter forwards it without tracking it — `onDisposed()` only disposes the presenter, so a call made with no token (`controller.getProduct(id)`) keeps running after the screen is gone. Two things follow. First, create a token with `createCancelToken()` (a controller method that enrolls the token in `_activeTokens`, so `dispose()` cancels it) and pass it in when the call should die with the screen; a token you construct yourself is not tracked and stays yours to cancel. Second, `updateState` has no disposal guard, so check `controller.isDisposed` after every `await` before writing state — otherwise a late completion mutates the state object with nothing left to rebuild.


Three details carry the lesson. The controller delegates to a `Presenter` (which owns the registered use cases) rather than holding a use case directly. The state's loading flags are per method — `isGetting`, `isGettingList`, `isCreating`, `isUpdating`, `isDeleting` — and `isLoading` is a getter that ORs them, so `copyWith(isLoading: ...)` does not exist. And `getProduct` is a typed action on the controller: you call `controller.getProduct(id)`, not `execute(_getProduct, id)`; the presenter builds the `QueryParams<Product>(filter: Eq(ProductFields.id, id))` internally.

The `StatefulController<S>` mixin is what makes the screen reactive and type-safe. It stores the current state, exposes it through the `viewState` getter, and provides `updateState` (which assigns the new state and calls `refreshUI`) plus `createInitialState` (which you override to seed the first state). The generated controller test confirms the shape: it extends `Controller`, mixes in `StatefulController<ProductState>`, overrides `createInitialState`, and registers subscriptions for streaming methods.

Sources: [controller.dart](../../../../lib/src/presentation/controller.dart#L25-L75), [controller.dart](../../../../lib/src/presentation/controller.dart#L141-L154), [controller_plugin_test.dart](../../../../test/vpc/plugins/controller_plugin_test.dart#L29-L54)

## Reactive Rendering with `ControlledWidgetBuilder`

`ControlledWidgetBuilder<Con>` is the bridge between your controller's `ChangeNotifier` and your widget tree. It uses Provider's `Consumer` under the hood, so only the widgets wrapped in it rebuild when `refreshUI` fires — the rest of your screen stays static. This fine-grained rebuild is the whole point of the pattern: your `AppBar` title does not rebuild when a product loads, but the `ProductDetails` body does.

```mermaid
flowchart LR
    A["Controller.updateState()"] --> B["refreshUI() → notifyListeners()"]
    B --> C["Consumer&lt;Con&gt; in ControlledWidgetBuilder"]
    C --> D["builder(context, controller) re-runs"]
    D --> E["Only this subtree rebuilds"]
```

If you need the controller inside a callback without triggering a rebuild, use `ZuraffaControllerAccess.getController` with `listen: false`. The generated views already use `ControlledWidgetBuilder` together with `viewState`, a contract the pattern-compliance regression test locks down to prevent regressions.

Sources: [controlled_widget.dart](../../../../lib/src/presentation/controlled_widget.dart#L68-L88), [controller_access.dart](../../../../lib/src/controller_access.dart#L11-L41), [pattern_compliance_test.dart](../../../../test/vpc/regression/pattern_compliance_test.dart#L15-L27)

## Customizing the Generated Screen

Generation gives you a compiling, wired screen; your job is to fill in the UI composition and business details that generation does not own. The table below shows the typical before/after: what `zfa make` emits versus what you change by hand.

| File | Generated (before) | You customize (after) |
| --- | --- | --- |
| `product_view.dart` | `Container()` body or mock list | Real `Scaffold` layout, `ControlledWidgetBuilder` bodies |
| `product_controller.dart` | Presenter wiring + per-method actions + `createInitialState` | Event handlers, extra actions, `updateState` calls |
| `product_presenter.dart` | UseCase registration + method signatures | Multi-step orchestration (only if flows are complex) |
| `product_state.dart` | `copyWith` + per-method `is<Method>` flags (plus the derived `isLoading` getter) and the `error` field | Extra UI-specific fields as your screen grows |

A pleasant surprise for beginners: when a mock data file exists at `lib/src/data/mock/product_mock_data.dart`, the generated view body renders a real `ListView.builder` over `ProductMockData.sampleList` for the list view, and a `Card` + `ListTile` over `ProductMockData.sampleProduct` for the detail view — no empty `Container()`. When no mock file exists, the view falls back to `Container()` so the contract stays backwards-compatible. This means a freshly generated app is visibly functional before you write any UI.

Sources: [README.md](../../../../README.md#L260-L268), [issue_359_view_renders_mock_data_test.dart](../../../../test/vpc/regression/issue_359_view_renders_mock_data_test.dart#L66-L165)

## Optional: XRay Introspection

If you want the screen to be inspectable in the XRay debugging overlay, pass the XRay option during generation. The view generator then wraps the body in an `XRayScope` with a `viewId` and emits a `<Entity>ViewNode` enum with `XRayNode` wrappers. When XRay is disabled (the default), none of that appears, so your screen stays clean.

| Option | Generated output |
| --- | --- |
| XRay disabled (default) | Plain `Scaffold` + `ControlledWidgetBuilder` |
| XRay enabled | `XRayScope(viewId: 'ProductView')` + `enum ProductViewNode` + `XRayNode<...>` |

Sources: [view_xray_codegen_test.dart](../../../../test/vpc/plugins/view_xray_codegen_test.dart#L29-L100)

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Controller `context`/`state` are `null` | `globalKey` not placed on root widget | Put `key: globalKey` on your `Scaffold` |
| `onViewStateChanged` never fires | Controller does not use `StatefulController` (its `S` is `void`) | Regenerate with `--state` so the controller mixes in a typed `StatefulController<S>` — a `void` state type cannot fire the callback |
| Route references a missing `DetailView` | View generated with different methods than route | Regenerate view and route together; the route builder probes disk |
| Screen body is an empty `Container()` | No mock data file present | Run `zfa mock data Product`, then regenerate the view so it picks up the mock (the generator probes disk at generation time), or write your own `view` body |
| View still shows `Container()` after adding mock data | The view generator only checks for the mock file when it runs; an already-generated body is left alone | Regenerate with `--force` (without it the generator **skips** the existing view and leaves `Container()` in place): `zfa make Product --with=view --force`, keeping the original `--state`/`--methods` options; reconcile your edits afterwards, or edit the `view` body by hand |
| VPC files missing after `zfa make` | Target is pure-Dart, not Flutter | Ensure your `pubspec.yaml` declares `flutter:` |

Sources: [view.dart](../../../../lib/src/presentation/view.dart#L147-L165), [issue_328_route_view_contract_test.dart](../../../../test/vpc/regression/issue_328_route_view_contract_test.dart#L1-L31), [issue_359_view_renders_mock_data_test.dart](../../../../test/vpc/regression/issue_359_view_renders_mock_data_test.dart#L167-L199)

## Where to Go Next

You now have a working entity screen and understand the `CleanView` → `Controller` → `ControlledWidgetBuilder` loop. To deepen your understanding, follow the catalog in this order:

- [Controller Lifecycle, Resource Management, and the `StatefulController` Mixin](8-controller-lifecycle-resource-management-and-the-statefulcontroller-mixin) — go deeper on cancellation, subscriptions, and app-lifecycle callbacks.
- [Unified Barrel Exports and Dependency Composition](7-unified-barrel-exports-and-dependency-composition) — see how `package:zuraffa_flutter/zuraffa_flutter.dart` re-exports every type you just used.
- [Repository Structure and Multi-Package Architecture (`zuraffa_flutter`, `zuraffa`, and `zuraffa_ui`)](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui) — understand where the generated code and the runtime types actually live.
- [Running the Test Suite, VPC Code Generation Integration Tests, and Troubleshooting](5-running-the-test-suite-vpc-code-generation-integration-tests-and-troubleshooting) — verify your screen against the same VPC tests referenced throughout this page.