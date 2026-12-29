# Workaround: `zfa-app-router-never-settles`

- **Issue**: https://github.com/arrrrny/zuraffa_codegen/issues/1969
- **Found in**: `EXAMPLE_PLAN.md` REQ-05 (`zuraffa_flutter@8.0.0-dev.66`, `83e7a18`)

## Why
`Router.withConfig(config: ZfaAppRouter(...).routerConfig)` keeps scheduling frames, so `tester.pumpAndSettle()` always times out (reproduced with a one-route delegate).

## What
`example/test/example_verification_test.dart`: REQ-05 uses a bounded `_settle` helper (8 x 100ms `pump`) instead of `pumpAndSettle`; the showcase mount in REQ-01 uses bounded pumps and prints a `DIAG` line. `lib/` untouched.
Marker: `WORKAROUND(zfa-app-router-never-settles): https://github.com/arrrrny/zuraffa_codegen/issues/1969 — .workarounds/zfa-app-router-never-settles/workaround.md`

## Proper implementation plan
Find and break the route-information feedback loop in `ZfaRouterDelegate` / `ZfaRouteInformationProvider` in the emitter.

## Exit criteria
Issue closed and re-emitted; swap `_settle` back to `pumpAndSettle`.
