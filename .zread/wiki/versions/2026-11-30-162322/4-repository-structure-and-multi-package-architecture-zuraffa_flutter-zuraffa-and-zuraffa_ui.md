This page is the **map** of the repository: it explains how `zuraffa_flutter` fits inside a three-package family, why the code is split the way it is, and where every concern lives on disk. By the end you will understand the composition model well enough to predict which package owns a given behavior before you open a single file — the essential prerequisite for both contributing code and reading the rest of this wiki. It is the "Project & Development Environment" entry in the catalog, sitting between the code-generation walkthrough and the test-suite guide.

Sources: [pubspec.yaml](../../../../pubspec.yaml#L1-L33), [README.md](../../../../README.md#L14-L33)

## The Three-Package Family

`zuraffa_flutter` is not a monolith — it is the **Flutter UI layer** of a small constellation of packages that all ship under the Zuraffa name. The root `pubspec.yaml` declares two sibling packages as direct dependencies at the *same* version as this package: `zuraffa` (the pure-Dart core) and `zuraffa_ui` (the identified-widget / design-system layer), alongside `material_ui`, `go_router`, `provider`, and `responsive_builder`. The resolved lockfile confirms all three Zuraffa packages pin to `7.6.1` together, which is the mechanical signature of the family's lockstep release model.

Sources: [pubspec.yaml](../../../../pubspec.yaml#L18-L33), [pubspec.lock](../../../../pubspec.lock#L869-L884)

The following diagram shows the dependency direction. Read it as "**arrows point from the consumer to the thing it depends on**": `zuraffa_flutter` sits at the top and pulls in both the core and the UI kit, while the pure-Dart core sits at the bottom and knows nothing about Flutter. This one-directional flow is the single most important structural fact in the repo — it is what lets the core run unchanged in CLIs, servers, and MCP agents.

```mermaid
graph TD
    ZF["zuraffa_flutter<br/>(this repo · Flutter UI layer)"]
    Z["zuraffa<br/>(pure-Dart core · entities, usecases, engine, zfa CLI)"]
    ZU["zuraffa_ui<br/>(identified widgets · app shell · theme)"]
    MU["material_ui<br/>(design system)"]
    GR["go_router · provider · responsive_builder"]

    ZF --> Z
    ZF --> ZU
    ZF --> MU
    ZF --> GR
    ZU --> Z
```

The division of responsibility is best understood as a table. Each row answers "if I need X, which package do I open?" — and the answer is almost always determined by whether X touches a Flutter-only API.

| Package | Role | Depends on Flutter? | Owns |
| --- | --- | --- | --- |
| `zuraffa` | Pure-Dart core | No | Entities, usecases, repositories, `ZuraffaEngine`, DI container, the `zfa` codegen CLI, `Result<T, AppFailure>` |
| `zuraffa_ui` | Identified-widget / design layer | Yes (but not the app shell contract) | `ZuraffaApp`, `ZfaTheme`, skin contract kit, reusable identified widgets |
| `zuraffa_flutter` | Flutter UI layer (this repo) | Yes | `Controller`, `Presenter`, `CleanView`, shells, XRay, state widgets, error capture, the plugin |
| `material_ui` | Third-party design system | Yes | `ThemeData`, `MaterialApp`, base widget primitives |

Sources: [pubspec.yaml](../../../../pubspec.yaml#L18-L33), [lib/zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L15), [lib/src/skin/skin_app.dart](../../../../lib/src/skin/skin_app.dart#L1-L5)

## Repository Layout

The repository is a **single Flutter package** (not a multi-package monorepo in the melos sense) whose `lib/src` tree is organized by *architectural layer* rather than by feature. The visual below is the ground truth for where code lives; the `zfa` code generator writes into a *consumer app's* `lib/src/domain|data|presentation` layout, but this package's own `lib/src` holds the **framework types** that generated code imports.

```text
.
├── lib/
│   ├── zuraffa_flutter.dart          # the single barrel entrypoint (composition root)
│   └── src/
│       ├── zuraffa_flutter_plugin.dart   # ZuraffaFlutterPlugin (engine wiring)
│       ├── controller_access.dart        # ZuraffaControllerAccess.getController
│       ├── module/                       # engine → Flutter adapters
│       │   ├── app_runner.dart           #   ZuraffaAppRunner host shell
│       │   ├── flutter_error_capture.dart#   uncaught-error funnel
│       │   └── route_builder.dart        #   route builder typedef
│       ├── presentation/                 # Controller, Presenter, View, Shells, XRay
│       │   ├── controller.dart           #   Controller + StatefulController mixin
│       │   ├── presenter.dart            #   Presenter
│       │   ├── view.dart                 #   CleanView / CleanViewState
│       │   ├── responsive_view.dart      #   ResponsiveViewState
│       │   ├── adaptive_view.dart        #   AdaptiveViewState
│       │   ├── controlled_widget.dart    #   ControlledWidgetBuilder
│       │   ├── platform/                 #   device/platform classification + layout resolver
│       │   ├── shells/                   #   mobile/tablet/desktop/macos app shells
│       │   └── xray/                      #   XRay debugging overlay (parser, bridge, deck…)
│       ├── skin/skin_app.dart            # SkinRouteContractObserver (navigator audit)
│       └── state/widgets/                # ControlledWidget, SignalBuilder, FragmentBuilder
├── test/                                 # unit + widget + VPC integration suites
│   └── vpc/                              # cross-package codegen integration tests
├── .specify/                             # Spec-Kit + extensions + cross-package bug ledger
├── AGENTS.md · CHANGELOG.md · PUBLISH.md · README.md
└── pubspec.yaml · pubspec.lock · dart_test.yaml
```

Sources: [lib/zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L99), [lib/src/zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L1-L54), [get_dir_structure: lib/src](../../../../lib/src)

The `presentation/` subtree is the heart of the package and the reason it exists. `controller.dart` defines the `Controller` base plus the `StatefulController<S>` mixin that generated screens mix in; `view.dart` defines `CleanView` / `CleanViewState`, the base every generated screen extends. Both import `package:zuraffa/zuraffa.dart` for core types and `material_ui` for Flutter primitives — a concrete illustration of the "Flutter layer wraps the pure core" rule in action.

Sources: [lib/src/presentation/controller.dart](../../../../lib/src/presentation/controller.dart#L1-L55), [lib/src/presentation/view.dart](../../../../lib/src/presentation/view.dart#L1-L45)

The `module/` directory is the **adapter seam** between the platform-agnostic engine and Flutter. `ZuraffaFlutterPlugin` registers theme and navigator-key instances into the engine's DI container; `ZuraffaAppRunner` resolves a widget from the engine's `masterRouteMap`; and `ZuraffaFlutterErrorCapture` arms `FlutterError.onError` and `PlatformDispatcher.onError`. These are deliberately thin — they own no business rules, only the translation from core contracts to Flutter surfaces.

Sources: [lib/src/zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L23-L53), [lib/src/module/app_runner.dart](../../../../lib/src/module/app_runner.dart#L45-L86), [lib/src/module/flutter_error_capture.dart](../../../../lib/src/module/flutter_error_capture.dart#L14-L70)

## The Barrel as Composition Root

`lib/zuraffa_flutter.dart` is the **single import** that makes the multi-package family feel like one package. It re-exports the *entire* pure-Dart core with `export 'package:zuraffa/zuraffa.dart';` (no `hide` clauses — issue #1179 removed the core's duplicate widget copies so the Flutter set is canonical), then layers every Flutter type on top, and finally re-exports `go_router` so apps never need a second import for routing. The doc comment states the contract plainly: *"Flutter apps should depend on this package instead of `zuraffa` directly."*

Sources: [lib/zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L15), [lib/zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L80-L98)

Because the barrel is where the three packages are stitched together, it is the natural place to reason about dependency composition — but the full mechanics of what is re-exported, what is shadowed, and how to add a new export are the subject of a dedicated page: [Unified Barrel Exports and Dependency Composition](7-unified-barrel-exports-and-dependency-composition).

Sources: [lib/zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L17-L39)

## Layer Split: What Lives Where, and Why (Engine Purity)

The package boundary is not cosmetic — it is enforced by a **purity rule** the codebase calls *Constitution VII: Engine Purity*. The rule: Flutter-only output belongs in Flutter target packages, never in the pure-Dart core. The VPC test harness states the consequence directly — the core's `detectProjectFlavor` *skips* the controller/presenter/view generators unless the fixture declares a `flutter:` SDK dependency, precisely so Flutter-only generation cannot leak into a pure-Dart target.

Sources: [test/vpc/vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L5-L30), [test/vpc/vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L128-L152)

This is why seemingly small APIs live where they do. `ZuraffaControllerAccess.getController` was *moved out* of the core facade during the package split because it needs `BuildContext` and `Provider`; `ZuraffaFlutterErrorCapture` exists here because `FlutterError.onError` and `PlatformDispatcher.onError` are `dart:ui` APIs the core cannot touch; and `SkinRouteContractObserver` is a `NavigatorObserver` bridging the core's pure `RouteContractTable` semantics to the live navigator. The table below is the decision rubric.

| If the code needs… | It must live in… | Because… |
| --- | --- | --- |
| `BuildContext`, `Provider`, `NavigatorObserver` | `zuraffa_flutter` | Flutter-only APIs; core cannot import them |
| `FlutterError.onError`, `PlatformDispatcher.onError` | `zuraffa_flutter` | `dart:ui` framework surfaces |
| Entities, usecases, `ZuraffaEngine`, DI | `zuraffa` (core) | Must run in CLIs/servers/MCP with no Flutter |
| `ZuraffaApp`, `ZfaTheme`, skin contract kit | `zuraffa_ui` | Reusable identified widgets / design layer |

Sources: [lib/src/controller_access.dart](../../../../lib/src/controller_access.dart#L6-L40), [lib/src/module/flutter_error_capture.dart](../../../../lib/src/module/flutter_error_capture.dart#L14-L24), [lib/src/skin/skin_app.dart](../../../../lib/src/skin/skin_app.dart#L6-L29)

## Lockstep Versioning and the Coordinated Release Model

All three packages ship at **one version at one time** — a "mono-version fleet." The changelog makes the pattern explicit: nearly every entry is a "Mono-version fleet alignment to 7.x.y" that bumps the whole family together, and the README's headline promise is that `zuraffa_flutter` is *"published at the same version as `zuraffa`, so the UI layer always matches the core it wraps."* The `pubspec.lock` records **this repository's** resolution: it is what this checkout's CI and builds use, so a declared `^7.6.1` next to a resolved `7.6.1` describes what *this repo* builds against. It is **not** a guarantee for consumers — a consuming app resolves dependencies with its own lockfile and constraints, and the `^7.6.1` ranges permit later compatible releases (for example `7.7.x`), so a consumer may legitimately land on a newer trio.

Sources: [CHANGELOG.md](../../../../CHANGELOG.md#L1-L40), [README.md](../../../../README.md#L46-L52), [pubspec.lock](../../../../pubspec.lock#L869-L887)

The release discipline has a hard corollary documented in `AGENTS.md`: **"Fix it once, at the package level."** A defect in a shared package is fixed *in the package that owns the behavior*, and when a change spans repos the consumer declares `Depends on: owner/repo#123` so its task is born `locked` until the package PR merges. This is the human-facing side of the same one-directional dependency graph the Mermaid diagram above draws.

Sources: [AGENTS.md](../../../../AGENTS.md#L117-L133), [AGENTS.md](../../../../AGENTS.md#L83-L115)

## Cross-Package Coordination: The `.specify` Ledger

Because the family spans multiple repositories, cross-package breakage is tracked explicitly rather than discovered at runtime. The `.specify/bugs/` directory is a ledger of such coordination failures — each entry is a folder with `assessment.md`, `fix.md`, `issue.md`, and `test.md`. The names read like a map of the package seams: `vpc-tests-cannot-locate-zuraffa-root` (test harness resolving the sibling package), `zuraffa-export-missing-future-extensions` (a re-export gap in the core barrel), and `vpc-orchestrator-stale-pure-dart-assertion` (a Flutter-flavor assertion left in a pure-Dart test).

Sources: [.specify/bugs](../../../../.specify/bugs), [test/vpc/vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L38-L71)

The `.specify/` root is also the **Spec-Kit control plane**: `extensions.yml` registers the `bug`, `chore`, `gh-triage`, `git`, `gym`, `spec-stats`, and `tdd` extensions and wires git-commit / TDD / GYM-gate hooks around every workflow phase, while `integration.json` records the active `kimi` integration. This is the machinery behind agent-driven development and is covered in depth on its own page: [Agent-Driven Development, Spec-Kit Workflows, and Coordinated Release Management](6-agent-driven-development-spec-kit-workflows-and-coordinated-release-management).

Sources: [.specify/extensions.yml](../../../../.specify/extensions.yml#L1-L85), [.specify/integration.json](../../../../.specify/integration.json#L1-L15)

## The VPC Test Seam

The `test/vpc/` tree is where the multi-package contract is *verified* rather than assumed. Its `vpc_test_utils.dart` builds a temporary Flutter fixture workspace whose `pubspec.yaml` declares `flutter:` — the exact switch that flips `detectProjectFlavor` to `ProjectFlavor.flutter` and un-skips the controller/presenter/view generators. The harness then wires both monorepo packages in via path dependencies so the fixture mirrors a real app consuming `zuraffa` + `zuraffa_flutter` together. Running and troubleshooting this suite is the focus of the next page.

Sources: [test/vpc/vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L5-L30), [test/vpc/vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L128-L152)

## Suggested Reading Progression

Now that you hold the structural map, the natural path through the catalog is:

1. **Next →** [Running the Test Suite, VPC Code Generation Integration Tests, and Troubleshooting](5-running-the-test-suite-vpc-code-generation-integration-tests-and-troubleshooting) — learn to exercise the seams this page described.
2. **Then →** [Agent-Driven Development, Spec-Kit Workflows, and Coordinated Release Management](6-agent-driven-development-spec-kit-workflows-and-coordinated-release-management) — operate the `.specify` control plane and the lockstep release train.
3. **Deepen →** [Unified Barrel Exports and Dependency Composition](7-unified-barrel-exports-and-dependency-composition) — the full mechanics of the composition root.
4. **Then →** [Controller Lifecycle, Resource Management, and the `StatefulController` Mixin](8-controller-lifecycle-resource-management-and-the-statefulcontroller-mixin) — the most-used type the Flutter layer contributes.
5. **Foundations →** [Overview: The Flutter UI Layer of the Zuraffa Clean Architecture Framework](1-overview-the-flutter-ui-layer-of-the-zuraffa-clean-architecture-framework) and [Quick Start: Installation, Setup, and the Canonical v6 Code Generation Workflow](2-quick-start-installation-setup-and-the-canonical-v6-code-generation-workflow) if you want the top-down framing first.