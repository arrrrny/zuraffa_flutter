# Workaround: verification harness cannot path-feed the facade at dev.67+

- **Issue**: https://github.com/arrrrny/zuraffa_ui/issues/469
- **Reported**: 2026-12-29 (forklift PR FIX 135, zuraffa_flutter#135)

## Why (misfire + root cause)

`zuraffa_ui` >= 8.0.0-dev.66 depends on `zuraffa_flutter` from pub.dev
(hosted). The harness consumes the emitted facade by path, so with zuraffa_ui
>= dev.66 pub forbids two sources for `zuraffa_flutter` and resolution fails
at 8.0.0-dev.67+ (pre-existing — reproduced at the prior head 9b28082 with
facade dev.67 + zuraffa_ui ^dev.61, and with dev.70 + ^dev.70). No
zuraffa_ui release allows a path facade at dev.67+.

## What (files/lines changed)

- `verification/pubspec.yaml` — `zuraffa_flutter` switched from
  `path: ..` to the published `8.0.0-dev.70` (hosted, single source, matching
  zuraffa_ui ^8.0.0-dev.70). The path facade in this checkout stays verified
  byte-identical by `zfa self-host verify --strict`, by the root widget tests,
  and by `api-golden` against `--package-path ..`.

## Proper implementation plan

Upstream lets zuraffa_ui resolve a path-based zuraffa_flutter facade (issue
#469). Then switch `verification/pubspec.yaml` back to `path: ..` and restore
path-fed harness tests; the hosted facade can be dropped.

## Exit criteria

- Issue #469 closed with a way to resolve a path facade alongside zuraffa_ui
  >= dev.66, AND the harness back on `path: ..` with all steps green.
- Until then the harness consumes the published facade; the path facade is
  covered by self-host verify + root tests + api-golden.