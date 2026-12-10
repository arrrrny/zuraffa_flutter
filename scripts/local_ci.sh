#!/usr/bin/env bash
# local_ci.sh — run THIS repo's CI gate locally, the same steps GitHub Actions runs.
#
# Why: our private repos have no GitHub Actions budget, so every `ci` run ends in
# ~3s with no steps executed. The red check is noise, not signal. This runs the
# same gate locally, so "is CI green?" has a real answer.
#
# HOW IT STAYS IN SYNC: it does not duplicate the workflow. It parses
# `.github/workflows/*` at run time, picks the workflow that runs for the event
# being simulated (default: pull_request), and executes its jobs and steps in
# order. Edit the workflow and the local run changes with it — there is no second
# copy to drift from.
#
# Usage:
#   ./scripts/local_ci.sh                  run the gate (every job, in order)
#   ./scripts/local_ci.sh --plan           print every step that would run
#   ./scripts/local_ci.sh --list           list workflows, triggers and jobs
#   ./scripts/local_ci.sh --job test       run one job (by job id)
#   ./scripts/local_ci.sh --event push     simulate the push-triggered workflow
#   ./scripts/local_ci.sh --workflow .github/workflows/ci.yml
#   ./scripts/local_ci.sh --keep-going     do not stop at the first failure
#   ./scripts/local_ci.sh -v               echo each command before running it
#   ./scripts/local_ci.sh --allow-outside-clone  also run steps that clone over
#                                         an existing sibling checkout (see below)
#
# What it cannot reproduce, and says so out loud instead of guessing:
#   * Linux. CI runs ubuntu-latest; this runs on the local host. The STEP SET is
#     identical, the platform is not. `sudo apt-get install` is mapped to a local
#     presence probe (APT_EQUIVALENTS) rather than silently passed.
#   * `${{ secrets.* }}`, `${{ inputs.* }}`, `${{ vars.* }}`, `${{ steps.* }}`,
#     `${{ needs.* }}`, `${{ github.event.* }}` — there is no GitHub context
#     locally. A step that needs one is SKIPPED with the reason printed, never
#     run with a guessed value. Secrets are the one context an operator can
#     supply FOR REAL (#708): LOCAL_CI_SECRET_<NAME>=… ./scripts/local_ci.sh
#     resolves ${{ secrets.<NAME> }} to that value, and
#     LOCAL_CI_SECRETS="<NAME>,…" reads each name from the ambient environment.
#     The report says which secrets were real and which were blanked; names
#     are printed, values are never echoed — a value a step prints is masked
#     to *** in the echoed and captured output, as GitHub masks it in a log.
#   * `uses:` actions are not executed. Toolchain setups (setup-dart, setup-node,
#     flutter-action, rust-toolchain, …) become a version ASSERTION against the
#     local tool; known no-op actions (checkout/cache/artifacts) are noted; any
#     other action is skipped by name.
#   * `container:` jobs run on the host, not in the declared image (noted).
#   * `strategy.matrix` is expanded as a cross product; `include` merges into
#     every matching combination (or appends a new one when none match) and
#     `exclude` drops matching combinations, as GitHub does.
#   * `continue-on-error: true` (step- or job-level) failures are advisory
#     locally, exactly as in CI.
#   * A `cargo … --target <triple>` step needs a toolchain that carries that
#     target's standard library. A rustup toolchain carrying EVERY target of the
#     step is used for it — through the rustup proxy, so `cargo +<toolchain>`
#     keeps working; when no local toolchain carries them the step is SKIPPED
#     with the reason printed — a host fact, not a repo failure. A host with no
#     rust toolchain at all is a missing TOOLCHAIN: the step FAILS.
#
# HOST FACTS (forklift#941) are decided before any step runs, because a false red
# on a green PR is worse than a slow one — this is the MERGE GATE for our private
# repos (#659):
#   * every step gets a PRIVATE per-run TMPDIR (the first candidate with
#     headroom on the roomiest FILESYSTEM, `$LOCAL_CI_TMPDIR` first in claim
#     order — so it wins on a shared volume, while a roomier OTHER filesystem
#     still beats it — and one decision per MOUNT, so /tmp and /var/tmp cannot
#     split one volume's free space between them and break the tie by probe
#     noise, #1873). The caller's TMPDIR is not inherited: two concurrent gates
#     share it and delete each other's `dart_test.kernel.*` cache mid-suite.
#   * a host carrying a sqlite3 RUNTIME object but no `libsqlite3.so` dev symlink
#     gets that symlink in a private dir prepended to `LD_LIBRARY_PATH`, so
#     package:sqlite3's FFI loader resolves instead of failing 96 store-backed
#     tests. A gap with nothing to point at is named in the banner.
#   * a filesystem under `LOCAL_CI_MIN_FREE_MB` (default 256) free aborts the run
#     with one named `disk full:` verdict and exit 3 — no step runs.
#   * a red whose output carries one of those fingerprints (FFI loader,
#     `dart_test.kernel.*` collision) is reported as LOCAL ONLY, like the
#     checkout-state guard's; `--strict` counts it anyway. `disk-full` stays a
#     failure and only gets named, because a suite can eat a disk.
#   * the pool checkout's fleet-scoping env (`DISPATCH_ISSUE_REPOS`,
#     `FLEET_REPOS_FILE`) is scrubbed from every step unless the workflow
#     declares it (#1837): a brief's §0 sources `.env` for POOL_URL / the pool
#     bearer and runs the gate in the same shell, and `configuredIssueRepos()`
#     is env-first — a one-repo routing value reddened the Departure tests on
#     an unchanged tree. The banner names what was scrubbed.
#
# A STEP THAT GOES SILENT IS HUNG, NOT SLOW (forklift#1845). A deadlocked
# `flutter test` compile — flutter_tools and its frontend_server child both
# futex-waiting, zero CPU, zero IO — is indistinguishable from a slow one until
# the whole gate budget runs out, and then it reports exit 124 "inconclusive"
# with nothing named. So every step runs under an idle window,
# `LOCAL_CI_STEP_IDLE_MINUTES` (default 15; 0 disables it; a decimal is allowed,
# which is how the tests drive it): the window is OUTPUT GROWTH, not total
# duration, so a step that keeps printing runs as long as it needs. When it
# closes, the step's whole process TREE is killed — the deadlocked parent is
# never the only process — and the run reports a `step hung:` verdict.
#
# Exit status: 0 when every executed step passed, 1 when a step failed, 2 on a
# usage error, 3 when the host cannot run the gate at all (no headroom), 4 when
# a step hung and was killed and nothing red was seen — 3 and 4 are deliberately
# not 1: they are "no verdict about this repo", not "this repo is red".
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -n "${LOCAL_CI_ROOT:-}" ]; then
  root="$LOCAL_CI_ROOT"
elif root="$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$root" ]; then
  : # installed inside a git repo: the repo root is the checkout root CI uses
elif [ -d "$here/../.github/workflows" ]; then
  root="$(cd "$here/.." && pwd)"
else
  root="$here"
fi
LOCAL_CI_ROOT="$root" exec python3 - "$@" <<'LOCAL_CI_PY'
"""Run a GitHub Actions workflow locally, faithfully, and say what it cannot do.

This is deliberately NOT a second copy of the workflow: it reads
.github/workflows/* at run time, selects the workflow that runs for the
simulated event, and executes its jobs and steps in order.
"""
import atexit
import codecs
import ctypes
import glob
import itertools
import json
import os
import platform
import re
import select
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(os.environ.get("LOCAL_CI_ROOT", ".")).resolve()

# `actions/checkout` with a `path:` input stages the repo at <workspace>/<path>
# instead of the workspace root. Locally the repo IS the root, so the layout is
# mirrored with a self-referential symlink; these are removed when the run ends.
CHECKOUT_LINKS = []


def _remove_checkout_links():
    for link in CHECKOUT_LINKS:
        try:
            if link.is_symlink():
                link.unlink()
        except OSError:
            pass


atexit.register(_remove_checkout_links)

BRIGHT, DIM, RESET = "\033[1m", "\033[2m", "\033[0m"
RED, GREEN, YELLOW, CYAN = "\033[31m", "\033[32m", "\033[33m", "\033[36m"


# ------------------------------------------------------------------ YAML subset
# A small indentation-based YAML reader: mappings, sequences, flow lists/maps,
# block scalars (| and >), quoted and plain scalars, comments. It is deliberately
# not a YAML implementation — it covers the shape GitHub Actions files use. It
# never guesses: anything it cannot read raises YamlError with the line number.

class YamlError(Exception):
    pass


def _indent(line):
    return len(line) - len(line.lstrip(" "))


def _ignorable(line):
    s = line.strip()
    return (not s) or s.startswith("#")


def _strip_comment(s):
    out, q = [], None
    for i, ch in enumerate(s):
        if q:
            out.append(ch)
            if ch == q:
                q = None
        elif ch in "'\"":
            q = ch
            out.append(ch)
        elif ch == "#" and (i == 0 or s[i - 1] in " \t"):
            break
        else:
            out.append(ch)
    return "".join(out).rstrip()


