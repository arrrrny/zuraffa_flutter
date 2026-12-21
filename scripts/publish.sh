#!/usr/bin/env bash
# publish.sh — release this package through a clean-checkout CI simulation.
#
# The release-train stop for zuraffa_flutter runs this script:
#   ./scripts/publish.sh ${VERSION}
#
# The order is the fleet release gate (arrrrny/skills AGENTS.md, "RELEASE GATE"):
# the release commit is made and pushed FIRST, and the full CI gate then runs
# against a PRISTINE CLONE of that exact commit BEFORE `dart pub publish`.
# A local tree that passes proves nothing: local lockfiles, local package
# resolution and local overrides all differ from CI's checkout, so a release
# is proven by the clean checkout or not at all.
#
# What the gate in the clone runs, in CI's order:
#   1. version-sync: pubspec.yaml, the `zuraffa` pin, README's install
#      snippet and CHANGELOG all read $VERSION;
#   2. `dart format --set-exit-if-changed` with NO package resolution (an
#      unresolved analyzer include is CI's environment, not an error to paper
#      over with `pub get`);
#   3. `flutter pub get --enforce-lockfile`;
#   4. the repo's guard suite, `scripts/local_ci.sh` (it parses the workflow,
#      so it cannot drift from CI).
#
# Usage:
#   scripts/publish.sh <VERSION> [--dry-run] [--skip-gate] [--yes]
#
#   --dry-run    stop before push/tag/publish; gate a local clone of the
#                release commit and run `dart pub publish --dry-run`
#   --skip-gate  skip step 4 only (steps 1-3 still run); always printed
#   --yes        do not prompt before publishing
#
# Exit codes: 0 released (or dry-run clean), 1 a gate failed, 2 usage.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION=""
DRY_RUN=false
SKIP_GATE=false
ASSUME_YES=false
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --skip-gate) SKIP_GATE=true; shift ;;
        --yes|-y) ASSUME_YES=true; shift ;;
        -h|--help) sed -n '2,35p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "publish: unknown option: $1" >&2; exit 2 ;;
        *)
            [ -z "$VERSION" ] || { echo "publish: unexpected argument: $1" >&2; exit 2; }
            VERSION="$1"; shift ;;
    esac
done
[ -n "$VERSION" ] || { echo "publish: VERSION is required (scripts/publish.sh <VERSION>)" >&2; exit 2; }
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$' \
    || { echo "publish: '$VERSION' is not a semver version" >&2; exit 2; }

# ---------------------------------------------------------------
# Preconditions: a release is a clean, linear story from master.
# ---------------------------------------------------------------
if [ -n "$(git status --porcelain)" ]; then
    echo "publish: the working tree is not clean; commit or stash first:" >&2
    git status --short >&2
    exit 1
fi
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "$BRANCH" != "master" ]; then
    echo "publish: releases are made from master (on '$BRANCH')" >&2
    exit 1
fi
if grep -qE '^[[:space:]]+path:[[:space:]]+\.\./' pubspec.yaml; then
    echo "publish: pubspec.yaml still carries local path overrides (dev mode)" >&2
    echo "publish: revert them before releasing" >&2
    exit 1
fi
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
    echo "publish: tag v$VERSION already exists" >&2
    exit 1
fi

# ---------------------------------------------------------------
# Step 1: version sync, in the four files that carry it.
# ---------------------------------------------------------------
echo "== version sync =="
sed -i.bak -E "s/^version: .*/version: $VERSION/" pubspec.yaml && rm -f pubspec.yaml.bak
sed -i.bak -E "s|^(  zuraffa: )\^.*|\1^$VERSION|" pubspec.yaml && rm -f pubspec.yaml.bak
sed -i.bak -E "s|(zuraffa_flutter: \^)[0-9A-Za-z.-]+|\1$VERSION|" README.md && rm -f README.md.bak
if ! grep -qE "^## \[?$VERSION\]?($| )" CHANGELOG.md; then
    DATE="$(date +%Y-%m-%d)"
    { printf '## %s - %s\n\n### Change\n- Release %s.\n\n' "$VERSION" "$DATE" "$VERSION"; cat CHANGELOG.md; } > CHANGELOG.md.tmp
    mv CHANGELOG.md.tmp CHANGELOG.md
    echo "publish: wrote the CHANGELOG entry for $VERSION (review it before the tag)"
