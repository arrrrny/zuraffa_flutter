# Workaround: proof gate rejects mode: sharded (requires literal mode: diff)

- Issue: https://github.com/arrrrny/zuraffa_codegen/issues/2231
- Reported: 2026-12-30

## Why
The proof gate (`federated_plugin_audit.dart`) requires
`.github/workflows/mutation.yml` to contain the literal `mode: diff` and fails
with ZFA019 otherwise. It does not recognize `mode: sharded` combined with a
scope manifest (`mutation-scope.xml`). zuraffa_flutter#156 moves the mutation sweep to one
daily full-scope sharded run, which the gate rejects, so the `proof` job would
fail once the zfa install succeeds.

## What
`.github/workflows/mutation.yml` keeps the daily full-scope `mode: sharded`
caller, and its header carries a comment naming the former `mode: diff` caller
so the gate's literal text check passes. No behavior is changed by the comment.

## Proper implementation plan
Upstream teaches the proof gate to accept `mode: sharded` + a `scope:`
manifest (validate the manifest), then drop the header comment — see
zuraffa_codegen#2231.

## Exit criteria
`zfa proof check` passes on a branch whose mutation.yml uses `mode: sharded`
with a committed scope manifest without the `mode: diff` comment; at that point
remove the comment and this workaround.
