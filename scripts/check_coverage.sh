#!/usr/bin/env bash
# check_coverage.sh — the line-coverage gate, through `zuraffa_ci`.
#
# The gate itself lives in `zuraffa_ci` (`zci coverage`): one published
# implementation, a one-line adapter per repository. This file is that adapter.
# Nothing here measures anything: it finds the engine and hands off.
#
# This repository resolves the engine the same way `scripts/local_ci.sh` does,
# because the root `pubspec.yaml` is emitter-owned and cannot carry
# `zuraffa_ci` as a dependency:
#   1. $ZURAFFA_CI_PACKAGE        — an explicit checkout
#   2. a sibling ../zuraffa_ci    — the usual development layout
#   3. the published package      — `dart pub global activate` once, then run
#
# `zci coverage` runs the root suite (`flutter test --coverage`, the package
# declares Flutter), measures only this package's own `lib/`, and appends a
# completeness bootstrap that imports every lib source no test does, so a file
# absent from the lcov cannot pass vacuously. The Flutter runner's relative
# `SF:` paths are the engine's business since arrrrny/zuraffa_ci#64.
#
# Usage:
#   bash scripts/check_coverage.sh [--min <percent>] [--floor-file <path>]
#                                  [--lcov <path>] [--json]
#
# `--min` defaults to 100. CI reads the committed floor:
#   bash scripts/check_coverage.sh --floor-file coverage-floor.txt
#
# Exit codes: 0 pass (or nothing to cover yet), 1 below the floor, 2 usage,
# 3 the suite itself failed red.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# 1.5.12 is the floor: the completeness bootstrap only honors `--exempt-file`
# from there, and the fixed Flutter lcov runner (arrrrny/zuraffa_ci#64) is in
# the same line.
CI_VERSION="${ZURAFFA_CI_VERSION:-^1.5.12}"

ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --min|--floor-file|--lcov)
            [ $# -ge 2 ] || { echo "check_coverage: $1 needs a value" >&2; exit 2; }
            ARGS+=("$1" "$2"); shift 2 ;;
        --json)
            ARGS+=("$1"); shift ;;
        -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 0 ;;
        *) echo "check_coverage: unknown argument: $1" >&2; exit 2 ;;
    esac
done
[ "${#ARGS[@]}" -gt 0 ] || ARGS=(--min 100)

command -v dart >/dev/null 2>&1 || { echo "check_coverage: dart is required" >&2; exit 2; }

PACKAGE_DIR=""
if [ -n "${ZURAFFA_CI_PACKAGE:-}" ]; then
    case "$ZURAFFA_CI_PACKAGE" in
        /*) PACKAGE_DIR="$ZURAFFA_CI_PACKAGE" ;;
        *) PACKAGE_DIR="$PWD/$ZURAFFA_CI_PACKAGE" ;;
    esac
elif [ -f "$ROOT_DIR/../zuraffa_ci/pubspec.yaml" ]; then
    PACKAGE_DIR="$ROOT_DIR/../zuraffa_ci"
fi

if [ -n "$PACKAGE_DIR" ]; then
    if [ ! -f "$PACKAGE_DIR/pubspec.yaml" ]; then
        echo "check_coverage: no zuraffa_ci at $PACKAGE_DIR" >&2
        echo "check_coverage: unset ZURAFFA_CI_PACKAGE or point it at a checkout" >&2
        exit 2
    fi
    cd "$PACKAGE_DIR"
    PACKAGE_DIR="$PWD"
    echo "check_coverage: zuraffa_ci $(GIT_CEILING_DIRECTORIES="$PWD/.." git rev-parse --short HEAD 2>/dev/null || echo unknown)" >&2
    # `zci coverage` measures the package it is started in, so run from the
    # consumer root and address the sibling's entrypoint by path.
    cd "$ROOT_DIR"
    exec dart run "$PACKAGE_DIR/bin/zci.dart" coverage "${ARGS[@]}"
fi

activated="$(dart pub global list 2>/dev/null | awk '$1=="zuraffa_ci"{print $2; exit}')"
# A caret pin is a RANGE, not an exact version: ask the engine itself whether
# the active release satisfies it (a 1.5.x release under ^1.5.12 must not
# re-activate on every run). An engine too old for `--satisfies` fails the
# check and is re-activated, which is the safe direction.
if [ -z "$activated" ] || ! dart pub global run zuraffa_ci:zci version --satisfies "$CI_VERSION" >/dev/null 2>&1; then
    echo "check_coverage: ensuring zuraffa_ci $CI_VERSION (had ${activated:-none})" >&2
    dart pub global activate zuraffa_ci "$CI_VERSION" >&2
fi

cd "$ROOT_DIR"
exec dart pub global run zuraffa_ci:zci coverage "${ARGS[@]}"