def _unquote(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "'\"":
        return s[1:-1]
    return s


def _split_flow(s):
    parts, depth, q, cur = [], 0, None, []
    for ch in s:
        if q:
            cur.append(ch)
            if ch == q:
                q = None
            continue
        if ch in "'\"":
            q = ch
            cur.append(ch)
            continue
        if ch in "[{":
            depth += 1
        elif ch in "]}":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    if "".join(cur).strip():
        parts.append("".join(cur).strip())
    return parts


def _scalar(tok):
    tok = tok.strip()
    if tok == "":
        return None
    low = tok.lower()
    if low == "true":
        return True
    if low == "false":
        return False
    if low in ("null", "~"):
        return None
    if tok[0] == "[" and tok[-1] == "]" and len(tok) >= 2:
        inner = tok[1:-1].strip()
        return [_scalar(x) for x in _split_flow(inner)] if inner else []
    if tok[0] == "{" and tok[-1] == "}" and len(tok) >= 2:
        inner = tok[1:-1].strip()
        out = {}
        for part in _split_flow(inner):
            k, _, v = part.partition(":")
            out[_unquote(k)] = _scalar(v)
        return out
    if len(tok) >= 2 and tok[0] == tok[-1] and tok[0] in "'\"":
        return tok[1:-1]
    return tok


def _looks_like_pair(rest):
    """`key: value` / `key:` — but not a plain scalar that merely contains a colon.

    A quoted key (`- "run": exit 1`) is the same mapping entry as its bare
    spelling: rejecting every entry that starts with a quote made parse_seq
    return it as a string, which run_combo then silently skipped (review of
    #34). A flow collection (`[...]`, `{...}`) is not this compact-mapping
    shape: `_scalar` reads the flow mapping itself.
    """
    if rest[:1] in ("[", "{"):
        return False
    return bool(re.match(r"^(?:'[^']*'|\"[^\"]*\"|[A-Za-z_][\w.\-]*)\s*:(?:\s|$)",
                         rest))


def _next_content(lines, i):
    while i < len(lines) and _ignorable(lines[i]):
        i += 1
    return i


def _block_scalar(lines, i, key_indent, style):
    body, j = [], i
    while j < len(lines):
        line = lines[j]
        if line.strip() == "":
            body.append("")
            j += 1
            continue
        if _indent(line) <= key_indent:
            break
        body.append(line)
        j += 1
    while body and body[-1] == "":
        body.pop()
    if not body:
        return "", j
    cut = min(_indent(b) for b in body if b.strip())
    text = "\n".join(b[cut:] if b.strip() else "" for b in body)
    if style[0] == ">":
        text = "\n".join(
            " ".join(x.strip() for x in para.split("\n") if x.strip())
            for para in text.split("\n\n")
        )
    return text, j


def parse_map(lines, i, indent):
    out = {}
    while i < len(lines):
        line = lines[i]
        if _ignorable(line):
            i += 1
            continue
        ind = _indent(line)
        if ind < indent:
            break
        if ind > indent:
            i += 1
            continue
        s = _strip_comment(line.strip())
        if re.match(r"^-(?:\s|$)", s):
            break
        if ":" not in s:
            i += 1
            continue
        key, _, val = s.partition(":")
        key = _unquote(key.strip())
        val = val.strip()
        i += 1
        if val[:1] in ("|", ">"):
            body, i = _block_scalar(lines, i, indent, val)
            out[key] = body
            continue
        if val == "":
            j = _next_content(lines, i)
            same_level_seq = j < len(lines) and _indent(lines[j]) == indent \
                and re.match(r"^-(?:\s|$)", lines[j].strip())
            if j < len(lines) and (_indent(lines[j]) > indent or same_level_seq):
                out[key], i = parse_node(lines, j, _indent(lines[j]))
            else:
                out[key] = None
            continue
        out[key] = _scalar(_strip_comment(val))
    return out, i


def parse_seq(lines, i, indent):
    out = []
    while i < len(lines):
        line = lines[i]
        if _ignorable(line):
            i += 1
            continue
        ind = _indent(line)
        if ind < indent:
            break
        if ind > indent:
            i += 1
            continue
        s = _strip_comment(line.strip())
        if not re.match(r"^-(?:\s|$)", s):
            break
        rest = s[1:].lstrip(" ")
        i += 1
        if rest == "":
            j = _next_content(lines, i)
            same_level_seq = j < len(lines) and _indent(lines[j]) == indent \
                and re.match(r"^-(?:\s|$)", lines[j].strip())
            if j < len(lines) and (_indent(lines[j]) > indent or same_level_seq):
                val, i = parse_node(lines, j, _indent(lines[j]))
                out.append(val)
            else:
                out.append(None)
            continue
        if _looks_like_pair(rest):
            # A compact mapping item: re-indent the first pair and swallow the
            # rest of the item's block, including blank lines inside scalars.
            sub = [" " * (indent + 2) + rest]
            pending, j = [], i
            while j < len(lines):
                l2 = lines[j]
                if _ignorable(l2):
                    pending.append(l2)
                    j += 1
                    continue
                if _indent(l2) <= indent:
                    break
                sub.extend(pending)
                pending = []
                sub.append(l2)
                j += 1
            val, _ = parse_map(sub, 0, indent + 2)
            out.append(val)
            i = j
            continue
        out.append(_scalar(rest))
    return out, i


def parse_node(lines, i, indent):
    if i >= len(lines):
        return None, i
    if re.match(r"^-(?:\s|$)", _strip_comment(lines[i].strip())):
        return parse_seq(lines, i, indent)
    return parse_map(lines, i, indent)


def parse_yaml(text):
    lines = text.split("\n")
    # A document marker is a column-0 line. An indented `---` is scalar data
    # (a shell heredoc inside a `run: |` block), never a marker.
    lines = [l for l in lines if not re.match(r"^---\s*(#.*)?$", l)]
    i = _next_content(lines, 0)
    if i >= len(lines):
        return {}
    val, _ = parse_node(lines, i, _indent(lines[i]))
    return val if isinstance(val, dict) else {}


def parse_workflow(path):
    try:
        return parse_yaml(path.read_text(errors="replace"))
    except YamlError:
        raise
    except Exception as exc:  # pragma: no cover - defensive
        raise YamlError(f"{path}: {exc}") from exc


# ----------------------------------------------------------------- expressions

# Context a local run genuinely does not have. Steps needing these are skipped.
NO_LOCAL_CONTEXT = ("secrets.", "inputs.", "vars.", "steps.", "needs.",
                    "github.event.", "github.token", "github.actor")

# Secrets the operator can hand the local run for real (issue #708). CI resolves
# `${{ secrets.* }}` on GitHub's side; locally there is no GitHub, and #701
# correctly blanks what cannot be resolved — but blanking also means a repo
# whose registry credential is env-var-backed can never pass `Get dependencies`
# here: the gate blanks the variable, pub demands it, and the run is red behind
# an infrastructure error. The operator running this gate HAS the value — the
# whole difference between local and CI — so it can be passed through:
#
#   LOCAL_CI_SECRET_PUB_ZUZU_TOKEN=… ./scripts/local_ci.sh    # direct value
#   LOCAL_CI_SECRETS="PUB_ZUZU_TOKEN" ./scripts/local_ci.sh   # ambient env
#
# A listed name with no ambient value is a misconfiguration: it is named at
# startup and the secret stays blanked, never guessed. Only NAMES are ever
# printed — a value reaches the step's environment and nothing else.
LOCAL_SECRETS = {}
SECRETS_MISSING = []   # LOCAL_CI_SECRETS names the ambient env cannot back
SECRETS_REAL = []      # secrets resolved from a supplied value, in use order
SECRETS_BLANKED = []   # secrets that resolved to "" for lack of a local value


def _collect_local_secrets():
    direct_prefix = "LOCAL_CI_SECRET_"
    for key, value in sorted(os.environ.items()):
        if key.startswith(direct_prefix):
            name = key[len(direct_prefix):]
            if name and value:
                LOCAL_SECRETS[name] = value
    listed = os.environ.get("LOCAL_CI_SECRETS", "")
    for name in (p.strip() for p in re.split(r"[,\s]+", listed)):
        if not name or name in LOCAL_SECRETS:
            continue
        value = os.environ.get(name, "")
        if value:
            LOCAL_SECRETS[name] = value
        else:
            SECRETS_MISSING.append(name)


_collect_local_secrets()


def local_secret(name):
    """The supplied value for secret `name`, or None.

    GitHub reads secret names case-insensitively (`${{ secrets.foo }}` resolves
    the secret stored as FOO), so a case-insensitive match is honoured after
    the exact one. The matched name travels with the value — the accounting
    records the name the operator supplied, not the reference's spelling.
    """
    if name in LOCAL_SECRETS:
        return name, LOCAL_SECRETS[name]
    upper = {k.upper(): (k, v) for k, v in LOCAL_SECRETS.items()}
    return upper.get(name.upper())


def record_real_secrets(hits):
    """Count (expression, supplied name) pairs whose value actually survives.

    Called where a resolved secret's value is really used — a run: body about
    to execute, an `env:` entry that survived into the child env of a step
    past every skip guard — so a secret resolved into a value that is then
    discarded (a sibling ref in the same entry left it unresolvable, a later
    env layer overrode the key, the step was skipped) is never reported as
    real (#708 review, dart_curl#76 review). First-use order.
    """
    for _e, supplied in hits:
        if supplied not in SECRETS_REAL:
            SECRETS_REAL.append(supplied)


def build_github(slug, branch, event, workflow_name, sha):
    return {
        "workspace": str(ROOT),
        "repository": slug,
        "repository_owner": slug.split("/")[0] if "/" in slug else "",
        "ref_name": branch,
        "ref": f"refs/heads/{branch}",
        "event_name": event,
        "workflow": workflow_name,
        "sha": sha,
        "run_id": "0",
        "run_number": "0",
        "run_attempt": "1",
        "server_url": "https://github.com",
        "api_url": "https://api.github.com",
    }


def _split_top(text, op):
    parts, depth, q, cur = [], 0, None, []
    i = 0
    while i < len(text):
        ch = text[i]
        if q:
            cur.append(ch)
            if ch == q:
                q = None
            i += 1
            continue
        if ch in "'\"":
            q = ch
            cur.append(ch)
            i += 1
            continue
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        if depth == 0 and text.startswith(op, i):
            parts.append("".join(cur).strip())
            cur = []
            i += len(op)
            continue
        cur.append(ch)
        i += 1
    if "".join(cur).strip():
        parts.append("".join(cur).strip())
    return parts


def resolve_ref(expr, ctx, unresolved):
    """Return the string value of a single `${{ … }}` ref, or None."""
    e = expr.strip()
    if e.startswith("github."):
        rest = e[len("github."):]
        if rest in ctx["github"]:
            return str(ctx["github"][rest])
        if rest.startswith("matrix."):
            key = rest[len("matrix."):]
            matrix = ctx.get("matrix") or {}
            if key in matrix:
                return str(matrix[key])
        unresolved.append(e)
        return None
    if e.startswith("matrix."):
        key = e[len("matrix."):]
        matrix = ctx.get("matrix") or {}
        if key in matrix:
            return str(matrix[key])
        unresolved.append(e)
        return None
    if e.startswith("runner."):
        rest = e[len("runner."):]
        if rest in ctx["runner"]:
            return str(ctx["runner"][rest])
        unresolved.append(e)
        return None
    if e.startswith("env."):
        name = e[len("env."):]
        for src in ctx["env_chain"]:
            if name in src:
                return str(src[name])
        unresolved.append(e)
        return None
    if e.startswith("secrets."):
        # An operator-supplied secret resolves FOR REAL (#708) — the probe
        # stays empty, so a step that would otherwise be skipped for GitHub
        # context runs, and an env: entry carries the value instead of "".
        name = e[len("secrets."):]
        resolved = local_secret(name)
        if resolved is not None:
            supplied, value = resolved
            # Being counted as real does NOT happen here (forklift#708 review):
            # a ref can resolve into a value whose entry is then blanked via
            # another ref, and the value is discarded. The promotion lives
            # where the resolved value survives — record_real_secrets().
            hits = ctx.get("secret_hits")
            if isinstance(hits, list):
                hits.append((e, supplied))
            return value
        if name not in SECRETS_BLANKED:
            SECRETS_BLANKED.append(name)
        unresolved.append(e)
        return None
    if any(e.startswith(p) for p in NO_LOCAL_CONTEXT):
        unresolved.append(e)
        return None
    unresolved.append(e)
    return None


def resolve_value(expr, ctx, unresolved):
    """A `${{ … }}` in a value position: refs and simple == / != comparisons."""
    e = expr.strip()
    if "&&" in e or "||" in e:
        unresolved.append(e)  # a fallback expression; not modelled
        return None
    for op in ("==", "!="):
        if op in e:
            left, _, right = e.partition(op)
            lv, rv = _atom(left, ctx, unresolved), _atom(right, ctx, unresolved)
            if lv is None or rv is None:
                return None
            return "true" if ((lv == rv) if op == "==" else (lv != rv)) else "false"
    return resolve_ref(e, ctx, unresolved)


def _atom(tok, ctx, unresolved):
    t = tok.strip()
    if len(t) >= 2 and t[0] == t[-1] and t[0] in "'\"":
        return t[1:-1]
    if t.startswith("${{") and t.endswith("}}"):
        t = t[3:-2].strip()
    if t in ("true", "false"):
        return t
    if t == "":
        return None
    if not re.match(r"^[A-Za-z_][\w.\-]*$", t):
        return t  # a bare literal (number, path, …)
    return resolve_ref(t, ctx, unresolved)


# A condition naming one of these controls its own status; every other
# condition carries GitHub's implicit `success()`.
STATUS_FN_RE = re.compile(r"\b(always|success|failure|cancelled)\s*\(")


def condition_text(value):
    """A workflow `if:` value as expression text.

    YAML reads `if: true` / `if: false` as Booleans. Handed to
    eval_condition raw, True crashes on `.strip()` and False is falsy, so the
    condition is skipped entirely and the step runs — the opposite verdict.
    """
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


def eval_condition(text, ctx, unresolved):
    """True / False / None (not modelled — the caller then skips the step)."""
    t = text.strip()
    if t.startswith("${{") and t.endswith("}}"):
        t = t[3:-2].strip()
    if t in ("always()", "!cancelled()", "true"):
        return True
    if t in ("false", "cancelled()"):
        return False
    if t == "success()":
        return ctx.get("job_ok", True)
    if t == "failure()":
        # At job scope the recorded prerequisite outcomes are the fact: a need
        # that FAILED makes failure() true, a need that was SKIPPED does not
        # (GitHub's failure() detects an actual ancestor failure). The key is
        # absent at step scope, where the job's own state decides.
        return ctx.get("job_failed", not ctx.get("job_ok", True))
    for op, fn in (("||", any), ("&&", all)):
        parts = _split_top(t, op)
        if len(parts) > 1:
            vals = [eval_condition(p, ctx, unresolved) for p in parts]
            if any(v is None for v in vals):
                return None
            return fn(vals)
    if t.startswith("!"):
        v = eval_condition(t[1:], ctx, unresolved)
        return None if v is None else (not v)
    for op in ("==", "!="):
        if op in t:
            left, _, right = t.partition(op)
            lv, rv = _atom(left, ctx, unresolved), _atom(right, ctx, unresolved)
            if lv is None or rv is None:
                return None
            return (lv == rv) if op == "==" else (lv != rv)
    v = _atom(t, ctx, unresolved)
    if v is None:
        return None
    return v not in ("", "false", "False", "0")


EXPR_RE = re.compile(r"\$\{\{\s*(.*?)\s*\}\}")


def expand(text, ctx, unresolved):
    if not isinstance(text, str):
        text = str(text)

    def repl(m):
        v = resolve_value(m.group(1), ctx, unresolved)
        return m.group(0) if v is None else v

    return EXPR_RE.sub(repl, text)


def has_expr(text):
    return isinstance(text, str) and EXPR_RE.search(text) is not None


def soft_setting(value, ctx):
    """A `continue-on-error:` setting as GitHub reads it: a Boolean.

    The setting may be an expression (`${{ false }}`), and a nonempty string
    is truthy in Python — that would silently soften a real failure. An
    expression this run cannot resolve does NOT soften: an unknown setting
    must never turn a red step advisory.
    """
    if isinstance(value, bool):
        return value
    if value is None:
        return False
    text = str(value).strip()
    if has_expr(text):
        m = re.match(r"^\$\{\{\s*(.*?)\s*\}\}$", text)
        inner = (m.group(1) if m else text).strip()
        if inner in ("true", "false"):
            return inner == "true"
        probe = []
        resolved = expand(text, ctx, probe)
        if probe or resolved == text:
            return False
        text = resolved.strip()
    return text.lower() == "true"


# --------------------------------------------------------- local apt equivalents

# A `sudo apt-get install` step cannot run on macOS. It is only honest to skip it
# if the INTENT is checked, so each package we know how to map gets a real local
# probe. An unknown package is a warning, never a silent pass and never a failure.
APT_EQUIVALENTS = {
    "libsqlite3-dev": ("sqlite3 development library", "sqlite3"),
    "libssl-dev": ("OpenSSL development library", "openssl"),
    "pkg-config": ("pkg-config", "pkg-config"),
    "build-essential": ("a C toolchain", "cc"),
    "libsecret-1-dev": ("libsecret (keyring)", "pkg-config"),
    "libwebkit2gtk-4.1-dev": ("WebKitGTK", None),
    "libgtk-3-dev": ("GTK 3", None),
    "sqlite3": ("sqlite3", "sqlite3"),
    "zlib1g-dev": ("zlib development library", None),
}


# ------------------------------------------------------- host environment facts

# The gate runs on the operator's own machine, beside up to three other agents
# (forklift#176), and three facts about THAT machine redden an otherwise green
# suite. None of them is a repository defect, so each is decided BEFORE the
# suite runs — and a fingerprint that still surfaces is reported under its class
# instead of being read as a code failure (arrrrny/forklift#941):
#
#   1. package:sqlite3's FFI loader opens `libsqlite3.so`, the DEV symlink. A
#      host carrying only the runtime package (`libsqlite3.so.0`) fails every
#      store-backed test with "Failed to load dynamic library 'libsqlite3.so'".
#   2. The ambient TMPDIR is shared: two concurrent gates delete each other's
#      `dart_test.kernel.*` cache mid-suite, and the suite reports 12 failures.
#   3. A full filesystem surfaces as `No space left on device` inside dozens of
#      tests instead of as the disk problem it is. And when it IS full, the
#      verdict names the stale `dart_test.kernel.*` parents that filled it
#      (arrrrny/forklift#990): on the Linux worker a 13 GB cache two days old
#      took `/` to 100% mid-publish and the verdict named only the watermark,
#      so the operator had to go hunting with `du` while the release was down.

# Headroom a run needs on the filesystems it writes to. Under it the gate
# refuses to start rather than turning a full disk into 42 "test failures".
DEFAULT_MIN_FREE_MB = 256

# How old a `dart_test.kernel.*` parent must be before the disk-full verdict
# names it as the culprit (arrrrny/forklift#990 ask 2). The gate is the
# sweeper's own — `sweep-dart-test-cache.sh` MAX_AGE_HOURS — so the report
# names exactly what that job would reclaim, never a cache belonging to a gate
# that is running right now. The report only NAMES: nothing here deletes, so
# the age can afford to be the conservative one.
DEFAULT_STALE_CACHE_HOURS = 24
KERNEL_CACHE_GLOB = "dart_test.kernel.*"

# How long a step may produce NO output before it is dead rather than slow
# (forklift#1845). Fifteen minutes is generous by design: `dart analyze`, a
# `pub get` resolving a big graph and a `cargo build` are all quiet for minutes
# on a loaded host, while the deadlock this bounds sat silent for 48. The
# window is output growth, never total duration — a step that keeps printing
# gets as long as it needs.
DEFAULT_STEP_IDLE_MINUTES = 15

# How long a killed step's tree gets between the TERM and the KILL pass, and how
# long the run waits for the tree to actually vanish before it reports. A
# deadlocked process ignores TERM by definition, so the KILL pass is the real
# one; the wait is what makes the verdict honest about what was left behind.
STEP_KILL_GRACE = 5.0
STEP_KILL_WAIT = 10.0

# Where a per-run TMPDIR may live, after the operator's own override and the
# ambient temp dir: a host whose /tmp is a small tmpfs can still run the gate.
TMPDIR_FALLBACKS = ("/tmp", "/var/tmp")

SQLITE_FFI_NAME = "libsqlite3.so"

# The fleet-scoping variables a sourced pool `.env` carries (#1837). A merge
# brief's §0 sources `.env` for POOL_URL / the pool bearer and then runs the
# gate in the same shell; `configuredIssueRepos()` is env-first, so
# DISPATCH_ISSUE_REPOS narrowed the fleet set under every step and the
# Departure tests went red on an unchanged tree. A gate decides a repo verdict
# from the repo, never from the operator's routing env: these are removed from
# the base environment before any step or expression context reads it. A
# workflow that declares one in its own `env:` still gets it, because the
# declared layers are applied on top afterwards.
#
# The criterion for membership is not this incident, it is the class: a
# variable belongs in the tuple when the pool checkout's `.env` sets it AND
# repo code reads it through `Platform.environment` at a seam a test can reach
# without an injected `env:`, so the operator's value can decide a repo-level
# verdict. `POOL_URL`, `WORKER_MACHINE` and `DISPATCH_ISSUE_LABELS` are the next
# candidates (`grep -rn '?? Platform.environment' lib` lists ~30 seams); they
# are absent here only because every suite injects `env:` at those seams today.
FLEET_SCOPING_ENV = ("DISPATCH_ISSUE_REPOS", "FLEET_REPOS_FILE")

# A `df` that answers nothing is retried before it is read as "no filesystem"
# (arrrrny/forklift#1822). The preflight runs at the START of a gate that this
# shared host drives with up to four agents at once, so a forked `df` answering
# EAGAIN once — or exiting with nothing printed — is a transient, not a machine
# without filesystems. One missed reading used to shrink `measured` silently and
# degrade the whole preflight (`--plan` printed no host fact at all, a real run
# died formatting a None free reading), so the probe retries.
#
# The retry spends ONE budget — the 30s window a single probe used to get — and
# hands each attempt whatever is left of it (#1822 review). Dividing that window
# per attempt would shrink the reading a slow-but-answering `df` needs, turning
# the loaded-host shape this retry exists for into a missing one, so only a FAST
# failure is what the next attempt is for; a probe that spends the whole window
# is the machine being busy and is not re-asked.
DISK_PROBE_ATTEMPTS = 3
DISK_PROBE_TOTAL = 30
DISK_PROBE_PAUSE = 0.2

# The failure fingerprints, asked in this order. Each names a fact about the
# machine the gate ran on, so each is reported under its own class.
#
# The FFI prefix is deliberately the BARE name: package:sqlite3's loader opens
# `libsqlite3.so` with no directory, so a path-qualified form (`/usr/lib/…`) is
# a different failure this class does not own — and a class that matched the
# path form would claim a message the loader never emits.
SQLITE_FFI_RE = re.compile(r"Failed to load dynamic library\s+'?"
                           + re.escape(SQLITE_FFI_NAME))
# Anchored to the collision signature, not to "any kernel path": the runner
# failing to OPEN a cache it expected to own is the shared-TMPDIR fact, while a
# path merely printed in a failure (the cache-sweep suite's own fixture names)
# is not. An unanchored match downgraded a real red in exactly the file that
# owns this vocabulary.
KERNEL_CACHE_RE = re.compile(
    r"(?:Cannot open file|Failed to load|PathNotFoundException)[^\n]*"
    r"dart_test\.kernel\.[A-Za-z0-9]{6,}")
DISK_FULL_RE = re.compile(r"No space left on device|errno\s*=\s*28\b")

# The classes a preflight cannot prevent yet that are never a repo defect: the
# suite died because of how the host is provisioned, not because of what the
# commit contains. `disk-full` is deliberately NOT here — a suite CAN eat a
# disk, so that red stays a red and only gets named.
LOCAL_ONLY_HOST_CLASSES = ("sqlite3-ffi", "shared-kernel-cache")

# What a host fact never produces: a failed ASSERTION. A capture that carries
# one beside the fingerprint is a mixed result and must stay red (review of
# #34) — e.g. a test that logs the SQLite loader error on purpose while
# another test fails an expectation.
ASSERTION_RE = re.compile(r"Expected:|Actual:|Which:|TestFailure|package:matcher")


def host_fingerprint(output):
    """`(class, sentence)` for the host fact a failure output carries, or None."""
    text = output or ""
    if SQLITE_FFI_RE.search(text):
        return ("sqlite3-ffi",
                "the host has no libsqlite3.so for package:sqlite3's FFI loader "
                "(install the sqlite3 runtime package, or let the preflight "
                "symlink it)")
    if KERNEL_CACHE_RE.search(text):
        return ("shared-kernel-cache",
                "a concurrent run deleted this gate's dart_test.kernel.* cache — "
                "the ambient TMPDIR was shared")
    if DISK_FULL_RE.search(text):
        return ("disk-full",
                "the filesystem filled up while the step ran")
    return None


def host_explains_failure(host, output):
    """True only when the fingerprint is the WHOLE failure evidence in `output`.

    A fingerprint alone is not proof it explains the nonzero exit: one log line
    from a host fact next to a genuinely failing expectation is a mixed
    capture. When an assertion marker survives outside the fingerprint's own
    lines, the step keeps its red and the fingerprint only names the host fact
    in the diagnostic.
    """
    if not host:
        return False
    own = {"sqlite3-ffi": SQLITE_FFI_RE,
           "shared-kernel-cache": KERNEL_CACHE_RE}.get(host[0])
    if own is None:
        return False
    return not any(ASSERTION_RE.search(line)
                   for line in (output or "").splitlines()
                   if not own.search(line))


def disk_free_kib(path, attempts=DISK_PROBE_ATTEMPTS, total=DISK_PROBE_TOTAL,
                  runner=None):
    """`(free KiB, mount point)` on the filesystem holding `path`, or None.

    A reading that fails is retried inside ONE budget (`total`, the window a
    single probe used to get), and each attempt is handed whatever is left of it
    — never a shrunken slice: a `df` that is slow rather than broken still
    answers on the attempt that has the time, and the retry is for the FAST
    failure (a forked `df` answering EAGAIN once, an empty answer). A probe that
    spends the whole window is the machine being busy, so it is not re-asked —
    and that is `TimeoutExpired`, the fact the attempt returned, never how long
    the child took to die (forklift#1842: a `df` starved of CPU closed the
    window before it could log that it was ever asked, so the rule silently did
    not hold). Treating a missing reading as "this path has no filesystem" used
    to degrade the whole preflight silently (arrrrny/forklift#1822). None still
    means unreadable — never "full", and never "empty".

    `runner` is the `subprocess.run` seam the contract tests drive: the same call
    shape, so a test decides the answer and the timing instead of racing the
    host's scheduler for both.
    """
    deadline = time.monotonic() + total
    for attempt in range(attempts):
        budget = deadline - time.monotonic()
        if budget <= 0:
            break
        try:
            reading = df_reading(path, budget, runner=runner)
        except subprocess.TimeoutExpired:
            break
        if reading is not None:
            return reading
        if attempt + 1 < attempts:
            time.sleep(DISK_PROBE_PAUSE * (attempt + 1))
    return None


def df_reading(path, timeout=DISK_PROBE_TOTAL, runner=None):
    """One `df -Pk` reading of `path`, or None when it cannot be read.

    `timeout` is the budget the caller has left, so a `df` that hangs spends that
    window instead of a fixed slice of it (#1822 review). A window SPENT is not
    an ordinary failure — it is this host being busy — so `TimeoutExpired` is
    re-raised for the caller to decide (#1842), while every other failure is an
    unreadable fact. `df -P` is POSIX and never wraps a long device name onto a
    second line, so the LAST row is the filesystem asked for: blocks, used,
    available, capacity, mountpoint. That is six columns — and `df` does NOT
    escape a space in a mount path, so the mount point is everything from the
    sixth on, never its last token: `one_per_filesystem` keys on this string,
    and two distinct `/Volumes/*…* Disk` mounts collapsing into `Disk` would
    drop a whole filesystem from the verdict (#1873 review).
    """
    runner = runner or subprocess.run
    try:
        out = runner(["df", "-Pk", str(path)], capture_output=True,
                     text=True, timeout=timeout).stdout
    except subprocess.TimeoutExpired:
        raise
    except Exception:
        return None
    rows = [ln for ln in out.split("\n") if ln.strip()]
    if len(rows) < 2:
        return None
    fields = rows[-1].split()
    if len(fields) < 4:
        return None
    try:
        mount = " ".join(fields[5:]) if len(fields) >= 6 else fields[-1]
        return int(fields[3]), mount
    except ValueError:
        return None


def tree_kib(path):
    """KiB a directory tree occupies, or None when it cannot be measured.

    `du -sk` is the same measurement the sweeper's log line uses, and it is
    only paid on the ABORT path (a handful of cache dirs, never the disk). A
    timeout is an unknown, not a zero: a 13 GB cache on a loaded host can
    outlast 60s, and reporting it as 0 would rank it last instead of first.
    """
    try:
        # No `--` separator: BSD `du` (macOS) does not accept one, and every
        # path here comes from an absolute glob, so it cannot read as an option.
        out = subprocess.run(["du", "-sk", str(path)],
                             capture_output=True, text=True,
                             timeout=60).stdout
    except Exception:
        return None
    fields = out.split()
    if not fields:
        return None
    try:
        return int(fields[0])
    except ValueError:
        return None


def stale_kernel_caches(max_age_hours=DEFAULT_STALE_CACHE_HOURS, limit=3):
    """`[(path, KiB, age_hours)]` for the biggest STALE kernel caches, biggest first.

    arrrrny/forklift#990 ask 2: the 13 GB that filled `/` on the Linux worker
    was a `dart_test.kernel.*` two days old, and the #941 verdict said only
    "disk full: / has 7M free, the gate needs 256M" — the operator still had
    to hunt the culprit by hand while a publish was down.

    Bounded twice over, because this runs on the abort path of a host that is
    already out of disk: the glob is anchored at the temp candidates (a
    handful of dirs, never a filesystem walk — the #395 rule) and `du` only
    descends the matched cache dirs. The age gate reads the cache dir's OWN
    mtime, exactly what the sweeper's kernel-cache pass reads, so "stale"
    means one thing fleet-wide.
    """
    cutoff = time.time() - max_age_hours * 3600
    found = []
    # Measure at most 4x the report size, biggest-uncertainties first: the
    # abort path runs on a host that is already out of disk, so the `du` that
    # feeds a `limit`-line report must not be paid once per stale cache
    # (#991 review — the 13 GB entry is exactly the one a `du` is slow on).
    max_probe = limit * 4
    for base in tmpdir_candidates():
        for path in sorted(glob.glob(os.path.join(base, KERNEL_CACHE_GLOB))):
            if len(found) >= max_probe:
                break
            try:
                stat = os.stat(path)
            except OSError:
                continue
            if not os.path.isdir(path) or stat.st_mtime > cutoff:
                continue
            kib = tree_kib(path)
            # A timeout/unknown is kept, not dropped: "too large to measure in
            # 60s" is itself the strongest signal an entry can carry, and the
            # sort below ranks it FIRST so the biggest culprit is never the
            # one that vanishes (#991 review).
            found.append((path, kib, (time.time() - stat.st_mtime) / 3600))
        if len(found) >= max_probe:
            break
    found.sort(key=lambda item: (item[1] is not None, -(item[1] or 0)))
    return found[:limit]


def watermark_kib():
    """`LOCAL_CI_MIN_FREE_MB` in KiB. A typo is a named error, never a default.

    The fleet's convention: an invalid value is reported, not silently replaced
    — a watermark that quietly fell back would let a full disk through as a red.
    """
    raw = (os.environ.get("LOCAL_CI_MIN_FREE_MB") or "").strip()
    if not raw:
        return DEFAULT_MIN_FREE_MB * 1024
    try:
        mb = int(raw)
    except ValueError:
        raise ValueError(f"LOCAL_CI_MIN_FREE_MB={raw!r} is not a whole number "
                         "of megabytes")
    if mb < 0:
        raise ValueError(f"LOCAL_CI_MIN_FREE_MB={mb} is negative")
    return mb * 1024


def tmpdir_candidates():
    """Temp dirs to choose a per-run TMPDIR from, best claim first."""
    out = []
    for name in ("LOCAL_CI_TMPDIR", "TMPDIR", "TEMP", "TMP"):
        value = (os.environ.get(name) or "").strip()
        if value:
            out.append(value)
    out.extend(TMPDIR_FALLBACKS)
    out.append(str(Path.home() / ".cache"))
    seen, paths = set(), []
    for path in out:
        absolute = os.path.abspath(path)
        if absolute not in seen and os.path.isdir(absolute):
            seen.add(absolute)
            paths.append(absolute)
    return paths


def one_per_filesystem(measured):
    """`(path, free, mount)` entries with ONE per filesystem, first claim winning.

    `/tmp` and `/var/tmp` are two directories on ONE filesystem on a
    single-volume host — macOS puts both on `/System/Volumes/Data`, Linux on `/`
    — so their two readings are one fact measured twice, and two `df -Pk` probes
    of one fact never agree to the byte while anything else on the host is
    writing. Ranking them against each other made the choice a coin flip that
    landed either way on an unchanged tree, reddening the nested/standalone
    invariant this same file asserts (arrrrny/forklift#1873).

    So the decision is made per MOUNT: the FIRST candidate on a mount speaks for
    it, so candidate order is what settles a tie — never which probe happened to
    read one megabyte more — and an explicit `LOCAL_CI_TMPDIR` still wins over
    the `/tmp`/`/var/tmp` fallbacks even when they share a volume. Only
    genuinely different filesystems compete on headroom, where the free-space
    difference is a real host fact instead of probe noise.
    """
    seen, kept = set(), []
    for item in measured:
        if item[2] in seen:
            continue
        seen.add(item[2])
        kept.append(item)
    return kept


def step_idle_seconds():
    """`LOCAL_CI_STEP_IDLE_MINUTES` in seconds; 0 disables the watchdog.

    Minutes like every other fleet budget, but a DECIMAL is accepted because
    that is the only way a test can drive the window in seconds without adding a
    second, test-only knob (forklift#1845). A value that is not a number, or is
    negative, is a named error — the same convention as the disk watermark: a
    budget that quietly fell back would let a hung gate burn the whole gate
    budget again, which is the defect this window exists for.
    """
    raw = (os.environ.get("LOCAL_CI_STEP_IDLE_MINUTES") or "").strip()
    if not raw:
        return DEFAULT_STEP_IDLE_MINUTES * 60.0
    try:
        minutes = float(raw)
    except ValueError:
        raise ValueError(f"LOCAL_CI_STEP_IDLE_MINUTES={raw!r} is not a number "
                         "of minutes (a decimal is allowed; 0 disables)")
    if minutes != minutes or minutes in (float("inf"), float("-inf")):
        raise ValueError(f"LOCAL_CI_STEP_IDLE_MINUTES={raw!r} is not a finite "
                         "number of minutes")
    if minutes < 0:
        raise ValueError(f"LOCAL_CI_STEP_IDLE_MINUTES={minutes:g} is negative")
    return minutes * 60.0


def sqlite3_search_dirs():
    """Where a sqlite3 runtime object may live, the operator's claim first.

    `LOCAL_CI_SQLITE_LIB_DIRS` is the documented override (a Nix store, a
    relocated sysroot); `LD_LIBRARY_PATH` is what the loader would already use.
    The multiarch directories are globbed rather than hardcoded: Debian and
    Ubuntu name them after the machine (`x86_64-linux-gnu`, `aarch64-linux-gnu`)
    and that list grows with every architecture.
    """
    dirs = []

    def add(path):
        if path and os.path.isdir(path) and path not in dirs:
            dirs.append(path)

    for name in ("LOCAL_CI_SQLITE_LIB_DIRS", "LD_LIBRARY_PATH"):
        for path in (os.environ.get(name) or "").split(os.pathsep):
            add(path.strip())
    for pattern in ("/usr/lib/*-linux-gnu*", "/lib/*-linux-gnu*",
                    "/usr/lib64", "/usr/lib", "/lib64", "/lib", "/usr/local/lib"):
        for path in sorted(glob.glob(pattern)):
            add(path)
    return dirs


def sqlite3_candidates(dirs):
    """`libsqlite3.so*` files in `dirs` — the un-suffixed one first, if any."""
    exact, versioned = [], []
    for directory in dirs:
        try:
            names = sorted(os.listdir(directory))
        except OSError:
            continue
        for name in names:
            path = os.path.join(directory, name)
            if name == SQLITE_FFI_NAME:
                exact.append(path)
            elif name.startswith(SQLITE_FFI_NAME + "."):
                versioned.append(path)
    return exact + versioned


def sqlite3_ffi_plan(search_dirs):
    """`("ok"|"remedy"|"gap"|"n-a", payload)` for package:sqlite3's FFI loader.

    The loader opens `libsqlite3.so` — the DEV symlink — so a host with the
    runtime package only has a versioned object no loader will find. When one IS
    there, a private symlink dir repairs it for every child step; when nothing
    is, there is nothing to point at and the gap is reported instead. The probe
    is the loader's own: `ctypes.CDLL` resolves exactly what Dart's
    `DynamicLibrary.open` would, so this is never a guess about a path.
    """
    try:
        ctypes.CDLL(SQLITE_FFI_NAME)
        return "ok", None
    except OSError:
        pass
    except Exception:
        return "n-a", None
    found = sqlite3_candidates(search_dirs)
    if found:
        return "remedy", found[0]
    if sys.platform.startswith("linux"):
        return "gap", None
    return "n-a", None   # macOS/Windows open a .dylib/.dll, not a .so


class HostPreflight:
    """What this host can do for the run — decided before any step runs (#941).

    The host decisions, one place: the per-run TMPDIR (never the caller's), the
    sqlite3 FFI remedy, the disk verdict, and the scrub of the pool checkout's
    fleet-scoping env (#1837). The rules themselves are the pure functions
    above; this class carries their outcome into the banner, the child
    environment and the failure classification, so a red can be named instead
    of guessed at.
    """

    def __init__(self, create=True):
        """`create=False` is the `--plan` mode: measure, never ABORT on the host.

        A dry run must not gain the exit-3 failure mode on a full disk, so the
        preflight reports what a real run WOULD attempt instead: the sqlite3
        state keeps the `remedy` it would try, and no fact is decided from a
        creation that could fail (`create` gates that, and nothing else — the
        per-run TMPDIR below is minted in both modes and reclaimed by the same
        atexit/signal path).
        """
        # The pool checkout's fleet-scoping env (#1837), scrubbed HERE once,
        # before any step or expression context is built, so every path sees
        # the environment a clean CI checkout has. `configuredIssueRepos()` is
        # env-first and a brief sources `.env` in the gate's own shell, so the
        # operator's routing value used to decide repo-level test verdicts.
        # Recorded first for the banner; a workflow's own `env:` layer is
        # applied later and still wins.
        #
        # INVARIANT: this is the only `HostPreflight` a process constructs, and
        # `main()` builds it before any step env is snapshotted. Nothing enforces
        # that here — a second construction would find the names already gone,
        # record `fleet_env = []`, and silently lose the correction — so the
        # pop below is paired with an idempotent filter where the child env is
        # actually built (`ctx_for`). Keep the two in step.
        self.fleet_env = [name for name in FLEET_SCOPING_ENV
                          if name in os.environ]
        for name in self.fleet_env:
            os.environ.pop(name, None)
        self.watermark = watermark_kib()
        (self.tmp_base, self.tmp_free, self.tmp_mount, self.verdict,
         self.measured) = self._plan_disk()
        # "Nothing answered" is a HOST FACT, never a silent default (#1822): a
        # `df` that measured nothing used to leave the plan with no host line at
        # all and a real run formatting `None // 1024`, so the banner has to say
        # which it was. A tight filesystem is NOT unmeasured — the verdict names
        # that one (`verdict is None` keeps it out), and the fact under test is
        # the BASE this run can promise: a host where only the checkout root
        # answered has none either, which is the same news (#1848).
        self.tmp_unmeasured = not self.tmp_base and self.verdict is None
        # The disk-full verdict names the watermark and the filesystem; on its
        # own that still left the operator hunting the 13 GB culprit by hand
        # (#990 ask 2). Measured only when the run is ALREADY aborting, so a
        # normal run never pays for a `du`.
        self.culprits = stale_kernel_caches() if self.verdict else []
        # A per-run dir INSIDE the chosen base, so the run owns one tree and one
        # cleanup: the base is shared (and may be the ambient TMPDIR itself, which
        # the run must never remove), while `tmpdir` dies with the run.
        #
        # The temp dir is decided BEFORE the sqlite plan (#1822): a real run has
        # to know where it may write before it can promise a symlink into it.
        self.tmpdir = None
        # A PLAN creates nothing: the wrapper TERMs a plan and the atexit
        # handler never runs, so `--plan` must not mkdtemp (review of #34).
        if not self.verdict and create:
            # A candidate that is readable but NOT writable must not sink the
            # run: the per-mount decision keeps one directory per filesystem,
            # so a configured-but-unwritable LOCAL_CI_TMPDIR can be the only
            # survivor while another candidate is usable. Try each in turn,
            # then the ambient temp dir; only then is it a host error.
            bases = ([self.tmp_base] if self.tmp_base else []) + tmpdir_candidates()
            for base in bases:
                try:
                    self.tmpdir = tempfile.mkdtemp(prefix="local_ci_", dir=base)
                    break
                except OSError:
                    continue
            if not self.tmpdir:
                try:
                    self.tmpdir = tempfile.mkdtemp(prefix="local_ci_")
                except OSError as exc:
                    raise ValueError(
                        "no writable temporary directory for this run "
                        f"({exc}) — set LOCAL_CI_TMPDIR to a writable path"
                    ) from exc
        self.sqlite_state, self.sqlite_payload = sqlite3_ffi_plan(
            sqlite3_search_dirs())
        self.remedy_dir = None
        if self.sqlite_state == "remedy" and self.tmpdir:
            self.remedy_dir = self._make_remedy()
        if self.sqlite_state == "remedy" and self.remedy_dir is None and create:
            # A real run never claims a remedy it could not deliver (#1822):
            # with no per-run temp dir, or a symlink that could not be made on a
            # full /tmp, the steps get NOTHING — so the fact falls to the honest
            # gap. The payload is KEPT so the line can name what it found. A plan
            # (`create=False`) keeps the remedy state: it reports the repair a
            # real run WOULD attempt, and only a run may turn an undelivered one
            # into the gap.
            self.sqlite_state = "gap"

    # ------------------------------------------------------------------ disk

    def _plan_disk(self):
        """`(tmp_base, free, mount, verdict, measured)` — the tightest filesystem.

        EVERY filesystem this run writes to is measured: the temp candidates and
        the checkout root. `.dart_tool` and every build artifact land in the
        checkout, so a full checkout root is a full run even when /tmp has room —
        the tighter filesystem names the verdict (FR-007). Measuring the root only
        when every temp candidate was already short is the bug #941 review caught:
        on a normal host the first candidate returns and the root is never read.

        A filesystem too small to be measured (no `df`, no readable mount) is not
        an opinion; an unreadable root is likewise skipped, never treated as full.
        `measured` says whether ANY path answered at all: it is the fact
        `unmeasured_note()` speaks about, and returning it keeps "nothing
        answered" apart from "nothing had room" — the same all-None tuple for two
        different host facts is what let the note make a claim about paths that
        did answer (#1822 review).
        """
        watermark = self.watermark
        # Every TEMP path this decision asked about, so "no temp filesystem
        # answered" can name what was probed instead of degrading silently
        # (#1822). The checkout root is deliberately not in this list: it is
        # not a temp candidate, and naming it beside "no temp filesystem
        # answered" claimed a failure for the one reading that DID come back.
        asked = list(tmpdir_candidates())
        self.probe_paths = asked or [str(ROOT)]
        measured = []
        for path in asked:
            m = disk_free_kib(path)
            if m is not None:
                measured.append((path, m[0], m[1]))
        root = disk_free_kib(str(ROOT))
        if root is not None:
            measured.append(("", root[0], root[1]))
        if not measured:
            return None, None, None, None, False
        # ONE entry per FILESYSTEM, first claim winning (arrrrny/forklift#1873):
        # /tmp and /var/tmp share a mount on this fleet's hosts, so ranking their
        # two readings of one fact against each other broke ties by probe noise.
        measured = one_per_filesystem(measured)

        # The tightest filesystem names the verdict, whatever its role.
        tightest = min(measured, key=lambda item: item[1])
        if tightest[1] < watermark:
            _, free, mount = tightest
            where = "the checkout root" if not tightest[0] else tightest[0]
            verdict = (f"disk full: {mount} has {free // 1024}M free, the gate "
                       f"needs {watermark // 1024}M ({where}) — free space, or "
                       "point LOCAL_CI_TMPDIR at a filesystem with headroom")
            return None, None, None, verdict, True
        # The temp base is the roomiest FILESYSTEM's first candidate with room:
        # a tight one still names the verdict, but the run writes to the base
        # with the most headroom — measured once per mount, so no candidate can
        # out-vote its own volume with a later reading (#1873). The checkout
        # root is measured for the VERDICT only (a full root is a full run,
        # FR-007) — it is never a temp home, and its reading carries the ""
        # sentinel the banner reads as "no base at all", so letting it win the
        # choice silenced the whole host line and fell back to the ambient temp
        # dir unannounced: on a loaded host the temp candidates' `df` probes are
        # the ones that starve, so root-only was a real shape (#1822's third
        # state, seen as a red gate on #1848).
        with_room = [item for item in measured
                     if item[0] and item[1] >= watermark]
        if not with_room:
            # Some filesystem answered, but no TEMP one did: there is no base
            # this run can promise, and `tmp_unmeasured` says so out loud.
            return None, None, None, None, True
        chosen = max(with_room, key=lambda item: item[1])
        return chosen[0], chosen[1], chosen[2], None, True

    # --------------------------------------------------------------- sqlite3

    def _make_remedy(self):
        """A private dir holding `libsqlite3.so` -> the versioned runtime object."""
        directory = os.path.join(self.tmpdir, "sqlite-ffi")
        try:
            os.makedirs(directory, exist_ok=True)
            os.symlink(self.sqlite_payload,
                       os.path.join(directory, SQLITE_FFI_NAME))
        except OSError:
            return None
        return directory

    # ------------------------------------------------------------------ edges

    @property
    def blocked(self):
        return self.verdict

    def unmeasured_note(self):
        """What "no filesystem could be measured" asked and got, in one clause."""
        return ("no temp filesystem answered `df -Pk` ("
                + ", ".join(self.probe_paths) + ")")

    def gap_sentence(self):
        """The sqlite3 gap fact, naming what it found when it found something.

        A gap has two shapes and they are not the same news: nothing to point at
        (a provisioning step), or an object that IS there but could not be
        symlinked (the remedy could not be delivered). #1822 caught the second
        shape being reported as the first, and the repair being claimed beside a
        `remedy_dir` of None.
        """
        if self.sqlite_payload:
            return (f"{SQLITE_FFI_NAME} does not resolve and the symlink remedy "
                    f"was NOT applied: {self.sqlite_payload} exists but no "
                    "per-run temp dir could hold it")
        return (f"{SQLITE_FFI_NAME} does not resolve and no "
                f"{SQLITE_FFI_NAME}.* exists — install the sqlite3 runtime "
                "package")

    def culprit_lines(self):
        """The stale kernel-cache parents behind a disk-full verdict (#990)."""
        lines = []
        for path, kib, hours in self.culprits:
            size = "size unknown" if kib is None else f"{kib // 1024}M"
            lines.append(f"  {YELLOW}culprit  : {path} {size}, last "
                         f"written {hours:.0f}h ago — a stale "
                         "dart_test.kernel.* parent "
                         f"(sweep-dart-test-cache.sh reclaims it){RESET}")
        return lines

    def plan_lines(self):
        """The host facts a real run WOULD apply, with no directory created.

        `--plan` is a dry run (forklift#941 review): it measures the host and
        says what a real run would do, but a full disk is not a plan failure —
        a plan that reports the plan is more useful than one that exits 3 on a
        machine that happens to be tight right now.
        """
        if self.verdict:
            lines = [f"  {YELLOW}disk     : {self.verdict} "
                     f"(a real run would abort){RESET}"] + self.culprit_lines()
            # A blocked report is what an operator pastes when asking why the
            # gate stopped, so it stays self-describing: the scrub is named
            # here too, not only on the path that goes on to run steps.
            fleet = self.fleet_env_note(planned=True)
            if fleet:
                lines.append(fleet)
            return lines
        lines = []
        if self.tmp_base:
            lines.append(f"  tmpdir   : {self.tmp_base} would hold a private "
                         f"per-run TMPDIR ({self.tmp_free // 1024}M free) — "
                         "created for a real run, not for a plan")
        elif self.tmp_unmeasured:
            # The consequence is the point: the run still gets a temp dir, it
            # just cannot promise one, so the line names what a real run gives
            # up instead of saying nothing at all (#1822, #1848).
            lines.append(f"  {YELLOW}tmpdir   : UNMEASURED — "
                         f"{self.unmeasured_note()}, so a real run would fall "
                         "back to the ambient temp dir with its free space "
                         f"unknown, instead of a private per-run TMPDIR{RESET}")
        if self.sqlite_state == "remedy":
            lines.append(f"  sqlite3  : {SQLITE_FFI_NAME} does not resolve; a "
                         f"real run would symlink {self.sqlite_payload}")
        elif self.sqlite_state == "ok":
            lines.append(f"  sqlite3  : {SQLITE_FFI_NAME} resolves for the FFI "
                         "loader")
        elif self.sqlite_state == "gap":
            lines.append(f"  {YELLOW}sqlite3  : GAP — {self.gap_sentence()}"
                         f"{RESET}")
        fleet = self.fleet_env_note(planned=True)
        if fleet:
            lines.append(fleet)
        return lines

    def fleet_env_note(self, planned=False):
        """The fleet-scoping scrub, named like the TMPDIR/sqlite3 host facts.

        Names only WHICH host variables were dropped from the base
        environment (#1837): a workflow's own `env:` layer is applied after
        the scrub and still wins, so this is a fact about the host, not about
        the workflow.
        """
        if not self.fleet_env:
            return None
        verb = "would not be inherited" if planned else "not inherited"
        return (f"  fleetenv : {', '.join(self.fleet_env)} {verb} from the "
                "host environment (a workflow's own env: still applies) — the "
                "pool checkout's .env must not decide a repo verdict (#1837)")

    def banner_lines(self):
        """The host facts this run applied, one line each (printed at startup)."""
        if self.verdict:
            lines = [f"  {YELLOW}disk     : {self.verdict}{RESET}"] + \
                self.culprit_lines()
            # Named on the blocked path as well: §4P's guidance is keyed on
            # seeing (or not seeing) this line in a gate's output, and a
            # `disk full:` report is the one an operator pastes.
            fleet = self.fleet_env_note()
            if fleet:
                lines.append(fleet)
            return lines
        lines = []
        if self.tmpdir and (self.tmp_unmeasured or self.tmp_free is None):
            # A real run with no measurable base: the ambient temp dir is the
            # only one left, and its headroom was never checked. Naming it is
            # the point — silence here is what let the same commit red on a
            # different test each gate run (#1822).
            lines.append(f"  {YELLOW}tmpdir   : {self.tmpdir} — UNMEASURED "
                         f"fallback, {self.unmeasured_note()}; the free space "
                         "this run needs could not be checked"
                         f"{RESET}")
        elif self.tmpdir:
            ambient = os.path.abspath(os.environ.get("TMPDIR") or "")
            note = ("" if self.tmp_base == ambient
                    else f"; the ambient TMPDIR ({os.environ.get('TMPDIR') or 'unset'}) "
                         "is not inherited")
            lines.append(f"  tmpdir   : {self.tmpdir} "
                         f"({self.tmp_free // 1024}M free) — private per-run "
                         f"TMPDIR{note}")
        if self.sqlite_state == "remedy":
            lines.append(
                f"  sqlite3  : {SQLITE_FFI_NAME} does not resolve; symlinked "
                f"{self.sqlite_payload} into {self.remedy_dir} and prepended to "
                "LD_LIBRARY_PATH for every step")
        elif self.sqlite_state == "ok":
            lines.append(f"  sqlite3  : {SQLITE_FFI_NAME} resolves for the FFI "
                         "loader")
        elif self.sqlite_state == "gap":
            lines.append(
                f"  {YELLOW}sqlite3  : GAP — {self.gap_sentence()}, so "
                "store-backed suites will die in the FFI loader"
                f"{RESET}")
        fleet = self.fleet_env_note()
        if fleet:
            lines.append(fleet)
        return lines

    def child_env(self, env):
        """`env` with this run's host decisions applied to every step.

        TMPDIR is FORCED, not defaulted: the caller's value is exactly what #941
        is about, and an operator's shell TMPDIR is a shared /tmp. TMP/TEMP are
        moved with it only when they were the same directory, so a workflow that
        deliberately pins them somewhere else is not overridden.
        """
        if self.tmpdir:
            ambient = os.environ.get("TMPDIR") or ""
            env["TMPDIR"] = self.tmpdir
            for alias in ("TMP", "TEMP"):
                if env.get(alias) and env.get(alias) == ambient:
                    env[alias] = self.tmpdir
        if self.remedy_dir:
            existing = (env.get("LD_LIBRARY_PATH") or "").strip()
            env["LD_LIBRARY_PATH"] = (
                self.remedy_dir + os.pathsep + existing if existing
                else self.remedy_dir)
        return env


# ------------------------------------------------- forbidden cache-clean steps

# A cache-destroying step has NO honest local equivalent: `flutter clean`
# wipes the flutter tool cache and an app repo's SPM-managed iOS dependencies,
# `flutter/dart pub cache clean` wipes the whole pub cache — 20–30 minutes of
# rebuild on the shared Intel Mac, and on app repos a nuked SPM plugin graph.
# These are HARD FORBIDDEN on the fleet (AGENTS.md), so the step is SKIPPED
# with the reason printed, never executed locally. CI keeps it: on a runner
# the checkout is disposable and the next step re-resolves everything a
# pure-Dart package needs (`pub get`).
# Ported from arrrrrny/zuraffa_ui#71 (PR #74, commit fc559cc) into the
# canonical copy — arrrrrny/forklift#1011 — so the fleet rollout cannot
# silently revert the guard in the repo that first ran into the incident.
FORBIDDEN_CLEAN_RE = re.compile(
    r"^\s*(?:sudo\s+)?(?:(?:flutter|dart)\s+pub\s+cache\s+clean|flutter\s+clean)"
    r"(?:\s+\S.*)?\s*$",
    re.I,
)


def forbidden_clean_commands(body):
    """The forbidden cache-clean commands a step body asks for, verbatim.

    Only a command with the destructive HEAD counts: `flutter clean` as its
    own step (or its own pipeline line) is the destructive act, trailing
    flags included — `flutter clean --verbose` wipes the same caches; a word
    like `clean` inside another command (`flutter test --plain-name clean`,
    `git clean -fdx`) is not.
    """
    out = []
    for argv in _shell_commands(body):
        if not argv:
            continue
        i = 0
        while i < len(argv) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", argv[i]):
            i += 1
        candidate = " ".join(argv[i:])
        if FORBIDDEN_CLEAN_RE.match(candidate):
            out.append(candidate)
    return out


# ------------------------------------------------------- cargo cross targets

# A `cargo … --target <triple>` step needs a toolchain that carries that
# target's standard library. Homebrew's standalone rust ships no cross targets,
# so the step dies with "can't find crate for `core`" — a fact about the HOST's
# toolchain, not about the repository. CI installs a rustup toolchain WITH the
# target (dtolnay/rust-toolchain), so the local run asks the same question the
# apt steps ask: is there a local toolchain that can do this? If yes, use it;
# if no, skip the step with the reason printed — never a red gate that says
# nothing about the repo.
# A rust target triple always carries a dash — `wasm32-wasip2`,
# `x86_64-apple-darwin`, `aarch64-unknown-linux-gnu`. A `--target` value
# without one is not a rust target at all (it belongs to some other tool that
# happens to use the same flag), and reading it as a cross target would skip a
# build that has to run.
TARGET_TRIPLE_RE = re.compile(r"^[A-Za-z0-9_]+-[A-Za-z0-9_.-]+$")

CARGO_COMMANDS = ("cargo", "rustc")


def _strip_shell_comment(line):
    """`line` without its trailing shell comment.

    A commented-out command asks for nothing: reading its `--target` would
    skip a step whose real work is still to be done.
    """
    out = []
    quote = None
    for i, ch in enumerate(line):
        if quote:
            out.append(ch)
            if ch == quote:
                quote = None
            continue
        if ch in ("'", '"'):
            quote = ch
            out.append(ch)
            continue
        if ch == "#" and (i == 0 or line[i - 1] in " \t;&|()"):
            break
        out.append(ch)
    return "".join(out)


def _shell_commands(body):
    """The individual shell commands in `body`, as argv lists.

    Backslash continuations are joined first, so a `--target` that sits on a
    line of its own is read together with the cargo command it belongs to.
    Comments are stripped before the line is split into commands, so a
    commented-out cargo command names no target.
    """
    text = re.sub(r"\\\s*\n", " ", body)
    commands = []
    for line in text.split("\n"):
        line = _strip_shell_comment(line)
        if not line.strip():
            continue
        try:
            lexer = shlex.shlex(line, posix=True, punctuation_chars=True)
            lexer.whitespace_split = True
            lexer.commenters = ""
            tokens = list(lexer)
        except ValueError:
            tokens = line.split()
        current = []
        for token in tokens:
            if token in ("&&", "||", ";", "|", "&"):
                if current:
                    commands.append(current)
                current = []
            else:
                current.append(token)
        if current:
            commands.append(current)
    return commands


def _apt_commands(body):
    """The apt/apt-get argv lists in `body`, read from COMMAND HEADS only.

    A comment that mentions apt (`# apt-get is not needed here`) is not a
    command: the raw-body search once classified a test block as an apt block
    and skipped the test (review of #34).
    """
    found = []
    for argv in _shell_commands(body):
        argv = list(argv)
        while argv and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", argv[0]):
            argv.pop(0)
        while argv and argv[0] in ("sudo", "env"):
            argv.pop(0)
        if argv and os.path.basename(argv[0]) in ("apt", "apt-get"):
            found.append(argv)
    return found


def _standalone_apt_install(body):
    """True when every command in `body` is apt or a trivial wrapper.

    Only then does probing the packages cover the block. `echo`/`export`/`set`
    are the usual preamble around an install; anything else (a test, a build)
    means the block does real work that a package probe would silently drop.
    """
    allowed = {"apt", "apt-get", "echo", "true", ":", "export", "set", "printf"}
    commands = _shell_commands(body)
    if not commands:
        return False
    for argv in commands:
        argv = list(argv)
        while argv and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", argv[0]):
            argv.pop(0)
        while argv and argv[0] in ("sudo", "env"):
            argv.pop(0)
        if argv and os.path.basename(argv[0]) not in allowed:
            return False
    return True


def _leading_assignments(argv, env):
    """`env` updated with the `NAME=value` words that lead `argv`."""
    for word in argv:
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", word)
        if not m:
            break
        env[m.group(1)] = m.group(2)
    return env


def _expand_word(word, env):
    """`word` with `$VAR`/`${VAR}` replaced from `env` (unknown names stay)."""
    def repl(m):
        return env.get(m.group(1) or m.group(2), m.group(0))
    return re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)",
                  repl, word)


