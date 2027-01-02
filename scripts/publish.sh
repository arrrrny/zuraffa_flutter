#!/usr/bin/env bash
# publish.sh — release this package through a clean-checkout CI simulation.
#
# The release entrypoint for zuraffa_flutter:
#   ./scripts/publish.sh ${VERSION}
#
# The order is the fleet release gate (arrrrny/skills AGENTS.md, "RELEASE GATE"):
# the release commit is made LOCALLY, the full CI gate runs against a PRISTINE
# CLONE of that exact commit, and only a gate that passes is pushed and
# published. A local tree that passes proves nothing: local lockfiles, local
# package resolution and local overrides all differ from CI's checkout, so a
# release is proven by the clean checkout or not at all.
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
# The release commit and tag stay local until the gate passes. A failed gate,
# an abort, or any dry run deletes them again (the trap below), so a version
# that was never published is never blocked by a leftover tag.
#
# Usage:
#   scripts/publish.sh <VERSION> [--dry-run] [--skip-gate] [--yes]
#
#   --dry-run    stop before push/publish: gate a local clone of the release
#                commit, run `dart pub publish --dry-run`, then roll the
#                release commit and tag back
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
        -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 0 ;;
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

# The release refs are LOCAL until the gate passes. Remember where we started
# and roll back to it on every exit that did not push (a failed gate, a dry
# run, an abort): a leftover tag would block the next run of this version.
ORIG_COMMIT="$(git rev-parse HEAD)"
PUSHED=false
SCRATCH=""
cleanup() {
    local rc=$?
    trap - EXIT
    if ! $PUSHED; then
        # The tree may be dirty without a commit (a failure during version
        # sync or resolution), so roll back unless nothing changed at all.
        local changed=false
        [ "$(git -C "$ROOT_DIR" rev-parse HEAD)" = "$ORIG_COMMIT" ] || changed=true
        [ -z "$(git -C "$ROOT_DIR" status --porcelain)" ] || changed=true
        git -C "$ROOT_DIR" rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && changed=true
        if $changed; then
            git -C "$ROOT_DIR" tag -d "v$VERSION" >/dev/null 2>&1 || true
            git -C "$ROOT_DIR" reset --hard --quiet "$ORIG_COMMIT" || true
            echo "publish: rolled the local release refs back to ${ORIG_COMMIT:0:12}" >&2
        fi
    fi
    [ -z "$SCRATCH" ] || rm -rf "$SCRATCH"
    exit "$rc"
}
trap cleanup EXIT

# ---------------------------------------------------------------
# Step 1: version sync, in the four files that carry it, and the
# lockfiles that must resolve against the new pin.
# ---------------------------------------------------------------
echo "== version sync =="
sed -i.bak -E "s/^version: .*/version: $VERSION/" pubspec.yaml && rm -f pubspec.yaml.bak
# The facade depends on `zuraffa_core` through a RANGE floor; bump the floor
# too. A release that leaves the old floor in place fails the Step 3a pin check
# and ships a tree that cannot resolve the new core.
sed -i.bak -E "s|^(  zuraffa_core: '>=)[0-9A-Za-z.-]+( <9\.0\.0')|\1$VERSION\2|" pubspec.yaml && rm -f pubspec.yaml.bak
grep -qF "  zuraffa_core: '>=$VERSION <9.0.0'" pubspec.yaml \
    || { echo "publish: root zuraffa_core floor rewrite failed: expected '>=$VERSION <9.0.0'" >&2; exit 1; }
# The companion is a regular dependency of the facade (issue #2598); bump its
# pin in the root and the companion package itself (version + zuraffa_core
# range floor) so a root release moves the companion with it, and publish the
# companion before the facade in Step 5.
sed -i.bak -E "s|^(  zuraffa_flutter_testing: \^)[0-9A-Za-z.-]+|\1$VERSION|" pubspec.yaml && rm -f pubspec.yaml.bak
grep -qF "  zuraffa_flutter_testing: ^$VERSION" pubspec.yaml \
    || { echo "publish: root companion pin rewrite failed: expected '^$VERSION'" >&2; exit 1; }
f=zuraffa_flutter_testing/pubspec.yaml
sed -i.bak -E "s/^version: .*/version: $VERSION/" "$f" && rm -f "$f.bak"
sed -i.bak -E "s|^(  zuraffa_core: '>=)[0-9A-Za-z.-]+( <9\.0\.0')|\1$VERSION\2|" "$f" && rm -f "$f.bak"
grep -qF "  zuraffa_core: '>=$VERSION <9.0.0'" "$f" \
    || { echo "publish: companion zuraffa_core floor rewrite failed: expected '>=$VERSION <9.0.0'" >&2; exit 1; }
