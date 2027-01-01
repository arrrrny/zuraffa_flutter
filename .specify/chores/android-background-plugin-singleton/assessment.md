# Chore Assessment: Replace global `@Volatile channelRef` singleton in `ZuraffaBackgroundPlugin.kt` and guard `awaitOperation` against detached engines

- **Slug**: android-background-plugin-singleton
- **Created**: 2026-12-31T00:00:00Z
- **Source**: pasted text (GitHub issue arrrrny/zuraffa_flutter#193, label `chore`)
- **Verdict**: in scope
- **Size**: small

## Report (summarized from the issue body)

Issue #193 (CQ5, priority Medium, labels code-quality/medium/architecture/worker-ready):
`zuraffa_background_android/android/src/main/kotlin/dev/arrrrny/zuraffa_background/ZuraffaBackgroundPlugin.kt`
keeps a single global mutable engine handle — a companion `@Volatile private var
channelRef: MethodChannel?` (line 58 on `origin/master`, HEAD 7aa0f5c) — plus one
un-shutdown single-thread daemon `operationExecutor` (lines 268-270). The issue's
Fix prescribes: use `AtomicReference<MethodChannel?>` (or a multi-engine registry)
and guard `result.success`/`result.error` in `awaitOperation` (lines 277-293)
against engine detachment. Verify: `cd zuraffa_background_android/android && ./gradlew test`.

Ground-truth drift check against `origin/master` (HEAD 7aa0f5c): the finding still
holds — `channelRef` is still the global companion `@Volatile` singleton and
`awaitOperation` still calls `result.success/error` with no detachment guard. The
issue's cited line numbers (31, 127-129, 144-172) are stale (the file already
carries the #163 ack-split and #176 headless-hook fixes); the current sites are
channelRef@58, invokeDart@101-129, runWorkOnMain@160-190, awaitOperation@277-293,
onDetach@306-315. No `Closes #193` commit exists on master and no tree hit for
`@Volatile channelRef`, so nothing is already landed. No `.workarounds/` entry
cites this Android issue (the only hit is the unrelated Swift darwin plugin).

## Summary

Replace the global mutable `channelRef` singleton with an atomic
(`AtomicReference<MethodChannel?>`) handle that is ownership-cleared on detach,
and make `awaitOperation` refrain from answering a `MethodChannel.Result` once
its engine has detached. This is a chore: internal robustness/refactor of an
Android platform-implementation file, no user-facing Dart API change, no behavior
change for the happy path.

## Constitution Check

No `.specify/constitution.md` exists in this repo, so no project constitution
constrains the change. Fleet rules that bind: work in a `/var/tmp` clone (done),
never merge a PR by hand (the pool owns the merge), and the package is emitted
code — but this file is a hand-written platform implementation, not generated
`lib/`, so the no-hand-edit-generated rule does not apply. The fix touches only
the Android plugin and its test.

## Affected Paths

- `zuraffa_background_android/android/src/main/kotlin/dev/arrrrny/zuraffa_background/ZuraffaBackgroundPlugin.kt` — the global `channelRef` (58) and the unguarded `awaitOperation` (277-293); the change site.
- `zuraffa_background_android/android/src/test/kotlin/dev/arrrrny/zuraffa_background/BackgroundWorkerTest.kt` — its `setChannelRef` helper reflects into the static `channelRef` field and sets it to a `MethodChannel`/null; it must be adapted to install the new `AtomicReference` (mechanical, keeps every assertion).
- `zuraffa_background_android/android/src/test/kotlin/dev/arrrrny/zuraffa_background/...` — new regression test(s) for the detachment guard and atomic ownership (red before the lib change, green after).

## Proposed Approach

**Preferred**: (1) change the companion `channelRef` to
`java.util.concurrent.atomic.AtomicReference<MethodChannel?>(null)`; route reads
through `.get()` and writes through `.set()`; clear on detach with
`compareAndSet(channel, null)` so detaching one engine never nulls another's
live channel (the existing ownership guard, made atomic). (2) Thread the owning
`MethodChannel` into `awaitOperation` and, before invoking `result.success/error`
on the main handler, skip the callback when the channel is no longer the current
attached one (or when the call throws) — the engine is gone, so the stale
result must not be written to a dead channel. (3) Add a Robolectric regression
test proving a pending schedule whose engine detaches before completion does not
get a stale result, and that detach does not strand a live engine.

**Alternatives**: a per-engine registry keyed by channel — heavier and not
needed, because the worker/late-report path targets a single current channel and
the ownership CAS already keeps it correct; the issue explicitly allows the
`AtomicReference` form.

**Paths likely to change**: the plugin file, the one existing test helper, and a
new regression test.

**Verification to run**: the repo ships **no Gradle wrapper, `settings.gradle`,
or root build with plugin versions** (`android/build.gradle` uses unversioned
`com.android.library`/`kotlin-android`), and this host has no JDK/Gradle/Android
SDK. So the issue's `./gradlew test` needs a locally installed user-local toolchain
(JDK 17 + Android SDK platform-34/build-tools + Gradle 8.7) and a local,
**uncommitted** build scaffold (settings + pluginManagement versions) purely to
run the tests for verification; those scaffold files stay out of the PR. Verify
with the local scaffold: baseline suite green → new regression test RED on the
unfixed lib → fix → GREEN, then `./gradlew test` (or the equivalent gradle
invocation) green.

## Risks & Considerations

- **Reflective test coupling**: `BackgroundWorkerTest.setChannelRef` sets a static
  `channelRef` field directly; changing its type requires updating that helper
  (mechanical, assertions preserved). Must not weaken any existing assertion.
- **Build scaffolding absent**: running the tests requires a local scaffold + SDK;
  the PR does not ship the scaffold (out of scope), so the PR body must state the
  exact local command used and that the repo ships no wrapper.
- **Multi-engine**: the worker/late-report path targets one current channel; the
  CAS ownership clear preserves the existing "detach A must not strand B" behavior.
- **Scope**: the issue Metric also flags the un-shutdown `operationExecutor`, but
  the issue's Fix prescribes only the channel replacement + the `awaitOperation`
  guard, so the executor is left as-is and that scope decision is recorded here.

## Open Questions

- None blocking. [NEEDS CLARIFICATION: none — the issue body is a complete plan; the executor shutdown is flagged in the Metric but not prescribed by the Fix, so it is intentionally out of scope.]
