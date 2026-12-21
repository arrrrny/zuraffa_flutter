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
#   3. the published package          — `dart pub global activate` once, then
#      `dart pub global run`. Pin it with a caret $ZURAFFA_CI_VERSION
#      (default ^1.5.1).
#
# The third path is what makes a fresh clone work: no sibling checkout, no
# dependency in this repository's pubspec, one activation per machine.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CI_VERSION="${ZURAFFA_CI_VERSION:-^1.5.1}"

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

# The activation is checked against $CI_VERSION rather than merely for presence.
# A machine that once activated an older release would otherwise keep running
# that release forever - `--help` succeeds, so nothing re-activates - and the
# fleet splits into engines that disagree about what CI means.
ge() { # $1 >= $2, as major.minor.patch
    local want_i have_i
    for i in 1 2 3; do
        have_i="$(printf '%s' "$1" | cut -d. -f"$i")"
        want_i="$(printf '%s' "$2" | cut -d. -f"$i")"
        have_i="${have_i%%[!0-9]*}"; have_i="${have_i:-0}"
        want_i="${want_i%%[!0-9]*}"; want_i="${want_i:-0}"
        [ "$have_i" -gt "$want_i" ] && return 0
        [ "$have_i" -lt "$want_i" ] && return 1
    done
    return 0
}
satisfies() { # $1 = activated, $2 = the ^X.Y.Z requirement
    # A prerelease never satisfies a caret pin: pub_semver sorts 0.2.0-dev.1
    # BELOW 0.2.0, so ^0.2.0 does not allow it, while the numeric comparison
    # below would read it as 0.2.0 and keep it. Re-activating is always safe.
    # Build metadata (1.0.0+local-build) is not a prerelease - it sorts equal
    # to its release - so only a hyphen BEFORE a `+` rejects the version.
    case "${1%%+*}" in *-*) return 1 ;; esac
    local want="${2#^}" w_major="${2#^}"
    w_major="${w_major%%.*}"
    local w_rest="${2#^}"; w_rest="${w_rest#*.}"
    local w_minor="${w_rest%%.*}"
    local w_patch="${w_rest#*.}"
    local upper
    ge "$1" "$want" || return 1
    # The upper bound is exclusive: ^0.2.0 means < 0.3.0, not <= 0.3.0.
    # For ^0.0.x pub_semver keeps only the patch line (^0.0.3 = >=0.0.3 <0.0.4),
    # so the minor bump used for ^0.x applies only from ^0.1.0 on.
    if [ "$w_major" -eq 0 ] && [ "$w_minor" -eq 0 ]; then
        upper="0.0.$((w_patch + 1))"
    elif [ "$w_major" -eq 0 ]; then
        upper="0.$((w_minor + 1)).0"
    else
        upper="$((w_major + 1)).0.0"
    fi
    ! ge "$1" "$upper"
}

runnable() { # the activation is present AND actually runs
    # A right-version activation can still be unusable (a --source path
    # activation whose checkout was deleted, a damaged cache entry). The
    # version check alone would keep it and the script would die at the exec.
    dart pub global run zuraffa_ci:local_ci --help >/dev/null 2>&1
}

# A damaged activation store can make `dart pub global list` fail under
# `set -e`: keep its diagnostic, then fall through to the activation below
# rather than aborting before the recovery can run.
global_list=""
if ! global_list="$(dart pub global list 2>&1)"; then
    echo "local_ci: dart pub global list failed; attempting (re)activation" >&2
    printf '%s\n' "$global_list" >&2
    global_list=""
fi
activated="$(printf '%s\n' "$global_list" | awk '$1=="zuraffa_ci"{print $2; exit}')"
if [ -z "$activated" ] || ! satisfies "$activated" "$CI_VERSION" || ! runnable; then
    echo "local_ci: activating zuraffa_ci $CI_VERSION (had ${activated:-none})" >&2
    # Activation chatter goes to stderr so a `--json` report on stdout stays
    # parseable on a fresh machine.
    dart pub global activate zuraffa_ci "$CI_VERSION" >&2
fi

cd "$ROOT_DIR"
forward dart pub global run zuraffa_ci:local_ci --repo "$ROOT_DIR"
