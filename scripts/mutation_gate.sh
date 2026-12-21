#!/usr/bin/env bash
# Thin adapter over the shared gate (`zuraffa_mutation_gate`).
#
# The model — scope parsing, shard partition and manifest emission, report
# grading, diff scoping — lives in the published package so the v8 repos cannot
# drift into forked gates. What remains here is this repository's
# configuration: which tree the gate protects, which generated parts it
# exempts, and where the manifest lives.
#
# Two namespaces, and they are not interchangeable:
#   * the manifest (`mutation-scope.xml`) speaks the REPORT's namespace:
#     `mutation_test` writes each file's classname exactly as the manifest
#     spells it, so entries are `lib/...` and are never re-rooted;
#   * `--lib-path` / `--exclude` speak the DIFF's namespace: repo-relative,
#     the way git reports a changed path.
#
# The engine is resolved like `scripts/local_ci.sh` and
# `scripts/check_coverage.sh` resolve theirs: the root `pubspec.yaml` is
# emitter-owned, so the tool is activated globally rather than declared as a
# dependency here.
#
# Usage:
#   scripts/mutation_gate.sh [--run <xml>] [--report <xml>]
#                            [--base <ref> --head <ref>]
#                            [--emit-changed-config <out>]
#                            [--emit-shard-config <i>/<n> <out>]
#                            [--scope <xml>] [--shard <i>/<n>]
#                            [--weights <table>] [--command-timeout <s>]
#                            [--out <dir>] [--require-report]
#                            [--list-scope] [--measure-weights]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
GATE_VERSION="${ZURAFFA_MUTATION_GATE_VERSION:-^0.18.2}"

# Generated parts are exempt from the DIFF: their bodies are emitted, so a
# change to one is not a hand-written change.
EXCLUDES=(
    'lib/**/*.zorphy.dart'
    'lib/**/*.g.dart'
)

args=()
have_scope=0
have_lib=0
while [ $# -gt 0 ]; do
    case "$1" in
        --base|--head|--weights|--out|--report|--scope|--lib-path|--shard|\
            --command-timeout|--run|--emit-changed-config|--emit-shard-config)
            case "$1" in
                --scope) args+=(--config "$2"); have_scope=1 ;;
                --lib-path) args+=(--lib-path "$2"); have_lib=1 ;;
                --emit-shard-config) args+=(--emit-shard-config "$2" --emit-out "$3"); shift 1 ;;
                *) args+=("$1" "$2") ;;
            esac
            shift 2 ;;
        --require-report|--allow-zero-mutants|--list-scope|--measure-weights|\
            --allow-dirty|--json|--strict)
            args+=("$1"); shift ;;
        *)
            echo "mutation_gate: unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ "$have_scope" -eq 0 ] && args+=(--config mutation-scope.xml)
[ "$have_lib" -eq 0 ] && args+=(--lib-path lib)
for glob in "${EXCLUDES[@]}"; do args+=(--exclude "$glob"); done

activated="$(dart pub global list 2>/dev/null | awk '$1=="zuraffa_mutation_gate"{print $2; exit}')"
if [ -z "$activated" ]; then
    echo "mutation_gate: activating zuraffa_mutation_gate $GATE_VERSION" >&2
    dart pub global activate zuraffa_mutation_gate "$GATE_VERSION" >&2
fi

# The gate measures the tree the caller is standing in; `--root` names it
# explicitly so a caller from any subdirectory grades the same checkout.
exec dart pub global run zuraffa_mutation_gate:zmutation_gate --root "$REPO_ROOT" "${args[@]}"