# The facade now depends on `zuraffa_core` directly (issue #1959), so the
# emitted pubspec carries the kernel range pin; the emitter owns that line.
# Also bump the federated background packages and their zuraffa_core pins so a
# root release moves every package together (fix: the version sync covered only
# the root package; the fleet mono-version policy requires all packages).
for pkg in zuraffa_background zuraffa_background_android zuraffa_background_darwin zuraffa_background_platform_interface; do
    f="$pkg/pubspec.yaml"
    [ -f "$f" ] || continue
    sed -i.bak -E "s/^version: .*/version: $VERSION/" "$f" && rm -f "$f.bak"
    # Only packages that declare zuraffa_core carry a pin; android/darwin do not.
    if grep -qE "^  zuraffa_core:" "$f"; then
        # Preserve the caret when the pin has one and update the version; fail
        # loudly if the rewrite did not land.
        sed -i.bak -E "s|^(  zuraffa_core: \^?)[0-9A-Za-z.-]+|\1$VERSION|" "$f" && rm -f "$f.bak"
        grep -qE "^  zuraffa_core: \^?${VERSION}$" "$f" \
            || { echo "publish: pin rewrite failed in $f: zuraffa_core is not $VERSION" >&2; exit 1; }
    else
        echo "publish: $pkg declares no zuraffa_core dependency, no pin to rewrite"
    fi
done
# The verification harness, the darwin podspec and the android build.gradle
# carry the release version too — a release that misses them ships a
# mixed-version tree (fix: the version sync covered only the root pubspec and
# the federated packages; the mono-version policy requires all of them).
sed -i.bak -E "s/^version: .*/version: $VERSION/" verification/pubspec.yaml && rm -f verification/pubspec.yaml.bak
sed -i.bak -E "s|^([[:space:]]*s\.version = ')[^']*(')|\1$VERSION\2|" zuraffa_background_darwin/darwin/zuraffa_background_darwin.podspec && rm -f zuraffa_background_darwin/darwin/zuraffa_background_darwin.podspec.bak
sed -i.bak -E "s|^([[:space:]]*version = \")[^\"]*(\")|\1$VERSION\2|" zuraffa_background_android/android/build.gradle && rm -f zuraffa_background_android/android/build.gradle.bak
sed -i.bak -E "s|(zuraffa_flutter: \^)[0-9A-Za-z.-]+|\1$VERSION|" README.md && rm -f README.md.bak
if ! grep -qE "^## \[?$VERSION\]?($| )" CHANGELOG.md; then
    DATE="$(date +%Y-%m-%d)"
    { printf '## %s - %s\n\n### Change\n- Release %s.\n\n' "$VERSION" "$DATE" "$VERSION"; cat CHANGELOG.md; } > CHANGELOG.md.tmp
    mv CHANGELOG.md.tmp CHANGELOG.md
    echo "publish: wrote the CHANGELOG entry for $VERSION (review it before the tag)"
fi

# The committed lockfiles are what the gate enforces (`--enforce-lockfile` in
# the clone, and again on verification/ inside CI): a rewritten pin that the
# locks do not resolve fails the gate AFTER the refs exist. Resolve now, before
# the commit, so a bad pin dies here with nothing to clean up.
echo "== resolve (workspace) =="
# verification declares `resolution: workspace`; the root resolves the whole
# workspace, so a separate `cd verification && flutter pub get` is redundant
# (there is no verification/pubspec.lock).
flutter pub get
git --no-pager diff --stat

# ---------------------------------------------------------------
# Step 2: the release commit and tag, LOCAL only.
# ---------------------------------------------------------------
echo "== release commit =="
git add -A
git commit -m "chore: release $VERSION"
git tag -a "v$VERSION" -m "zuraffa_flutter $VERSION"
RELEASE_COMMIT="$(git rev-parse HEAD)"
echo "publish: release commit $RELEASE_COMMIT tagged v$VERSION (local)"

# ---------------------------------------------------------------
# Step 3: the clean checkout of the exact release commit.
# ---------------------------------------------------------------
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/publish-$VERSION-XXXXXX")"
CLONE="$SCRATCH/checkout"
# Cloned from this repository (nothing was pushed yet) and checked out at the
# exact commit the tag names, so the gate grades that commit and no other.
# --no-hardlinks: the clone must not share objects with a checkout the
# rollback may reset.
git clone --quiet --no-hardlinks "$ROOT_DIR" "$CLONE"
git -C "$CLONE" checkout --quiet "$RELEASE_COMMIT"
cd "$CLONE"
echo "== clean-checkout gate ($(git rev-parse --short HEAD) in $CLONE) =="

# Step 3a: version-sync, re-read from the clone (not from memory).
CLONE_VERSION="$(awk '/^version:/{print $2}' pubspec.yaml)"
[ "$CLONE_VERSION" = "$VERSION" ] \
    || { echo "publish: version-sync failed: pubspec.yaml reads $CLONE_VERSION, expected $VERSION" >&2; exit 1; }
grep -qE "^  zuraffa_core: .*$VERSION" pubspec.yaml \
    || { echo "publish: version-sync failed: the zuraffa_core pin does not carry $VERSION" >&2; exit 1; }
grep -qE "zuraffa_flutter: \^$VERSION" README.md \
    || { echo "publish: version-sync failed: README's install snippet is not ^$VERSION" >&2; exit 1; }
