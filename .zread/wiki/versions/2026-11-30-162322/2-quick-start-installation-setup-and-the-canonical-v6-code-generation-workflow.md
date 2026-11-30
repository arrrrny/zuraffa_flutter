This page takes you from an empty Flutter app to a running, code-generated Zuraffa feature in a single sitting. It covers the three things every beginner needs on day one: **installing** the `zuraffa_flutter` package, **setting up** the engine and the `zfa` code-generation CLI, and running the **canonical v6 workflow** (`zfa entity create` → `zfa make` → `zfa build`) that produces both your core architecture and the Flutter UI layer this package wraps. By the end you will have a mental model of what each command owns and a verified checklist to confirm your environment is healthy.

Sources: [README.md](../../../../README.md#L56-L127), [pubspec.yaml](../../../../pubspec.yaml#L1-L33)

## What You Are Installing (and Why One Package Is Enough)

`zuraffa_flutter` is the **Flutter UI layer** of the Zuraffa Clean Architecture framework — it ships views, controllers, presenters, application shells, the XRay debugging overlay, and state widgets. Its defining trait is that it **re-exports the entire pure-Dart core** (`zuraffa`), so a single dependency and a single import give you the whole framework: core types *and* Flutter UI together. You never list `zuraffa` as a runtime dependency yourself; the barrel file does the re-export for you.

```dart
// One import — core types + Flutter UI.
import 'package:zuraffa_flutter/zuraffa_flutter.dart';
```

The re-export is explicit and intentional: the barrel comments note that the core no longer ships its own widget copies, so `zuraffa_flutter`'s Flutter implementations are the single canonical set and the re-export needs no `hide` clauses. This is why the install step stays a one-liner.

Sources: [lib/zuraffa_flutter.dart](../../../../lib/zuraffa_flutter.dart#L1-L15), [README.md](../../../../README.md#L46-L69)

## Prerequisites

Before installing anything, confirm your toolchain meets the package's declared environment constraints. The package targets a recent Dart/Flutter pairing, and the code-generation CLI is a Dart tool activated globally.

| Requirement | Minimum | Where it is declared |
| --- | --- | --- |
| Dart SDK | `^3.11.0` | `environment.sdk` |
| Flutter | `>=3.41.0` | `environment.flutter` |
| `zfa` CLI | activated globally from `zuraffa` | install step below |

If `flutter --version` reports a Flutter older than 3.41, upgrade before continuing — the presentation layer relies on modern Flutter APIs. The `zfa` CLI is **not** bundled in `zuraffa_flutter`; it lives in the core `zuraffa` package and must be activated separately.

Sources: [pubspec.yaml](../../../../pubspec.yaml#L14-L33), [README.md](../../../../README.md#L71-L75)

## Step 1 — Install the Package

Add `zuraffa_flutter` to your Flutter app's `pubspec.yaml` under `dependencies`, then run `flutter pub get`. That single entry pulls in `zuraffa`, `zuraffa_ui`, `provider`, `go_router`, `responsive_builder`, and the rest of the runtime graph transitively.

```yaml
dependencies:
  zuraffa_flutter: ^7.6.1
```

The current published line is **7.6.1** (the version in this repo's `pubspec.yaml` and the top of the changelog). The README's install snippet still shows `^7.5.1` as a floor, but pinning to `^7.6.1` matches the lockstep release the package ships under.

Sources: [pubspec.yaml](../../../../pubspec.yaml#L1-L33), [CHANGELOG.md](../../../../CHANGELOG.md#L1-L3), [README.md](../../../../README.md#L56-L69)

## Step 2 — Activate the `zfa` CLI and Add Codegen Dev Dependencies

The `zfa` command-line tool is the code-generation surface, and it ships in the **core** `zuraffa` package. Activate it globally so `zfa` lands on your `PATH`:

```bash
dart pub global activate zuraffa
```

Then add the core code-generation dev dependencies to your app. These are `dev_dependencies` because they run at build time, not at runtime:

```yaml
dev_dependencies:
  zuraffa: ^7.6.1
  zorphy_annotation: ^1.7.0
  build_runner: ^2.4.0
```

`zorphy_annotation` provides the entity annotations, and `build_runner` is what `zfa build` drives under the hood. Note the apparent duplication — `zuraffa` appears as a runtime dependency transitively (via `zuraffa_flutter`) and again here as a direct dev dependency. That is deliberate: declaring it directly guarantees the CLI and its annotations resolve at the version you expect rather than depending on a transitive edge.

Sources: [README.md](../../../../README.md#L71-L84), [pubspec.yaml](../../../../pubspec.yaml#L24-L33)

## Step 3 — Understand the Fixed Project Layout

Zuraffa v6 assumes a **fixed architecture root**. The generator writes into these directories, and your entity files must live at a specific path for `zfa make` to find them. There is no configuration to change this — it is the contract.

```text
lib/src/
├── data/
├── di/
├── domain/
│   ├── entities/
│   ├── repositories/
│   └── usecases/
└── presentation/
```

Entity files must live at `lib/src/domain/entities/{entity_snake}/{entity_snake}.dart` — for example `lib/src/domain/entities/product/product.dart`. The `{entity_snake}` directory and file name are both the snake_case form of the entity name, and the generator relies on that convention to locate and wire the entity.

Sources: [README.md](../../../../README.md#L146-L171)

## Step 4 — The Canonical v6 Code Generation Workflow

Zuraffa v6 standardizes generation around **one canonical three-command flow**. `zfa make` is the primary generation surface; `zfa feature` still exists but only as a thin wrapper over the normalized feature preset. The flow is always the same three steps in the same order.

```mermaid
flowchart TD
    A["zfa entity create -n Product --field ..."] --> B["Entity file written to<br/>lib/src/domain/entities/product/product.dart"]
    B --> C["zfa make Product --preset=crud --methods=... --with=vpc --state --di --test"]
    C --> D["Normalized plan expands to<br/>domain + data + presentation + test layers"]
    D --> E["zfa build"]
    E --> F["build_runner finalizes<br/>annotations & generated outputs"]
    F --> G["Flutter UI layer ready<br/>(view / controller / presenter / state)"]
```

### 4a. Create an entity

Entities are always generated under `lib/src/domain/entities` in v6. Pass the name with `-n` and each field with `--field name:Type` (append `?` for nullable fields):

```bash
zfa entity create -n Product \
  --field id:String \
  --field name:String \
  --field price:double \
  --field 'description:String?'
```

Quote any field whose type ends in `?`. An unquoted `description:String?` is a filename pattern to zsh (noglob off): a fresh project has no matching file, so the shell aborts the command before `zfa` even starts.

### 4b. Generate the architecture with `make`

`zfa make` is the default way to build the architecture around that entity. The flags below request a CRUD preset, a concrete method set, the VPC (view/presenter/controller) layer, state management, DI wiring, and tests:

```bash
zfa make Product \
  --preset=crud \
  --methods=get,getList,create,update,delete \
  --with=vpc \
  --state \
  --di \
  --test
```

This expands to a **normalized plan** that generates the domain, data, presentation, and test layers for `Product`. The presentation layer it emits is exactly what `zuraffa_flutter` provides the base types for (`CleanView`, `Controller`, `Presenter`).

### 4c. Run the build step

```bash
zfa build
```

Always use `zfa build` rather than calling `build_runner` directly — the wrapper is the documented contract in both docs and agent workflows, and it finalizes the annotations and generated outputs from the previous two steps.

Sources: [README.md](../../../../README.md#L88-L143)

## Step 5 — Bootstrap the App at Runtime

Generation produces the layers; you still wire them into a running Flutter app. The setup is a short, explicit boot: create a `ZuraffaEngine`, register the `ZuraffaFlutterPlugin` (which wires UI services like theme and navigation into the engine's DI container), register your feature plugins, `bootstrap()`, and hand the engine to `ZuraffaAppRunner`.

```dart
final engine = ZuraffaEngine()
  ..register(ZuraffaFlutterPlugin())
  ..register(MyFeaturePlugin());
await engine.bootstrap();

runApp(ZuraffaAppRunner(engine: engine));
```

`ZuraffaFlutterPlugin` is **optional** — pure-Dart apps (CLIs, servers, MCP agents) simply omit it — but any Flutter app that wants theme management, navigation keys, and the XRay bridge should register it. `ZuraffaAppRunner` is a minimal host shell that resolves the initial route from the engine's `masterRouteMap`.

For production boots, arm the global error handlers **before** `runApp` so build errors and uncaught async errors reach a sink instead of vanishing in release builds. `install()` is idempotent, so re-entering `main` does not stack handlers:

```dart
void main() {
  ZuraffaFlutterErrorCapture.install();
  runApp(ZuraffaAppRunner(engine: engine));
}
```

Sources: [lib/src/zuraffa_flutter_plugin.dart](../../../../lib/src/zuraffa_flutter_plugin.dart#L11-L54), [lib/src/module/app_runner.dart](../../../../lib/src/module/app_runner.dart#L27-L59)

## Step 6 — Project Defaults vs. Project Memory

v6 separates **what a project prefers** from **what has happened in it**. Keep this mental model close; it explains why two different `.zfa` artifacts exist side by side.

| Artifact | Role | Mental model |
| --- | --- | --- |
| `.zfa.json` | Active project configuration: plugin defaults, entity-first rules | *what this project prefers by default* |
| `.zfa/` | Canonical project-memory tree: plans, runs, decisions, blueprints, manifests, `context.json` | *what has been planned, generated, and decided over time* |

```text
.zfa/
├── plans/
├── runs/
├── blueprints/
├── decisions/
├── manifests/
└── context.json
```

During the v6 migration some internal surfaces may still reference older storage paths; treat the layout above as the public contract going forward.

Sources: [README.md](../../../../README.md#L175-L201)

## Command Reference

These commands are provided by the core `zuraffa` CLI. Keep this table as your day-one cheat sheet.

| Command | Role in v6 |
| --- | --- |
| `zfa entity create` | Define or update Zorphy entities |
| `zfa make` | Canonical architecture generator |
| `zfa build` | Run the codegen/build step |
| `zfa feature scaffold` | Wrapper over the normalized feature preset |
| `zfa config` | Manage `.zfa.json` project defaults |
| `zfa manifest` | Inspect available plugins and capabilities |
| `zfa doctor` | Inspect local tooling and project health |

**`make` first, `feature` second.** When both appear, prefer `zfa make` for explicit control and reach for `zfa feature scaffold` only when you intentionally want the preset wrapper. The two are equivalent — `zfa make Product --preset=feature --plan` and `zfa feature scaffold Product --plan` produce the same plan.

Sources: [README.md](../../../../README.md#L130-L143), [README.md](../../../../README.md#L205-L220)

## Verify Your Setup

Run `zfa doctor` to inspect local tooling and project health — it is the fastest way to confirm the CLI is on your `PATH` and the project layout is recognized before you generate anything. If you are validating the library itself rather than an app, the test suite is the source of truth: `flutter test --concurrency=2` runs every tier, including the transported VPC (view/presenter/controller) generation tests that only exist in this package.

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `zfa: command not found` | CLI not activated | `dart pub global activate zuraffa` |
| VPC files (view/controller/presenter) not generated | Fixture/project not detected as Flutter | Ensure `flutter:` SDK dependency is in the app `pubspec.yaml` |
| Entity not found by `zfa make` | Wrong entity path | Place file at `lib/src/domain/entities/{snake}/{snake}.dart` |
| Uncaught errors invisible in release | Error capture not armed | Call `ZuraffaFlutterErrorCapture.install()` before `runApp` |
| `zuraffa` resolves to an unexpected version | Declared constraint drifted from lockfile | Pin `^7.6.1` and re-run `flutter pub get` |

The Flutter-flavor detection detail is not incidental: the VPC generators run only when the target project's `pubspec.yaml` declares a `flutter:` SDK dependency, which is precisely how the test fixtures flip generation on.

Sources: [README.md](../../../../README.md#L130-L143), [test/vpc/vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L128-L152), [dart_test.yaml](../../../../dart_test.yaml#L1-L10), [lib/src/module/app_runner.dart](../../../../lib/src/module/app_runner.dart#L33-L44)

## Where to Go Next

You now have a running, code-generated feature. Follow the catalog in order to deepen each layer:

- [Overview: The Flutter UI Layer of the Zuraffa Clean Architecture Framework](1-overview-the-flutter-ui-layer-of-the-zuraffa-clean-architecture-framework) — the conceptual map if you skipped it.
- [Building Your First Entity Screen: From `zfa make` to `CleanView` and `Controller`](3-building-your-first-entity-screen-from-zfa-make-to-cleanview-and-controller) — turn the generated `Product` layers into an actual screen.
- [Repository Structure and Multi-Package Architecture (`zuraffa_flutter`, `zuraffa`, and `zuraffa_ui`)](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui) — understand how the three packages fit together.
- [Running the Test Suite, VPC Code Generation Integration Tests, and Troubleshooting](5-running-the-test-suite-vpc-code-generation-integration-tests-and-troubleshooting) — go deeper on verification.
- [Unified Barrel Exports and Dependency Composition](7-unified-barrel-exports-and-dependency-composition) — see exactly how the single import composes the framework.
- [Controller Lifecycle, Resource Management, and the `StatefulController` Mixin](8-controller-lifecycle-resource-management-and-the-statefulcontroller-mixin) — master the state layer your generated controller uses.