def _cargo_argv(argv):
    """The argv of the cargo/rustc command in `argv` (None when there is none).

    Only the command's OWN flags count: a `--target` that belongs to another
    program on the same line (`cargo build && ./deploy --target staging`) is
    that program's flag, not a rust cross target.
    """
    i = 0
    while i < len(argv) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", argv[i]):
        i += 1
    if i >= len(argv):
        return None
    command = os.path.basename(argv[i])
    if command in CARGO_COMMANDS:
        return argv[i + 1:]
    if command == "rustup":
        # `rustup run <toolchain> cargo build …` — the cargo command is in there
        for j in range(i + 1, len(argv)):
            if os.path.basename(argv[j]) in CARGO_COMMANDS:
                return argv[j + 1:]
    return None


def cargo_cross_targets(body):
    """The cross targets the cargo/rustc commands in `body` ask for."""
    targets = []
    env = {}
    for argv in _shell_commands(body):
        env = _leading_assignments(argv, env)
        args = _cargo_argv(argv)
        if args is None:
            continue
        for i, arg in enumerate(args):
            if arg == "--target" and i + 1 < len(args):
                value = args[i + 1]
            elif arg.startswith("--target="):
                value = arg[len("--target="):]
            else:
                continue
            value = _expand_word(value, env)
            if not TARGET_TRIPLE_RE.match(value):
                continue
            targets.append(value)
    return list(dict.fromkeys(targets))