grep -qE "^## \[?$VERSION\]?($| )" CHANGELOG.md \
    || { echo "publish: version-sync failed: CHANGELOG has no $VERSION entry" >&2; exit 1; }
# The federated background packages, the verification harness, the darwin
# podspec and the android build.gradle must all read $VERSION too — a release
# that misses one ships a mixed-version tree (fix: the version sync covered
# only the root pubspec; the mono-version policy requires every package).
for pkg in zuraffa_background zuraffa_background_android zuraffa_background_darwin zuraffa_background_platform_interface; do
    grep -qE "^version: ${VERSION}$" "$pkg/pubspec.yaml" \
        || { echo "publish: version-sync failed: $pkg/pubspec.yaml does not read $VERSION" >&2; exit 1; }
    if grep -qE "^  zuraffa_core:" "$pkg/pubspec.yaml"; then
        grep -qE "^  zuraffa_core: \^?${VERSION}$" "$pkg/pubspec.yaml" \
            || { echo "publish: version-sync failed: $pkg/pubspec.yaml's zuraffa_core pin is not $VERSION" >&2; exit 1; }
    fi
done
grep -qE "^version: ${VERSION}$" verification/pubspec.yaml \
    || { echo "publish: version-sync failed: verification/pubspec.yaml does not read $VERSION" >&2; exit 1; }
grep -qE "^[[:space:]]*s\.version = '${VERSION}'$" zuraffa_background_darwin/darwin/zuraffa_background_darwin.podspec \
    || { echo "publish: version-sync failed: zuraffa_background_darwin.podspec does not read $VERSION" >&2; exit 1; }
grep -qE "^[[:space:]]*version = \"${VERSION}\"$" zuraffa_background_android/android/build.gradle \
    || { echo "publish: version-sync failed: zuraffa_background_android/android/build.gradle does not read $VERSION" >&2; exit 1; }
echo "version-sync: OK (pubspec, zuraffa_core pins, background packages, verification, podspec, build.gradle, README, CHANGELOG all read $VERSION)"

# Step 3b: format gate FIRST, with no package resolution in the clone.
echo "== format (unresolved, as CI sees it) =="
dart format --output=none --set-exit-if-changed lib test verification zuraffa_background zuraffa_background_platform_interface zuraffa_background_android zuraffa_background_darwin

# Step 3c: enforce the committed lockfile.
# flutter 3.50's root `--enforce-lockfile` cascades into the gitignored
# example/ directories (not workspace members; their locks are untracked by
# design, see d51e71c) and fails without their pubspec.lock. Materialize the
# gitignored example locks first (plain resolve — they are not enforced, they
# are untracked), mirroring `.github/workflows/ci.yml`'s Resolve step.
echo "== resolution (--enforce-lockfile) =="
for d in example */example; do
    [ -f "$d/pubspec.yaml" ] && (cd "$d" && flutter pub get >/dev/null)
done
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
    # The mutation workflow is hosted-only (its diff/full sweeps are graded by
    # the reusable mutation workflow, not a local run; zuraffa_ci refuses a
    # local plan that contains a full-scope mutation job). The release gate is
    # the CI workflow — the same jobs `.github/workflows/ci.yml` runs.
    bash scripts/local_ci.sh --workflow ci.yml
fi

# ---------------------------------------------------------------
# Step 4: push the refs only now, after the gate passed.
# ---------------------------------------------------------------
if ! $DRY_RUN; then
    echo "== push =="
    git -C "$ROOT_DIR" push origin HEAD
    # The branch is on origin from here on: a tag-push failure must not roll
    # the branch back, so the retry is a single tag push.
    PUSHED=true
    git -C "$ROOT_DIR" push origin "v$VERSION" || {
        echo "publish: the branch is pushed but the tag is NOT; retry with:" >&2
        echo "publish:   git push origin v$VERSION" >&2
        exit 1
    }
fi

# ---------------------------------------------------------------
# Step 5: publish (only after the gate passed).
# ---------------------------------------------------------------
if $DRY_RUN; then
    echo "== dart pub publish --dry-run (companion first) =="
    ( cd zuraffa_flutter_testing && dart pub publish --dry-run )
    echo "companion: $VERSION dry-run done"
    echo "== dart pub publish --dry-run =="
    dart pub publish --dry-run
    echo "publish: $VERSION dry-run done (the release refs are rolled back)"
else
    if ! $ASSUME_YES; then
        printf 'Publish zuraffa_flutter %s to pub.dev? [y/N] ' "$VERSION"
        read -r answer
        case "$answer" in y|Y|yes|YES) ;; *) echo "publish: aborted"; exit 1 ;; esac
    fi
    echo "== publish zuraffa_flutter_testing $VERSION (companion, before the facade) =="
    ( cd zuraffa_flutter_testing && dart pub publish --force )
    echo "companion: $VERSION released"
    echo "== dart pub publish =="
    dart pub publish --force
    echo "publish: $VERSION released"
fi
