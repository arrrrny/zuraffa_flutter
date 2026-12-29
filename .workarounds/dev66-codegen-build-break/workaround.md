# Workaround: zuraffa_codegen 8.0.0-dev.66 does not compile

- **Issue**: https://github.com/arrrrny/zuraffa_codegen/issues/2090
- **Reported**: 2026-12-29 (forklift PR FIX 135, zuraffa_flutter#135)

## Why (misfire + root cause)

The self-host gate pinned `zuraffa_codegen ^8.0.0-dev.66`. Published dev.66
does not compile: `Field` is imported from both `code_builder` and
`zorphy_annotation`, so the symbol is ambiguous and the codegen cannot build
or emit. dev.69/dev.70 compile and emit cleanly.

## What (files/lines changed)

- `tool/zfa_self_host_gate/pubspec.yaml` — pin `zuraffa_codegen` raised from
  `^8.0.0-dev.66` to `^8.0.0-dev.70` (lock resolves dev.70).
- Root/workspace aligned to the dev.70 line (`zuraffa_core`, facade,
  `zuraffa_background*` all `8.0.0-dev.70`) and `lib/`/`test/` re-emitted by
  dev.70 against dev.70 core; stale `lib/src/di/zfa_container.dart` (a Layer-2
  zuraffa op, not a zuraffa_flutter op) removed.
- `pubspec.yaml` root `zuraffa` (Layer 2) dependency removed — the facade
  imports `zuraffa_core` only, which the federated-plugin manifest forbids.

## Proper implementation plan

Upstream fixes the dev.66 `Field` collision (issue #2090). Once a fixed
`.66` (or the aligned `.70` line is the supported floor) is confirmed, re-pin
and re-verify `zfa self-host verify --strict`; the dev.70 alignment stays
while the facade is on the dev.70 line.

## Exit criteria

- dev.66 compiles upstream (issue #2090 closed) AND the re-emit/verify is
  green on it, OR the team ratifies the dev.70 line as the floor (then this
  is the target version, not a workaround).
- `zfa self-host verify --strict` green on the pinned version.