# The probe runs on every step of every job, so the answers it needs from the
# host are asked once and remembered: the toolchain on PATH does not change
# while the gate runs.
_HOST_CACHE = {}


def rustc_exe():
    """The rustc on PATH (None when there is none)."""
    if "rustc" not in _HOST_CACHE:
        _HOST_CACHE["rustc"] = shutil.which("rustc")
    return _HOST_CACHE["rustc"]


def cargo_exe():
    """The cargo on PATH (None when there is none)."""
    if "cargo" not in _HOST_CACHE:
        _HOST_CACHE["cargo"] = shutil.which("cargo")
    return _HOST_CACHE["cargo"]


def rustc_sysroot():
    """The sysroot of the rustc on PATH (empty when there is none)."""
    if "sysroot" in _HOST_CACHE:
        return _HOST_CACHE["sysroot"]
    exe = rustc_exe()
    if not exe:
        _HOST_CACHE["sysroot"] = ""
        return ""
    try:
        out = subprocess.run([exe, "--print", "sysroot"],
                             capture_output=True, text=True, timeout=60)
        value = (out.stdout or "").strip().split("\n")[0].strip()
    except Exception:
        value = ""
    _HOST_CACHE["sysroot"] = value
    return value


def carries_target(sysroot, target):
    """True when `sysroot` holds the standard library for `target`."""
    if not sysroot:
        return False
    return (Path(sysroot) / "lib" / "rustlib" / target / "lib").is_dir()


def rustup_home():
    """The rustup home on this host. RUSTUP_HOME wins, as it does for rustup."""
    if "rustup_home" in _HOST_CACHE:
        return _HOST_CACHE["rustup_home"]
    env = os.environ.get("RUSTUP_HOME")
    if env:
        _HOST_CACHE["rustup_home"] = env
        return env
    for exe in (shutil.which("rustup"),
                os.path.expanduser("~/.cargo/bin/rustup")):
        if not exe or not os.path.exists(exe):
            continue
        try:
            out = subprocess.run([exe, "show", "home"],
                                 capture_output=True, text=True, timeout=60)
        except Exception:
            continue
        home = (out.stdout or "").strip()
        if home:
            _HOST_CACHE["rustup_home"] = home
            return home
    default = os.path.expanduser("~/.rustup")
    value = default if os.path.isdir(default) else ""
    _HOST_CACHE["rustup_home"] = value
    return value


def rustup_proxy_dir():
    """The directory holding rustup's PROXY binaries (cargo, rustc, rustup).

    The proxy is what implements `cargo +<toolchain>` and honours
    RUSTUP_TOOLCHAIN. A toolchain's own `bin` holds the REAL cargo, which
    knows about neither — putting that on PATH breaks `cargo +<toolchain>`.
    """
    if "proxy_dir" in _HOST_CACHE:
        return _HOST_CACHE["proxy_dir"]
    value = ""
    for exe in (shutil.which("rustup"),
                os.path.expanduser("~/.cargo/bin/rustup")):
        if not exe or not os.path.exists(exe):
            continue
        directory = os.path.dirname(os.path.abspath(exe))
        if os.path.exists(os.path.join(directory, "cargo")):
            value = directory
            break
    _HOST_CACHE["proxy_dir"] = value
    return value


def rustup_default_toolchain():
    """The toolchain rustup would pick by default (RUSTUP_TOOLCHAIN wins)."""
    if "default_toolchain" in _HOST_CACHE:
        return _HOST_CACHE["default_toolchain"]
    value = (os.environ.get("RUSTUP_TOOLCHAIN") or "").strip()
    if not value:
        home = rustup_home()
        settings = Path(home) / "settings.toml" if home else None
        if settings and settings.is_file():
            found = re.search(r'^\s*default_toolchain\s*=\s*"([^"]+)"',
                              settings.read_text(errors="replace"), re.M)
            if found:
                value = found.group(1)
    _HOST_CACHE["default_toolchain"] = value
    return value


def toolchain_is(name, wanted):
    """True when the installed toolchain `name` is the `wanted` one."""
    if not wanted:
        return False
    return name == wanted or name.startswith(wanted + "-")


def rustup_toolchains():
    """(name, root) of every installed rustup toolchain."""
    home = rustup_home()
    if not home:
        return []
    root = Path(home) / "toolchains"
    if not root.is_dir():
        return []
    return [(t.name, str(t)) for t in sorted(root.iterdir()) if t.is_dir()]


def rustup_toolchain_carrying(target):
    """(name, root) of an installed rustup toolchain that carries `target`."""
    for name, root in rustup_toolchains():
        if carries_target(root, target):
            return name, root
    return None, None


def select_toolchain(targets, pinned=None):
    """The installed toolchain that carries EVERY target, most specific first.

    The toolchain the workflow pins wins over rustup's default, which wins
    over "any toolchain that happens to have the target": a local build on a
    different compiler than CI's is a silent difference, so the choice is
    made the way CI makes it.

    Returns (name, root, others) — `others` are the other toolchains that
    carry every target too, so the note can say the choice was not the only
    possible one.
    """
    candidates = rustup_toolchains()
    if not candidates:
        return None, None, []
    default = rustup_default_toolchain()

    def rank(item):
        name = item[0]
        if toolchain_is(name, pinned):
            return 0
        if toolchain_is(name, default):
            return 1
        return 2

    ordered = sorted(candidates, key=rank)
    carrying = [(name, root) for name, root in ordered
                if all(carries_target(root, t) for t in targets)]
    if not carrying:
        return None, None, []
    name, root = carrying[0]
    return name, root, [n for n, _ in carrying[1:]]


# -------------------------------------------------------------- toolchain uses

# `uses:` action -> (tool, version-keys, version args). The action is not run;
# instead the local tool is asserted to exist and its version is compared with
# the version the workflow pins.
TOOLCHAIN_ACTIONS = (
    ("setup-dart", "dart", ("sdk", "dart-version", "version"), ("--version",)),
    ("flutter-action", "flutter", ("flutter-version", "version"), ("--version",)),
    ("setup-node", "node", ("node-version", "node-version-file"), ("--version",)),
    ("pnpm/action-setup", "pnpm", ("version",), ("--version",)),
    ("setup-python", "python3", ("python-version",), ("--version",)),
    ("setup-go", "go", ("go-version",), ("version",)),
    ("setup-java", "java", ("java-version", "distribution"), ("-version",)),
    ("setup-dotnet", "dotnet", ("dotnet-version",), ("--version",)),
    ("setup-ruby", "ruby", ("ruby-version",), ("--version",)),
    ("setup-bun", "bun", ("bun-version",), ("--version",)),
    ("setup-swift", "swift", ("swift-version",), ("--version",)),
    ("rust-toolchain", "cargo", ("toolchain",), ("--version",)),
    ("setup-php", "php", ("php-version",), ("--version",)),
)

NOOP_ACTIONS = ("actions/checkout", "actions/cache", "cache/", "upload-artifact",
                "download-artifact", "actions/setup-", "softprops/action-gh-release",
                "actions/github-script", "codecov/", "docker/", "docker/build-push")


class Outcome:
    def __init__(self):
        self.ran = self.checked = 0
        self.targets = 0  # verified rust cross targets — counted apart from steps
        self.skipped, self.advisory, self.failed = [], [], []
        self.local_only = []
        # Steps killed for going silent (forklift#1845): neither passed nor red,
        # so they are counted apart and the run reports "no verdict" (exit 4).
        self.hung = []


