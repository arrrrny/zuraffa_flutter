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
