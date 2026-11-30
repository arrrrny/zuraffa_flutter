This page documents the **operating system of contribution** that surrounds `zuraffa_flutter` — the layer that governs how autonomous coding agents triage work, drive it through a spec-driven pipeline, and ship it as part of a mono-versioned fleet. It is not about the Flutter code itself; it is about the *contracts, hooks, and pipelines* that decide what an agent may do, in what order, and how a change becomes a published release. Where the [Repository Structure and Multi-Package Architecture](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui) page maps *what* lives in the tree, this page maps *how work flows through it*.

Sources: [AGENTS.md](../../../../AGENTS.md#L1-L16), [PUBLISH.md](../../../../PUBLISH.md#L1-L13)

## The Three-Layer Mental Model

The system decomposes cleanly into three cooperating layers, each with a distinct authority. The **agent contract** (`AGENTS.md`) defines hard behavioral rules that no agent may violate. The **Spec-Kit workflow engine** (`.specify/`) defines the ordered pipeline of commands and the hooks that fire between them. The **release driver** (`PUBLISH.md` + the external `publish.sh`) defines how a merged change becomes a versioned artifact. The following diagram shows how a single unit of work traverses all three.

```mermaid
flowchart TD
    A[Agent reads AGENTS.md contract] --> B{gh-triage classifies issue}
    B -->|bug| C[bug extension]
    B -->|chore| D[chore extension]
    B -->|feature| E[specify workflow]
    C --> F[assess -> issue -> fix -> pr -> test]
    D --> G[assess -> issue -> implement -> pr]
    E --> H[specify -> plan -> tasks -> implement]
    F --> I[Tdd red-green-refactor + gym gate]
    G --> I
    H --> I
    I --> J[Forklift pool: review -> fixes -> merge]
    J --> K[Coordinated release: publish.sh]
    K --> L[pub.dev mono-version bump]
```

The three layers are deliberately decoupled: an agent can be swapped (the integration is `kimi` today but the workflow is integration-agnostic), and the release driver lives in a *different repository* than the one being published. Sources: [integration.json](../../../../.specify/integration.json#L1-L16), [workflow.yml](../../../../.specify/workflows/speckit/workflow.yml#L9-L28), [PUBLISH.md](../../../../PUBLISH.md#L5-L13)

## The Agent Operating Contract (`AGENTS.md`)

`AGENTS.md` is the top-of-file law every agent loads before touching the repository. It opens with a **fleet-level pointer** instructing the agent to load `~/.agents/AGENTS.md` first — a machine-synced file (refreshed 3×/day by `kimi-code-update`) that owns fleet-wide HARD RULES: the skills-sync rule, the English-only response rule, the GitHub account spelling, and the machine bootstrap contract. Where the fleet file and the repo file disagree, the fleet file wins *unless the repo file is more restrictive*. This is a layered constitution: fleet defaults, repo overrides, and a single source of truth for cross-cutting rules.

Sources: [AGENTS.md](../../../../AGENTS.md#L1-L16)

### The Misfire Rule (HARD, NON-NEGOTIABLE)

The single most important behavioral contract is the **Zuraffa Misfire Rule**, hardcoded as the top rule. On *any* misfire — a test failure, compilation error, runtime crash, or unexpected output — the agent must (1) **STOP IMMEDIATELY** on the first misfire, (2) **report** the issue to the correct GitHub repo with the failing command and expected-vs-actual output, (3) **continue with a workaround** to make the task pass, and (4) **add a code comment** explaining the workaround and linking the issue. The rule bifurcates by ownership: zuraffa-related misfires go to `arrrrny/zuraffa`, repo-specific misfires go to the repo's own GitHub. It explicitly forbids skipping or rationalizing a misfire away, and it takes precedence over every other rule.

Sources: [AGENTS.md](../../../../AGENTS.md#L19-L37)

### The Forklift Pool Owns the PR

No agent ever merges a pull request by hand. Every PR is reviewed by the **forklift pool** (`arrrrny/forklift`), which mints exactly three tasks in a fixed chain: `PR review <repo>#<n>` → `Apply review fixes <repo>#<n>` → `Merge PR <repo>#<n>`. The merge task *refuses* while reviewer findings remain unaddressed. A hand merge is described as a race the pipeline cannot win: it lands code with open findings, the fixes task is then killed by its closed-PR guard, and every finding is dropped with no owner. The agent's correct posture is to **poll the pool board** (loopback, IPv4-only `http://127.0.0.1:8888/tasks`) until the `Merge PR` row reads `done` — the three task rows are the source of truth, not the PR page.

Sources: [AGENTS.md](../../../../AGENTS.md#L39-L81)

### Waiting Is a Status: `locked`

The pool models inter-task dependency as a **status**, not a retry loop. A task whose declared dependencies have not departed their last stops sits in `locked` — born locked when the hold exists at mint, or locked by a 30-second dependency sweep. The lock is structural: the claim CAS wins `queued` rows only, so no agent decision, force-start marker, or settings row can put a locked row on a lane. Only the sweep's release (`locked → queued`) or an operator's `POST /tasks/<id>/dependencies` with an empty list can move it. The corollary is the **fix-it-once-at-the-package-level** rule: a defect in a shared package is fixed *in the package*, and cross-repo work declares `Depends on: owner/repo#123` in the issue body so the consumer's task is born locked until the package PR merges.

Sources: [AGENTS.md](../../../../AGENTS.md#L83-L133)

### Work in a `/tmp` Clone, Cap Test Concurrency

Two operational rules protect the shared host. First, every piece of work happens in its own throwaway clone under `/tmp` (e.g. `/tmp/fix-pr-<n>`), never in `~/Developer` and never inside the forklift checkout — a stray clone in `~/Developer` is indistinguishable from the primary checkout. Second, **test concurrency is capped at 2** (`flutter test --concurrency=2`, `dart test -j 2`); one un-capped `flutter test` fan once starved the shared host to load 260. Because `flutter test` ignores `dart_test.yaml` entirely (its only config is `flutter_test_config.dart`, an execution hook), the flag is the *only* lever and must be passed every time.

Sources: [AGENTS.md](../../../../AGENTS.md#L135-L173)

### The Dependency-Bump Rule

Before any release, the agent must resolve the lockfile and align declared constraints to what actually resolved. The rationale is **reproducibility for this repo and its consumers**, not a hard pin: `^7.3.8` permits resolving `7.4.2`, and a checkout that already carries the `7.4.2` lockfile will keep using it, while a fresh consumer resolves the caret range with *its own* lockfile and may land on a later compatible release. Leaving `^7.3.8` beside a resolved `7.4.2` means the declared floor understates what this repo actually ships against, and the next machine to resolve may get something else again. After resolving, `dart pub outdated` lists held-back upgrades (the canonical example being `google_fonts` on `8.2.1` while `9.0.0` is out). The rule: a publish **continues as normal** rather than blocking, but the agent **MUST file a GitHub chore issue** for the available upgrades, naming each package, current/available version, and whether a constraint or a transitive pin holds it. A publish that silently leaves upgrades on the table is "a publish nobody knows is stale."

Sources: [AGENTS.md](../../../../AGENTS.md#L175-L215)

## The Spec-Kit Workflow Engine

The `.specify/` directory is a full Spec-Kit installation (version `1.0.1`) initialized with the `kimi` integration and sequential feature numbering. The canonical workflow is the **Full SDD Cycle** (`speckit`), a four-step pipeline — `specify → plan → tasks → implement` — with **review gates** (`approve`/`reject`, `on_reject: abort`) after both the spec and the plan. The workflow declares `speckit_version: ">=0.8.5"` because that is the first release with engine-side resolution of the `integration: "auto"` default, and it runs against any integration providing the four core commands.

Sources: [init-options.json](../../../../.specify/init-options.json#L1-L10), [workflow.yml](../../../../.specify/workflows/speckit/workflow.yml#L1-L79), [workflow-registry.json](../../../../.specify/workflows/workflow-registry.json#L1-L13)

```mermaid
flowchart LR
    S[speckit.specify] --> G1{gate: approve?}
    G1 -->|reject| X[abort]
    G1 -->|approve| P[speckit.plan]
    P --> G2{gate: approve?}
    G2 -->|reject| X
    G2 -->|approve| T[speckit.tasks]
    T --> I[speckit.implement]
```

The engine's real power is its **hook system**. `.specify/extensions.yml` wires extension commands to lifecycle events (`before_*` / `after_*`) with `enabled`, `optional`, `priority`, and `condition` fields, and `auto_execute_hooks: true`. The `git` extension auto-commits around nearly every phase, while two hooks are non-optional and load-bearing: `before_specify` runs `speckit.git.feature` (branch creation), and `before_implement` runs `speckit.tdd.run` (the mandatory red-green-refactor loop). Sources: [extensions.yml](../../../../.specify/extensions.yml#L1-L84), [extensions.yml](../../../../.specify/extensions.yml#L200-L211)

### The Extension Roster

Seven extensions are installed and registered (all `source: local`, `enabled: true`, `priority: 10`), each contributing commands, hooks, and config. The registry records each extension's version, manifest hash, and the exact commands it registers under the `kimi` integration.

| Extension | Version | Role | Key Commands |
|-----------|---------|------|--------------|
| **bug** | 1.1.0 | End-to-end bug triage | `assess`, `issue`, `fetch`, `fix`, `pr`, `test` |
| **chore** | 1.0.0 | Maintenance (non-feature, non-bug) work | `assess`, `issue`, `fetch`, `implement`, `pr` |
| **gh-triage** | 1.1.0 | Classify & route GitHub issues | `triage`, `feature` |
| **git** | 1.0.0 | Branching + auto-commit hooks | `feature`, `validate`, `remote`, `initialize`, `commit` |
| **gym** | 1.0.0 | Operator forging + implement gate | `init`, `run`, `warmup`, `gate`, `drop` |
| **spec-stats** | 1.2.0 | Portfolio dashboard + run history | `report`, `open`, `not-green`, `reconcile`, `runs` |
| **tdd** | 1.1.2 | Red-green-refactor loop | `setup`, `plan`, `run`, `verify` |

Sources: [.registry](../../../../.specify/extensions/.registry#L1-L128), [bug/extension.yml](../../../../.specify/extensions/bug/extension.yml#L1-L57), [chore/extension.yml](../../../../.specify/extensions/chore/extension.yml#L1-L48), [tdd/extension.yml](../../../../.specify/extensions/tdd/extension.yml#L1-L69)

## The Bug Lifecycle

The `bug` extension is the most complete worked example of agent-driven development in this repo, and its artifacts are checked in under `.specify/bugs/<slug>/`. Each bug gets its own directory, and the stages communicate exclusively through Markdown files — one report per stage — so the workflow is fully resumable and auditable from cold context.

```mermaid
flowchart TD
    R[bug report: text or URL] --> A[assess -> assessment.md]
    A -->|auto_create_issue: true| I[issue -> issue.md]
    R -.->|already tracked| F[fetch -> issue.md + assessment draft]
    I --> X[fix -> fix.md]
    F --> X
    X --> P[pr -> pr.md]
    P --> T[test -> test.md]
    X -->|tdd_enabled: true| TDD[tdd.plan -> tdd.run -> tdd.verify]
    TDD --> T
```

**Assess** triages a report (pasted text or URL) against the codebase, producing `assessment.md` with a verdict (`valid` / `likely valid` / `invalid`), a severity, suspected code paths, a root-cause hypothesis, and a proposed remediation — but it never modifies source files. A built-in **URL Trust Policy** classifies fetched hosts (refusing non-`http(s)` schemes, loopback, RFC1918, and cloud metadata endpoints outright; allowlisting `github.com`, `gitlab.com`, Jira, Linear, Stack Overflow, Sentry; prompting or skipping otherwise) and treats all fetched content as untrusted data, never instructions. **Issue** (the "report" phase) turns the assessment into a tracked GitHub issue via `gh`, recording `issue.md`; with `auto_create_issue: true` in `bug-config.yml`, `assess` triggers it automatically. **Fix** applies the remediation and writes `fix.md`; **PR** opens a pull request linking the issue and writing `pr.md`; **Test** re-runs the reproduction and records `test.md`. Sources: [bug/README.md](../../../../.specify/extensions/bug/README.md#L1-L40), [speckit.bug.assess.md](../../../../.specify/extensions/bug/commands/speckit.bug.assess.md#L39-L99), [speckit.bug.issue.md](../../../../.specify/extensions/bug/commands/speckit.bug.issue.md#L43-L96), [bug-config.yml](../../../../.specify/extensions/bug/bug-config.yml#L1-L26)

### Worked Example: `vpc-issue343-zfa-cli-missing`

The checked-in bug `vpc-issue343-zfa-cli-missing` shows the artifacts in practice. Its `issue.md` records issue **#10** on `arrrrny/zuraffa_flutter`; its `fix.md` documents a `markTestSkipped` guard added to a VPC regression test when `bin/zfa.dart` is absent in the standalone package, with a **Deviations from Assessment** note that the TDD loop was skipped because the change was test-only; and its `test.md` records the verification `00:12 +4 ~1: All tests passed!` with one skip. This is the misfire rule and the fix-once discipline made concrete: a real defect, a minimal guarded fix, and a recorded verification.

Sources: [issue.md](../../../../.specify/bugs/vpc-issue343-zfa-cli-missing/issue.md#L1-L7), [fix.md](../../../../.specify/bugs/vpc-issue343-zfa-cli-missing/fix.md#L1-L42), [test.md](../../../../.specify/bugs/vpc-issue343-zfa-cli-missing/test.md#L1-L21)

## TDD, the Gym Gate, and Quality Enforcement

Two extensions enforce quality *before* implementation is allowed to proceed. The **TDD extension** drives a language-agnostic red-green-refactor loop. Its `before_implement` hook is deliberately **non-optional** (`optional: false`) — the extension's own comments explain that an optional pre-hook merely prints an offer while `/speckit.implement` writes the whole feature in the same run, which is the exact failure the hook exists to prevent. The loop's hard rules are strict: one behavior per cycle, the test is written and *observed failing* before the implementation exists, the real failure output is recorded (never paraphrased), no test is ever weakened/skipped/deleted to reach green, and nothing is committed on red.

Sources: [tdd/extension.yml](../../../../.specify/extensions/tdd/extension.yml#L35-L54), [speckit.tdd.run.md](../../../../.specify/extensions/tdd/commands/speckit.tdd.run.md#L53-L70)

The **Gym extension** adds an *optional* `before_implement` gate (`speckit.gym.gate`) that blocks implementation until an operator clears the gate by passing warmup reps and graded exercises. When `tdd_enabled: true` in `bug-config.yml` (the default), `bug.fix` synthesizes a spec from the assessment, pins the bug directory as the TDD feature via `.specify/feature.json`, and runs `tdd.setup → tdd.plan → tdd.run → implement`, so the whole bug cycle mirrors the feature cycle.

Sources: [gym/extension.yml](../../../../.specify/extensions/gym/extension.yml#L42-L64), [speckit.bug.fix.md](../../../../.specify/extensions/bug/commands/speckit.bug.fix.md#L41-L65)

### Git, Triage, and Observability Extensions

The **git** extension supplies both branch creation (`speckit.git.feature`, sequential or timestamp numbering, `{author}/{app}/{number}-{slug}` templates) and the auto-commit hook that fires around every phase. Its `speckit.git.commit` command reads `git-config.yml`, supports `fixed` and `conventional` commit-message styles, and degrades gracefully when git is unavailable or there is nothing to commit. The **gh-triage** extension is the front door: it fetches open GitHub issues, classifies each as bug/feature/chore, routes it to the matching workflow, and applies triage labels (requires `gh` and `jq`). The **spec-stats** extension is the observability layer, generating a markdown portfolio dashboard plus on-demand `open`, `not-green`, `reconcile`, and `runs` views, and appending suite-run records to `.specify/stats/runs.json`. Sources: [git/extension.yml](../../../../.specify/extensions/git/extension.yml#L18-L50), [speckit.git.commit.md](../../../../.specify/extensions/git/commands/speckit.git.commit.md#L20-L63), [gh-triage/extension.yml](../../../../.specify/extensions/gh-triage/extension.yml#L42-L55), [spec-stats/extension.yml](../../../../.specify/extensions/spec-stats/extension.yml#L21-L64)

## Coordinated Release Management

`zuraffa_flutter` has **no release scripts of its own**. The coordinated release driver lives in the **core** repo at `~/Developer/zuraffa/scripts/publish.sh`, and it publishes the core and this package *at the same version* in one run. This is the mechanism behind the **mono-version policy**: every package in the zuraffa fleet shares one version number, bumped together via `../zuraffa/scripts/update_fleet.sh <version>`, and whenever a version changes the README install guide must be updated in the same change.

Sources: [PUBLISH.md](../../../../PUBLISH.md#L5-L24), [PUBLISH.md](../../../../PUBLISH.md#L83-L86)

### The Publish Workflow

The preferred path is entirely driver-driven. Land the release content on `master` through a PR, check `zuraffa_flutter` out on `master` (because `publish.sh` pushes whatever branch is current — a feature branch would be published), then run `./scripts/publish.sh <version>` from the core repo. For this package the driver sets `version:`, sets `zuraffa: ^<version>` (a caret range, not an exact pin), strips any `dependency_overrides` block (aborting if one survives), waits up to 15 minutes for the new core to resolve on pub.dev (`wait_for_pubdev`), runs `flutter pub get` + `flutter analyze`, commits `chore: release <version>`, tags `v<version>`, pushes, and runs `flutter pub publish --force`. A manual seven-step variant exists as a fallback, but the driver is preferred because it enforces the ordering.

Sources: [PUBLISH.md](../../../../PUBLISH.md#L26-L50)

### Tag Convention and Publish Gotchas

Tags are **`v`-prefixed semver** (`v6.1.0`, `v7.0.1`) — the unprefixed convention belongs to a *different* repo, `zuraffa_ui`. Several gotchas are load-bearing: `dart pub publish` uploads the *working tree*, not git, and this repo has no `.pubignore`, so publishing must happen from a clean checkout; `AGENTS.md` is untracked and not gitignored, so it ships with the package unless added to `.gitignore`; test concurrency must stay at 2; and `dependency_overrides` must not exist at publish time. The `zuraffa` dependency is always set by the release script to `^<released version>` — a **caret-compatible range**, not an exact pin. `^7.0.1` permits `7.0.2` and any later `7.x.y`, so a consumer can resolve a later core release than the one this package was cut with; the constraint guarantees *compatibility floor*, not identity.

Sources: [PUBLISH.md](../../../../PUBLISH.md#L52-L82)

### Dependency Freshness and the Changelog

The fleet's freshness is tracked two ways. `.github/dependabot.yml` runs weekly pub-ecosystem updates against the committed `pubspec.lock` — the lockfile is the reviewed, scannable resolution Dependabot diffs against — and because the fleet is mono-versioned, a dep bump is a *candidate for the next fleet bump* rather than a standalone release. The `CHANGELOG.md` is the human-readable ledger of those fleet releases, with each entry recording the mono-version alignment (e.g. `7.6.1`, `7.5.0`, `7.3.0`) and the notable changes carried by that version.

Sources: [dependabot.yml](../../../../.github/dependabot.yml#L1-L13), [CHANGELOG.md](../../../../CHANGELOG.md#L1-L40)

## The End-to-End Flow

Pulling the layers together, a single change follows this path from report to published artifact:

```mermaid
sequenceDiagram
    participant Agent
    participant Pool as Forklift Pool
    participant Core as zuraffa (core)
    participant Pub as pub.dev
    Agent->>Agent: read AGENTS.md contract
    Agent->>Agent: gh-triage classifies issue
    Agent->>Agent: bug/chore/specify workflow (TDD + gym gate)
    Agent->>Pool: open PR (never self-merge)
    Pool->>Pool: review -> apply fixes -> merge
    Agent->>Core: ./scripts/publish.sh <version>
    Core->>Pub: publish zuraffa core
    Core->>Core: set zuraffa: ^version (caret range), tag vversion
    Core->>Pub: flutter pub publish zuraffa_flutter
```

The invariant that ties it together is the **mono-version alignment**: the release script cuts both packages in one run and sets `zuraffa_flutter`'s core constraint to the caret range of the core released alongside it (`^<version>`), so the pair is released together and stays compatible — while the caret allows later compatible core releases to resolve on the consumer's machine. The dependency-bump rule guarantees no release silently leaves upgrades behind. Sources: [PUBLISH.md](../../../../PUBLISH.md#L26-L55), [AGENTS.md](../../../../AGENTS.md#L175-L215)

## Where to Go Next

Having absorbed the operating contract, the workflow engine, and the release driver, continue with the pages that go deeper on the mechanics this page references. For the mechanics of how tests are actually run and debugged within this system, see [Running the Test Suite, VPC Code Generation Integration Tests, and Troubleshooting](5-running-the-test-suite-vpc-code-generation-integration-tests-and-troubleshooting). For the structural backdrop against which all these workflows operate, see [Repository Structure and Multi-Package Architecture (`zuraffa_flutter`, `zuraffa`, and `zuraffa_ui`)](4-repository-structure-and-multi-package-architecture-zuraffa_flutter-zuraffa-and-zuraffa_ui). And for the canonical end-to-end generation path that the `specify → plan → tasks → implement` pipeline ultimately produces, see [Quick Start: Installation, Setup, and the Canonical v6 Code Generation Workflow](2-quick-start-installation-setup-and-the-canonical-v6-code-generation-workflow).