class Runner:
    def __init__(self, workflow_path, doc, args):
        self.path = workflow_path
        self.doc = doc
        self.args = args
        self.out = Outcome()
        self.job_ok = True
        # job-level continue-on-error (#775): in GitHub Actions it tolerates
        # the failure of every step in the job — the job reports red, only the
        # run stays green. fail() inherits it as the default for each step's
        # advisory decision.
        self.job_continue = False
        # an unsoftened step failed in this job (#780 review): a failure CI
        # does not record as a successful step — a job-level soft-gate's step
        # or a hard one — fails the job, so its later implicit-success steps
        # are skipped. A step-level continue-on-error failure is recorded as
        # success in CI and does NOT count here.
        self.job_unsoftened = False
        # …and WHY it is unsoftened: a hung step stops the job too, but nothing
        # failed, so the skip reason must not claim a failure (#1848 review).
        self.job_cut_short = False
        self.stopped = False
        self.current_ctx = None
        # Seconds of silence after which a step is hung (#1845). `run()` sets it
        # from LOCAL_CI_STEP_IDLE_MINUTES; the default here keeps a Runner built
        # by a test harness from running the gate with the watchdog off.
        self.step_idle = DEFAULT_STEP_IDLE_MINUTES * 60.0
        self.absent_prefixes = ci_absent_prefixes()
        self.pinned_toolchain = None
        self.run_started = time.time()
        self.job_deadline = None
        self.job_timeout_min = None
        self.job_stop_reason = None
        # The host preflight of this run (forklift#941), attached by run() once
        # the disk verdict is known. None on a --list run, which never steps.
        self.host = None

    # ------------------------------------------------------------ job plumbing

    def run(self):
        wf_env = self.doc.get("env") or {}
        jobs = self.doc.get("jobs") or {}
        if not isinstance(jobs, dict) or not jobs:
            sys.exit("local_ci.sh: the workflow declares no jobs")

        selected = list(jobs.items())
        if self.args.get("job"):
            selected = [(k, v) for k, v in selected if k == self.args["job"]]
            if not selected:
                sys.exit(f"local_ci.sh: no job {self.args['job']!r} "
                         f"(have: {', '.join(jobs)})")
        else:
            order = job_order(jobs)
            selected = [(k, jobs[k]) for k in order]

        # GitHub's default prerequisite check (docs: "needs"): a job runs only
        # when every job it needs SUCCEEDED. Ordering alone does not express
        # that. An explicit status function in the job's `if:` (always(),
        # failure(), cancelled()) overrides the default. A need this run did
        # not execute (--job) is unknown, never assumed failed.
        outcomes = {}
        for job_id, job in selected:
            if self.stopped:
                break
            needs = job.get("needs") if isinstance(job, dict) else None
            if isinstance(needs, str):
                needs = [needs]
            needs = needs or []
            recorded = {n: outcomes[n] for n in needs if n in outcomes}
            needs_ok = all(o == "success" for o in recorded.values())
            # A prerequisite that was SKIPPED blocks an ordinary dependent
            # exactly like a failed one, but `failure()` must not read it as an
            # ancestor failure (review of #34) — the two facts are kept apart.
            needs_failed = any(o == "failure" for o in recorded.values())
            cond = str(job.get("if", "") or "") if isinstance(job, dict) else ""
            if recorded and not needs_ok and not STATUS_FN_RE.search(cond):
                self.skip_job(job_id, "needs " + ", ".join(
                    f"{n}={recorded[n]}" for n in needs if n in recorded))
                outcomes[job_id] = "skipped"
                continue
            outcomes[job_id] = self.run_job(job_id, job, wf_env, needs_ok,
                                           needs_failed)

    def run_job(self, job_id, job, wf_env, needs_ok=True, needs_failed=False):
        if not isinstance(job, dict):
            self.skip_job(job_id, "job is not a mapping")
            return "skipped"
        if job.get("uses"):
            self.skip_job(job_id, f"reusable workflow call ({job['uses']})")
            return "skipped"
        matrix = (job.get("strategy") or {}).get("matrix")
        combos = expand_matrix(matrix, self.base_ctx(None))
        if combos is None:
            self.skip_job(job_id, "strategy.matrix is dynamic — could not be expanded")
            return "skipped"
        results = [self.run_combo(job_id, job, wf_env, combo, needs_ok,
                                  needs_failed)
                   for combo in combos]
        if "failure" in results:
            return "failure"
        if "success" in results:
            return "success"
        return "skipped"

    def run_combo(self, job_id, job, wf_env, combo, needs_ok=True,
                  needs_failed=False):
        label = job_id if not combo else f"{job_id} [matrix: " + ", ".join(
            f"{k}={v}" for k, v in combo.items()) + "]"
        # `if: false` is a condition, not an absent key; and at job scope
        # success() is the needs check, so evaluate the condition against it
        # rather than against whatever the previous job left in self.job_ok.
        if "if" in job and job["if"] is not None:
            cond = condition_text(job["if"])
            probe = []
            job_ctx = self.ctx_for(wf_env, {}, {}, combo)
            job_ctx["job_ok"] = needs_ok
            job_ctx["job_failed"] = needs_failed
            verdict = eval_condition(cond, job_ctx, probe)
            if verdict is not True:
                self.skip_job(label, f"if: {cond}" +
                              ("" if verdict is None else " (false for this run)"))
                return "skipped"

        runs_on = job.get("runs-on")
        probe = []
        if has_expr(str(runs_on)):
            runs_on = expand(str(runs_on), self.ctx_for(wf_env, {}, {}, combo), probe)
        runs_on = str(runs_on or "")
        if runs_on.startswith("windows"):
            self.skip_job(label, f"runs-on: {runs_on} — a Windows runner cannot be "
                                 "reproduced on this host")
            return
        if runs_on.startswith("macos-") and sys.platform != "darwin":
            self.skip_job(label, f"runs-on: {runs_on} — INCONCLUSIVE-OFF-PLATFORM "
                                 f"(host is {sys.platform})")
            return

        print(f"\n{BRIGHT}▶ job {label}{RESET}")
        if runs_on and not runs_on.startswith(("ubuntu-", "macos-")):
            print(f"  {YELLOW}note{RESET} runs-on: {runs_on} (running on this host anyway)")
        if job.get("container"):
            image = job["container"]
            if isinstance(image, dict):
                image = image.get("image", "?")
            print(f"  {YELLOW}note{RESET} CI runs this job in container {image}; "
                  "this run uses the host toolchain")

        job_env = job.get("env") or {}
        defaults = ((job.get("defaults") or {}).get("run") or {})
        self.job_run_defaults = defaults
        wf_defaults = ((self.doc.get("defaults") or {}).get("run") or {})
        job_wd = (defaults.get("working-directory")
                  or wf_defaults.get("working-directory") or "")
        steps = job.get("steps") or []
        if not isinstance(steps, list):
            self.skip_job(label, "steps is not a list")
            return
        self.job_ok = True
        self.job_continue = soft_setting(job.get("continue-on-error"),
                                        self.ctx_for(wf_env, {}, {}, combo))
        self.job_unsoftened = False
        self.job_cut_short = False
        self.job_stop_reason = None
        self.pinned_toolchain = None
        try:
            self.job_timeout_min = (float(job["timeout-minutes"])
                                    if job.get("timeout-minutes") is not None
                                    else None)
        except (TypeError, ValueError):
            self.job_timeout_min = None
        # GitHub cancels a job at timeout-minutes; a stalled child must not
        # outlive that deadline locally either.
        self.job_deadline = (time.monotonic() + self.job_timeout_min * 60
                             if self.job_timeout_min else None)
        for n, step in enumerate(steps, 1):
            if self.stopped:
                # A run stopped by a failure never finishes this job; its
                # result is not a success for a dependent job.
                return "failure"
            if (self.job_deadline is not None
                    and time.monotonic() >= self.job_deadline):
                # The deadline can expire BETWEEN steps (or a previous step
                # can leave it expired under --keep-going): no further step
                # may launch. Record the timeout once, then stop this job's
                # loop exactly as a cancelled CI job does (review of #34).
                if not self.job_cut_short:
                    head = (f"[{job_id} {n}/{len(steps)}] "
                            + (step_label(step) if isinstance(step, dict) else ""))
                    self.job_timed_out(head)
                break
            if self.job_cut_short:
                # The idle watchdog or the deadline killed a step: CI would
                # have cancelled this job, so no later step may run even when
                # --keep-going keeps the RUN alive for independent jobs
                # (review of #34).
                break
            if not isinstance(step, dict):
                # An unreadable step is not "nothing to do": silently
                # continuing let the gate pass without running it (a quoted
                # key used to parse as a string, review of #34).
                self.fail(f"[{job_id} {n}/{len(steps)}] (invalid step entry)",
                          "a step must be a mapping", None)
                continue
            self.run_step(job_id, step, n, len(steps), wf_env, job_env, job_wd, combo)
        # A job-level continue-on-error makes GitHub record the job as
        # success even when a step failed; a plain failed job does not.
        return "success" if (self.job_ok or self.job_continue) else "failure"

    def ctx_for(self, wf_env, job_env, step_env, combo):
        final = {}
        chain = []
        # An `env:` value that resolves to an unresolvable expression must NOT
        # reach the child environment as its literal text. A `run:` body gets
        # that treatment already (the step is skipped on `probe`), but `env:`
        # is expanded here with the probe discarded — so
        # `PUB_ZUZU_TOKEN: ${{ secrets.X }}` used to be exported verbatim, and
        # `dart pub` then read the literal as the credential and rejected it
        # ("not a valid Bearer token") on a tree that is green in CI.
        #
        # The variable is kept and set to the EMPTY string, not dropped
        # (forklift#701 review): GitHub resolves an undefined secret to `""`,
        # so in CI the variable is present-but-empty. Dropping it makes a step
        # under `set -u` / `${VAR:?}` fail locally while passing in CI — the
        # same inversion, one layer down. A value mixing literal text with the
        # expression (`Bearer ${{ secrets.X }}`) becomes `Bearer ` in CI, which
        # is what stripping the expression yields here.
        unresolved = {}
        secret_env_hits = {}
        for layer in (wf_env, job_env, step_env):
            for k, v in (layer or {}).items():
                ctx = self.base_ctx(combo)
                ctx["env_chain"] = [final] + chain
                hits = []
                ctx["secret_hits"] = hits
                probe = []
                value = expand(v, ctx, probe) if isinstance(v, str) else v
                if probe:
                    unresolved[k] = probe[0]
                    final[k] = EXPR_RE.sub("", v) if isinstance(v, str) else ""
                    # the winner is blanked — a secret it resolved can never
                    # reach the child through this key
                    secret_env_hits.pop(k, None)
                else:
                    final[k] = value
                    unresolved.pop(k, None)
                    # the entry holds real, locally supplied secret(s) (#708).
                    # Claimed here and not in resolve_ref: a ref resolved into
                    # an entry that is blanked via a sibling ref never reaches
                    # the environment. Every expression in the value is named,
                    # not just the first. NOT promoted here (dart_curl#76
                    # review): a later layer may still override the key with a
                    # literal, and the step's `if:` may skip it before any
                    # child materializes the env — the hits are kept per key,
                    # last layer wins, and run_step promotes them where the
                    # child env is final.
                    secret_env_hits[k] = hits
            chain.append(dict(final))
        all_env = dict(os.environ)
        # The fleet-scoping scrub again, at the one place a step's environment
        # is snapshotted (#1837 review): `HostPreflight.__init__` pops the names
        # once, and this filter makes that result idempotent — a second
        # preflight construction, or a module-level read that took its snapshot
        # at import, cannot quietly hand the operator's routing env to a child.
        # A workflow that DECLARES the variable is untouched: the declared layer
        # is applied immediately after and still wins.
        for name in FLEET_SCOPING_ENV:
            if name not in final:
                all_env.pop(name, None)
        all_env.update({k: str(v) for k, v in final.items() if v is not None})
        ctx = self.base_ctx(combo, env_chain=[final, dict(os.environ)],
                            environ=all_env)
        ctx["unresolved_env"] = unresolved
        secret_env_hits = {k: h for k, h in secret_env_hits.items() if h}
        ctx["secret_env"] = {k: ", ".join(e for e, _ in h)
                             for k, h in secret_env_hits.items()}
        ctx["secret_env_hits"] = secret_env_hits
        return ctx

    def base_ctx(self, combo, env_chain=None, environ=None):
        # GitHub's own name for this platform, so `if: runner.os == 'macOS'`
        # steps behave here exactly as they would on a macOS runner.
        runner_os = {"darwin": "macOS"}.get(sys.platform, "Linux")
        return {
            "github": self.github,
            "runner": {"os": runner_os, "arch": "ARM64" if platform.machine() == "arm64" else "X64",
                       "temp": self.runner_temp, "tool_cache": self.runner_temp},
            "matrix": combo or {},
            "env_chain": env_chain or [dict(os.environ)],
            "environ": environ or dict(os.environ),
            "job_ok": self.job_ok,
        }

    # ------------------------------------------------------------- step runner

    def run_step(self, job_id, step, n, total, wf_env, job_env, job_wd, combo):
        label = step_label(step)
        head = f"[{job_id} {n}/{total}] {label}"
        ctx0 = self.ctx_for(wf_env, job_env, {}, combo)

        if "if" in step and step["if"] is not None:
            cond = condition_text(step["if"])
            # GitHub applies an implicit success() to every condition that
            # names no status function: after an unsoftened failure the step
            # is skipped even though its own expression would be true.
            # always() / failure() / cancelled() keep their own meaning.
            if self.job_unsoftened and not STATUS_FN_RE.search(cond):
                self.skip(head, f"if: {cond} (implicit success() is false — "
                                "the job already has a failed step)")
                return
            probe = []
            verdict = eval_condition(cond, ctx0, probe)
            if verdict is not True:
                why = f"if: {cond}" + ("" if verdict is None else " (false)")
                self.skip(head, why)
                return
        elif self.job_unsoftened:
            # CI-fidelity (forklift#780 review): after an unsoftened failed
            # step the job has failed, and a step WITHOUT an `if:` carries an
            # implicit `if: success()` — CI skips it; only `failure()` /
            # `always()` steps run. That holds inside a job-level
            # continue-on-error job too, which softens only the run verdict:
            # the advisory branch of fail() keeps the run green but still
            # marks the job, so this keeps the remaining steps of a
            # soft-gated job in lockstep with CI instead of running side
            # effects CI never performs. A step-level continue-on-error
            # failure does NOT gate this — CI records that step as success
            # and runs the later default steps.
            self.skip(
                head,
                "implicit if: success() — the job was cut short by "
                + (self.job_stop_reason or "a killed step")
                + ", so CI would skip this step"
                if self.job_cut_short
                else "implicit if: success() — the job already has a failed "
                "step, so CI would skip this step",
            )
            return

        if step.get("uses"):
            # --plan describes action steps; it must not run their handlers
            # (checkout emulation creates directories and a symlink, toolchain
            # setup launches a version subprocess).
            if self.args.get("plan"):
                print(f"\n{BRIGHT}{CYAN}▶ {head}{RESET}")
                print(f"{DIM}$ uses: {step['uses']}{RESET}")
                return
            self.current_ctx = ctx0
            self.run_uses(step, head, job_id, job_wd)
            return

        body = step.get("run")
        if not isinstance(body, str) or not body.strip():
            self.skip(head, "empty run step")
            return

        probe = []
        ctx = self.ctx_for(wf_env, job_env, step.get("env") or {}, combo)
        # Evaluated once, at this step's scope: an expression is a Boolean, and
        # an unresolved one must not soften a failure.
        step_soft = soft_setting(step.get("continue-on-error"), ctx)
        body_hits = []  # secrets the run: body resolves (#708)
        ctx["secret_hits"] = body_hits
        body_expanded = expand(body, ctx, probe)
        wd = step.get("working-directory") or job_wd
        wd_probe = []
        wd = expand(str(wd), ctx, wd_probe) if wd else ""
        probe.extend(wd_probe)
        if probe:
            self.skip(head, "needs GitHub context: "
                            + ", ".join(sorted(set(probe))[:3]))
            return
        # The body runs with the values it resolved (#708): claimed here, after
        # the probe check — a body skipped for unresolvable context must not
        # report its secret as real either.
        record_real_secrets(body_hits)

        # An `env:` entry that needed GitHub context is exported EMPTY, never as
        # its literal `${{ … }}` text (forklift#701). Say so on the step, so a
        # variable the step reads as empty is explained rather than mysterious.
        blanked_env = ctx.get("unresolved_env") or {}
        if blanked_env:
            names = ", ".join(f"{k} ({v})" for k, v in sorted(blanked_env.items()))
            print(f"  {YELLOW}note{RESET} env set empty locally: {names}")
        # The honest counterpart (#708): an entry that got a REAL value from a
        # locally supplied secret says so, in the same shape as the blanking
        # note. Names only — the value itself is never echoed.
        real_env = ctx.get("secret_env") or {}
        if real_env:
            names = ", ".join(f"{k} ({v})" for k, v in sorted(real_env.items()))
            print(f"  {CYAN}note{RESET} env set from local secrets: {names}")

        apt = self.apt_step(body_expanded, head)
        if apt is not None:
            return

        # A cache-destroying step is forbidden on the fleet (AGENTS.md): its
        # caches take 20–30 minutes to rebuild on the shared Intel Mac, and on
        # an app repo `flutter clean` also nukes SPM-managed iOS dependencies.
        # CI can have it (disposable runner); locally it is skipped loudly.
        # The check sits BEFORE every other guard, so the step never even
        # reaches a run path (zuraffa_ui#71 — a live run got as far as
        # `dart pub cache clean`'s interactive `Are you sure? (y/N)?` prompt;
        # ported to the canonical copy by forklift#1011).
        banned = forbidden_clean_commands(body_expanded)
        if banned:
            self.skip(head, ", ".join(banned)
                      + " is forbidden locally (fleet hard rule) — CI-only step; "
                      "the caches it destroys take 20–30 min to rebuild on this "
                      "shared host, and the follow-up pub get step re-resolves "
                      "what a pure-Dart package needs")
            return

        cwd = ROOT / wd if wd else ROOT
        if not cwd.is_dir():
            self.fail(head, f"working-directory does not exist: {wd}", step,
                      soft=step_soft)
            return

        # A CI checkout starts empty, so bootstrapping steps clone sibling repos
        # into ../. Locally those paths are the real sibling checkouts: cloning
        # over one fails, and the follow-up `git -C <sibling> checkout` would move
        # someone else's HEAD. Skip it loudly rather than mangle a working tree.
        if not self.args.get("allow_outside_clone"):
            over = [d for d in clone_targets(body_expanded, cwd)
                    if d.exists() and not _is_within(d, ROOT)]
            if over:
                self.skip(head, "would clone over an existing local checkout outside this "
                                f"repo ({over[0]}) — CI clones it, here it already exists. "
                                "Pass --allow-outside-clone to run it anyway")
                return

        # A cargo step that builds for a cross target needs a toolchain that
        # carries that target. Ask the host which one that is BEFORE running
        # the step: a standalone toolchain that cannot build it is a host fact,
        # and a red step about it says nothing about the repository. The
        # verdict comes AFTER the path guards, so a broken working directory
        # still fails the gate instead of hiding behind a skip about a target.
        verdict, payload = self.cross_target_verdict(body_expanded)
        if verdict == "missing_toolchain":
            self.fail(head, "cargo is NOT installed — this step would fail in CI too",
                      step, soft=step_soft)
            return
        if verdict == "skip":
            missing, sysroot = payload
            names = ", ".join(missing)
            one = len(missing) == 1
            if not sysroot:
                cause = "the rustc on PATH reports no sysroot here"
            else:
                paths = ", ".join(f"{sysroot}/lib/rustlib/{t}" for t in missing)
                cause = (f"the cargo on PATH has no {names} std (no {paths})")
            if any(rustup_toolchain_carrying(t)[0] for t in missing):
                carried = ("no single rustup toolchain here carries every "
                           "target of the step" if one else
                           "no single rustup toolchain here carries all of them")
            else:
                carried = ("no rustup toolchain here has it either" if one
                           else "no rustup toolchain here has them either")
            self.skip(head, f"no local toolchain carries the {names} "
                            f"{'target' if one else 'targets'} ({cause}, and "
                            f"{carried}). CI installs "
                            f"{'it' if one else 'them'} with "
                            f"`rustup target add {' '.join(missing)}` — do the same "
                            f"locally, or put a rustup-managed cargo first on PATH")
            return
        path_prefix = None
        toolchain_env = None
        toolchain_note = None
        if verdict == "override":
            name, root, sysroot, missing, others = payload
            names = ", ".join(missing)
            proxy = rustup_proxy_dir()
            if proxy:
                # The PROXY is what implements `cargo +<toolchain>` and honours
                # RUSTUP_TOOLCHAIN; a toolchain's own `bin` holds the real
                # cargo, which knows about neither.
                path_prefix = proxy
                toolchain_env = name
                driven = ", driven through the rustup proxy"
            else:
                path_prefix = str(Path(root) / "bin")
                driven = ""
            if not missing:
                toolchain_note = (f"the cargo on PATH carries every target, but "
                                  f"the workflow pins {self.pinned_toolchain} "
                                  f"and that toolchain is installed here — using "
                                  f"the rustup toolchain {name}{driven}")
            elif not sysroot:
                toolchain_note = (f"there is no cargo on PATH here — using the "
                                  f"rustup toolchain {name}, which carries "
                                  f"{names}{driven}")
            else:
                paths = ", ".join(f"{sysroot}/lib/rustlib/{t}" for t in missing)
                toolchain_note = (f"the cargo on PATH does not carry {names} "
                                  f"(no {paths}) — using the rustup toolchain "
                                  f"{name}, which does{driven}")
            if others:
                toolchain_note += f" (also carried by {', '.join(others)})"
            pinned = self.pinned_toolchain
            if pinned and not toolchain_is(name, pinned):
                toolchain_note += (f" — the workflow pins {pinned}, which does "
                                   f"not carry {names} here")

        env = dict(ctx["environ"])
        # The host decisions of THIS run (forklift#941): a private TMPDIR no
        # concurrent gate can delete the kernel cache out of, and the sqlite3 FFI
        # remedy when the host has the runtime object but no dev symlink. Both
        # are forced, not defaulted — the caller's TMPDIR is exactly the defect.
        if self.host is not None:
            env = self.host.child_env(env)
        if path_prefix:
            env["PATH"] = path_prefix + os.pathsep + env.get("PATH", "")
        if toolchain_env:
            env["RUSTUP_TOOLCHAIN"] = toolchain_env
        env.setdefault("CI", "true")
        env.setdefault("GITHUB_ACTIONS", "true")
        # GitHub exports RUNNER_TEMP to every step pointing at the same
        # directory the runner.temp expression resolves to, and workflows
        # hand paths from one spelling to the other (dart_curl#55,
        # forklift#752). Force, not setdefault: an ambient RUNNER_TEMP from
        # the operator's shell is not a runner-provided value, and honoring
        # it would fork the two spellings again.
        #
        # The other `runner.*` values have shell spellings too, and a workflow
        # may read either one — the same fork, three more variables (#757).
        # GitHub exports all of them to every step and none is overridable
        # from a workflow's `env:`, so these are forced the same way. Read
        # from the step's own ctx: it already carries this combo's runner
        # values, so nothing is rebuilt.
        runner_ctx = ctx["runner"]
        env["RUNNER_TEMP"] = str(self.runner_temp)
        env["RUNNER_OS"] = runner_ctx["os"]
        env["RUNNER_ARCH"] = runner_ctx["arch"]
        env["RUNNER_TOOL_CACHE"] = str(runner_ctx["tool_cache"])
        env["GITHUB_WORKSPACE"] = str(ROOT)
        if self.github.get("repository"):
            env["GITHUB_REPOSITORY"] = self.github["repository"]
        env["GITHUB_REF_NAME"] = self.github["ref_name"]
        env["GITHUB_EVENT_NAME"] = self.args.get("event", "pull_request")

        # Most specific shell setting wins: step, then job, then workflow
        # defaults. On Linux an UNSPECIFIED shell is `bash -e {0}` (no
        # pipefail); only an explicitly selected bash gets `-eo pipefail`.
        wf_run = ((self.doc.get("defaults") or {}).get("run") or {})
        job_run = getattr(self, "job_run_defaults", {}) or {}
        step_shell = step.get("shell")
        shell = step_shell or job_run.get("shell") or wf_run.get("shell") or "bash"
        explicit_shell = bool(step_shell or job_run.get("shell") or wf_run.get("shell"))
        if shell not in ("bash", "sh"):
            self.skip(head, f"shell: {shell} (not reproduced locally)")
            return
        if shell == "bash" and explicit_shell:
            flags = ["-e", "-o", "pipefail", "-c"]
        else:
            flags = ["-e", "-c"]
        cmd = [shell, *flags, body_expanded]
        # Every skip guard has passed — the child env below is final and a
        # process is about to run with it (or --plan is about to show it). The
        # env entries' real-secret claims are promoted HERE, not at expansion
        # time (dart_curl#76 review): a step skipped by its `if:` never
        # materializes its env, and an entry a later layer overrode with a
        # literal no longer carries the secret — neither may report it real.
        for hits in (ctx.get("secret_env_hits") or {}).values():
            record_real_secrets(hits)

        if self.args.get("verbose") or self.args.get("plan"):
            where = f" (in {wd})" if wd else ""
            print(f"\n{BRIGHT}{CYAN}▶ {head}{RESET}{DIM}{where}{RESET}")
            print(f"{DIM}$ {mask_secrets(body_expanded)}{RESET}")
        else:
            print(f"\n{BRIGHT}▶ {head}{RESET}")
        if toolchain_note:
            print(f"  {GREEN}✓{RESET} {mask_secrets(toolchain_note)}")
        if self.args.get("plan"):
            return

        started = time.time()
        code, output, hung_for, truncated, timed_out = stream_command(
            cmd, cwd, env, idle=self.step_idle, deadline=self.job_deadline)
        took = f"{time.time() - started:5.1f}s"
        if timed_out:
            self.job_timed_out(head, took)
            return
        if hung_for is not None:
            self.hung_step(head, hung_for, took)
            return
        if code == 0:
            self.out.ran += 1
            print(f"{GREEN}✓ {took} {head}{RESET}")
            return
        # A failure the HOST explains is named, not counted as a repo defect
        # (forklift#941). The class is read off the output, the same way the
        # checkout-state guard below reads its paths off it.
        host = host_fingerprint(output)
        # CI checks out the COMMITTED tree only. A failure whose every mentioned
        # path lives in a gitignored/untracked path cannot happen in CI, so it is
        # reported as local-only rather than as a red gate — loudly, never silently.
        if not self.args.get("strict"):
            # A truncated capture is not evidence: a later error naming a
            # tracked file may have been dropped, so no downgrade from it.
            absent = None if truncated else ci_absent_hits(output, self.absent_prefixes)
            if absent and self.absent_path_touched(absent):
                print(f"  {YELLOW}note{RESET} {absent} changed during this run — a step "
                      "may have generated it in CI too; keeping the failure")
                absent = None
            if absent:
                self.out.local_only.append(f"{head} (exit {code}; only in {absent})")
                print(f"{YELLOW}⚠ {took} {head} (exit {code}) — LOCAL ONLY: every path in "
                      f"the output is under {absent}, which CI's clean checkout does not "
                      f"have. Not a CI failure. Pass --strict to count it.{RESET}")
                return
            if (host and host[0] in LOCAL_ONLY_HOST_CLASSES
                    and not truncated and host_explains_failure(host, output)):
                self.out.local_only.append(f"{head} (exit {code}; {host[0]})")
                print(f"{YELLOW}⚠ {took} {head} (exit {code}) — LOCAL ONLY: "
                      f"{host[1]}. A host fact, not a CI failure. Pass --strict to "
                      f"count it.{RESET}")
                return
        if host:
            self.fail(head, f"exit {code}; host environment: {host[0]} — "
                            f"{host[1]}", step, took, soft=step_soft)
            return
        self.fail(head, f"exit {code}", step, took, soft=step_soft)

    def fail(self, head, why, step, took="", soft=None):
        if soft is None:
            soft = bool(step.get("continue-on-error")) if step is not None else False
        if step is not None and soft:
            # step-level softening: CI records the step's conclusion as
            # success and the job keeps going, so this is NOT an unsoftened
            # failure — later implicit-success steps still run there
            # (#780 review). job_ok stays true for the same reason: a later
            # `if: success()` runs in CI after a tolerated failure.
            self.out.advisory.append(head)
            print(f"{YELLOW}⚠ {took} {head} ({why}) "
                  f"— continue-on-error: advisory, as in CI{RESET}")
            return
        self.job_ok = False
        # An unsoftened step failure — a job-level soft-gate's step or a
        # hard one: in CI the job itself has failed, so its later
        # implicit-success steps are skipped. run_step gates on this.
        self.job_unsoftened = True
        self.job_cut_short = False
        if self.job_continue:
            self.out.advisory.append(head)
            print(f"{YELLOW}⚠ {took} {head} ({why}) "
                  f"— continue-on-error: advisory, as in CI{RESET}")
            return
        self.out.failed.append(f"{head} ({why})")
        print(f"{RED}✗ {took} {head} ({why}){RESET}")
        if not self.args.get("keep_going"):
            self.summary()
            self.stopped = True
            sys.exit(1)

    def hung_step(self, head, idle, took=""):
        """A step that stopped producing output and was killed (forklift#1845).

        Not a red and not a skip: a hung step never finished, so it says nothing
        about the commit — `out.hung` is its own bucket and the run exits 4 ("no
        verdict"), never 0, because a green gate for a step that never completed
        is how a deadlock merges unreviewed code.

        It stops the JOB for the same reason a failure does — the killed step
        leaves `build/`, `.dart_tool/` and test caches in whatever state it
        reached — and `continue-on-error` cannot soften it into an advisory
        pass: CI has no behaviour to reproduce here, it would simply hang until
        a runner died, so there is no "the step failed and the job carried on"
        to be faithful to.
        """
        self.job_ok = False
        self.job_unsoftened = True
        self.job_cut_short = True
        self.job_stop_reason = "a hung step this run killed"
        window = format_seconds(idle)
        self.out.hung.append(f"{head} (step hung: no output for {window})")
        print(f"{RED}✗ {took} {head} (step hung: no output for {window} — killed "
              f"its process tree){RESET}")
        if not self.args.get("keep_going"):
            self.summary()
            self.stopped = True
            sys.exit(4)

    def job_timed_out(self, head, took=""):
        """The job's timeout-minutes deadline expired mid-step (killed).

        Like a hung step it is not a verdict about the commit: `out.hung`
        keeps it out of a pass, the run exits 4 when nothing red was seen, and
        the job is marked cut short so later implicit-success steps are
        skipped exactly as a cancelled CI job skips them.
        """
        self.job_ok = False
        self.job_unsoftened = True
        self.job_cut_short = True
        self.job_stop_reason = "the job timeout"
        window = f"{self.job_timeout_min:g}m" if self.job_timeout_min else "?"
        self.out.hung.append(f"{head} (job timeout after {window})")
        print(f"{RED}✗ {took} {head} (job timeout after {window} — killed its "
              f"process tree){RESET}")
        if not self.args.get("keep_going"):
            self.summary()
            self.stopped = True
            sys.exit(4)

    def absent_path_touched(self, prefixes):
        """True when a step of THIS run may have (re)generated `prefixes`.

        The absent-prefix list is a STARTUP snapshot. A directory it names can
        be regenerated by an earlier step in CI and locally, and a later check
        then fails on it in BOTH places — the startup state no longer
        describes what the check saw. An mtime newer than the run start is the
        cheap evidence; one bounded level keeps this off huge trees.
        """
        for prefix in (p.strip() for p in prefixes.split(",")):
            base = ROOT / prefix.rstrip("/")
            try:
                if base.stat().st_mtime >= self.run_started:
                    return True
            except OSError:
                return True
            try:
                with os.scandir(base) as it:
                    for entry in it:
                        if entry.stat(follow_symlinks=False).st_mtime >= self.run_started:
                            return True
            except NotADirectoryError:
                continue
            except OSError:
                return True
        return False

    def skip(self, head, why):
        print(f"\n{YELLOW}▶ {head}{RESET}\n  {YELLOW}SKIP{RESET} {why}")
        self.out.skipped.append(f"{head}: {why}")

    def skip_job(self, job_id, why):
        print(f"\n{YELLOW}▶ job {job_id}{RESET}\n  {YELLOW}SKIP{RESET} {why}")
        self.out.skipped.append(f"job {job_id}: {why}")

    # -------------------------------------------------------------- uses: steps

    def emulate_checkout(self, step, head):
        """`actions/checkout` with a `with: path:` input checks the repository
        out at <workspace>/<path> rather than the workspace root, and the job
        then reaches it through `defaults.run.working-directory: <path>` and
        `uses: ./<path>/...`. The repo already IS the root here, so stage the
        same tree at the same relative path with a symlink (removed at exit);
        without it every `working-directory: <path>` step would fail against a
        directory CI itself creates."""
        rel = str((step.get("with") or {}).get("path") or "").strip()
        if not rel or Path(rel).is_absolute() or ".." in Path(rel).parts:
            print(f"\n{DIM}▶ {head}{RESET}\n  – no-op locally (checkout at the workspace root)")
            self.out.checked += 1
            return
        dest = ROOT / rel
        if dest.exists() or dest.is_symlink():
            print(f"\n{DIM}▶ {head}{RESET}\n  – no-op locally (a real {rel}/ is "
                  f"already here; CI would check the repo out over it)")
            self.out.checked += 1
            return
        try:
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.symlink_to(ROOT, target_is_directory=True)
        except OSError as exc:
            print(f"\n{YELLOW}▶ {head}{RESET}\n  {YELLOW}SKIP{RESET} cannot stage the "
                  f"checkout path {rel}/: {exc}")
            self.out.skipped.append(f"{head}: checkout path {rel}: {exc}")
            return
        CHECKOUT_LINKS.append(dest)
        print(f"\n{DIM}▶ {head}{RESET}\n  – checked out at {rel}/ (symlink to this "
              f"checkout, removed when the run ends)")
        self.out.checked += 1

    def run_uses(self, step, head, job_id, job_wd):
        uses = step["uses"]
        wants = step.get("with") or {}

        if any(uses.startswith(a) or a in uses for a in ("actions/checkout",)):
            self.emulate_checkout(step, head)
            return
        if any(s in uses for s in ("actions/cache", "cache/", "upload-artifact",
                                   "download-artifact", "codecov/",
                                   "actions/github-script")):
            print(f"\n{DIM}▶ {head}{RESET}\n  – no-op locally (cache/artifact/coverage)")
            self.out.checked += 1
            return

        for pattern, tool, version_keys, vargs in TOOLCHAIN_ACTIONS:
            if pattern in uses:
                if pattern == "rust-toolchain":
                    self.note_pinned_toolchain(wants)
                soft = soft_setting(
                    step.get("continue-on-error"),
                    getattr(self, "current_ctx", None) or self.base_ctx(None))
                self.assert_toolchain(head, tool, version_keys, vargs, wants,
                                      job_wd, soft)
                return

        print(f"\n{YELLOW}▶ {head}{RESET}\n  {YELLOW}SKIP{RESET} action {uses} "
              f"(no local equivalent)")
        self.out.skipped.append(f"{head}: action {uses}")

    def note_pinned_toolchain(self, wants):
        """Remember the toolchain the workflow pins.

        CI builds with it, so the local build must use it too when it carries
        the target — a local build on a different compiler than CI's is a
        silent difference.
        """
        raw = wants.get("toolchain")
        if not raw:
            return
        value = str(raw)
        if has_expr(value):
            probe = []
            ctx = getattr(self, "current_ctx", None) or self.base_ctx(None)
            value = expand(value, ctx, probe)
            if probe:
                return
        value = value.strip()
        if value:
            self.pinned_toolchain = value

    def assert_toolchain(self, head, tool, version_keys, vargs, wants, job_wd,
                         soft=False):
        print(f"\n{BRIGHT}▶ {head}{RESET}")
        exe = shutil.which(tool)
        ctx = getattr(self, "current_ctx", None) or self.base_ctx(None)
        # The version probe is work under the job's deadline like any step: a
        # final setup step starting with one second left must not outlive
        # timeout-minutes inside a 60s probe (review of #34). The probe gets
        # the remaining budget; an expired one is the job timeout.
        got_line = ""
        if exe:
            probe_timeout = 60
            if self.job_deadline is not None:
                remaining = self.job_deadline - time.monotonic()
                if remaining <= 0:
                    self.job_timed_out(head)
                    return
                probe_timeout = min(probe_timeout, remaining)
            got_line = tool_version(exe, vargs, timeout=probe_timeout)
            if (self.job_deadline is not None
                    and time.monotonic() >= self.job_deadline):
                self.job_timed_out(head)
                return
        got = version_of(got_line) or got_line
        wants_version, version_key = None, None
        for key in version_keys:
            if key in wants:
                wants_version, version_key = str(wants[key]), key
                break
        if wants_version and has_expr(wants_version):
            probe = []
            wants_version = expand(wants_version, ctx, probe)
            if probe:
                print(f"  {YELLOW}SKIP{RESET} toolchain version needs GitHub context: "
                      f"{', '.join(sorted(set(probe))[:2])}")
                self.out.skipped.append(f"{head}: dynamic toolchain version")
                return
        if version_key and version_key.endswith("-version-file"):
            rel = expand(str(wants[version_key]), ctx, [])
            path = ROOT / rel
            if path.exists():
                wants_version = path.read_text(errors="replace").strip().split("\n")[0].strip()
            else:
                print(f"  {YELLOW}SKIP{RESET} {version_key} {rel} does not exist here")
                self.out.skipped.append(f"{head}: {version_key} {rel} not found")
                return
        if not exe:
            # The same failure handler a shell step uses, with the evaluated
            # continue-on-error: an untolerated missing tool must mark the job
            # failed (so implicit-success steps and dependents do not treat it
            # as a pass), while a tolerated one stays advisory (review of #34).
            self.fail(head, f"{tool} is NOT installed — this step would fail "
                            "in CI too", None, soft=soft)
            return
        self.report_toolchain_targets(head, tool, wants)
        if not wants_version or wants_version.lower() in ("stable", "beta", "dev",
                                                          "latest", "current"):
            print(f"  {GREEN}✓{RESET} {tool} {got_line} (workflow pins: "
                  f"{mask_secrets(str(wants_version or 'default'))})")
            self.out.checked += 1
            return
        verdict = version_matches(wants_version, got)
        if verdict:
            print(f"  {GREEN}✓{RESET} {tool} {got} (workflow pins "
                  f"{mask_secrets(str(wants_version))})")
            self.out.checked += 1
        else:
            self.out.advisory.append(f"{head}: local {tool} {got} != CI {wants_version}")
            print(f"  {YELLOW}⚠{RESET} local {tool} is {got or 'missing'}, workflow pins "
                  f"{mask_secrets(str(wants_version))} — results may differ from CI")

    # ----------------------------------------------------------------- apt step

    def apt_step(self, body, head):
        if not _apt_commands(body):
            return None
        print(f"\n{BRIGHT}▶ {head}{RESET}")
        if not _standalone_apt_install(body):
            # A mixed block installs AND does other work (a test, a build).
            # It cannot be reproduced on macOS, and probing the packages would
            # count as coverage for the whole block while the rest never ran.
            print(f"  {YELLOW}SKIP{RESET} apt-get shares this run block with other "
                  "commands; the block is Linux-only and its non-apt work is not "
                  "reproduced here")
            self.out.skipped.append(f"{head}: apt block mixed with other commands")
            return True
        print(f"  {YELLOW}SKIP{RESET} apt-get is Linux-only; checking the local equivalent")
        # Package names come from the PARSED install arguments, exactly as the
        # shell would pass them: a quoted name and a bare one are the same
        # package, and `sudo apt-get install -y sqlite3` must probe sqlite3 too
        # (the old body regex only saw quoted names or `*-dev`) (review of #34).
        names = []
        for argv in _apt_commands(body):
            words = argv[1:]
            if "install" not in words:
                continue
            for word in words[words.index("install") + 1:]:
                if word.startswith("-"):
                    continue
                names.append(word.split("=", 1)[0])
        for name in dict.fromkeys(names):
            equiv = APT_EQUIVALENTS.get(name)
            if not equiv:
                print(f"  {YELLOW}⚠{RESET} no local mapping for apt package {name!r} — "
                      "not validated here (it may still be needed in CI)")
                continue
            label, tool = equiv
            if tool is None:
                print(f"  {YELLOW}⚠{RESET} {label}: no macOS equivalent to probe — "
                      "not validated here")
                continue
            found = shutil.which(tool)
            if found:
                print(f"  {GREEN}✓{RESET} {label}: {tool} present ({found})")
                self.out.checked += 1
            else:
                print(f"  {YELLOW}⚠{RESET} {label}: {tool} not found locally "
                      "(needed by the CI build)")
                self.out.advisory.append(f"{head}: {label} not probeable locally")
        return True

    # ------------------------------------------------------- cargo cross target

    def cross_target_verdict(self, body):
        """What to do with a step that builds for a cargo cross target.

        Every target the step asks for is verified — a step that builds for two
        targets is only as good as the worst of them.

        "run"      — the toolchain on PATH carries every target.
        "override" — a rustup toolchain here carries them; the payload is
                     (name, its root, the cargo-on-PATH sysroot, the targets
                     the PATH toolchain misses, the other toolchains that
                     carry them too).
        "skip"     — no local toolchain carries one of them; the payload is
                     (the targets that are missing, the cargo-on-PATH sysroot).
        "missing_toolchain" — there is no rust toolchain here at all; the step
                     cannot run, and that is a failure, not a missing target.
        """
        targets = cargo_cross_targets(body)
        if not targets:
            return "run", None
        if not cargo_exe() and not rustc_exe():
            return "missing_toolchain", None
        sysroot = rustc_sysroot()
        missing = [t for t in targets if not carries_target(sysroot, t)]
        if not missing:
            # The compiler on PATH has every target, but the workflow's pin
            # may still be a different compiler: a local build on a toolchain
            # CI does not use is a silent difference, so the usable pin wins.
            pinned = self.pinned_toolchain
            if pinned:
                name, root, others = select_toolchain(targets, pinned)
                if root and toolchain_is(name, pinned):
                    return "override", (name, root, sysroot, [], others)
            return "run", None
        name, root, others = select_toolchain(targets, self.pinned_toolchain)
        if root:
            return "override", (name, root, sysroot, missing, others)
        return "skip", (missing, sysroot)

    def report_toolchain_targets(self, head, tool, wants):
        """A rust-toolchain action installs the targets it names: say whether
        this host carries them, so a step that needs one is never a surprise."""
        raw = wants.get("targets")
        if tool != "cargo" or not raw:
            return
        for target in str(raw).replace(",", " ").split():
            target = target.strip()
            if not target:
                continue
            sysroot = rustc_sysroot()
            if carries_target(sysroot, target):
                print(f"  {GREEN}✓{RESET} target {target} is installed locally")
                self.out.targets += 1
                continue
            name, _ = rustup_toolchain_carrying(target)
            if name:
                print(f"  {GREEN}✓{RESET} target {target} is installed locally "
                      f"(rustup toolchain {name}; the cargo on PATH does not "
                      f"carry it)")
                self.out.targets += 1
                continue
            print(f"  {YELLOW}⚠{RESET} target {target} is NOT installed locally — "
                  f"steps that build for it are skipped here; install it with "
                  f"`rustup target add {target}`")
            self.out.advisory.append(f"{head}: target {target} not installed locally")

    # ---------------------------------------------------------------- summary

    def summary(self):
        print("\n" + "─" * 64)
        print(f"local_ci: {self.out.ran} step(s) ran, {self.out.checked} checked/pinned, "
              f"{self.out.targets} target(s) verified, "
              f"{len(self.out.skipped)} skipped, {len(self.out.advisory)} advisory, "
              f"{len(self.out.local_only)} local-only, {len(self.out.failed)} failed, "
              f"{len(self.out.hung)} hung")
        for f in self.out.failed:
            print(f"  {RED}✗ {f}{RESET}")
        for h in self.out.hung:
            # Not a red: the run was cut short, so there is no verdict about
            # this repo (#1845).
            print(f"  {RED}✗ {h}{RESET} — no verdict about this repo")
        for f in self.out.local_only:
            print(f"  {YELLOW}⚠ local-only failure{RESET} {f}")
        for f in self.out.advisory:
            print(f"  {YELLOW}⚠ {f}{RESET}")
        for s in self.out.skipped:
            print(f"  {YELLOW}· skipped{RESET} {s}")
        # Which secrets were real and which were blanked (#708) — the run's
        # honesty about where its values came from. Names only, never values.
        if SECRETS_REAL:
            print(f"  {GREEN}✓{RESET} secrets resolved for real: "
                  f"{', '.join(SECRETS_REAL)}")
        if SECRETS_BLANKED:
            print(f"  {YELLOW}·{RESET} secrets blanked (no local value): "
                  f"{', '.join(SECRETS_BLANKED)}")


