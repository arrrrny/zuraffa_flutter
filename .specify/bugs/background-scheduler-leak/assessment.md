# Bug Assessment: macOS reschedule leaks the prior NSBackgroundActivityScheduler and fires a duplicate unacked reportOutcome

- **Slug**: background-scheduler-leak
- **Created**: 2026-12-31T00:00:00Z
- **Source**: GitHub issue arrrrny/zuraffa_flutter#177 (pasted in the pool work order)
- **Verdict**: valid
- **Severity**: high (a rescheduled macOS periodic wakeup keeps its prior OS scheduler alive indefinitely, and a non-acknowledged outcome fires a duplicate unacked report over the same failing channel)

## Report (verbatim or summarized)

Issue #177: `[A7] Rescheduling on macOS leaks prior NSBackgroundActivityScheduler and non-ack fires duplicate unacked reportOutcome`.

Evidence path: `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift:436-494` (`:437-438,461,470-471,488`).

Root cause (per the issue): overwriting `periodicTasks[id]` without calling `.invalidate()` leaves the old repeating `NSBackgroundActivityScheduler` firing indefinitely; on `!acked`, calling `self.reportOutcome(id, .failedRetryable, fireEpoch)` sends a duplicate unacked call over the same failing channel.

Fix (per the issue): call `(periodicTasks[id] as? NSBackgroundActivityScheduler)?.invalidate()` before replacing `periodicTasks[id]`, and remove the redundant `reportOutcome` call on `!acked`.

Verify (per the issue): add a macOS XCTest verifying `oldScheduler.invalidate()` is called on reschedule.

## Symptom

Re-registering a periodic macOS task (or replacing a one-off for the same id) overwrites `periodicTasks[id]` with a new `NSBackgroundActivityScheduler` without invalidating the prior one, so the prior scheduler keeps firing. When the acked report is not acknowledged, the handler fires a second, unacked `reportOutcome` for the same wakeup.

## Reproduction

This lane is a Linux host with **no Swift toolchain and no macOS SDK** (`command -v swiftc swift xcodebuild xcrun` → empty; the repo's own `.github/workflows/darwin-swift-typecheck.yml` header states "the fleet Linux host has no Swift toolchain"). The macOS code cannot be compiled or executed here, so the red-then-pass evidence for the macOS XCTest cannot be produced on this host. By code inspection the defect is present:

1. `schedulePeriodicDarwin` builds a new scheduler and calls `setScheduled` (which assigns `periodicTasks[id] = request`) without invalidating the prior scheduler.
2. `scheduleOneOffDarwin` does the same for a one-off replacement.
3. Both `!acked` branches call `self.reportOutcome(id, .failedRetryable, fireEpoch)` a second time after `reportOutcomeAcked` already invoked `reportOutcome`.

## Suspected Code Paths

- `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift:437-438` — `schedulePeriodicDarwin`: new scheduler → `setScheduled` with no invalidate of the prior `periodicTasks[id]`.
- `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift:470-471` — `scheduleOneOffDarwin`: same replace-without-invalidate.
- `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift:461` — periodic `!acked` branch: redundant unacked `reportOutcome` (duplicate of the one `reportOutcomeAcked` already sent).
- `zuraffa_background_darwin/darwin/src/ZuraffaBackgroundPlugin.swift:488` — one-off `!acked` branch: same redundant unacked `reportOutcome`.

## Root Cause Hypothesis

Both `schedule*Darwin` placement paths replace the id→scheduler entry with a fresh `NSBackgroundActivityScheduler` and never invalidate the one it supersedes, so the superseded OS scheduler keeps its repeating schedule (leak). The `!acked` branches treat the ack callback as an opportunity to emit another outcome, but `reportOutcomeAcked` already sent the `reportOutcome`; the extra call is a duplicate on a channel that is not acknowledging. Confidence: high (each is a concrete, readable control-flow defect matching the issue's evidence line numbers exactly).

## Proposed Remediation

**Preferred** (the issue's Fix, minimal diff, in `ZuraffaBackgroundPlugin.swift`):
1. In `schedulePeriodicDarwin` and `scheduleOneOffDarwin`, immediately before `setScheduled(...)`, insert `(periodicTasks[id] as? NSBackgroundActivityScheduler)?.invalidate()` so a superseded scheduler is torn down before its slot is reused.
2. In both `!acked` branches, remove the redundant `self.reportOutcome(id, .failedRetryable, fireEpoch)` line, leaving `completion(.deferred)` — `reportOutcomeAcked` already sent the outcome; the duplicate is dropped and the wakeup defers.

**Tests to add or update** (per the issue's Verify): a macOS XCTest that drives the real plugin's reschedule and asserts the prior `NSBackgroundActivityScheduler.invalidate()` was called. Because `NSBackgroundActivityScheduler` exposes no "isInvalidated" state, the test must observe the `invalidate` call (method swizzling on the real class) or use a small seam; it drives the real placement path via the public `registerPeriodic` channel so it exercises the fixed code, not a stub. The existing suite (`darwin/test/ZuraffaBackgroundPluginTests.swift`) already reaches the plugin's real registry via `setScheduled`/`clearScheduled`; the new test adds a macOS-only case that reschedules one id and asserts the prior scheduler was invalidated and the registry points at the new one.

## Risks & Considerations

- The change is confined to the macOS placement path (`#if os(macOS)`); the iOS path (`BGTaskScheduler`, which replaces by submit-under-the-same-id per the existing comment) is untouched and its semantics are unchanged.
- `scheduleOneOffDarwin` also gets the invalidate, matching the issue's generic Fix wording ("before replacing `periodicTasks[id]`") and its evidence range (`:470-471`); a superseded one-off would otherwise fire once late.
- **Host limitation (this lane)**: the macOS regression test cannot be compiled or executed on this Linux host (no Swift toolchain/macOS SDK — measured). The repo's only Swift CI job (`darwin-swift-typecheck.yml`) runs on `macos-latest` and typechecks the source but does not execute the XCTest, so the red-then-pass evidence needs a macOS lane / macos-latest runner. This is recorded, not papered over: no evidence line is claimed that was not produced by an actual command here.

## Open Questions

- [NEEDS CLARIFICATION: none blocking; the issue supplies the exact fix and the verify target. The one open item is execution of the macOS XCTest, which requires a macOS/Swift-capable runner — not a design question.]
