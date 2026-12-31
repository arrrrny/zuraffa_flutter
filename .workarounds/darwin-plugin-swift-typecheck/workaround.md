# Workaround: `darwin-plugin-swift-typecheck`

- **Issue**: https://github.com/arrrrny/zuraffa_flutter/issues/144
- **Found in**: `EXAMPLE_PLAN.md` REQ-12 (`zuraffa_background_darwin@8.0.0-dev.66`)

## Why
`ZuraffaBackgroundPlugin.swift` fails `swiftc -typecheck` against the macOS FlutterMacOS framework (non-public `handle`, `FlutterMethodCodeNotImplemented`, `scheduleInterval`).

## What
The REQ-12 example cannot compile native code in an offline Dart test, so it asserts channel/method/outcome parity by reading the Swift source text and the Dart contract. Native sources are not edited (outside `example/`).
Marker: `WORKAROUND(darwin-plugin-swift-typecheck): https://github.com/arrrrny/zuraffa_flutter/issues/144 — .workarounds/darwin-plugin-swift-typecheck/workaround.md` (in `zuraffa_background_darwin/example/test/darwin_channel_parity_test.dart`).

## Proper implementation plan
Fix the three errors, add a Swift typecheck CI step.

## Exit criteria
Issue #144 closed; typecheck passes for macOS and iOS.

## 2026-12-30 — CI surfaced a second (missing-import) error; proper fix applied
When PR #146 added the `darwin-swift-typecheck` CI and ran the iOS typecheck, a
further root-cause error appeared that the earlier three-error fix did not cover:
`ZuraffaBackgroundPlugin.swift` used iOS `BackgroundTasks` symbols
(`BGTaskScheduler`, `BGAppRefreshTaskRequest`, `BGProcessingTaskRequest`,
`BGTaskRequest`, …) without importing the framework — every `Typecheck iOS`
run failed with `cannot find 'BG*' in scope`. The macOS step passed (it uses
`NSBackgroundActivityScheduler` from Foundation), so only the iOS symbols were
unimported.

- **Proper fix applied (not a bypass):** added `import BackgroundTasks` under
  the existing `#if os(iOS)` guard — commit `0ce4037` on PR #146 /
  `fix/issue-144`
  (`zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift`). The
  file is the package's only Swift source and the only one using `BG*` symbols,
  so no sibling file needs it. This is the root-cause fix, so no `WORKAROUND`
  code comment is added for it (the code is properly fixed).
- **Misfire reported to zuraffa:** https://github.com/arrrrny/zuraffa/issues/2653
  (the `zuraffa_background_darwin` package is developed in
  arrrrny/zuraffa_flutter).
- The example offline-parity marker above stands for the REQ-12 example (it
  still cannot compile native code in the offline Dart test); the plugin
  source itself is now properly fixed.

## 2026-12-31 — #237 closure parameter inference (`delivered`); proper fix applied

`swift typecheck (iOS + macOS)` still failed at
`ZuraffaBackgroundPlugin.swift:417:44` / `:426:44` on head `2e9995f`
(runs 52991782544 / 52991774203), reported in #237: the `retainPeriodic` /
`retainProcessing` closures assigned to `task.expirationHandler` took a
one-parameter `delivered` and errored "cannot infer type of closure parameter
'delivered' without a type annotation".

Root cause: `BGTask.expirationHandler` is `(() -> Void)?` (zero-parameter), so
the one-parameter closures cannot bind — there is no parameter in the expected
type to annotate (60acc28, #202 review, introduced the stray parameter; the
error hid behind the earlier isAckedResult failures #234/#235).

- **Proper fix applied (not a bypass):** rewrote both closures as the
  zero-parameter form the file already compiles at 489/546 — `[weak self, weak
  task]`, a combined `guard let self, let task`, and `task.setTaskCompleted(
  success: false)` via the function's `task` parameter — commit `d3e1314` on
  PR #222 / `fix/issue-185`. Behavior unchanged: on expiration the retained
  entry is cleared and the task completed as failed. No `WORKAROUND` code
  comment (proper root-cause fix).
- **Verification:** exact pattern-match to the compiling 489/546 closures.
  Local `swiftc` is unavailable on the Linux fleet host (no Apple SDKs — the
  typecheck runs in CI), so the CI re-run is the gate; this single fix addresses
  both listed runs.
