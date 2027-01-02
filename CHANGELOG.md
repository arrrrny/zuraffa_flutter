## Unreleased

The E2E testing drivers ship in the `zuraffa_flutter_testing` companion
package (issues #2079 / #2521). The companion is a regular dependency of
`zuraffa_flutter` (not a dev-only path dependency), so consumers of the facade
receive it transitively and the legacy re-export keeps working:

- Legacy path: `package:zuraffa_flutter/zuraffa_flutter_testing.dart` (a thin
  re-export of the companion — existing consumers keep compiling)
- Companion path: `package:zuraffa_flutter_testing/zuraffa_flutter_testing.dart`

`lib/zuraffa_flutter_testing.dart` re-exports the companion, so the legacy
import path works throughout the deprecation window (issue #2530 removes the
barrel in a later major).

`ZfaIntentShortcuts` defaults `autofocus` to `false`; consumers that need
keyboard focus on a shortcut subtree should set `autofocus: true` or focus a
descendant explicitly (the root and example/verification consumers do so —
see test/bridges/zfa_intent_shortcuts_test.dart).

## [8.0.0-dev.72] - 2026-12-30

### Change
- Release 8.0.0-dev.72: re-emit the facade with zuraffa_codegen 8.0.0-dev.72 against zuraffa_core 8.0.0-dev.72 (zorphy_annotation ^3.11.8, zuraffa_core >=8.0.0-dev.72 <9.0.0). The created E2E driver imports only `zorphy_annotation` (the core umbrella hid `Field` and the core import was an `unnecessary_import`), the widget E2E driver ships in `lib/src/testing/`, and `flutter_test` moves to the production dependencies.

## 8.0.0-dev.70 - 2026-12-28

### Change
- Release 8.0.0-dev.70: re-emit the facade with zuraffa_codegen 8.0.0-dev.70
  against zuraffa_core 8.0.0-dev.70. The facade now compiles against
  `zuraffa_core` directly (issue #1959), carries the emitted zorphy archetype
  DTOs and their generated `*.zorphy.dart` parts (issue #1998), and bumps the
  `zuraffa_background_*` workspace family to 8.0.0-dev.70.

## 8.0.0-dev.66 - 2026-12-25

### Change
- Release 8.0.0-dev.66: bump the zuraffa_background_* workspace packages to 8.0.0-dev.66 (lockstepping zuraffa_core), and re-emit the facade with zuraffa_codegen 8.0.0-dev.66 against zuraffa_core 8.0.0-dev.66.

## 8.0.0-dev.65 - 2026-12-25

### Change
- Release 8.0.0-dev.65: re-emit the facade with zuraffa_codegen 8.0.0-dev.65 against zuraffa_core 8.0.0-dev.65. Carries ZfaFlutterXrayDriver and HydrateFacet (#110/#111, PR #112 emitters, zuraffa_codegen#1709) alongside ZfaE2eDriver / ZfaWidgetE2eDriver / ZfaVmServiceE2eDriver / waitForTaskIdle.

## 8.0.0-dev.64 - 2026-12-24

### Change
- Release 8.0.0-dev.64: carries the merged PR #112 v8 E2E drivers (ZfaE2eDriver / ZfaWidgetE2eDriver / ZfaVmServiceE2eDriver / waitForTaskIdle) and the ZfaXrayUiRegistrar seam.

## 8.0.0-dev.63 - 2026-12-23

dev.63 release: zorphy 3.11.2, zuraffa_ci 1.5.7, mutation_test 2.0.5, mutation_gate 0.18.7

## 8.0.0-dev.61 - 2026-12-23

dev.61 release: zorphy 3.11.1, zuraffa_ci 1.5.5, mutation_test 2.0.4, mutation_gate 0.18.6

## 8.0.0-dev.60 - 2026-12-22

dev.60 release: zorphy 3.11.0, zuraffa_ci 1.5.4, mutation_test 2.0.3, mutation_gate 0.18.5

## 8.0.0-dev.59 - 2026-12-22

dev.59 release: zorphy 3.11.0, zuraffa_ci 1.5.4, mutation_test 2.0.3, mutation_gate 0.18.5

## 8.0.0-dev.58 - 2026-12-21

### Changed
- Re-emit from zuraffa_core 8.0.0-dev.58 with zuraffa_codegen 8.0.0-dev.58 (21 bridges; zorphy 3.10.2 fixes flow through the kernel).

## Unreleased

### Changed

- **Re-emitted from `zuraffa_core` 8.0.0-dev.63 with `zuraffa_codegen`
  8.0.0-dev.63**: `ZuraffaAppRunner` gains the optional `xrayRegistrar`
  (`ZfaXrayUiRegistrar`) attach/detach seam, guarded by `!kReleaseMode`, and the
  new `zuraffa_flutter_testing` entrypoint exposes the widget and VM-service E2E
  drivers (#110).
- **`ZfaTabShellNavigator.branchStates` is optional** (`const <ZfaRouteState>[]`
  by default): a caller with no resolved branches builds every tab from
  `state`, so existing construction sites keep compiling. The router delegate
  still supplies one resolved state per tab.
- **The navigation engine commits only the navigation it resolved.** A guard
  redirect that completes after another navigation no longer replaces the
  newer route; a redirect target runs its own guard, bounded so a redirect
  cycle ends; a tab switch whose guard redirects outside the shell keeps the
  current tab index; and a deep link's branch states keep the committed
  `ingress`/`sourceUri`.
- **Tab branch states expand their path template** from the owning stack
  entry's parameters (falling back to that entry when a parameter is
  missing), instead of handing builders a literal `:name` segment or another
  entry's parameters.
- **Page keys are per-entry identities**, so removing a middle route no
  longer renumbers and recreates the routes above it.
- **`pubspec.lock` resolves the declared line** (`zuraffa` 8.0.0-dev.51,
  `zuraffa_core` 8.0.0-dev.52) and the facade is re-emitted against it.

## [8.0.0-dev.51] - 2026-12-19

### Change
- fleet train 8.0.0-dev.51

## [8.0.0-dev.49] - 2026-12-18

### Change
- fleet train 8.0.0-dev.49

## 8.0.0-dev.47 - 2026-12-17

8.0.0-dev.47: zorphy 3.9.6 line alignment

## 8.0.0-dev.45 - 2026-12-17

Zuraffa 8.0.0-dev.45: zorphy ^3.9.5, zuraffa_core ^8.0.0-dev.45

## [8.0.0-dev.44] - 2026-12-16

### Change
- Sync release 8.0.0-dev.44: the Layer 3 facade on the zuraffa_core 8.0.0-dev.44 kernel line.

## [8.0.0-dev.40] - 2026-12-15

### Changed

- **Re-emitted at `zuraffa` / `zuraffa_core` 8.0.0-dev.40**, by
  `zuraffa_codegen` 8.0.0-dev.37 (this repo's self-host pin): `zuraffa:`
  `8.0.0-dev.40`, pinned exactly per the lockstep rule, with every bridge
  stamped `source:zuraffa_core@8.0.0-dev.40`. The facade moves with the kernel
  and the core facade, which closed the `8.0.0-dev.N` skew on the line.
- **`verification/pubspec.lock` moves with it** (`zuraffa` 8.0.0-dev.40,
  `zuraffa_core` 8.0.0-dev.40, `zorphy_annotation` 3.9.3). The harness lock is
  committed and CI enforces it, so a stale one fails the resolve before any
  widget test runs.

## [8.0.0-dev.38] - 2026-12-13

### Changed

- **Re-emitted at `zuraffa` / `zuraffa_core` 8.0.0-dev.38**, by
  `zuraffa_codegen` 8.0.0-dev.38: `zuraffa: 8.0.0-dev.38`, pinned exactly per the
  lockstep rule, with every bridge stamped `source:zuraffa_core@8.0.0-dev.38`.
- **`ControlledWidget.create` builds its owned controller in
  `didChangeDependencies`** (zuraffa_codegen#607 / #608), so the
  `create(context)` callback may read inherited widgets — `initState` forbids
  `dependOnInheritedWidgetOfExactType`, so a `create` that read a scope threw
  there. A `_created` guard keeps it once.
- **`CleanView`, `ZfaScope`, `ZfaSignalBuilder` and `ZuraffaAppRunner` drop their
  per-build allocations and one duplicate guard** (zuraffa_codegen#607 / #608).
  This is the first archive to carry those fixes: dev.37 was emitted before them.
- **Takes the kernel's breaking `ZfaPluginContract` conversion**
  (`zuraffa_core` #322, dev.38); the migration is in the kernel CHANGELOG.

## [8.0.0-dev.37] - 2026-12-13

### Added

- **`ZfaScope<T>`**: a minimal typed `InheritedWidget` that exposes one `value`
  to the subtree through `of` / `maybeOf`, with no `provider` / `get_it`
  dependency (zuraffa_codegen#600 / #554). The barrel now exports six bridges.

### Changed

- **`ControlledWidget` makes controller ownership explicit**: `ControlledWidget.create`
  owns the controller it builds (created once in `initState`, disposed on
  unmount), while `ControlledWidget.value` borrows a parent-owned controller and
  never disposes it. The previous single constructor inferred ownership from the
  rebuild pattern, which disposed a parent's controller on a swap
  (zuraffa_codegen#600).
- **`ZuraffaAppRunner.builder` is optional when `router` is supplied** — a router
  owns the subtree it mounts — and `retry` disposes the previous bootstrap before
  booting again.
- **`ZfaSignalBuilder` only allocates its leak detector in debug** (assert-guarded,
  nullable in release); **`CleanView`** reuses one cached root `ZfaContext`
  instead of constructing one per build.
- **Re-emitted against `zuraffa` / `zuraffa_core` 8.0.0-dev.37**: `zuraffa:
  8.0.0-dev.37`, pinned exactly per the lockstep rule.

## [8.0.0-dev.36] - 2026-12-13

### Changed

- **Re-emitted against `zuraffa` 8.0.0-dev.36 / `zuraffa_core` 8.0.0-dev.36.** No
  bridge API change: the five bridges and the barrel differ only in the
  `GENERATED BY zuraffa_codegen` provenance header, which names the kernel
  version the emit ran against (`source:zuraffa_core@8.0.0-dev.36`).
- `zuraffa: 8.0.0-dev.36` (pinned exactly, per the lockstep rule).

## [8.0.0-dev.35] - 2026-12-13

### Changed

- Re-emitted against zuraffa 8.0.0-dev.35 and zuraffa_core 8.0.0-dev.35; no bridge
  API change.

## [8.0.0-dev.34] - 2026-12-13

### Changed

- Re-emitted against zuraffa 8.0.0-dev.34 and zuraffa_core 8.0.0-dev.34; no
  bridge API change.

## [8.0.0-dev.33] - 2026-12-13

### Changed

- Re-emitted against `zuraffa_core 8.0.0-dev.33` with `zuraffa_codegen
  8.0.0-dev.33`, pinned to `zuraffa 8.0.0-dev.33`; the CI generator pin moves
  with the emit.

## [8.0.0-dev.32] - 2026-12-13

### Changed

- Re-emitted against `zuraffa_core 8.0.0-dev.32` with `zuraffa_codegen
  8.0.0-dev.32`, and pinned to `zuraffa 8.0.0-dev.32`. The CI generator pin
  moves with the emit (issue #36).

## [8.0.0-dev.31] - 2026-12-13

### Changed

- Re-emitted against `zuraffa_core 8.0.0-dev.31` with `zuraffa_codegen
  8.0.0-dev.31`, and pinned to `zuraffa 8.0.0-dev.31`. The CI's generator pin
  moves with the emit, as issue #36 requires.

## [8.0.0-dev.30] - 2026-12-13

### Changed

- Re-emitted against `zuraffa_core 8.0.0-dev.30` and pinned to `zuraffa
  8.0.0-dev.30`. The facade jumps from dev.26 because everything between the
  two emitted a barrel that withheld the slice states (`AsyncSliceIdle` /
  `Loading` / `Ready` / `Failed`) and the signal seams (`ZfaEffect`,
  `ZfaSignalLeakDetector`) these bridges name: the tree carried 13
  `undefined_class` errors and did not analyze at all.
- The bridges now carry the richer contracts core dev.28 introduced:
  `CleanView` renders the slot its `AsyncSlice` is in, `ControlledWidget`
  scopes a `ZfaController` and rebuilds on a state write, `ZfaSignalBuilder`
  subscribes to a `ZfaSignal` or a `ZfaComputed`, `ZuraffaAppRunner` awaits
  a bootstrap and exposes its loading/error slots, and
  `FlutterUncaughtErrorBridge` takes a `child`.

### Tests

- **The verification harness asserts the emitted behaviour, not an older
  signature.** Each bridge is exercised against the contract it now has (the
  four `CleanView` slots, a controller handed to its builder and a rebuild on
  its state write, a signal write rebuilding a subtree, a failed bootstrap
  reaching the error slot), and the bridge-coverage set is derived from
  `lib/src/bridges/` so a sixth bridge cannot land untested.
- **The zero-override consumer gate compiles against the new API.** Its
  throwaway app is rewritten to the current constructors, and its compose
  assertion names the generic bridges with their type arguments —
  `find.byType` compares the exact runtime type, so `find.byType(CleanView)`
  never matches `CleanView<String>`.

## [8.0.0-dev.26] - 2026-12-11

### Changed

- Re-emitted against `zuraffa 8.0.0-dev.26` with `zuraffa_codegen 8.0.0-dev.26`.

## [8.0.0-dev.25] - 2026-12-11

### Added

- Re-emitted against `zuraffa 8.0.0-dev.24` and `zuraffa_core 8.0.0-dev.25`: the
  bridges carry the kernel's cursor-aware sync surface and the widened Layer 3
  barrel, and the package analyzes clean against the kernel it publishes with.

## [8.0.0-dev.23] - 2026-12-11

### Changed

- **Re-emitted from `zuraffa_codegen 8.0.0-dev.23`** against `zuraffa
  8.0.0-dev.23` and `zuraffa_core 8.0.0-dev.23` (7 files: the five bridges plus
  the barrel). `zfa self-host emit` followed by `verify --strict` reports the
  committed facade byte-identical to its emitter for both Layer 3 targets.
- **`zuraffa: 8.0.0-dev.23`** (exact pin, as the emitter renders it).

## [8.0.0-dev.22] - 2026-12-11

### Changed

- **Re-emitted from `zuraffa_codegen 8.0.0-dev.22`** against `zuraffa 8.0.0-dev.22`
  and `zuraffa_core 8.0.0-dev.22` (7 files: the five bridges plus the barrel).
  `zfa self-host emit` followed by `verify --strict` reports the committed facade
  byte-identical to its emitter for both Layer 3 targets.
- **`zuraffa: ^8.0.0-dev.22`.**

## [8.0.0-dev.21] - 2026-12-10

### Changed

- **On the fleet's dev.21 line.** `zuraffa: ^8.0.0-dev.21`.
- Re-emitted against `zuraffa_core` 8.0.0-dev.21 (`zfa self-host emit`), so the
  tree is byte-identical to its emitter again.

## 8.0.0-dev.20

- **Re-emitted against `zuraffa_codegen 8.0.0-dev.18` / `zuraffa_core
  8.0.0-dev.20`.** The tree had drifted: `lib/` was stamped `dev.14` while the
  package declared dev.19, and the v7 `test/` tree still imported the retired
  library. Both are gone — `lib/` is now generator output only, verified
  byte-identical by `zfa self-host verify --strict`.

## [8.0.0-dev.19] - 2026-12-10

### Changed

- **Aligned to `zuraffa: ^8.0.0-dev.19`.** The Flutter facade re-resolves against
  the Layer 3 runtime at the same dev line, so the bridges are exercised against
  the facade that core 8.0.0-dev.19 and zorphy 3.3.5 produce.

## Unreleased

- **The lock resolves the kernel line the smoke gate checks.** `zuraffa_core`
  moves to `8.0.0-dev.18` with `zorphy_annotation 3.3.4`: the dev.17 kernel
  declares `zorphy_annotation: ^3.3.3`, and 3.3.4 added extension members that
  collide with its own, so a synthesized consumer no longer compiled.
  `flutter analyze` and the 9 tests stay green on the new line.
- **Zero-override Flutter consumer smoke gate** (`tools/flutter_smoke_gate.sh`,
  issue #30): proves a fresh Flutter app resolves `zuraffa_flutter` (and the
  `zuraffa` core it re-exports) **from pub.dev with zero
  `dependency_overrides`**, analyzes, and renders all five emitted bridges
  under `flutter test`. The gate refuses an injected override, and that
  negative path runs on every CI invocation (`--verify-guard`).
- **The committed lock now resolves the v8 line it declares.** `pubspec.yaml`
  asked for `zuraffa: ^8.0.0-dev.14` while `pubspec.lock` still pinned
  `8.0.0-dev.13`/`zuraffa_core 8.0.0-dev.13`; `flutter pub get
  --enforce-lockfile` failed with `Unable to satisfy pubspec.yaml using
  pubspec.lock`. Regenerated: `zuraffa` and `zuraffa_core` both `8.0.0-dev.14`.
- **First behavioural test suite** (`verification/test/bridges_test.dart`, 9 tests): the
  emitted façade previously shipped with no tests, so `flutter test` failed
  with `Test directory "test" not found`. The suite pins what the five bridges
  *do* — delegate to their builder, compose in one tree, stay
  `const`-constructible `StatelessWidget`s, and let a builder exception
  propagate out of the frame.
- **CI runs the test suite and the smoke gate**; the format step now covers
  `test/` alongside `lib/`, and `scripts/local_ci.sh` runs the same jobs
  locally.

## [8.0.0-dev.17] - 2026-12-10

### Changed

- **`zuraffa: ^8.0.0-dev.17`**, released in lockstep with the core package from
  the same driver. Flutter had sat three dev releases behind; it now moves with
  the fleet.

## 8.0.0-dev.14

- **Re-emitted against `zuraffa_codegen 8.0.0-dev.14`** from
  `zuraffa_core 8.0.0-dev.14`: the capability axis is load-bearing, so the
  facade is exactly the five bridges the manifest declares (`CleanView`,
  `ControlledWidget`, `ZfaSignalBuilder`, `ZuraffaAppRunner`,
  `FlutterUncaughtErrorBridge`) and `zuraffa: ^8.0.0-dev.14`.

## 8.0.0-dev.13

- **`zuraffa_flutter` is the emitted Layer 3 Flutter facade.** The repository
  no longer carries hand-written library code: `lib/` is exactly what
  `zuraffa_codegen` emits from `zuraffa_core`, pinned to `zuraffa: ^8.0.0-dev.13`.
  Six files, five bridges: `CleanView`, `ControlledWidget`, `ZfaSignalBuilder`,
  `ZuraffaAppRunner`, `FlutterUncaughtErrorBridge`, behind the
  `zuraffa_flutter.dart` barrel. Every file carries
  `GENERATED BY zuraffa_codegen — DO NOT EDIT` and CI re-emits + diffs it.
- **What retired:** the 45 hand-written v7 files and 40 v7 tests, preserved on
  the `v7-maintenance` branch and on the published `7.6.x` line.

## 7.6.1 - 2026-11-20

7.6.1: pub.dev score improvements across the fleet — added a pana-recognized example/README.md to 12 packages (zuraffa_observability, session, storage, graphql, minio, tui, ffi, vendure, flutter, inappwebview, ocr, purchase); cleared all analyzer infos in zuraffa and zuraffa_flutter (deprecated flutter/material.dart -> material_ui, withOpacity -> withValues) for 50/50 static analysis.

## 7.6.0 - 2026-11-19

Fleet release 7.6.0: zuraffa_observability moves its OTel base to dartastic_opentelemetry with a sealed test-capture seam + facade re-exports (issue #4); zuraffa_vendure + zuraffa_graphql adopt graphql_plus ^5.3.0; fleet-wide zorphy/zorphy_annotation raised to ^2.5.1 with all entities regenerated from scratch.

## 7.5.1 - 2026-11-19

Release 7.5.1: publishes `ZuraffaFlutterErrorCapture.install()` (#25) — the
Flutter half of the uncaught-error capture contract. Purely additive patch
release: a consumer resolving `^7.5.0` can now reach the capture API without a
master pin (#2106).

## 7.5.0 - 2026-11-15

Release 7.5.0: Signal-backed view-state migration template with SignalScope ownership (#2076); signal listener/subscription cleanup on eager-delivery throw (#2081, #2083); UseCase/StreamUseCase catch-all SEVERE logs now carry the cause (#2077, #2079); dependencies upgraded and pinned to latest resolvable.

## 7.4.2 - 2026-11-13

- Mono-version fleet alignment to 7.4.2; internal dependencies refreshed; xml override 7.1.0.

## 7.4.1 - 2026-11-11

Fleet release 7.4.1: core adds zfa tunnel (Cloudflare-hosted MCP servers), MCP streamable-HTTP transport with usecase tools, blocking lifecycle hooks (#2032), typed tool param coercion (#2061); whole fleet mono-aligned to 7.4.1.

## 7.3.6 - 2026-11-02

- Mono-version fleet alignment to 7.3.6; internal dependencies refreshed; xml override 7.1.0.

## 7.3.2 - 2026-10-31

Mono-version fleet alignment to 7.3.2: outbound send port lands in zuraffa_intents (shareText/shareFiles behind ShareIntentService); the whole family ships at one version.

## 7.3.0 - 2026-10-28

- Mono-version fleet alignment: the whole zuraffa family ships at 7.3.0 together with the core.
- `zuraffa` dependency constraints unified to ^7.3.0; cross-family constraints move with the release.
- Fleet-wide `dependency_overrides: xml: 7.1.0`; README install guides refreshed to 7.3.0.

## 7.2.0 - 2026-10-20

### Change
- Release 7.2.0

## [7.1.0] - 2026-10-12

### Changed
- Tracks `zuraffa` core 7.1.0 — `--force`/`--revert` no longer duplicate provider
  members (#1719), VPC usecase references are consistently PascalCase with no
  suffix doubling and dry-run detects existing usecases (#1720), the route-table
  404 probe attaches the route (#1721), plus the "Built with Zuraffa" showcase
  (#1727).
- `zuraffa_ui` bumped to `^0.4.0` (UINode layer; `ShadListSection.sticky`
  opt-out).
- `go_router` bumped to `^18.0.2`, `yaml` to `^3.1.4`, `meta` to `^1.19.0`.
- The dev-only `dependency_overrides` block (`analyzer`, `meta`) is gone. The
  resolution graph now picks `analyzer 14.5.0` without a pin, so the block no
  longer has to be stripped at publish time.

### Fixed
- Corrected the two transported presentation-only VPC tests to the real
  contract (#417/#770): `generateMock` is on by default, so the mock lane is
  emitted and `MockBuilder` scaffolds the `DataSource` interface its mock
  datasource implements. Those three artifacts are now asserted present, while
  the repository / remote-datasource / domain-and-data DI assertions still hold.
  The temporary skip workaround is gone (traced and closed in
  arrrrny/zuraffa#1733; the test fix is arrrrny/zuraffa_flutter#19).

## [7.0.1] - 2026-09-23

### Change
- Release 7.0.1

## [7.0.0] - 2026-09-18

### Change
- Breaking: heavy integrations are now opt-in companion packages (graphql/storage/observability); lean core

## [6.3.0] - 2026-09-14

### Change
- Release 6.3.0

## [6.2.2] - 2026-09-08

### Changed
- Release 6.2.2, synced with `zuraffa` core 6.2.2. `zuraffa` dependency now resolves
  from pub.dev (`^6.2.2`). Dev-only `dependency_overrides` (zuraffa git override) are
  stripped for publishing.

## [6.2.1] - 2026-09-07

### Added
- ZuraffaSkinApp forwards initialRoute (#1165)
- ZuraffaSkinApp — contract-consuming shell (stage 2b of #1111) (#1165)

### Fixed
- Drop the hide workaround — zuraffa core deleted its widget copies (#1179)
- Hide zuraffa-master widget re-exports from the barrel and state test (#1165)
- Resolve zuraffa from pub.dev 6.1.0 and create entity stub in vpc_records_test

### Changed
- Bump v5 references to v6 in README and presenter test
- Adapt README from core zuraffa and fix install

### Chores
- Refresh pubspec.lock for 6.1.0
- Dev pubspec — resolve zuraffa from pub.dev, keep dev overrides

## [6.1.0] - 2026-08-28

### Change
- Release 6.1.0, synced with `zuraffa` core 6.1.0. `zuraffa` dependency now resolves
  from pub.dev (`^6.1.0`). Dev-only `dependency_overrides` (analyzer/meta) are stripped
  for publishing.