def _secret_spans(text, value):
    """`(start, end)` of every occurrence of `value` in `text` (overlaps too)."""
    spans = []
    start = text.find(value)
    while start != -1:
        spans.append((start, start + len(value)))
        start = text.find(value, start + 1)
    return spans


def mask_secrets(text):
    """Replace supplied secret values with *** (any text, any line count).

    Shared by the streamed step output (stream_command) and the
    --verbose/--plan command echo (run_step): both print a step's text with
    ${{ secrets.* }} already substituted, so both must mask (dart_curl#76
    review) — the body echo bypassed the masking before this helper.
    """
    for v in LOCAL_SECRETS.values():
        if v and v in text:
            text = text.replace(v, "***")
    return text


def format_seconds(seconds):
    """`900` -> `15m`, `6` -> `6s`, `2000` -> `33m20s` — for a reported window."""
    seconds = float(seconds)
    if seconds < 60:
        return f"{seconds:g}s"
    whole = int(round(seconds))
    return f"{whole // 60}m{whole % 60}s" if whole % 60 else f"{whole // 60}m"


# The `ps` columns the hung-step report and the kill both read. One bounded
# spawn, never a walk: the tree of one step is a handful of processes.
PS_TREE_ARGS = ("-Ao", "pid=,ppid=,stat=,%cpu=,time=")


