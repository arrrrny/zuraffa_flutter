This page is the operational manual for the `zuraffa_flutter` test suite: how the tiers are organized, why the VPC (view/presenter/controller) code-generation tests need a special fixture model, the exact commands to run them under the fleet's concurrency guard, and a catalogue of the failure modes that have actually been observed in this repository — each with its root cause and applied fix.

The suite is not a single undifferentiated `flutter test` run. It is a layered structure in which **Flutter-only generator output is asserted exclusively in this package**, because the pure-Dart core deliberately skips presentation-layer generation. Understanding that split is the prerequisite for reading any test failure in this repo correctly.

Sources: [dart_test.yaml](../../../../dart_test.yaml#L1-L10), [full_entity_workflow_vpc_test.dart](../../../../test/vpc/full_entity_workflow_vpc_test.dart#L1-L13)

## Test Suite Architecture and Tiers

The suite divides along two axes: **what is being tested** (the Flutter UI layer vs. the transported VPC generator output) and **how expensive the test is** (fast unit assertions vs. multi-minute generation runs). The tag declarations in `dart_test.yaml` formalize the second axis, and the directory layout under `test/` formalizes the first.

```mermaid
graph TD
    A["flutter test (all tiers)"] --> B["test/module<br/>error capture"]
    A --> C["test/presentation<br/>layout + controller + xray"]
    A --> D["test/skin<br/>skin app"]
    A --> E["test/state<br/>widget tests"]
    A --> F["test/vpc/**  VPC generation"]

    F --> F1["top-level *_vpc_test.dart<br/>transported integration coverage"]
    F --> F2["integration/<br/>@Tags integration, slow"]
    F --> F3["plugins/<br/>per-plugin unit tests"]
    F --> F4["regression/<br/>@Tags regression, slow"]

    F1 --> G["VpcWorkspace fixture<br/>pubspec declares flutter:"]
    F2 --> G
    F3 --> G
    F4 --> G
```

The critical property of this diagram is that **nothing is excluded**. The header comment in `dart_test.yaml` states the contrast with the pure-Dart core package explicitly: there, tiers are excluded, but here `flutter test` runs every tier because the VPC output tests only exist in this package.

| Tier | Location | Tags | What it asserts |
|------|----------|------|-----------------|
| UI layer unit | `test/module`, `test/presentation`, `test/skin`, `test/state` | none | Flutter widget/controller behaviour, error capture, layout resolution |
| Transported integration | `test/vpc/*_vpc_test.dart` | none (5-min timeouts) | End-to-end `CodeGenerator` output for a Flutter target |
| Integration (tagged) | `test/vpc/integration/` | `integration`, `slow` | Full-entity and presentation-only workflows |
| Plugin unit | `test/vpc/plugins/` | none | One generator plugin in isolation (`ViewPlugin`, `PresenterPlugin`, records, xray) |
| Regression | `test/vpc/regression/` | `regression`, `slow` | A specific historical defect, keyed by issue number |

Sources: [dart_test.yaml](../../../../dart_test.yaml#L1-L10), [file_structure_test.dart](../../../../test/vpc/regression/file_structure_test.dart#L1-L7), [pattern_compliance_test.dart](../../../../test/vpc/regression/pattern_compliance_test.dart#L1-L7), [full_entity_workflow_test.dart](../../../../test/vpc/integration/full_entity_workflow_test.dart#L1-L2)

### The concurrency guard

There is a hard fleet rule that overrides any personal preference here: **cap test concurrency at 2**. An un-capped `flutter test` fan once starved the shared host's services (load 260). The rule exists because `flutter test` has no configuration-file knob — it ignores `dart_test.yaml` entirely, and its only test-config file is `flutter_test_config.dart`, which is an execution hook rather than a settings file. The flag is therefore the only lever, and it must be passed **every time**:

```sh
flutter test --concurrency=2
dart test -j 2
```

A repo whose `dart_test.yaml` carries `concurrency: 2` already defaults to it for `dart test`; pass the flag anyway when overriding, and never raise the number on a host that also runs the forklift pool.

Sources: [AGENTS.md](../../../../AGENTS.md#L153-L173)

## The VPC Fixture Workspace Model

Every VPC test follows the same three-beat lifecycle: **create a temp workspace → write a Flutter-flavoured pubspec → generate → assert on files**. The mechanism that makes this work is subtle and is the single most important concept on this page.

### Why the pubspec declares `flutter:`

The core generator decides whether to emit presentation-layer code by classifying the target project's flavour. A fixture whose `pubspec.yaml` declares a `flutter:` SDK dependency is classified as `ProjectFlavor.flutter`, which **un-skips** the controller, presenter, and view generators. Without that declaration the fixture is treated as pure-Dart and VPC generation is correctly skipped — the behaviour the core package now asserts under Constitution VII (Engine Purity).

This is why the VPC tests were *transported* out of the core package in the first place (issues #431 / #435): the core's own integration fixtures are pure-Dart, so the view/controller/presenter assertions could never run there. The core keeps the domain/data/state assertions plus the VPC *skip* assertions; this package keeps the VPC *emit* assertions.

```mermaid
sequenceDiagram
    participant T as Test
    participant U as vpc_test_utils
    participant FS as Temp workspace
    participant G as CodeGenerator

    T->>U: createWorkspace(prefix)
    U->>FS: Directory.systemTemp.createTemp
    U-->>T: VpcWorkspace(directory, outputDir=lib/src)
    T->>U: writeFlutterPubspec(workspace)
    U->>FS: pubspec.yaml with `flutter:` SDK + hosted zuraffa + local zuraffa_flutter
    T->>U: writeEntityStub(workspace, name: Product)
    U->>FS: lib/src/domain/entities/product/product.dart
    T->>G: generate() with generateVpcs: true
    G->>FS: emit presentation/pages/product/*.dart
    G-->>T: GeneratorResult(success)
    T->>FS: readAsStringSync + expect(contains/existsSync)
```

Sources: [vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L5-L36), [vpc_test_utils.dart](../../../../test/vpc/helpers/vpc_test_utils.dart#L8-L33), [full_entity_workflow_vpc_test.dart](../../../../test/vpc/full_entity_workflow_vpc_test.dart#L1-L13)

### Two parallel utility copies

There are **two** `vpc_test_utils.dart` files, and they are not accidental duplicates — they serve different call sites and must be kept in sync. The root-level copy is imported by the top-level `*_vpc_test.dart` files; the `helpers/` copy is imported by everything under `integration/`, `plugins/`, and `regression/`.

| Aspect | `test/vpc/vpc_test_utils.dart` | `test/vpc/helpers/vpc_test_utils.dart` |
|--------|-------------------------------|----------------------------------------|
| Imported by | top-level `*_vpc_test.dart` | `integration/`, `plugins/`, `regression/` |
| Root resolution | `_packageRoot(name)` walks up to a matching `pubspec.yaml` `name:` | `findProjectRoot()` walks up to `zuraffa_flutter`, returns its **parent** |
| Extra helpers | `_stackTraceSourcePath`, `_isTempPath` fallbacks | `writeFlutterPubspecAt` (lightweight, no path deps), `generateFullFeature` |
| `zuraffa` dependency | hosted `^6.0.0` | hosted `^6.0.0` |
| `zuraffa_flutter` dependency | local path (resolved package root) | local path (`<repoRoot>/zuraffa_flutter`) |

The root-resolution difference matters operationally. `_packageRoot` is the more robust of the two: it tries the CWD first (skipping temp paths, since some suites run with a contaminated CWD), then falls back to parsing the absolute `file://` source URI out of the current stack trace, and finally throws a `StateError` naming the package it could not find. The `helpers/` variant instead derives the path from the *parent* of the `zuraffa_flutter` directory, which bakes in the monorepo layout.

Sources: [vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L38-L71), [vpc_test_utils.dart](../../../../test/vpc/helpers/vpc_test_utils.dart#L35-L60), [fix.md](../../../../.specify/bugs/vpc-tests-cannot-locate-zuraffa-root/fix.md#L22-L38)

### Fixture entity stubs

Two stub shapes cover the entity space. `writeEntityStub` emits a concrete class with an `id` field plus `<Name>Patch` and `<Name>Fields` companions — the canonical v6 shape. `writeEntityStubWithoutId` emits an **abstract** class with `Type get fieldName;` getters and a matching `<Name>Fields` class, mimicking what `zfa entity create -n X --field depotId:String` produces. The second shape is what makes the issue #294 and #302 regressions reproducible: the generator must resolve the id-like field from the declared fields rather than hardcoding `id`.

Sources: [vpc_test_utils.dart](../../../../test/vpc/vpc_test_utils.dart#L154-L231), [vpc_test_utils.dart](../../../../test/vpc/helpers/vpc_test_utils.dart#L142-L178)

## Running the Tests

### Command reference

| Goal | Command |
|------|---------|
| Full suite (all tiers, concurrency-capped) | `flutter test --concurrency=2` |
| One VPC file | `flutter test test/vpc/toggle_method_vpc_test.dart --concurrency=2` |
| One plugin test | `flutter test test/vpc/plugins/presenter_plugin_test.dart --concurrency=2` |
| One regression test | `flutter test test/vpc/regression/issue_343_custom_view_route_observer_test.dart --concurrency=2` |
| Integration tier only | `flutter test --tags=integration --concurrency=2` |
| Regression tier only | `flutter test --tags=regression --concurrency=2` |
| Everything except slow | `flutter test --exclude-tags=slow --concurrency=2` |

The `--concurrency=2` flag is not optional on a shared host. The tagged tiers (`integration`, `regression`) carry `slow` alongside them, so `--exclude-tags=slow` is the cheapest way to get a quick signal — but it excludes **only** tests carrying the `slow` tag. The untagged top-level VPC files (`full_entity_workflow_vpc_test.dart`, `toggle_method_vpc_test.dart`, `presentation_only_workflow_vpc_test.dart`, …) are not tagged, so they still run and can take several minutes. To skip generation-heavy files entirely, name the files you want instead of relying on the tag.

Sources: [AGENTS.md](../../../../AGENTS.md#L153-L173), [dart_test.yaml](../../../../dart_test.yaml#L1-L10)

### What a passing run looks like

A healthy VPC test emits no output beyond the standard `flutter test` reporter. The generation itself is silent (`verbose: false` in most configs), and the assertions are file-existence plus substring checks against the generated source. The full-entity test is the canonical shape: it asserts `result.success` is true, then checks that `product_view.dart`, `product_controller.dart`, `product_presenter.dart`, and `product_state.dart` all exist under `presentation/pages/product/`.

The integration-tier variants go further and assert the *entire* clean-architecture layout — domain repository, usecase, datasources, data repository, the presentation trio, and the DI files — in a single loop over an expected-path list.

Sources: [full_entity_workflow_vpc_test.dart](../../../../test/vpc/full_entity_workflow_vpc_test.dart#L38-L105), [file_structure_test.dart](../../../../test/vpc/regression/file_structure_test.dart#L15-L39)

## VPC Code Generation Integration Tests

The VPC suite is best understood as four distinct assertion styles, each answering a different question about the generator.

**Existence assertions** ask "did the generator run at all?" The full-entity and presentation-only tests are the primary examples. The presentation-only test is particularly instructive because it asserts *both* directions: the presentation trio and state file must exist, the domain/data repository and remote datasource must **not**, and — since `generateMock` is on by default in `zfa.json` — the mock datasource, its interface, and the mock data fixture must all be present. That last group encodes two contract decisions (#417 and #770) that an explicit mock request must never be a silent no-op.

**Content assertions** ask "is the generated code correct?" The toggle-method test is the model case: it reads `todo_state.dart`, `todo_presenter.dart`, and `todo_controller.dart` and asserts the `isToggling` flag, the `Future<Result<Todo, AppFailure>> toggleTodo` signature, and the `_presenter.toggleTodo` forwarding all appear.

**Regression assertions** pin a specific historical defect by issue number. Issue #294 verifies the presenter references `StorePriceFields.depotId` and **not** `StorePriceFields.id` for an entity whose id-like field is `depotId`. Issue #302 verifies the toggle value parameter is named `toggleValue` so it cannot collide with an id parameter literally named `value`.

**Plugin-isolation assertions** construct a single plugin (`ViewPlugin`, `PresenterPlugin`, `RouteBuilder`) with a minimal config and assert on the returned `GeneratedFile` content rather than on disk. `vpc_records_test.dart` is the notable exception that drives the real `CliRunner` end-to-end to prove Dart 3.0 records are destructured correctly across the presenter/controller boundary.

Sources: [presentation_only_workflow_vpc_test.dart](../../../../test/vpc/presentation_only_workflow_vpc_test.dart#L50-L192), [toggle_method_vpc_test.dart](../../../../test/vpc/toggle_method_vpc_test.dart#L38-L91), [issue_294_entity_without_id_vpc_test.dart](../../../../test/vpc/issue_294_entity_without_id_vpc_test.dart#L43-L121), [issue_302_toggle_param_collision_vpc_test.dart](../../../../test/vpc/issue_302_toggle_param_collision_vpc_test.dart#L57-L200), [vpc_records_test.dart](../../../../test/vpc/plugins/vpc_records_test.dart#L59-L120)

### The `useZorphy` contract test

`presenter_usecase_test.dart` is worth calling out because it is a **two-sided** contract test: with `useZorphy: true` (the default) the presenter must emit `UpdateParams<String, ProductPatch>` and must **not** emit `Partial<Product>`; with `useZorphy: false` the inverse must hold (`UpdateParams<String, Partial<Product>>`, no `ProductPatch`). The linked assessment under `.specify/bugs/` was written against **`zuraffa` 6.0.1**, where the `false` branch was unimplemented; the lockfile selects **7.6.1**, whose `PresenterPlugin._buildUpdateMethod` does select `Partial<Entity>` when `useZorphy` is false. So this test now passes on both sides — and the assessment is a historical record, not a live known-failure. Treat a `useZorphy=false` failure today as a genuine regression, not as the documented upstream gap.

Sources: [presenter_usecase_test.dart](../../../../test/vpc/plugins/presenter_usecase_test.dart#L23-L97), [assessment.md](../../../../.specify/bugs/presenter-usecase-usezorphy-partial-emit/assessment.md#L36-L56)

## Troubleshooting

Every failure mode below has been observed in this repository and documented under `.specify/bugs/`. The workflow is: read the symptom, match it to the table, then follow the applied fix.

```mermaid
flowchart TD
    S["flutter test fails"] --> Q1{"Error mentions<br/>'cannot locate' root?"}
    Q1 -->|Yes| F1["Hosted zuraffa fix<br/>#431 root resolution"]
    Q1 -->|No| Q2{"'Couldn't resolve<br/>package:test'?"}
    Q2 -->|Yes| F2["Swap import to<br/>flutter_test"]
    Q2 -->|No| Q3{"Assertion isFalse fails<br/>on presenter/view?"}
    Q3 -->|Yes| F3["Stale pure-Dart assertion<br/>flip to isTrue"]
    Q3 -->|No| Q4{"'bin/zfa.dart missing'<br/>or exitCode != 0?"}
    Q4 -->|Yes| F4["CLI sub-test absent<br/>markTestSkipped guard"]
    Q4 -->|No| Q5{"Export resolution error<br/>in zuraffa.dart?"}
    Q5 -->|Yes| F5["Pub cache repair<br/>re-fetch zuraffa"]
    Q5 -->|No| F6["File a new bug under<br/>.specify/bugs/"]
```

### Failure catalogue

| Symptom | Root cause | Applied fix |
|---------|-----------|-------------|
| `Bad state: cannot locate the zuraffa package root` on all 9 VPC files | Fixtures wired `zuraffa` as a **path** dep, which only resolves in the monorepo | `zuraffa` → hosted `^6.0.0` in both utility copies; `zuraffa_flutter` stays a local path |
| `Couldn't resolve the package 'test'` | One test imported `package:test/test.dart`; only `flutter_test` is declared | Import swapped to `package:flutter_test/flutter_test.dart` |
| `Expected: false / Actual: <true>` on presenter/controller/view existence | Stale pure-Dart skip assertions left behind when fixtures switched to `flutter:` | Assertions flipped to `isTrue`; misleading comments corrected |
| `exitCode != 0 (bin/zfa.dart missing)` | Transported CLI sub-test assumes the monorepo's `zfa` executable | `markTestSkipped` guard when `bin/zfa.dart` is absent |
| `Error when reading '.../future_extensions.dart'` | Corrupt/partial pub-cache download of `zuraffa` | `dart pub cache repair` or delete the cached dir and re-run `flutter pub get` |
| `useZorphy=false should emit Partial<Entity>` fails | Genuine regression — `zuraffa` 7.6.1 implements the `false` branch, so this no longer tracks the old 6.0.1 gap | Investigate as a real failure: check the resolved `zuraffa` version in `pubspec.lock` (must be ≥ 7.x) and the `useZorphy` flag the test passes; the assessment under `.specify/bugs/` is historical |

Sources: [assessment.md](../../../../.specify/bugs/vpc-tests-cannot-locate-zuraffa-root/assessment.md#L11-L54), [fix.md](../../../../.specify/bugs/vpc-tests-cannot-locate-zuraffa-root/fix.md#L9-L49), [assessment.md](../../../../.specify/bugs/presenter-usecase-test-unresolved-package-test/assessment.md#L11-L61), [assessment.md](../../../../.specify/bugs/vpc-orchestrator-stale-pure-dart-assertion/assessment.md#L11-L50), [assessment.md](../../../../.specify/bugs/vpc-presentation-only-stale-pure-dart-assertion/assessment.md#L11-L50)

### The root-resolution failure in detail

This is the highest-value entry in the catalogue because it affects nine files at once and the error message points at the wrong layer. The stack trace names `vpc_test_utils.dart` as the throw site, but the actual defect is a **layout assumption**: the helper was written for the monorepo, where `zuraffa` and `zuraffa_flutter` are sibling packages. In a standalone checkout that consumes `zuraffa` from pub, there is no local `zuraffa` path to find, so `_packageRoot('zuraffa')` throws.

The fix removes the lookup entirely rather than making it smarter. The assessment originally proposed resolving the package root from `.dart_tool/package_config.json`; that approach was dropped in favour of declaring `zuraffa` as a hosted dependency everywhere — the same way the app's own `pubspec.yaml` does. The diff is small but the consequence is architectural: **no filesystem root lookup is needed for `zuraffa` at all**, and `zuraffa_flutter` remains a local path so local changes to this package are still exercised.

One consequence is worth stating explicitly: the legacy helper (`test/vpc/helpers/vpc_test_utils.dart`) locates the package by walking up for a `pubspec.yaml` whose `name:` is `zuraffa_flutter`, then treats its **parent** directory as the monorepo root and wires the fixture's dependency to `<parent>/zuraffa_flutter`. That means the checkout directory must be named `zuraffa_flutter` and must sit beside a `zuraffa` sibling, or the fixture's path dependency points at a directory that does not exist. In a standalone checkout with a different directory name, either rename/clone the directory to `zuraffa_flutter` or point the fixture at the discovered package directory.

| Before | After |
|--------|-------|
| `zuraffa: path: <package-root>` | `zuraffa: ^6.0.0` (hosted) |
| `_packageRoot('zuraffa')` called during setup | lookup dropped |
| Fails in standalone checkout | Passes in monorepo **and** standalone |

Sources: [assessment.md](../../../../.specify/bugs/vpc-tests-cannot-locate-zuraffa-root/assessment.md#L22-L66), [fix.md](../../../../.specify/bugs/vpc-tests-cannot-locate-zuraffa-root/fix.md#L9-L59)

### The stale pure-Dart assertion pair

Two integration tests failed with `Expected: false / Actual: <true>` for the same reason: when the VPC fixtures were switched from a pure-Dart pubspec to a `flutter:` pubspec (PR #5 / issue #435), `orchestrator_no_usecase_test.dart` and `presentation_only_workflow_test.dart` were not updated. Their comments still described the old Engine-Purity skip expectation while their fixtures now declared `flutter:`.

The remediation is a straight inversion — flip the presenter/controller/view existence assertions to `isTrue` and correct the comments — while **keeping** the usecase-skip and no-domain-leak checks. The rejected alternative (switching back to a pure-Dart pubspec helper) was rejected precisely because these tests verify *generation*, which requires a Flutter target; the pure-Dart skip coverage already lives in the core package.

Sources: [assessment.md](../../../../.specify/bugs/vpc-orchestrator-stale-pure-dart-assertion/assessment.md#L20-L50), [assessment.md](../../../../.specify/bugs/vpc-presentation-only-stale-pure-dart-assertion/assessment.md#L20-L50), [orchestrator_no_usecase_vpc_test.dart](../../../../test/vpc/orchestrator_no_usecase_vpc_test.dart#L1-L16)

### The missing-CLI guard

The issue #343 regression test has three sub-tests. The first invokes `dart bin/zfa.dart view custom Splash` via `Process.run`; the other two exercise `CustomViewCapability` and the entity-backed `CleanView` `routeObserver` contract directly. In this standalone package there is no `bin/zfa.dart` — the `zfa` executable lives in the core `arrrrny/zuraffa` monorepo root — so `_resolveZfaRoot` never finds it and falls back to the CWD, pointing `_dartZfaArgs` at a non-existent binary.

The fix guards the CLI sub-test with `markTestSkipped` when the binary is absent. The regression itself remains fully covered: custom views must emit `const <Name>View({super.key})` only, and the entity-backed `CleanView` template must **keep** `super.routeObserver`. The test compiles both against a minimal stub of `package:flutter/material.dart` whose `StatelessWidget`/`StatefulWidget` declare only a `key` parameter, so a regressed `super.routeObserver` surfaces as exactly `super_formal_parameter_without_associated_named`.

Sources: [assessment.md](../../../../.specify/bugs/vpc-issue343-zfa-cli-missing/assessment.md#L20-L50), [fix.md](../../../../.specify/bugs/vpc-issue343-zfa-cli-missing/fix.md#L8-L33), [issue_343_custom_view_route_observer_test.dart](../../../../test/vpc/regression/issue_343_custom_view_route_observer_test.dart#L40-L95)

### The corrupt-cache failure

A different class of failure entirely: `flutter test` fails to *compile* any test importing `package:zuraffa/zuraffa.dart` because the installed `zuraffa-6.0.0` in the pub cache is missing `lib/src/extensions/` altogether, while `zuraffa.dart:333` still exports `src/extensions/future_extensions.dart`. This is not a defect in this repository's source. The remediation is `dart pub cache repair`, or deleting the cached `zuraffa-6.0.0` directory and re-running `flutter pub get`. If the published artifact is genuinely broken, pin `zuraffa` to a known-good version or add a `dependency_overrides` entry until upstream ships a fix.

Sources: [assessment.md](../../../../.specify/bugs/zuraffa-export-missing-future-extensions/assessment.md#L11-L66)

### Escalation protocol

When a test fails and the cause is not in this table, the repository's misfire rule applies without exception: **stop on the first misfire**, report it to the owning GitHub repository with the failing command, expected vs. actual output, and root cause, continue with a documented workaround so the task can proceed, and add a code comment explaining the workaround and linking the issue. A defect in a shared package is fixed **in the package**, once — never patched around in each consumer. When a fix spans repos, declare the dependency with a `Depends on: owner/repo#123` line so the consumer's task is born `locked` until the package's PR merges.

Sources: [AGENTS.md](../../../../AGENTS.md#L19-L37), [AGENTS.md](../../../../AGENTS.md#L117-L133)

## Where to Go Next

Having established how the suite runs and how to read its failures, the natural progression is to understand the surrounding development workflow and the architecture the tests protect:

- [Repository Structure and Multi-Package Architecture (`zuraffa_flutter`, `zuraffa`, and `zuraffa_ui`)](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui) — the monorepo layout that the fixture root-resolution logic navigates.
- [Agent-Driven Development, Spec-Kit Workflows, and Coordinated Release Management](6-agent-driven-development-spec-kit-workflows-and-coordinated-release-management) — how the `.specify/bugs/` workflow and the forklift PR pool fit into the release cycle.
- [Quick Start: Installation, Setup, and the Canonical v6 Code Generation Workflow](2-quick-start-installation-setup-and-the-canonical-v6-code-generation-workflow) — the `zfa make` workflow the VPC tests simulate.
- [Controller Lifecycle, Resource Management, and the `StatefulController` Mixin](8-controller-lifecycle-resource-management-and-the-statefulcontroller-mixin) — the runtime behaviour that the generated controllers are asserted against.