fi
git --no-pager diff --stat

# ---------------------------------------------------------------
# Step 2: the release commit and tag (pushed before the gate).
# ---------------------------------------------------------------
echo "== release commit =="
git add -A
git commit -m "chore: release $VERSION"
git tag -a "v$VERSION" -m "zuraffa_flutter $VERSION"
RELEASE_COMMIT="$(git rev-parse HEAD)"
echo "publish: release commit $RELEASE_COMMIT tagged v$VERSION"
if ! $DRY_RUN; then
    git push origin HEAD
    git push origin "v$VERSION"
fi

# ---------------------------------------------------------------
# Step 3: the clean checkout of the exact release commit.
# ---------------------------------------------------------------
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/publish-$VERSION-XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
CLONE="$SCRATCH/checkout"
if $DRY_RUN; then
    # A dry run has not pushed, so the local repository is the only source
    # that carries the release commit.
    git clone --quiet --no-hardlinks "$ROOT_DIR" "$CLONE"
    git -C "$CLONE" checkout --quiet "$RELEASE_COMMIT"
else
    # The real gate grades what the remote serves, not what we think we pushed.
    git clone --quiet "$(git remote get-url origin)" "$CLONE"
    git -C "$CLONE" checkout --quiet "v$VERSION"
fi
cd "$CLONE"
echo "== clean-checkout gate ($(git rev-parse --short HEAD) in $CLONE) =="

# Step 3a: version-sync, re-read from the clone (not from memory).
CLONE_VERSION="$(awk '/^version:/{print $2}' pubspec.yaml)"
[ "$CLONE_VERSION" = "$VERSION" ] \
    || { echo "publish: version-sync failed: pubspec.yaml reads $CLONE_VERSION, expected $VERSION" >&2; exit 1; }
grep -qE "^  zuraffa: \^$VERSION$" pubspec.yaml \
    || { echo "publish: version-sync failed: the zuraffa pin is not ^$VERSION" >&2; exit 1; }
grep -qE "zuraffa_flutter: \^$VERSION" README.md \
    || { echo "publish: version-sync failed: README's install snippet is not ^$VERSION" >&2; exit 1; }
grep -qE "^## \[?$VERSION\]?($| )" CHANGELOG.md \
    || { echo "publish: version-sync failed: CHANGELOG has no $VERSION entry" >&2; exit 1; }
echo "version-sync: OK (pubspec, zuraffa pin, README, CHANGELOG all read $VERSION)"

# Step 3b: format gate FIRST, with no package resolution in the clone.
echo "== format (unresolved, as CI sees it) =="
dart format --output=none --set-exit-if-changed lib verification

# Step 3c: enforce the committed lockfile.
echo "== resolution (--enforce-lockfile) =="
flutter pub get --enforce-lockfile

# Step 3d: the guard suite.
if $SKIP_GATE; then
    echo "== guard suite: SKIPPED (--skip-gate) =="
    echo "   WARNING: the release was not proven by CI's clean checkout"
elif [ ! -f scripts/local_ci.sh ]; then
    echo "publish: scripts/local_ci.sh is missing; cannot run the guard suite" >&2
    exit 1
else
    echo "== guard suite (scripts/local_ci.sh) =="
    bash scripts/local_ci.sh
fi

# ---------------------------------------------------------------
# Step 4: publish (only after the gate passed).
# ---------------------------------------------------------------
if $DRY_RUN; then
    echo "== dart pub publish --dry-run =="
    dart pub publish --dry-run
else
    if ! $ASSUME_YES; then
        printf 'Publish zuraffa_flutter %s to pub.dev? [y/N] ' "$VERSION"
        read -r answer
        case "$answer" in y|Y|yes|YES) ;; *) echo "publish: aborted"; exit 1 ;; esac
    fi
    echo "== dart pub publish =="
    dart pub publish --force
fi

echo "publish: $VERSION ${DRY_RUN:+dry-run }done"
