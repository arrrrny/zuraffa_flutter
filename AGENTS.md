<!-- fleet-agents-pointer:begin -->
# ⚠️ FLEET RULES — LOAD ~/.agents/AGENTS.md FIRST

Before applying any rule in this file, load and follow `~/.agents/AGENTS.md`
— the fleet-level rules file every machine carries (synced from
`arrrrny/skills`, the single source of truth, by `sync-skills` inside
`kimi-code-update`, 3x/day). It owns the fleet-wide HARD RULES: the
skills-sync rule (every merge-PR task must check the repo's exposed skills —
create or update them on exported-behavior changes — and auto-PR them to
`arrrrny/skills`), the English-only response rule, the GitHub account
spelling (`arrrrny` = a + exactly 4 r's + ny), and the machine bootstrap
contract (`arrrrny/scripts` + `arrrrny/skills`). Future fleet-wide rule
changes are made ONCE in that file — never by editing every repo. Where this
file and the fleet file disagree, the fleet file wins unless this file is
MORE restrictive for this repo.
<!-- fleet-agents-pointer:end -->
# Agent Guidelines for zuraffa_flutter

<!-- misfire-rule:begin -->
## ZURAFFA MISFIRE RULE (HARD, NON-NEGOTIABLE — HARDCODED TOP RULE)

**On ANY misfire (test failure, compilation error, runtime crash, unexpected output) related to zuraffa:**

1. **STOP IMMEDIATELY** on the first misfire.
2. **Report the issue** to zuraffa GitHub (`arrrrny/zuraffa`) with: the command that failed, expected vs actual output, and root cause.
3. **Continue with a workaround** to make the task pass (e.g., skip the failing test, use an alternative approach, or mock the failing component).
4. **Track the workaround rigidly** in the git-tracked `.workarounds/<slug>/workaround.md` folder (prefer `/skill:speckit-workaround-record`) with **why** (the misfire + root cause), **what** (exact files, lines, symbols, or skipped tests changed), the **opened GitHub issue link**, the **proper implementation plan**, and **exit criteria** — AND add an inline `WORKAROUND(<slug>): <issue-url> — .workarounds/<slug>/workaround.md` comment at every workaround site in the code.

**On ANY misfire related to the repo itself (not zuraffa):**

1. **STOP IMMEDIATELY** on the first misfire.
2. **Report the issue** to the repo's GitHub with full details.
3. **Continue with a workaround** to make the task pass.
4. **Track the workaround rigidly** in the git-tracked `.workarounds/<slug>/workaround.md` folder (prefer `/skill:speckit-workaround-record`) with **why**, **what**, the **opened GitHub issue link**, the **proper implementation plan**, and **exit criteria** — AND add an inline `WORKAROUND(<slug>): <issue-url> — .workarounds/<slug>/workaround.md` comment at every workaround site in the code.

When the upstream/tracking issue is resolved, remove the workaround and land the proper implementation with `/skill:workaround-whole <slug>`.

This rule takes precedence over all other rules. Never skip a misfire, rationalize it away, or leave an untracked workaround in code.
<!-- misfire-rule:end -->

<!-- pool-pr:begin -->
## The forklift pool owns the PR — never merge a pull request yourself

Every pull request in these repos is reviewed by the **forklift pool**
(`arrrrny/forklift` — the local PR-review pipeline). It mints three tasks, in
this order, and that chain is the only sanctioned way from "PR opened" to "PR
merged":

1. `PR review <repo>#<n>` — the automated review; it posts its actionable
   findings on the PR.
2. `Apply review fixes <repo>#<n>` — one fixes round, pushed onto the PR's
   branch.
3. `Merge PR <repo>#<n>` — the merge itself; the task refuses while reviewer
   findings are still unaddressed.

**Never merge or close a PR by hand, and never merge one because it "looks
finished".** A hand merge lands the code while findings are still open: the
pool's fixes task is then killed by its closed-PR guard — the dispatcher log
says `…#<n> is closed — cancelled, no agent started` — and every finding the
review posted is dropped with nobody to own it. That is not a review, it is a
race the pipeline cannot win.

**Wait for the pool, and read the pool for the state.** The three task rows are
the truth; the PR page is not:

```bash
# the pool's board — loopback, IPv4-only (never `localhost`)
curl -s http://127.0.0.1:8888/tasks \
  | jq -r '.[] | select(.title | test("PR review|Apply review fixes|Merge PR")) \
          | [.title, .status, .id] | @tsv'
```

One row per stage. `status` is one of `queued`, `running`, `done`, `failed`,
`needsInput`, `cancelled`, `paused`. The PR is done when the
`Merge PR <repo>#<n>` row reads `done`. A fixes row that reads `failed` or
`cancelled` means the PR was **not** reviewed-and-fixed: read the row's
`errorMessage`, fix the cause, and let the pipeline requeue it (relabelling a
failed task requeues it in the same call — `POST /tasks/<id>/label`).

**An agent can simply wait for the whole process** — poll the board above until
the `Merge PR` row is terminal. Everything else is the pool's job: it drives
the review, the fixes round and the merge.
<!-- pool-pr:end -->

<!-- dependency-rule:begin -->
## Waiting is a status: `locked`. Declare dependencies, never busy-wait

Some work cannot start until other work lands. The pool models that wait as a
**status**, not as a retry loop: a task whose declared dependencies have not
departed their last stops sits in **`locked`**. It is born locked when the hold
already exists at mint, and the pool's 30s dependency sweep locks it otherwise,
storing the hold reason (`dependency lock: …`) on the row.

The lock is structural: the claim CAS wins **`queued`** rows only, so **no agent
decision, no force-start marker and no settings row can put a locked row on a
lane**. Only two things move it:

- the sweep's release (`locked -> queued`), one cycle after the dependency
  departs its last stop;
- the operator's `POST /tasks/<id>/dependencies` — an **empty list clears the
  set and releases at once**.

So never try to "just start" a locked task, and never cancel one because it
looks stuck: waiting is the pool's decision, and the row is doing exactly what
it was told.

**Declare the dependency at issue time.** An issue body line

```
Depends on: owner/repo#123
```

(or `./ingest.sh --depends-on "owner/repo#123, owner/other#9"`, or
`dependencies` on `POST /tasks`) makes the minted task **born locked** — no
window where an agent can claim work whose prerequisite is not in yet. If you
file an issue that unblocks another, say so in the blocker's body and in the
dependent's `Depends on:` line.

## Fix it once, at the package level

**We own this ecosystem.** A defect in a shared package is fixed **in the
package**, once — not patched around in each consumer. If `zuraffa_*` needs a
capability, the capability lands in the framework package; if a bug reproduces
in a base package, the fix belongs there and the dependents simply consume the
release.

This is not a preference, it is the rule:

- a fix that only lands in one app is an incomplete fix — port it down to the
  package that owns the behaviour;
- when a change spans repos, declare the dependency (`Depends on:`) so the
  consumer's task is `locked` until the package's PR merges — the dependency
  rule is exactly the orchestration for "solve it once, at the layer that owns
  it".
<!-- dependency-rule:end -->

<!-- tmp-clone:begin -->
## Work in a `/tmp` clone — never in `~/Developer`

Every piece of work on a PR or an issue happens in its own clone under `/tmp`,
and that clone dies with the task:

```bash
git clone https://github.com/<owner>/<repo>.git /tmp/<repo>-<pr-or-issue>
```

Never clone into `~/Developer`, and never clone into the forklift checkout —
a bare repo slug as the clone target is how a stray checkout ends up inside the
repo root, and a clone left behind in `~/Developer` is indistinguishable from
the primary checkout. The pool's lanes already mint their clones this way
(`/tmp/fix-pr-<n>`, `/tmp/review-pr-<n>`, `/tmp/issue-<n>`, …) and remove them
when the task settles.
<!-- tmp-clone:end -->

<!-- test-concurrency:begin -->
## Test concurrency (fleet guard)

Cap test concurrency at **2** — one un-capped `flutter test` fan starved the
shared host's services once (load 260; arrrrny/forklift#176).

There is **no config-file knob for `flutter test`**: it ignores
`dart_test.yaml` entirely (its only test-config file is
`flutter_test_config.dart`, an execution hook), so the flag is the only
lever — and it must be passed every time:

```sh
flutter test --concurrency=2
dart test -j 2
```

A repo whose `dart_test.yaml` carries `concurrency: 2` already defaults to it
for `dart test`; pass the flag anyway when you override it, and never raise
the number on a host that also runs the forklift pool. CI carries the same
flags in `.github/workflows`.
<!-- test-concurrency:end -->

<!-- dependency-bump-rule:begin -->
## Publishing without a dependency bump is a no-op — file the upgrade chore

Before any release, resolve the lockfile and align the DECLARED constraints to
what actually resolved. The lockfile is what ships: a `pubspec.yaml` saying
`^7.3.8` next to a resolved `7.4.2` only guarantees the next machine resolves
to something else, so the release you just cut is not the release anyone else
gets.

```bash
rm -f pubspec.lock
dart pub get                     # or `flutter pub get` for an app
# then set every caret constraint to the version the resolver picked
```

**Then look at what is still held back.** `dart pub outdated` (or
`flutter pub outdated`) lists every package whose declared constraint refuses
an available upgrade — the canonical example is `google_fonts` sitting on
`8.2.1` while `9.0.0` is out. Those are the upgrades this release did NOT take.

**The rule:** when a package could be upgraded but was not bumped
automatically, the publish **continues as normal** — do not block the release
on it — and you MUST file a GitHub chore issue for the available upgrades.
A publish that silently leaves upgrades on the table is not a smaller publish;
it is a publish nobody knows is stale. File the issue with the package names,
the current and available versions, and whether the constraint or a transitive
pin is what holds it.

Two corollaries worth remembering:

- **A `dart pub upgrade` that changes nothing is a signal, not a success.**
  If the constraint blocks the upgrade, bumping the constraint is the fix —
  and that is exactly the chore issue above.
- **Transitive holds are still chore material.** A package held only because
  a dependency pins it is not this repo's constraint to widen, but it is still
  an available upgrade a human should decide on.

This applies to every Dart/Flutter repo in the fleet. A repo whose publish
flow already runs the lockfile dance (see each repo's `PUBLISH.md`) still owes
the chore issue for whatever `pub outdated` reports.
<!-- dependency-bump-rule:end -->
<!-- smoke-gate:begin -->
## The emit gate, the test gate, and the zero-override consumer gate

`lib/` is emitted, so "it compiles" is not the whole gate. Three commands
answer three different questions, and all three run in CI
(`.github/workflows/ci.yml`) and locally:

| Command | Question it answers |
|---|---|
| `zfa self-host verify --strict --zuraffa <dir> --zuraffa-flutter <dir> --core-barrel <path>` | Is `lib/` byte-identical to what the generator emits? |
| `(cd verification && flutter test --concurrency=2)` | Do the emitted bridges still behave (delegate with their own context, compose, rebuild, const-construct, propagate)? |
| `./tools/flutter_smoke_gate.sh --verify-guard` | Can a FRESH Flutter app consume this package from pub.dev with **zero `dependency_overrides`**? |

**Widget tests live at the package root and in `verification/`.** The root
`test/` tree and the root `dev_dependencies` (`flutter_test`, `flutter_lints`)
are emitted with the facade, and CI runs them (`flutter test --concurrency=2`
at the root). `verification/` is the sibling harness that takes the facade by
path, proves composition with a real `GoRouter`, and checks the public-API
golden; the root `analysis_options.yaml` is hand-maintained.

Run the façade check the way CI does (the "facade is 100% generated" step in
`.github/workflows/ci.yml`): emit into a throwaway copy of `git archive HEAD`
and pass `--zuraffa "$scratch/zuraffa" --zuraffa-flutter "$target"
--core-barrel "$core_barrel"`. From the repo root with no targets, the command
defaults to `./zuraffa` and `./zuraffa_flutter` and refuses the missing target
pubspecs before it ever checks this repository's `lib/`.

`./scripts/local_ci.sh` runs the workflow's jobs locally (it parses
`.github/workflows/*` at run time, so the two cannot drift). It is the merge
gate for this repo.

**Why the smoke gate exists.** `flutter pub get` in THIS checkout can succeed
for the wrong reason: a path override or a stale lock hides every constraint
regression from the graph a real consumer resolves. The gate materializes a
throwaway app under `$TMPDIR`, resolves it from pub.dev, and runs
`flutter pub get` + `flutter analyze` + `flutter test` there. It also proves
its own negative path — an injected `dependency_overrides` block must be
refused, and that assertion runs on every CI invocation.

**The gate pins `zuraffa_core` to the lock's resolved version.** On a v8
prerelease line the kernel genuinely skews: the published
`zuraffa 8.0.0-dev.14` declares `zuraffa_core: ^8.0.0-dev.14` but does not
compile against `8.0.0-dev.15` (arrrrny/zuraffa#2388). The pin is a normal
pub.dev constraint in the consumer's own pubspec — never a
`dependency_overrides` entry — so the zero-override property stays real.
Drop the pin once #2388 ships a matching `zuraffa`.

**Gotcha that cost a cycle:** the consumer pubspec is written from an
**unquoted** heredoc, so a backtick in a YAML comment is executed by the shell
and its output (a `zfa` usage dump) lands inside `pubspec.yaml`. Keep
shell metacharacters out of generated YAML comments, or quote the heredoc.
<!-- smoke-gate:end -->

## The line-coverage gate

The fleet gate is `zuraffa_ci`'s `zci coverage` behind a one-line adapter,
`scripts/check_coverage.sh`; the committed floor is `coverage-floor.txt`, and
`.github/workflows/ci.yml` runs
`bash scripts/check_coverage.sh --floor-file coverage-floor.txt`.

Measured 2026-12-21 through the gate on the macOS host that added it
(`zuraffa_ci 1.5.1`): **700 / 1156 executable lines = 60.55 %**. The Flutter
runner's relative lcov `SF:` paths are measured since `arrrrny/zuraffa_ci#64`
closed, so the old exemption ("the Flutter runner measures nothing") no longer
holds and is gone. The same number was re-measured on **`ubuntu-latest`** by CI
run [50764183892](https://github.com/arrrrny/zuraffa_flutter/actions/runs/50764183892)
(PR #105, head `bec2f77`): `700 / 1156 executable lines covered (60.55%)`. The
per-OS delta the fleet documents elsewhere (`zuraffa` 59.97 % macOS vs 59.89 %
linux_x64) is zero there. After the #201 test migration the floor ratchets up:
1362 / 1943 executable lines covered (70.0978 %, truncated to two decimals =
70.09) measured 2027-01-01 through the gate on this host
(`zuraffa_ci 1.5.12`), so the committed floor is **70.09**, the ubuntu
measurement truncated to two decimals; raise it when coverage rises, never
lower it. The fleet record is `zuraffa_ci/doc/coverage-fleet.md`, whose
zuraffa_flutter row the gate refreshes per run (this PR does not edit it).

## The mutation gate

`mutation-scope.xml` is the scope, `scripts/mutation_gate.sh` is the adapter
over the shared `zuraffa_mutation_gate`, and `.github/workflows/mutation.yml`
calls the fleet's `reusable-mutation.yml`: the diff slice on a PR, a sharded
weekly sweep on master.

The scope is **explicit**, and here is why the usual zero-config is not used:
`zmutation_gate --auto-scope --auto-workspace` discovers **nothing** in this
repository, because every `lib/` source opens with
`// GENERATED BY zuraffa_codegen`, which auto-scope excludes as generated
output. A new emitted source and its suite join the manifest in the same
change that emits them.

## `ChangeNotifier` in `lib/` is emitted, deliberately

`ZfaRouterDelegate` mixes in `ChangeNotifier`
(`lib/src/navigation/zfa_navigation.dart`). Flutter's `RouterDelegate`
contract is a `Listenable`, and `ChangeNotifier` is the SDK-provided
implementation of it. The reference is emitted code, not hand-written drift
(`zfa self-host verify --strict` is byte-identical), and the kernel seam for
reactive state is the `ZfaSignal` / `ZfaSignalBuilder` bridge
(`lib/src/bridges/zfa_signal_builder.dart`). It is never edited here: a change
belongs in `zuraffa_codegen`.

## Proof, TDD evidence and release

`.github/workflows/ci.yml` also runs `zfa proof check` and
`zfa tdd verify --branch`, both at the `zuraffa_codegen` pin the facade is
verified against (`tool/zfa_self_host_gate/pubspec.yaml`).

`scripts/publish.sh <VERSION>` is this repository's release entrypoint: it
makes the release commit and `v<VERSION>` tag, then runs the full CI gate in a
**pristine clone of that exact commit** (version-sync, unresolved
`dart format --set-exit-if-changed`, `--enforce-lockfile`, `local_ci.sh`)
before `dart pub publish`. The `release-train.json` stop in `arrrrny/zuraffa`
runs it.
