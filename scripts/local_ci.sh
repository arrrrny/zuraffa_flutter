#!/usr/bin/env bash
# Run this repository's CI locally, through the `zuraffa_ci` package.
#
# This repository's workflow is `.github/workflows/ci.yaml`; the engine reads it
# at run time, so the local run and the workflow cannot drift.
#
# The model — workflow parsing, expression expansion, the job graph, verdicts,
# the merge worktree — lives in `zuraffa_ci`, so the fleet's repositories cannot
# drift into forked simulators. This file is the adapter: it finds the engine,
# names this repository as the target, and passes the flags through.
#
# Usage:
#   scripts/local_ci.sh                  every job of the pull_request workflow
#   scripts/local_ci.sh --plan           the plan with cost hints, run nothing
#   scripts/local_ci.sh --list           workflows, triggers and jobs in this repo
#   scripts/local_ci.sh --job <id>       one job (repeatable, comma-separated)
#   scripts/local_ci.sh --event push     simulate the push-triggered workflows
#   scripts/local_ci.sh --keep-going     do not stop at the first failing job
#   scripts/local_ci.sh --merge-with origin/master
#                                        grade the MERGE result in a throwaway
#                                        worktree (the tree CI actually grades)
#   scripts/local_ci.sh --mutation       the whole mutation chain, graded: the
#                                        scope decision, the partition, every
#                                        slice, and the aggregate (hours).
#                                        Only for repositories with mutation
#                                        jobs; this workflow has none
#   scripts/local_ci.sh --include-mutation
#                                        the same chain inside the full run
#   scripts/local_ci.sh --diff-only      grade only the pushed range instead of
#                                        the whole scope a PR run judges
#   scripts/local_ci.sh --json           machine-readable report. Step events
#                                        share stdout unless --quiet is passed
#                                        too, and --merge-with prints its
#                                        worktree path there regardless
#
# `--plan` and `--dry-run` are the same thing. `--repo` is this repository.
#
# The retired simulator's --strict, --allow-outside-clone and -v/--verbose are
# still accepted, and dropped with a note: the engine has no equivalent
# because each behaviour is already its only behaviour - failures always
# count, there is no sibling-checkout guard to lift, and step events print by
# default.
#
# What it does not reproduce, and says so per job instead of guessing:
#   * a `uses:` step other than checkout / setup-dart is a note, and the job is
#     PARTIAL — never PASS;
#   * `${{ github.event.* }}`, `${{ secrets.* }}`, `${{ steps.*.outputs.* }}`
#     skip that step with the expression named in the reason. A secret is
#     supplied through LOCAL_CI_SECRET_<NAME> (or a LOCAL_CI_SECRETS JSON
#     map); without it the step is skipped, never run with a guessed value;
#   * jobs run sequentially, and matrix `include` / `exclude` are not expanded.
#
# Where the engine comes from, in order:
#   1. $ZURAFFA_CI_PACKAGE            — an explicit checkout
#   2. a sibling `../zuraffa_ci`      — the usual development layout
#   3. the published package          — `dart pub global run`, with the pin
#      activated by `zci_engine_guard` (scripts/zci_engine.sh) when needed.
#      Pin it with a caret $ZURAFFA_CI_VERSION (default ^1.5.7).
#
# The third path is what makes a fresh clone work: no sibling checkout, one
# activation per machine, guaranteed by the guard.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CI_VERSION="${ZURAFFA_CI_VERSION:-^1.5.7}"

# The engine guard: ensures a zuraffa_ci satisfying $CI_VERSION is active and
# fails with the remedy otherwise. POSIX sh; see scripts/zci_engine.sh.
. "$(dirname "${BASH_SOURCE[0]}")/zci_engine.sh"

# The caller's flags, minus the retired simulator's. See the header: each one
# is dropped because the engine already behaves the way the flag asked for.
ENGINE_ARGS=()
for arg in ${1+"$@"}; do
    case "$arg" in
        --strict|--allow-outside-clone|-v|--verbose)
            echo "local_ci: $arg is a legacy simulator flag with no engine equivalent; ignoring it" >&2
            ;;
        *) ENGINE_ARGS+=("$arg") ;;
    esac
