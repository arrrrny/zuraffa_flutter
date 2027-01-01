# Chore Assessment: raise the verify job budget so the facade step isn't SIGTERM'd

- **Slug**: facade-step-budget
- **Created**: 2027-01-01T00:30:00Z
- **Source**: pasted text — arrrrny/zuraffa_flutter issue #219 ("cap: local_ci.sh kills the facade step at ~41s (exit -15) on PR #214 merge result")
- **Verdict**: in scope
- **Size**: small

## Report (summarized)

The merge gate's local `./scripts/local_ci.sh` run of PR #214 was killed at the
"The facade is 100% generated" step (`zfa self-host emit` + `self-host verify
--strict`) at ~41.5s with exit -15 ("step exceeded 41s - killing its process
group"). The facade step is disjoint from the PR diff (the PR touched
`scripts/publish.sh` only, shell-only; `lib/` untouched). A standalone retry of
the facade step with a large budget passes (`self-host verify: OK (byte-identical)`,
`CHECKOUT CLEAN`, exit 0), so the ~41s kill is a local per-step budget artifact,
not a code defect. Requested change: raise the local per-step budget for the
facade step so `zfa self-host emit/verify` completes.

## Summary

Raise the `verify` job's `timeout-minutes` in `.github/workflows/ci.yml` from 15
to 30. This is a config/tooling chore: the change makes the local gate and the
hosted workflow agree on a job budget that accommodates the (slow, last) facade
step. No `lib/` behavior changes.

## Constitution Check

No `.specify/constitution.md` exists in the checkout, so no constitution
principle binds this chore. The change touches no generated code, adds no
dependency, and changes no public API.

## Affected Paths

- `.github/workflows/ci.yml:65` — the `verify` job `timeout-minutes: 15` → `30`.
  This is the only file changed. The local engine (`zuraffa_ci`) derives every
  step's hard ceiling from the job's remaining `timeout-minutes`
  (`JobBudget.boundStepTimeout` = `min(remaining, stepTimeout)`; see
  `zuraffa_ci-1.5.14/lib/src/runner/job_budget.dart:33` and
  `step_executor.dart:330`), so raising the job cap is what raises the local
  per-step budget for the facade step. `--step-timeout` alone cannot fix it
  because the bound is `min(remaining, stepTimeout)`.
- Engine evidence (cited, NOT modified — the engine is the shared package and
  its 45m default step ceiling and job-budget model are correct; the defect is
  this repo's 15m job cap vs a facade step that starts late in the job):
  `lib/src/runner/step_process.dart:141` (`defaultStepTimeoutSeconds = 45*60`),
  `lib/src/runner/job_budget.dart:33`, `lib/src/runner/step_executor.dart:330`.

## Proposed Approach

**Preferred**: set the `verify` job's `timeout-minutes` to 30 in `ci.yml`.

Why this is the right layer: the local `local_ci.sh` and the hosted workflow are
the same file (`local_ci.sh` parses `.github/workflows/*` so they cannot drift).
The facade step is the LAST step of the `verify` job, after ~14m18s of the job's
other steps; under a 15m job cap only ~41s remains when it starts, so the engine
SIGTERM's it. Raising the job cap to 30m gives the facade step ~15m+ at its start
point on both the local and hosted runs, and the job still finishes well inside
the cap (the job realistically completes ~17–20m locally). The fix is one line,
repo-owned (the job budget is declared in this repo's workflow), and needs no
engine change.

**Alternatives** (rejected):
- Move the facade step earlier in the job — reorders heavy steps and does not
  fix the total job budget if the job still runs long; riskier, not asked for.
- Pass `--step-timeout`/`--idle-timeout` to the local gate — ineffective against
  the `min(remaining, stepTimeout)` job-budget bound, and not a committed fix
  (the issue offers it only as a manual retry).
- Fix in `zuraffa_ci` — the engine's 45m step ceiling and job-budget model are
  correct; the too-small number is this repo's 15m job cap. Fixing the engine
  would not address this repo's under-sized job.

**Paths likely to change**: `.github/workflows/ci.yml`.

## Red / Green evidence (actual, this run)

- **Red — mechanism, clean and reproducible** (minimal workflow
  `.github/workflows/tmp-red-facade-kill.yml`, since deleted; job budget
  `timeout-minutes: 1`; a 50s stand-in step, then the real facade command —
  `self-host emit` + `self-host verify --strict` with the ci.yml pins — as the
  last step): `./scripts/local_ci.sh --job red` →
  `│ step exceeded 10s - killing its process group` then
  `✗ The facade is 100% generated (exit -15, 10.1s)` — the job budget was
  exhausted ~10s into the facade, below its ~35s warm need, and the engine
  SIGTERM-killed it. This is the original's exact signature (exit -15,
  "step exceeded Ns - killing its process group") at the facade step, with the
  real facade command and the real engine.
- **Warm stock-15m baseline** (warm 2-CPU host, `--job verify`, 15m budget,
  three runs): the facade PASSES with ample budget — job 10m36s / facade at
  10m02s (~5m left) / facade 34.2s; job 7m35s / facade at 6m55s under
  `taskset -c 0` / facade 39.3s; job 5m28s / facade at 4m55s / facade 33.3s.
  The original's full-job cold exhaustion (facade last after ~14m18s, ~41s
  left) is machine-level (cold/loaded host, the PR #214 condition) and is not
  warm-reproducible: the warm host completes steps 1–10 in ~5–10m, leaving
  ample budget. The fix (30m) gives the facade ~20-25m at its warm start points
  (facade starts 4m55s-10m02s into the job) and ~15m+ even at the original's
  ~14m18s cold start point.
- **Green**: `./scripts/local_ci.sh --job verify` on the 30m budget → 13/13
  steps, job green (`job 1/1 settled: done`), `✓ The facade is 100% generated
  (33.2s)` (not killed), `summary: pass (exit 0) after 5m55s`.

## Risks & Considerations

- Raising the hosted job cap 15→30m: the repo is public, so Actions minutes are
  free; the job realistically finishes ~17–20m locally, well under 30m. The cap
  is only a ceiling, not a target.
- Locally the job budget now allows 30m, so a genuinely stuck job could run
  longer before the engine kills it — still bounded (30m), and the facade step
  is what needed the headroom.
- No `lib/`/behavior change; blast radius is one workflow job's ceiling.

## Open Questions

- None — the requested change is explicit (raise the local per-step budget for
  the facade step) and the mechanism (job budget ← workflow `timeout-minutes`)
  is verified in the engine source and reproduced at the facade step (exit -15).