def step_tree_snapshot(pid):
    """`(pid, stat, %cpu, cputime)` for `pid` itself and its live descendants.

    The wrapper is the first row: a step whose `bash -c` is wedged is as much
    the hang as the compiler under it, and a kill that spares it leaves the gate
    reading a pipe nobody will ever write to again (forklift#1845). Parents come
    before their children, so `reversed()` is a deepest-first kill list.

    Read from ONE `ps`, because a deadlocked tree is exactly the case where extra
    spawns per pid are the wrong thing to pay for.

    Returns None — never `[]` — when the read itself failed: `ps` missing,
    timed out, or a dialect that rejects these columns (busybox `ps` has no
    `%cpu=`). `[]` means the tree was READ and is gone; an unreadable tree is a
    different fact, and reporting it as an empty one tells the caller the step
    was killed when nothing was ever signalled (#1848 review).
    """
    try:
        read = subprocess.run(["ps", *PS_TREE_ARGS], capture_output=True,
                              text=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        return None
    if read.returncode != 0:
        return None  # a refused column set (busybox, …) is not "nothing alive"
    text = read.stdout
    rows = {}
    for line in text.splitlines():
        parts = line.split(None, 4)
        if len(parts) < 5:
            continue
        if parts[2].startswith("Z"):
            # A zombie is DEAD — it waits for its parent to reap it, and no
            # signal will ever change its state. Counting one as "still alive"
            # makes the kill loop spend its whole wait and then report a
            # process as surviving that had already exited (#1845).
            continue
        try:
            rows[int(parts[0])] = (int(parts[1]), parts[2], parts[3], parts[4])
        except ValueError:
            continue
    tree, frontier = [], [pid]
    if pid in rows:
        row = rows[pid]
        tree.append((pid, row[1], row[2], row[3]))
    while frontier:
        nxt = []
        for parent in frontier:
            for child, row in rows.items():
                if row[0] == parent:
                    tree.append((child, row[1], row[2], row[3]))
                    nxt.append(child)
        frontier = nxt
    return tree


def _signal_pid(pid, sig):
    try:
        os.kill(pid, sig)
    except OSError:
        pass  # already gone (or not ours) — the next snapshot decides


def kill_step_tree(pid, grace=STEP_KILL_GRACE, wait=STEP_KILL_WAIT):
    """TERM, then KILL, a hung step and every process under it (forklift#1845).

    The wrapper is not the point. In #1845 `dart:flutter_tools` futex-waited on
    its own `dart:frontend_server` grandchild, so a kill aimed at the `flutter
    test` parent leaves the compiler that deadlocked — and it is the one holding
    `$FLUTTER_ROOT/bin/cache`, the tool cache every other lane on this host
    needs. The wrapper is killed last, after its children, so nothing it is
    waiting on survives it. Each pass re-snapshots the tree, because a TERMed
    parent can spawn while the grace runs. Returns the pids that outlived the
    KILL pass, or None when the tree could not be READ at all — in that case
    only the wrapper this process owns is signalled, and the caller must say so
    rather than claim the tree is gone (#1848 review).
    """
    first = step_tree_snapshot(pid)
    if first is None:
        # We cannot walk the tree: kill what we do own, and report the gap.
        _signal_pid(pid, signal.SIGTERM)
        time.sleep(grace)
        _signal_pid(pid, signal.SIGKILL)
        return None
    tree = [row[0] for row in first]
    for child in reversed(tree):
        _signal_pid(child, signal.SIGTERM)
    deadline = time.monotonic() + grace
    while time.monotonic() < deadline:
        snapshot = step_tree_snapshot(pid)
        if snapshot is None:
            return None
        if not snapshot:
            break
        time.sleep(0.1)
    deadline = time.monotonic() + wait
    while time.monotonic() < deadline:
        snapshot = step_tree_snapshot(pid)
        if snapshot is None:
            return None
        left = [row[0] for row in snapshot]
        if not left:
            return []
        for child in reversed(left):
            _signal_pid(child, signal.SIGKILL)
        time.sleep(0.1)
    snapshot = step_tree_snapshot(pid)
    return None if snapshot is None else [row[0] for row in snapshot]


def report_hung_step(pid, idle):
    """Say WHY the step was judged hung — then kill its process tree.

    The evidence #1845 had to gather by hand, printed by the run that needed it:
    the step's tree with each process's state and CPU time. A deadlocked tree
    shows every member sleeping (`futex_wait_queue`, `S`) at 0 CPU; a tree that
    is merely slow shows work.
    """
    print(f"  {RED}step hung:{RESET} no output for {format_seconds(idle)} — the "
          "window is output GROWTH, so a step that keeps printing is never cut "
          "short (#1845)")
    rows = step_tree_snapshot(pid)
    if rows is None:
        print(f"  {YELLOW}⚠{RESET} could not read the step's process tree "
              "(the `ps` probe failed) — killing the wrapper only")
    elif rows:
        print(f"  {DIM}the step's process tree before the kill — a deadlocked "
              f"tree sleeps at 0 CPU:{RESET}")
        for row in rows:
            print(f"  {DIM}  pid {row[0]:<8} stat {row[1]:<6} cpu {row[2]:>5}%  "
                  f"time {row[3]}{RESET}")
    left = kill_step_tree(pid)
    if left is None:
        print(f"  {YELLOW}⚠{RESET} descendants may survive — the tree could not "
              "be read to confirm the kill")
    elif left:
        print(f"  {YELLOW}⚠{RESET} still alive after KILL: "
              f"{', '.join(str(p) for p in left)}")
    else:
        print(f"  {GREEN}✓{RESET} the step's process tree is gone")


def stream_command(cmd, cwd, env, cap=400_000, idle=0.0, deadline=None):
    """Run a step, echo its output live, and return its outcome.

    Returns (exit code, captured tail, hung_for, truncated, timed_out).

    Supplied secret values are replaced with *** on every echoed and captured
    line, as GitHub masks them in a run log (#708 review) — a step that prints
    its env, or a tool that logs its credential, writes no token here. The
    masker holds back a chunk tail that could be the start of a secret, so a
    MULTILINE credential is masked even though no single line holds it.

    The step is read through `select` on the raw pipe, NOT `for line in
    proc.stdout`: that iterator BLOCKS, so a step that stops printing parks the
    gate in the read with nothing left to notice it (forklift#1845 — a
    deadlocked `flutter test` compile sat there for 48 minutes). Reading bytes
    also makes a progress DOT without a trailing newline count as activity,
    which a line-oriented reader cannot see at all.

    `hung_for` is the number of seconds of silence that closed the idle
    window, or None when the step ended on its own (or `idle` is 0, the off
    switch). `truncated` says the captured tail dropped output at `cap` — a
    diagnostic classification must not treat it as complete. `timed_out` says
    the job `deadline` (a time.monotonic() value) expired mid-step; its
    process tree was killed.
    """
    buf, total, dropped = [], 0, False
    proc = subprocess.Popen(cmd, cwd=str(cwd), env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    fd = proc.stdout.fileno()
    decoder = codecs.getincrementaldecoder("utf-8")("replace")
    pending = ""
    last = time.monotonic()
    hung_for = None
    timed_out = False
    secret_values = [v for v in LOCAL_SECRETS.values() if v]
    secret_max = max((len(v) for v in secret_values), default=0)
    carry = ""

    def emit(text, final=False):
        nonlocal total, dropped, carry
        text = carry + text
        carry = ""
        if not final and secret_max > 1:
            # Hold back the longest suffix that is still a proper prefix of
            # some secret: the rest of it may be in the next chunk.
            tail = text[-(secret_max - 1):]
            keep = 0
            for value in secret_values:
                for k in range(min(len(value) - 1, len(tail)), keep, -1):
                    if tail.endswith(value[:k]):
                        keep = k
                        break
            # Never split a COMPLETE match: if the held suffix starts inside
            # one (a secret that ends with a proper prefix of itself, e.g.
            # "abab"), neither the emitted part nor the flush would ever hold
            # the full match, and both print unmasked (review of #34). Give
            # back just enough that every complete match stays whole; a
            # match ending exactly at the boundary is still held, so secrets
            # that genuinely span chunks stay covered.
            while keep:
                boundary = len(text) - keep
                straddling = [e for value in secret_values
                              for s, e in _secret_spans(text, value)
                              if s < boundary < e]
                if not straddling:
                    break
                keep = min(keep, len(text) - max(straddling))
            if keep:
                text, carry = text[:-keep], text[-keep:]
        text = mask_secrets(text)
        sys.stdout.write(text)
        sys.stdout.flush()
        if text:
            if total < cap:
                buf.append(text)
                total += len(text)
            else:
                dropped = True

    def drain(text):
        """Emit complete lines; keep the unterminated tail BOUNDED.

        A command that prints progress without newlines used to grow `pending`
        with ALL of its output before emit ever ran (review of #34): the
        capture cap in emit only applies once text is emitted. The tail is
        emitted once it is large, and masking still holds across that boundary
        through emit's own lookbehind.
        """
        nonlocal pending
        pending += text
        if "\n" in pending:
            complete, _, pending = pending.rpartition("\n")
            emit(complete + "\n")
        if len(pending) > 65536:
            emit(pending)
            pending = ""

    try:
        while True:
            wait = 1.0
            if idle:
                remaining = idle - (time.monotonic() - last)
                if remaining <= 0:
                    hung_for = idle
                    break
                wait = min(wait, remaining)
            if deadline is not None:
                left = deadline - time.monotonic()
                if left <= 0:
                    timed_out = True
                    break
                wait = min(wait, left)
            ready, _, _ = select.select([fd], [], [], max(wait, 0.0))
            if not ready:
                if proc.poll() is not None:
                    # The STEP exited and the pipe is empty: the writer that
                    # kept it open is a child the step backgrounded and
                    # outlived it. Silence from a process that is already done
                    # is not a hang — the step's own status is final (#1845).
                    break
                continue
            chunk = os.read(fd, 65536)
            if not chunk:
                # EOF ends the OUTPUT, not the step: a step may close its
                # streams and keep working. Supervise its exit against the
                # same idle/deadline bounds instead of falling into the fixed
                # wait in `finally` (review of #34) — that wait could kill a
                # step that still had job time, or run past the deadline
                # without a timeout verdict.
                while proc.poll() is None:
                    if deadline is not None and time.monotonic() >= deadline:
                        timed_out = True
                        break
                    if idle and time.monotonic() - last > idle:
                        hung_for = idle
                        break
                    time.sleep(0.05)
                break
            last = time.monotonic()
            drain(decoder.decode(chunk))
        drain(decoder.decode(b"", final=True))
        if pending:
            # A final partial line is real output: flush it before the report,
            # so a hang is diagnosed with the step's own last words on screen.
            emit(pending)
            pending = ""
        emit("", final=True)  # flush a tail held back as a possible secret
        if timed_out:
            print(f"  {RED}job timeout:{RESET} the job's timeout-minutes deadline "
                  f"expired mid-step — killing the step's process tree")
            kill_step_tree(proc.pid)
        elif hung_for is not None:
            report_hung_step(proc.pid, hung_for)
    finally:
        if proc.stdout:
            proc.stdout.close()
        # Bounded: a survivor in uninterruptible sleep (a killed compile still
        # finishing an IO) would otherwise park the gate here forever — the very
        # hang this watchdog exists to bound (#1848 review).
        try:
            proc.wait(timeout=STEP_KILL_WAIT)
        except subprocess.TimeoutExpired:
            proc.kill()
            try:
                proc.wait(timeout=STEP_KILL_WAIT)
            except subprocess.TimeoutExpired:
                # Still unkillable (D state). Report it as killed rather than
                # let a None code pass for the step's own status.
                proc.returncode = -signal.SIGKILL
    return proc.returncode, "".join(buf), hung_for, dropped, timed_out

def ci_absent_prefixes():
    """Paths that exist here but not in CI's checkout: gitignored and untracked.

    Regenerated-everywhere directories (`build/`, `.dart_tool/`, `node_modules/`)
    are excluded: a failure naming one of those is a real failure, not local junk.
    """
    out = []
    for extra in (["--others", "--ignored", "--exclude-standard"],
                  ["--others", "--exclude-standard"]):
        text = run_git("ls-files", *extra, "--directory")
        for line in text.split("\n"):
            line = line.strip()
            if line and not _ci_absent_noise(line):
                out.append(line.rstrip("/") + "/")
    return sorted(set(out))


def _ci_absent_noise(path):
    base = path.rstrip("/").split("/")[-1]
    if base in ("build", ".dart_tool", "node_modules", "__pycache__", ".DS_Store",
                ".packages", ".git"):
        return True
    if path.startswith((".DS_Store", ".env", ".packages", ".flutter-plugins")):
        return True
    return path.endswith((".db", ".db-shm", ".db-wal", ".pyc"))


PATH_RE = re.compile(
    r"(?:^|[\s\"'(=:])([\w./@+-]+\.(?:dart|ts|tsx|js|jsx|mjs|cjs|py|rs|go|swift|kt|kts|"
    r"java|rb|php|cs|cc|cpp|cxx|h|hpp|sh|json|ya?ml|md|lock|toml))(?::\d+)?(?::\d+)?")

# Lines that announce a failure. Only these (and the few lines right after them,
# where e.g. cargo puts its ` --> path`) are asked "which file is this about?" —
# listing every path in the output would count harmless lint infos in tracked
# files and mask a genuine local-only failure.
FAIL_HINT = re.compile(r"(^|\s)(error|Error|ERROR|FAILED|FAIL|failed)\b|:\s*error\b")


def failure_paths(output):
    lines = (output or "").split("\n")
    paths, i = [], 0
    while i < len(lines):
        if FAIL_HINT.search(lines[i]):
            window, j = [lines[i]], i + 1
            # Only a genuine continuation (cargo's ` --> src/main.rs:3:5`) belongs
            # to this failure; the next diagnostic usually starts right after it.
            while j < len(lines) and j <= i + 6 and lines[j].strip():
                if FAIL_HINT.search(lines[j]):
                    break
                if "-->" in lines[j] or re.match(r"^\s*(note|help|expected|found)\s*:",
                                                 lines[j]):
                    window.append(lines[j])
                    j += 1
                    continue
                break
            for line in window:
                # The FIRST path on a diagnostic line is the file being diagnosed;
                # later ones are just mentioned in the message (e.g. a bad import
                # target), so they must not decide the verdict.
                m = PATH_RE.search(line)
                if m:
                    paths.append(m.group(1))
            i = j
        else:
            i += 1
    return paths


def ci_absent_hits(output, prefixes):
    """The CI-absent prefix covering every path the FAILURE output names, if any.

    Returns None when the failure names nothing, or names any path that CI's
    checkout would have — either way it is not explainable as local-only.
    """
    if not prefixes:
        return None
    found = failure_paths(output)
    if not found:
        return None
    matched = set()
    for raw in found:
        p = raw.lstrip("./")
        for pre in prefixes:
            base = pre.rstrip("/")
            if p == base or p.startswith(base + "/"):
                matched.add(base + "/")
                break
        else:
            return None  # a path CI does have: this is a real failure
    return ", ".join(sorted(matched))


def step_label(step):
    if step.get("name"):
        return str(step["name"])
    if step.get("uses"):
        return str(step["uses"])
    first = (step.get("run") or "").strip().split("\n")[0]
    return (first[:70] if first else "(unnamed step)")


def tool_version(exe, args=("--version",), timeout=60):
    if not exe:
        return ""
    try:
        out = subprocess.run([exe, *args], capture_output=True, text=True,
                             timeout=timeout)
        text = (out.stdout or "") + (out.stderr or "")
        return text.strip().split("\n")[0].strip()
    except Exception:
        return "present"


VERSION_RE = re.compile(r"\d+\.\d+(?:\.\d+)*")


# ------------------------------------------------ tree protection (#34, #38)
# A step can mutate the checkout it is running in: `dart pub get` / `flutter
# pub downgrade` rewrite the (here committed) pubspec.lock, and `dart analyze`
# / `flutter analyze` rewrites an analysis_options.yaml that lacks the
# build/platform excludes — it prints "Upgrading analysis_options.yaml to
# exclude build and platform directories." CI runs every step in a throwaway
# checkout, so the mutation dies with the job. This gate runs in the
# operator's working tree, so without protection the mutation SURVIVES the
# run and poisons it: a rewritten lockfile failed 23 test files on
# arrrrny/zuraffa_ui#34, and the analyze upgrade lands as a dirty
# analysis_options.yaml that the next `git add -A` ships (#38).
#
# THIS SCRIPT IS THE FLEET'S CANONICAL COPY: rollout-local-ci.sh `cp`s it over
# every fleet repo's scripts/local_ci.sh (see its `install_one`), so the
# protection has to live HERE or a rollout silently re-drops it in every repo —
# which is exactly what happened twice: the AGENTS.md standardization rollouts
# fd9fa10 (dropped #34) and f387f5b (dropped #38 again) each replaced the
# script wholesale, and zuraffa_ui had to restore the block by hand both times
# (25b375e, then ec472cf for arrrrny/zuraffa_ui#60). The wiring is pinned by
# test/unit/test_local_ci_script_test.dart ("tree protection ... on the
# canonical copy") so a future rewrite fails THERE, at the cause.
#
# The contract: every pubspec.lock and analysis_options.yaml under the repo
# root is snapshotted before the first step and restored when the run ends —
# byte-identical for files that existed, removed for files a step created,
# recreated for files a step deleted. Mid-run, later steps still see the
# mutated files, exactly as in CI. A protected file the snapshot could not
# READ is neither rewritten nor removed: its pre-run content is unknown, so
# the restore leaves it alone and counts it failed (review of #983) — the
# alternative reads "no snapshot entry" as "a step created this" and unlinks
# a file the run never touched.
#
# The guarantee is "on exit or TERM": the restore rides atexit, and the
# SIGTERM/SIGINT handler registered in main() raises SystemExit on the way
# out, so a gate `bounded-command.sh --timeout` TERMs still restores. A gate
# KILLed after the grace window restores nothing — atexit never runs for a
# SIGKILL, and unlike the per-run temp tree (#941 has a cache-sweep arm),
# the protected files have no sweep backstop. Recover by hand there:
# `git status --porcelain` names them, `git checkout -- pubspec.lock
# analysis_options.yaml` puts them back.
PROTECTED_NAMES = ("pubspec.lock", "analysis_options.yaml")
PROTECTED_PRUNE = {".git", ".dart_tool", "build", "node_modules", "Pods"}


def _walk_protected(root):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames
                       if d not in PROTECTED_PRUNE and not d.startswith(".")]
        for name in PROTECTED_NAMES:
            if name in filenames:
                yield Path(dirpath) / name


def snapshot_protected_files(root):
    """Every protected file under root -> its bytes, before any step runs.

    Returns (found, unreadable). A file whose bytes could not be read comes
    back in `unreadable`, never as a plain miss: the restore cannot tell a
    snapshot miss from "this file did not exist before the run", and it reads
    the latter as "a step created it" and unlinks it. So a mode-0000 file, a
    broken symlink, an ACL denial or a mount hiccup would have been DELETED by
    the restore while the summary reported it as a removal under the verdict
    "a step's mutation never survives this run" (review of #983). Unknown is
    not absent — those paths are skipped at restore time and warned about
    here, so the operator learns that one file went unprotected.
    """
    found, unreadable = {}, set()
    for path in _walk_protected(root):
        try:
            found[path] = path.read_bytes()
        except OSError:
            unreadable.add(path)
            print(f"local_ci: WARNING could not read {path} while "
                  "snapshotting — it was NOT snapshotted and will be left "
                  "untouched when this run ends", file=sys.stderr)
    return found, unreadable


def replace_bytes(path, data):
    """Atomically replace `path`'s bytes with `data`.

    A direct `write_bytes` truncates first, so a write that fails partway
    (EFBIG on a file-size limit, ENOSPC, a killed process) leaves the
    protected file truncated or half-written and the restore has nothing to
    recover from (review of #34). The snapshot is written to a temporary file
    beside the destination, closed successfully, then renamed over it: a
    failed write leaves the destination untouched.
    """
    fd, tmp = tempfile.mkstemp(prefix=path.name + ".", suffix=".local_ci",
                              dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def restore_protected_files(snapshot, root, unreadable=()):
    """Put every protected file back exactly as snapshotted.

    Returns (rewritten, removed, recreated, failed): files a step mutated or
    deleted are rewritten from the snapshot, files a step created are removed.
    A path that was unreadable at snapshot time is SKIPPED and counted in
    `failed`, because its pre-run content is unknown and `unlink` would
    delete a file the run never touched. A restore that could not be applied
    (permissions, file lock, disk full) is counted in `failed` and warned
    about — a silent restore is no restore.
    """
    rewritten = removed = recreated = failed = 0
    seen = set()
    unreadable = set(unreadable)
    for path in _walk_protected(root):
        seen.add(path)
        if path in unreadable:
            failed += 1
            print(f"local_ci: WARNING could not restore {path} "
                  "(unreadable before the run — left untouched)",
                  file=sys.stderr)
            continue
        try:
            if path in snapshot:
                if path.read_bytes() != snapshot[path]:
                    replace_bytes(path, snapshot[path])
                    rewritten += 1
            else:
                path.unlink()
                removed += 1
        except OSError:
            failed += 1
            print(f"local_ci: WARNING could not restore {path}",
                  file=sys.stderr)
    for path, data in snapshot.items():
        if path not in seen:
            try:
                path.parent.mkdir(parents=True, exist_ok=True)
                replace_bytes(path, data)
                recreated += 1
            except OSError:
                failed += 1
                print(f"local_ci: WARNING could not restore {path}",
                      file=sys.stderr)
    return rewritten, removed, recreated, failed


def acquire_checkout_lock(root):
    """An exclusive inter-process lock for one checkout (review of #34).

    The snapshot/restore pair rewrites protected files in place, so two gates
    on the same checkout would otherwise interleave: B can snapshot A's
    temporary bytes and, exiting last, restore them. The lock lives outside any
    per-run TMPDIR (each run has its own) — in the checkout's git dir when
    there is one. Returns the locked handle, or None when locking is
    unavailable (the run then proceeds as before).
    """
    try:
        import fcntl
    except ImportError:
        return None
    git_dir = root / ".git"
    if git_dir.is_file():
        # A worktree's .git is a file pointing at the real git dir.
        try:
            text = git_dir.read_text().strip()
            if text.startswith("gitdir:"):
                git_dir = (root / text.split(":", 1)[1].strip()).resolve()
        except OSError:
            pass
    base = git_dir if git_dir.is_dir() else Path(tempfile.gettempdir())
    path = base / "local_ci.lock"
    try:
        handle = open(path, "a+")
    except OSError:
        return None
    try:
        fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print(f"local_ci: another run holds {path} — waiting for it",
              file=sys.stderr)
        try:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
        except OSError:
            handle.close()
            return None
    return handle


def release_checkout_lock(handle):
    if handle is None:
        return
    try:
        import fcntl
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
    except (ImportError, OSError):
        pass
    finally:
        handle.close()


def version_of(text):
    """The version number inside a tool's `--version` banner."""
    m = VERSION_RE.search(text or "")
    if m:
        return m.group(0)
    m = re.search(r"\b\d+\b", text or "")
    return m.group(0) if m else ""


def version_matches(want, have):
    """True/False/None. A short pin like `22` matches any `22.x.y`."""
    if not want or not have:
        return None
    w, h = want.strip().lstrip("v"), have.strip().lstrip("v")
    if w == h:
        return True
    if re.match(r"^\d+(\.\d+)?$", w):
        return h == w or h.startswith(w + ".")
    return False


def clone_targets(body, base):
    """`git clone <url> <dst>` destinations, resolved, for the outside-repo guard."""
    out = []
    for m in re.finditer(r"git\s+clone\b([^\n;&|]*)", body):
        try:
            toks = shlex.split(m.group(1), posix=True)
        except ValueError:
            continue
        positional = [t for t in toks if not t.startswith("-")]
        if len(positional) >= 2:
            dst = Path(positional[-1])
            if not dst.is_absolute():
                dst = base / dst
            out.append(dst)
    return out


def _is_within(path, root):
    """True when `path` is `root` or a real descendant of it.

    A string-prefix test reads the SIBLING `/work/repo-tools` as inside
    `/work/repo`; resolved path components do not.
    """
    try:
        Path(path).resolve().relative_to(Path(root).resolve())
        return True
    except ValueError:
        return False


def expand_matrix(matrix, ctx):
    """Matrix combos (cross product, then include/exclude), or None if unmodelled."""
    unresolved = []
    if not matrix:
        return [None]
    if not isinstance(matrix, dict):
        return None
    if has_expr(json_dumps(matrix)):
        matrix = json_loads(expand(json_dumps(matrix), ctx, unresolved))
        if unresolved:
            return None
    axes = {k: v for k, v in matrix.items() if k not in ("include", "exclude")}
    for v in axes.values():
        if not isinstance(v, list):
            return None
    keys = list(axes)
    include = matrix.get("include") or []
    if include and not isinstance(include, list):
        return None
    if keys:
        combos = [dict(zip(keys, vals))
                  for vals in itertools.product(*(axes[k] for k in keys))]
    elif include:
        combos = []  # every combination comes from `include`
    else:
        combos = [{}]
    # GitHub applies `exclude` to the BASE combinations first, then
    # `include` — so an include can add back a combination an exclude
    # removed (docs: "All include combinations are processed after exclude").
    exclude = matrix.get("exclude") or []
    if exclude:
        if not isinstance(exclude, list):
            return None
        for entry in exclude:
            if not isinstance(entry, dict):
                return None
            combos = [c for c in combos
                      if not all(k in c and c[k] == v for k, v in entry.items())]
    # An include is matched against the ORIGINAL axis values, never against a
    # combination an earlier include already mutated: `color: pink` for the
    # cat combos overwrites the `color: green` an earlier include added, and
    # `{fruit: banana}` appends a new entry instead of rewriting its twin.
    originals = [dict(c) for c in combos]
    for entry in include:
        if not isinstance(entry, dict):
            return None
        targets = [live for orig, live in zip(originals, combos)
                   if all(k not in orig or orig[k] == v for k, v in entry.items())]
        if targets:
            for c in targets:
                c.update(entry)
        else:
            combos.append(dict(entry))
    return combos or [None]


def json_dumps(obj):
    return json.dumps(obj)


def json_loads(text):
    try:
        return json.loads(text)
    except ValueError:
        return {}


def job_order(jobs):
    ids, done, out, remaining = list(jobs), set(), [], list(jobs)
    while remaining:
        progressed = False
        for jid in list(remaining):
            job = jobs[jid] if isinstance(jobs[jid], dict) else {}
            needs = job.get("needs") or []
            if isinstance(needs, str):
                needs = [needs]
            if all(n in done or n not in ids for n in needs):
                out.append(jid)
                done.add(jid)
                remaining.remove(jid)
                progressed = True
        if not progressed:
            out.extend(remaining)
            break
    return out


def normalize_triggers(on):
    if on is None:
        return []
    if isinstance(on, str):
        return [on]
    if isinstance(on, list):
        return [str(x) for x in on]
    if isinstance(on, dict):
        return list(on)
    return []


def workflow_files():
    wfdir = ROOT / ".github" / "workflows"
    if not wfdir.is_dir():
        return None
    return sorted(p for p in wfdir.iterdir()
                  if p.suffix in (".yml", ".yaml") and p.is_file())


# A gate is the workflow that actually checks the change. Names that say so.
PREFERRED_NAME = re.compile(
    r"\b(ci|test|tests|check|checks|build|lint|analyze|analysis|validate|validation|"
    r"quality|gate|pipeline|dart|flutter|rust|cargo|go|node|python)\b", re.I)
# Names that are automation around a PR, not a check of it. Running one of these
# locally would call a bot, publish, or relabel — never what "is CI green" means.
NON_GATE_NAME = re.compile(
    r"claude|codex|copilot|coderabbit|review|label|release|publish|deploy|stale|slash|"
    r"\bcla\b|sync|bot|autofix|comment|dependabot|docs|website|preview|docker|nix|"
    r"changelog|notification|mirror|approve", re.I)


def pick_workflow(files, event):
    """(workflow path, note) for the workflow that runs on `event`."""
    if not files:
        return None, ""
    parsed = []
    for p in files:
        try:
            triggers = normalize_triggers(parse_workflow(p).get("on"))
        except YamlError:
            continue
        parsed.append((p, triggers))
    gates = [p for p, triggers in parsed if event in triggers]
    if not gates:
        # The event is not what this repo gates on (a tag/push-only repo): take
        # the first workflow that has any trigger at all, and say so.
        for p, triggers in parsed:
            if triggers:
                return p, f"no workflow runs on {event}; using {p.name} instead"
        return files[0], f"no workflow declares triggers; using {files[0].name}"
    real = [p for p in gates if not NON_GATE_NAME.search(p.stem)]
    pool = real or gates
    note = ""
    if not real:
        note = (f"every {event} workflow looks like automation (bot/release/label), "
                f"not a gate; using {pool[0].name}")
    pref = [p for p in pool if PREFERRED_NAME.search(p.stem)]
    chosen = pref[0] if pref else pool[0]
    if not pref and not note:
        note = f"no gate-looking name among the {event} workflows; using {chosen.name}"
    if len(pool) > 1 and chosen != pool[0] and not note:
        note = f"{len(pool)} {event} workflows; using {chosen.name}"
    return chosen, note


def guess_slug():
    url = run_git("remote", "get-url", "origin")
    m = re.search(r"[:/]([^/]+/[^/]+?)(?:\.git)?$", url or "")
    return m.group(1) if m else ""


def run_git(*args):
    try:
        return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True,
                              text=True, timeout=30).stdout.strip()
    except Exception:
        return ""


def main(argv):
    args = {"workflow": None, "job": None, "event": "pull_request", "plan": False,
            "keep_going": False, "verbose": False, "allow_outside_clone": False,
            "strict": False}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--workflow", "--job", "--event"):
            if i + 1 >= len(argv):
                return err(f"{a} needs a value")
            args[a[2:]] = argv[i + 1]
            i += 2
        elif a in ("--plan", "--dry-run"):
            args["plan"] = True
            i += 1
        elif a == "--keep-going":
            args["keep_going"] = True
            i += 1
        elif a == "--allow-outside-clone":
            args["allow_outside_clone"] = True
            i += 1
        elif a == "--strict":
            args["strict"] = True
            i += 1
        elif a in ("-v", "--verbose"):
            args["verbose"] = True
            i += 1
        elif a == "--list":
            return do_list()
        elif a in ("-h", "--help"):
            print(__doc__ or "see the header of local_ci.sh")
            return 0
        else:
            return err(f"unknown argument {a!r}")
    return run(args)


def err(msg):
    sys.stderr.write(f"local_ci.sh: {msg}\n")
    return 2


def do_list():
    files = workflow_files()
    if files is None:
        sys.stderr.write("local_ci.sh: no .github/workflows in this repo — "
                         "there is no CI gate to run locally\n")
        return 2
    if not files:
        sys.stderr.write("local_ci.sh: .github/workflows is empty\n")
        return 2
    print(f"{BRIGHT}local_ci{RESET}  repo={ROOT}")
    for p in files:
        try:
            doc = parse_workflow(p)
        except YamlError as exc:
            print(f"  {p.name:32s} {YELLOW}unreadable: {exc}{RESET}")
            continue
        triggers = ",".join(normalize_triggers(doc.get("on"))) or "?"
        jobs = doc.get("jobs") or {}
        print(f"  {p.name:32s} on={triggers:34s} "
              f"jobs={','.join(jobs) if isinstance(jobs, dict) else '?'}")
    return 0


def run(args):
    explicit = args["workflow"]
    wf_note = ""  # only the auto-pick path has a heuristic note to print
    if explicit:
        wf = Path(explicit)
        if not wf.is_absolute():
            wf = ROOT / wf
        if not wf.exists():
            return err(f"workflow not found: {wf}")
    else:
        files = workflow_files()
        if files is None:
            return err("no .github/workflows in this repo — "
                       "there is no CI gate to run locally")
        if not files:
            return err(".github/workflows is empty")
        wf, wf_note = pick_workflow(files, args["event"])
        if wf is None:
            return err(f"no workflow in .github/workflows runs on {args['event']}")

    try:
        doc = parse_workflow(wf)
    except YamlError as exc:
        return err(f"could not read {wf}: {exc}")

    print(f"{BRIGHT}local_ci{RESET}  repo={ROOT}")
    print(f"  workflow : {wf.relative_to(ROOT) if wf.is_relative_to(ROOT) else wf}"
          f"  ({doc.get('name') or 'unnamed'})")
    if wf_note:
        print(f"  {YELLOW}note     : {wf_note} (--workflow <path> picks another){RESET}")
    print(f"  event    : {args['event']} (simulated)")
    print(f"  platform : CI runs ubuntu-latest (Linux); this is {sys.platform}. "
          "Step set identical, platform not.")
    # The host preflight comes before any step (forklift#941): the TMPDIR every
    # step gets, the sqlite3 FFI remedy and the disk verdict are facts about THIS
    # machine, so they are decided here — not discovered from 96 FFI failures or
    # 42 "temporary directory" errors.
    #
    # `--plan` is a DRY RUN (forklift#941 review): it lists the steps and runs
    # nothing, so it must not mkdtemp a real per-run TMPDIR (the wrapper TERMs a
    # plan and the atexit handler never runs) and must not gain the exit-3
    # failure mode on a full disk. `create=False` measures the host without
    # creating anything, and the runner's own plan branch prints the steps.
    # Reclaiming what this run creates is registered BEFORE anything is
    # created (review of #34): a usage error between the allocation and a
    # trailing registration (an invalid LOCAL_CI_STEP_IDLE_MINUTES, say) used
    # to leak the per-run TMPDIR on an ordinary exit.
    run_temp_dirs = []

    def _reclaim_run_temp(*_a):
        for path in run_temp_dirs:
            if path:
                shutil.rmtree(path, ignore_errors=True)

    # Protected-file restoration state, shared with the signal handler below:
    # `restoring` defers a termination that would abandon a half-finished
    # restore, `pending` is the signal to re-raise once it completes, and
    # `done` is set only AFTER the restore really finished (review of #34).
    restore_state = {"done": False, "restoring": False, "pending": None}

    # The gate is run under `bounded-command.sh --timeout`, which TERMs and then
    # KILLs the process group on expiry — so `atexit` alone leaks the per-run
    # TMPDIR (forklift#941 review). A signal handler reclaims it on the way out,
    # and the cache sweep carries a `local_ci_*` arm as the backstop for a kill.
    def _on_signal(signum, *_a):
        if restore_state["restoring"]:
            # The restore owns the protected files right now: remember the
            # termination and re-raise it after the restore, never exit into
            # a half-restored checkout.
            restore_state["pending"] = signum
            return
        _reclaim_run_temp()
        sys.exit(128 + int(signum))

    for _sig in (signal.SIGTERM, signal.SIGINT):
        try:
            signal.signal(_sig, _on_signal)
        except (ValueError, OSError):
            pass  # not the main thread (a test harness) — atexit still applies
    atexit.register(_reclaim_run_temp)

    try:
        host = HostPreflight(create=not args["plan"])
    except ValueError as exc:
        return err(str(exc))
    run_temp_dirs.append(host.tmpdir)
    for line in host.plan_lines() if args["plan"] else host.banner_lines():
        print(line)
    # The idle window is the gate's bound on a step that stops producing output
    # (forklift#1845). Read before anything runs, so a typo is a named usage
    # error (exit 2) instead of a gate that quietly runs without its watchdog.
    try:
        step_idle = step_idle_seconds()
    except ValueError as exc:
        return err(str(exc))
    if step_idle:
        print(f"  step idle: a step silent for {format_seconds(step_idle)} is "
              f"killed and reported as `step hung:` (#1845)")
    else:
        print(f"  {YELLOW}step idle: OFF (LOCAL_CI_STEP_IDLE_MINUTES=0) — a "
              f"silent step waits for the caller's budget{RESET}")
    if host.blocked and not args["plan"]:
        # A real run cannot start on a host with no headroom; a PLAN still lists
        # the steps — a dry run's job is to say what would happen, not to fail on
        # a machine that happens to be tight right now (forklift#941 review).
        print(f"\n{RED}local_ci: HOST BLOCKED — {host.blocked}{RESET}")
        print("No step ran: this is a fact about the machine, not a verdict "
              "about the repository.")
        return 3
    if LOCAL_SECRETS:
        print(f"  secrets  : {', '.join(sorted(LOCAL_SECRETS))} supplied "
              "locally (values are not echoed)")
    if SECRETS_MISSING:
        print(f"  {YELLOW}note     : LOCAL_CI_SECRETS names "
              f"{', '.join(SECRETS_MISSING)}, but the ambient environment has "
              "no value for it — it will resolve empty"
              f"{RESET}")

    runner = Runner(wf, doc, args)
    runner.step_idle = step_idle
    runner.github = build_github(guess_slug(), run_git("rev-parse", "--abbrev-ref", "HEAD"),
                                 args["event"], str(doc.get("name") or ""),
                                 run_git("rev-parse", "HEAD"))
    runner.host = host
    # The runner's own temp tree lives INSIDE the run's private TMPDIR, so one
    # cleanup removes everything the run created and nothing lands in the shared
    # /tmp the gate just stopped using. A PLAN creates nothing (review of #34):
    # it displays the path a real run would use.
    if args["plan"]:
        # Display-only, and no tempfile.gettempdir(): its first call tries to
        # CREATE a probe file and raises when no candidate is writable, which
        # would stop a plan before it printed a step (review of #34). The
        # preflight already measured the base a real run would use; a host
        # with none gets a fixed placeholder.
        display_base = host.tmpdir or host.tmp_base
        runner.runner_temp = (Path(display_base, "local_ci_runner")
                              if display_base else Path("local_ci_runner"))
    else:
        runner.runner_temp = tempfile.mkdtemp(prefix="local_ci_", dir=host.tmpdir)
        run_temp_dirs.append(runner.runner_temp)

    if runner.absent_prefixes:
        print(f"  note     : this checkout has {len(runner.absent_prefixes)} "
              "gitignored/untracked path(s) that CI's clean checkout does not "
              "(list: git ls-files --others --ignored --exclude-standard --directory). "
              "Whole-tree commands (e.g. `dart analyze .`) see them; a failure confined "
              "to them is reported as local-only, not as a CI failure.")
    if run_git("status", "--porcelain"):
        print("  note     : working tree has uncommitted changes; CI runs the "
              "committed tree")
    protected_snapshot = {}
    protected_unreadable = set()
    restore_protected = None
    if not args["plan"]:
        # One checkout, one run: the snapshot/restore pair rewrites shared
        # files (pubspec.lock, analysis_options.yaml), so concurrent gates on
        # the same checkout must serialize or one run snapshots another's
        # temporary bytes and restores them last (review of #34). Held from
        # BEFORE the snapshot until AFTER the restore.
        checkout_lock = acquire_checkout_lock(ROOT)
        protected_snapshot, protected_unreadable = snapshot_protected_files(ROOT)
        if protected_snapshot:
            print(f"  note     : snapshotted {len(protected_snapshot)} "
                  "protected file(s) (pubspec.lock, analysis_options.yaml) — "
                  "steps that mutate them (pub get/downgrade, analyze) are "
                  "restored when this run ends (#34, #38)")
        def _restore_protected():
            """Restore, release the checkout lock, and return the failed count."""
            if restore_state["done"]:
                return 0
            restore_state["restoring"] = True
            try:
                rewritten, removed, recreated, failed = restore_protected_files(
                    protected_snapshot, ROOT, protected_unreadable)
                if rewritten or removed or recreated or failed:
                    verdict = ("a step's mutation never survives this run"
                               if not failed else
                               f"{failed} restore(s) FAILED — see the WARNING "
                               "lines above")
                    print(f"\nlocal_ci: protected files vs their pre-run state "
                          f"({rewritten} rewritten, {removed} removed, "
                          f"{recreated} recreated, {failed} failed) — "
                          f"{verdict} (#34, #38)")
                return failed
            finally:
                # Checkout links go while the lock is still held: released
                # first, another run could acquire it and trust a link this
                # callback then deletes (review of #34).
                _remove_checkout_links()
                release_checkout_lock(checkout_lock)
                restore_state["done"] = True
                restore_state["restoring"] = False
                pending = restore_state["pending"]
                if pending:
                    # A termination that arrived mid-restore is honoured now,
                    # with the default disposition, from a normal or an
                    # atexit path alike.
                    restore_state["pending"] = None
                    signal.signal(pending, signal.SIG_DFL)
                    os.kill(os.getpid(), pending)

        restore_protected = _restore_protected
        atexit.register(_restore_protected)
    runner.run()
    runner.summary()
    if args["plan"]:
        print("(plan only — nothing was executed)")
    # A red is still the most actionable verdict, so it outranks a hang when
    # --keep-going produced both; 4 only when the run was cut short and nothing
    # red was seen (#1845).
    if runner.out.failed:
        return 1
    if runner.out.hung:
        return 4
    # Restoration runs BEFORE the success verdict, so a restore failure is a
    # nonzero exit instead of an atexit line printed after exit 0 (review of
    # #34). The atexit registration stays as the fallback for early exits.
    if restore_protected is not None and restore_protected():
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
LOCAL_CI_PY