done

# On macOS this repository's only job (runs-on: ubuntu-latest) would be marked
# off-platform and nothing would run (exit 3). Run it natively instead, as the
# retired simulator did; every verdict still carries the OS it was written for.
if [ "$(uname -s)" = "Darwin" ]; then
    ENGINE_ARGS+=(--run-off-platform)
fi

# Launch the engine with the collected flags. The length guard keeps an empty
# array out of `"${ENGINE_ARGS[@]}"`: bash < 4.4 treats it as unbound under
# `set -u` (macOS ships bash 3.2).
forward() {
    if [ "${#ENGINE_ARGS[@]}" -gt 0 ]; then
        exec "$@" "${ENGINE_ARGS[@]}"
    fi
    exec "$@"
}

# 1. explicit checkout, 2. the development sibling.
PACKAGE_DIR=""
if [ -n "${ZURAFFA_CI_PACKAGE:-}" ]; then
    # Resolve a relative value against the caller's working directory: the
    # manifest check below and the `cd` must enter the SAME checkout, and a
    # bare `cd engine` can be redirected elsewhere by CDPATH.
    case "$ZURAFFA_CI_PACKAGE" in
        /*) PACKAGE_DIR="$ZURAFFA_CI_PACKAGE" ;;
        *) PACKAGE_DIR="$PWD/$ZURAFFA_CI_PACKAGE" ;;
    esac
elif [ -f "$ROOT_DIR/../zuraffa_ci/pubspec.yaml" ]; then
    PACKAGE_DIR="$ROOT_DIR/../zuraffa_ci"
fi

if [ -n "$PACKAGE_DIR" ]; then
    if [ ! -f "$PACKAGE_DIR/pubspec.yaml" ]; then
        echo "local_ci: no zuraffa_ci at $PACKAGE_DIR" >&2
        echo "local_ci: unset ZURAFFA_CI_PACKAGE or point it at a checkout" >&2
        exit 2
    fi
    cd "$PACKAGE_DIR"
    forward dart run zuraffa_ci:local_ci --repo "$ROOT_DIR"
fi

# 3. the published package. Activate once (the same remedy the fleet applies to
# the `zorphy` CLI), then run it; nothing is added to this repository.
#
# `dart pub global activate` accepts the whole pub constraint grammar, but the
# satisfies() check below parses only ^X.Y.Z. Any other shape (>=0.2.0, 0.2.x,
# any) would make its arithmetic abort the enclosing `if` and silently keep a
# stale activation, so reject the pin here, loudly (#921). The check lives on
# this path only: a checkout-based run never reads the pin. The regex is
# anchored - it matches the WHOLE value, so a multiline pin (^1.0.0\nany) is
# rejected - and refuses leading zeros, which the decimal arithmetic below
# would read as octal (08).
CARET_PIN='^\^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if ! [[ "$CI_VERSION" =~ $CARET_PIN ]]; then
    echo "local_ci: ZURAFFA_CI_VERSION must be a caret pin like ^1.2.0 (got: $CI_VERSION)" >&2
    exit 2
fi

# The engine guard (sourced above) enforces $CI_VERSION (default ^1.5.7): it
# activates the pin when the activated engine does not satisfy it and fails
# with the remedy instead of running a stranger. The pin is validated as a
# caret pin first (#921): the guard reads the pin's floor, and an
# upper-bound-only or malformed pin would otherwise abort it.
CARET_PIN='^\^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if ! [[ "$CI_VERSION" =~ $CARET_PIN ]]; then
    echo "local_ci: ZURAFFA_CI_VERSION must be a caret pin like ^1.2.0 (got: $CI_VERSION)" >&2
    exit 2
fi
zci_engine_guard || exit 2

cd "$ROOT_DIR"
forward dart pub global run zuraffa_ci:local_ci --repo "$ROOT_DIR"
