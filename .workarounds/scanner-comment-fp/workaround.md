# WORKAROUND: manifest-check scanner false positive on generated ZfaScope doc comment

## Why
`zci manifest-check` (zuraffa_ci) matches banned symbols against raw file text
without stripping comments, so the generated `lib/src/bridges/zfa_scope.dart`
doc comment — which says the bridge has *no* provider/get_it dependency — was
flagged as `banned symbol 'package:get_it'` / `'package:provider'`. The file
contains no such imports; it is a scanner false positive on a comment.

## What
Reworded the generated doc comment to avoid the literal banned strings
("external state-management or service-locator dependency") and added an inline
`WORKAROUND(scanner-comment-fp)` marker. Comment-only, runtime-neutral; no
behavior change. The file remains generated — this is the tracked workaround
for the scanner not stripping comments.

## Issues
- zuraffa_ci#269 — scanner should strip comments before banned-symbol matching.
- zuraffa_codegen#1959 — clean emission / core-based facade emission.

## Proper implementation
1. zuraffa_ci: strip line/block comments before banned-symbol matching (or make
   it configurable), so doc comments never false-positive.
2. zuraffa_codegen: emit the ZfaScope doc comment without the literal banned
   package names (main already does), and emit a zuraffa_core-based facade so the
   manifest-check `zuraffa_core` rule is satisfiable (see zuraffa_codegen#1959).

## Exit criteria
When zuraffa_ci strips comments (or zuraffa_codegen emits a clean comment), re-emit
`zuraffa_flutter` with the fixed generator, restore the canonical doc comment,
and remove this workaround (revert the reword + inline marker). Until then the
reword stands as a runtime-neutral tracked workaround.

## Note on the zuraffa_core dependency violation
The manifest-check `zuraffa_core` rule is a SEPARATE, UNRESOLVED upstream blocker:
the facade legitimately imports the umbrella `package:zuraffa` for layer-2 DI
(`ZuraffaBootstrap`/`ZfaContainer`) and zorphy types not in `zuraffa_core`, so a
zuraffa_core migration breaks the build (verified 38 errors) and the generator
emits the umbrella. Filed zuraffa_codegen#1959. The pubspec keeps the umbrella
dep (not migrated to zuraffa_core, which would break the build) pending the
upstream DI/zorphy-into-core + core-based facade emission.
