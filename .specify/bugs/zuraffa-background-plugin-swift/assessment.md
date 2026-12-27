# Bug Assessment: ZuraffaBackgroundPlugin.swift does not typecheck on macOS

- **Slug**: zuraffa-background-plugin-swift
- **Created**: 2026-12-27T16:05:00Z
- **Source**: GitHub issue arrrrny/zuraffa_flutter#144 (pasted in the pool work order)
- **Verdict**: valid
- **Severity**: high (the macOS/iOS target does not compile; the plugin is broken for both platforms)

## Report (verbatim or summarized)

Issue #144 reports that
`xcrun --sdk macosx swiftc -typecheck -F <FlutterMacOS.xcframework> darwin/src/ZuraffaBackgroundPlugin.swift`
fails with:

```
ZuraffaBackgroundPlugin.swift:109:8: error: method 'handle(_:result:)' must be declared public because it matches a requirement in public protocol 'FlutterPlugin'
ZuraffaBackgroundPlugin.swift:170:14: error: cannot find 'FlutterMethodCodeNotImplemented' in scope
ZuraffaBackgroundPlugin.swift:424:17: error: value of type 'NSBackgroundActivityScheduler' has no member 'scheduleInterval'
```

Suspected root causes: `handle` needs `public`; the symbol is
`FlutterMethodNotImplemented`, not `FlutterMethodCodeNotImplemented`;
`NSBackgroundActivityScheduler` exposes `interval`/`tolerance`, not
`scheduleInterval`. The issue also notes the iOS slice references
`requiresUnmetered` in `scheduleOneOff`, which is not a parameter of that
function (an undeclared identifier on iOS).

## Symptom

The shared darwin plugin source
(`zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift`, used
for both iOS and macOS via `sharedDarwinSource`) does not typecheck against
the Flutter macOS/iOS SDKs, so the macOS (and iOS) targets would not build.

## Reproduction

1. On the default branch (master @ `83e7a18`) the faulty lines are present:
   L109 `func handle` (no `public`), L170 `FlutterMethodCodeNotImplemented`,
   L424 `scheduler.scheduleInterval`, and L277/279 `scheduleOneOff` references
   `requiresUnmetered` without a parameter.
2. `xcrun --sdk macosx swiftc -typecheck -F <FlutterMacOS.xcframework>
   .../ZuraffaBackgroundPlugin.swift` fails with the three errors above
   (captured in the issue). The iOS slice additionally fails on the undeclared
   `requiresUnmetered`.

## Suspected Code Paths

- `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift:109` —
  `func handle` missing `public` (FlutterPlugin requirement).
- `.../ZuraffaBackgroundPlugin.swift:170` — wrong result symbol
  `FlutterMethodCodeNotImplemented`.
- `.../ZuraffaBackgroundPlugin.swift:418-425` — `activityScheduler` sets the
  non-existent `scheduler.scheduleInterval` (the property is `interval`;
  `tolerance` also exists).
- `.../ZuraffaBackgroundPlugin.swift:277-279` — `scheduleOneOff` has no
  `requiresUnmetered` parameter but passes it to `makeRequest`; and
  `handle`'s iOS `registerOneOff` (L151-153) never reads/passes it.

## Root Cause Hypothesis

The file predates a Flutter SDK/API correction: it uses a private symbol name
(`FlutterMethodCodeNotImplemented` instead of `FlutterMethodNotImplemented`),
omits the `public` on the channel handler the protocol requires, calls a
removed/renamed `NSBackgroundActivityScheduler.scheduleInterval` (the property
is `interval`), and the iOS one-off path forwards a `requiresUnmetered` flag it
never received. Confidence: high (each is a concrete compiler diagnostic with
a clear one-line correction).

## Proposed Remediation

**Preferred**: minimal fixes in the single shared Swift file:
1. `func handle` → `public func handle`.
2. `FlutterMethodCodeNotImplemented` → `FlutterMethodNotImplemented`.
3. `scheduler.scheduleInterval = interval` → `scheduler.interval = interval`
   (and correct the stale doc comment that names `scheduleInterval`).
4. iOS: add `requiresUnmetered: Bool` to `scheduleOneOff` and read/pass it
   from `handle`'s iOS `registerOneOff` (so L279 resolves).

Also add a macOS+iOS Swift typecheck job to CI (issue acceptance criterion 2)
so the plugin is typechecked on every PR.

**Alternatives**: none needed; the corrections are unambiguous.

**Files likely to change**:
- `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift`
- `.github/workflows/darwin-swift-typecheck.yml` (new CI job)

**Tests to add or update**:
- The macOS+iOS `swiftc -typecheck` job (the reproduction/gate). The existing
  XCTest suite (`darwin/test/ZuraffaBackgroundPluginTests.swift`) exercises
  the registry/pure decisions but needs a device/simulator for the OS-scheduled
  handlers; the typecheck is the regression gate for the compile errors.

## Risks & Considerations

- The fixes are compile-level; no behaviour change expected (the corrected
  symbols/properties are the intended APIs).
- The iOS `requiresUnmetered` fix must be wired consistently (read the arg,
  pass to `scheduleOneOff`→`makeRequest`) or the iOS build still fails.
- This Linux host has no Swift toolchain/macOS SDK, so the typecheck is executed
  by a macOS CI job; evidence is the CI run (red on unfixed, green on fixed).

## Open Questions

- [NEEDS CLARIFICATION: none blocking; the issue supplies exact errors and root causes.]
