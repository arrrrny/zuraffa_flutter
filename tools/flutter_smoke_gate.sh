#!/usr/bin/env bash
# flutter_smoke_gate.sh — the zero-override Flutter consumer gate (issue #30).
#
# Proves that zuraffa_flutter is consumable the way the v8 line requires:
# a fresh Flutter app resolves it (and the zuraffa core it re-exports) from
# pub.dev with **zero `dependency_overrides`**, and the generated bridges
# actually compile and render under `flutter_test`.
#
# Why a gate and not just `flutter analyze`: this package's `lib/` is emitted
# by zuraffa_codegen, and the failure mode the v8 split can produce is a
# pubspec that resolves locally only because a sibling checkout is
# path-overridden. A path override hides every constraint regression from CI:
# `flutter pub get` succeeds against the local directory no matter what the
# published graph would have done. This gate refuses that whole class — if an
# override is present, the run is red before a single consumer is built.
#
# Stages:
#   1. guard          — the repo pubspec must carry no `dependency_overrides`.
#   2. published      — a synthesized consumer depending on
#                       `zuraffa_flutter: ^<repo version>` resolves from
#                       pub.dev, analyzes, and passes `flutter test`.
#                       Skipped loudly when that version is not on pub.dev yet
#                       (a version bump lands before its publish).
#   3. path           — the same consumer with `zuraffa_flutter: path: <repo>`,
#                       so the gate is meaningful on an unpublished commit.
#   4. --verify-guard — copies the repo pubspec, injects a `dependency_overrides:`
#                       block, and asserts the gate refuses it. This is the
#                       negative path, proven on every run instead of by hand.
#
# The generated consumer pins `zuraffa_core` to the version the REPO's lock
# resolves. On a v8 prerelease line the kernel genuinely skews: the published
# `zuraffa 8.0.0-dev.14` declares `zuraffa_core: ^8.0.0-dev.14` and does NOT
# compile against `8.0.0-dev.15` (ZfaTaskStorage gained `renewLease` and changed
# two return types) — arrrrny/zuraffa#2388. The pin is a normal pub.dev
# constraint in the consumer's own pubspec, never a `dependency_overrides`
# entry, so the zero-override property this gate asserts is untouched. Drop the
# pin once #2388 ships a matching `zuraffa`.
#
# Exit 0 = every stage that ran passed. Non-zero = the override hygiene or a
# consumer build is broken; do not ship the pubspec/constraint change.
#
# Usage:
#   tools/flutter_smoke_gate.sh                  # guard + published + path
#   tools/flutter_smoke_gate.sh --verify-guard   # also prove the negative path
#   tools/flutter_smoke_gate.sh --guard-only     # override hygiene only
#   tools/flutter_smoke_gate.sh --path-only      # skip the pub.dev consumer
#   tools/flutter_smoke_gate.sh --published-only # skip the path consumer
#   tools/flutter_smoke_gate.sh --repo <dir>     # gate another checkout

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

RUN_GUARD=1
RUN_PUBLISHED=1
RUN_PATH=1
VERIFY_GUARD=0

usage() {
  # Extract by marker: slicing fixed header line numbers breaks whenever the
  # header grows above the Usage block.
  sed -n '/^# Usage:/,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      [[ $# -ge 2 ]] || { echo "--repo needs a directory" >&2; exit 2; }
      REPO_ROOT="$(cd "$2" && pwd)"
      shift 2
      ;;
    --guard-only) RUN_PUBLISHED=0; RUN_PATH=0; shift ;;
    --path-only) RUN_PUBLISHED=0; shift ;;
    --published-only) RUN_PATH=0; shift ;;
    --verify-guard) VERIFY_GUARD=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

say() { printf '[flutter-smoke-gate] %s\n' "$*"; }
fail() { say "FAIL: $*"; exit 1; }

# A path as ONE YAML scalar. An unquoted `/tmp/review #34/repo` parses as
# `/tmp/review` (the `#` starts a comment), so the consumer would resolve a
# different package. Single quotes make everything literal; the only escape
# YAML needs inside them is ' -> ''.
yaml_scalar() {
  local value="$1"
  printf "'%s'" "${value//\'/\'\'}"
}

PUBSPEC="$REPO_ROOT/pubspec.yaml"
[[ -f "$PUBSPEC" ]] || fail "no pubspec.yaml at $REPO_ROOT"

# Strip surrounding quotes with `tr`, not an awk `\x27` escape: that escape is a
# GNU awk extension and Ubuntu CI's default awk is mawk.
VERSION="$(awk '/^version:/{print $2; exit}' "$PUBSPEC" | tr -d "\"'")"
[[ -n "$VERSION" ]] || fail "pubspec.yaml declares no version:"

# The kernel version the consumer pins. `zuraffa_flutter` re-exports `zuraffa`,
# which constrains `zuraffa_core` — read the exact resolved core from the repo's
# committed lock so the consumer builds the same v8 line this checkout resolves.
CORE_PIN="$(awk '/^  zuraffa_core:/{found=1} found&&/version:/{print $2; exit}' "$REPO_ROOT/pubspec.lock" 2>/dev/null | tr -d "\"'" || true)"
[[ -n "$CORE_PIN" ]] || CORE_PIN="^$VERSION"

say "repo=$REPO_ROOT version=$VERSION core=$CORE_PIN"

# ---------------------------------------------------------------- stage 1
# `dependency_overrides` is a ROOT mapping key. A YAML document's root mapping
# may itself be indented (Pub accepts it), so the anchor is the root mapping's
# OWN indentation, read from the first key line — not column 0. Nested keys sit
# deeper and stay exempt, and a commented line is not an override either. YAML
# reads a quoted key as the same mapping key, so all three spellings count.
override_re() {
  local pubspec="$1" line indent root=0
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ ^(---|\.\.\.)[[:space:]]*$ ]] && continue
    indent="${line%%[![:space:]]*}"
    root=${#indent}
    break
  done < "$pubspec"
  # `[{]?` covers the root mapping written as a flow mapping
  # (`{dependency_overrides: {zuraffa: {path: …}}}`): the key is the same root
  # key, only the container syntax differs. A nested key still sits deeper (or
  # behind another key) and stays exempt.
  printf "^[ ]{%d}[{]?[ ]*(dependency_overrides|\"dependency_overrides\"|'dependency_overrides')[[:space:]]*:" "$root"
}


guard_no_overrides() {
  local pubspec="$1" re
  re="$(override_re "$pubspec")"
  if grep -qE "$re" "$pubspec"; then
    return 1
  fi
  return 0
}

if [[ "$RUN_GUARD" == 1 ]]; then
  say "stage 1/3: override guard — $PUBSPEC (+ pubspec_overrides.yaml when present)"
  # Pub reads overrides from pubspec_overrides.yaml too, so a clean
  # pubspec.yaml alone does not prove the zero-override property.
  for candidate in "$PUBSPEC" "$REPO_ROOT/pubspec_overrides.yaml"; do
    [[ -f "$candidate" ]] || continue
    if ! guard_no_overrides "$candidate"; then
      re="$(override_re "$candidate")"
      say "found: $(grep -nE "$re" "$candidate" | head -3)"
      fail "dependency_overrides present in $candidate — the v8 line must resolve from pub.dev with zero overrides."
    fi
  done
  say "stage 1 OK: zero dependency_overrides"
fi

if [[ "$RUN_PUBLISHED" == 1 || "$RUN_PATH" == 1 ]]; then
  # --guard-only is override hygiene only: it must work without Flutter.
  command -v flutter >/dev/null 2>&1 || fail "flutter is not on PATH"
  say "flutter $(flutter --version 2>/dev/null | head -1)"
fi

write_consumer() {
  local dir="$1" zf_dep="$2"
  mkdir -p "$dir/lib" "$dir/test"
  cat > "$dir/pubspec.yaml" <<YAML
name: zuraffa_flutter_smoke
description: Throwaway zero-override Flutter consumer for zuraffa_flutter (issue #30).
publish_to: none

environment:
  # Mirrors the root facade's emitter-owned floors; keep them in step.
  sdk: ^3.14.0
  flutter: '>=3.50.0'

dependencies:
  flutter:
    sdk: flutter
$zf_dep
  # Kernel pin: see CORE_PIN in this script and arrrrny/zuraffa#2388.
  # This is a normal pub.dev constraint in the CONSUMER pubspec, never a
  # dependency_overrides entry.
  zuraffa_core: $CORE_PIN

dev_dependencies:
  flutter_test:
    sdk: flutter
YAML

  cat > "$dir/lib/main.dart" <<'DART'
import 'package:flutter/widgets.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

void main() => runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: CleanView<String>(
          slice: const AsyncSliceReady<String>(data: 'smoke'),
          ready: (_, data) => Text(data),
        ),
      ),
    );
DART

  cat > "$dir/test/smoke_test.dart" <<'DART'
// The consumer-side behaviour gate (issue #36): a fresh app must not only
// resolve the facade from pub.dev, it must see each bridge do its one job —
// render the slot its slice is in, hand its controller to the builder, rebuild
// on a signal write, and surface a failed bootstrap. A bridge that ignored its
// arguments and returned a fixed child would pass a render-only assertion;
// these tests go red on it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

Widget _host(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: child,
    );

/// A consumer can implement the controller contract: this stub answers
/// `Ok(null)` and owns one signal.
final class _StubController
    extends ZfaController<Object, ZorphyIntentBase, Object> {
  _StubController(Object owner) : _state = ZfaSignal<Object>(owner, 'first');

  final ZfaSignal<Object> _state;

  @override
  ZfaSignal<Object> get state => _state;

  @override
  Future<Result<Object?, AppFailure>> dispatch(
    ZorphyIntentBase intent,
    ZfaContext ctx,
  ) async => const Result<Object?, AppFailure>.ok(null);

  @override
  void dispose() {}
}

/// A marker entity: [ZorphyEntityBase] carries no behaviour, so this gate can
/// name an entity type without generated code.
final class _TestEntity implements ZorphyEntityBase<String> {}

/// A store adapter that never emits, so the query bridge stays in its loading
/// slot inside the composition. Every other member throws if used.
final class _FakeStoreAdapter<T extends ZorphyEntityBase<Object?>>
    implements ZfaStoreAdapter<T> {
  @override
  Stream<List<T>> watch({ZorphyFilter<T>? where}) => Stream<List<T>>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The outbox codec for [_TestEntity]. The composition only reads the pending
/// count, so the wire members are never called.
final class _TestOutboxCodec implements ZfaOutboxCodec<_TestEntity, String> {
  @override
  Map<String, Object?> encodeKey(String key) => <String, Object?>{'id': key};

  @override
  Map<String, Object?> encodePatch(ZorphyPatch<_TestEntity> patch) =>
      patch.toWire();

  @override
  ZorphyBoundaryResult<String> decodeKey(Map<String, Object?> wire) =>
      BoundaryOk<String>(wire['id']! as String);

  @override
  ZorphyBoundaryResult<ZorphyPatch<_TestEntity>> decodePatch(
    Map<String, Object?> wire,
  ) => throw UnimplementedError();
}

const ZfaMarketContext _market = ZfaMarketContext(
  languageTag: 'en-US',
  countryCode: 'US',
  currencyCode: 'USD',
  timeZoneId: 'UTC',
  isRtl: false,
);

void main() {
  test('the barrel re-exports the zuraffa core surface', () {
    final Result<int, AppFailure> ok = const Result.ok(30);
    final Result<int, AppFailure> err = Result.err(
      AppFailure.notFound(message: 'missing'),
    );
    expect(ok.isOk, isTrue);
    expect(err.isErr, isTrue);
    expect(err.errorOrNull?.message, 'missing');
  });

  testWidgets('CleanView renders the slot the slice is in', (tester) async {
    await tester.pumpWidget(
      _host(
        CleanView<String>(
          slice: const AsyncSliceReady<String>(data: 'ready'),
          ready: (_, data) => Text(data),
          loading: (_) => const Text('loading'),
          empty: (_) => const Text('empty'),
          error: (_, failure) => Text(failure.message),
        ),
      ),
    );
    expect(find.text('ready'), findsOneWidget);

    await tester.pumpWidget(
      _host(
        CleanView<String>(
          slice: const AsyncSliceIdle<String>(),
          ready: (_, data) => Text(data),
          empty: (_) => const Text('empty'),
        ),
      ),
    );
    expect(find.text('empty'), findsOneWidget);
  });

  testWidgets('ControlledWidget scopes its controller and rebuilds on a write',
      (tester) async {
    final owner = Object();
    final controller = _StubController(owner);
    await tester.pumpWidget(
      _host(
        ControlledWidget<ZfaController<Object, ZorphyIntentBase, Object>>
            .value(
          controller: controller,
          builder: (_, c) => Text('${c.state.value}'),
        ),
      ),
    );
    expect(find.text('first'), findsOneWidget);

    controller.state.value = 'second';
    await tester.pump();
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('ZfaSignalBuilder rebuilds its subtree on a signal write', (
    tester,
  ) async {
    final owner = Object();
    final signal = ZfaSignal<int>(owner, 0);
    await tester.pumpWidget(
      _host(
        ZfaSignalBuilder<int>(
          signal: signal,
          builder: (_, value) => Text('$value'),
        ),
      ),
    );
    expect(find.text('0'), findsOneWidget);

    signal.value = 40;
    await tester.pump();
    expect(find.text('40'), findsOneWidget);
  });

  testWidgets('ZuraffaAppRunner shows the error slot for a failed bootstrap', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        ZuraffaAppRunner(
          bootstrap: () async =>
              Result.err(AppFailure.notFound(message: 'no backend')),
          builder: (_, _) => const Text('ready'),
          loading: (_) => const Text('loading'),
          error: (_, failure, _) => Text(failure.message),
        ),
      ),
    );
    expect(find.text('loading'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('no backend'), findsOneWidget);
  });

  testWidgets('all 21 Layer 3 bridges compose in one tree', (tester) async {
    final owner = Object();
    final bootstrap = (await ZuraffaBootstrap.run(
      descriptors: const <ZorphyEntityDescriptor>[],
      persistence: ZfaPersistenceDescriptor.inMemory(),
    )).valueOrNull!;
    final bus = ZfaReactionBus();
    final outbox = ZfaSyncOutbox<_TestEntity, String>(
      storage: InMemoryOutboxStorage(),
      codec: _TestOutboxCodec(),
    );

    await tester.pumpWidget(
      _host(
        ZfaScope<String>(
          value: 'scoped',
          child: ZfaMarketScope(
            market: _market,
            child: ZfaWindowScope(
              windowId: 'main',
              container: ZfaContainer(
                registry: ZfaTypeRegistry(),
                store: null,
                outboxStorage: InMemoryOutboxStorage(),
                reactionBus: bus,
              ),
              child: ZfaAppLifecycleBridge(
                bootstrap: bootstrap,
                child: ZfaFlightRecorderTrigger(
                  recorder: ZfaFlightRecorder(
                    clock: const ZfaSystemClock(),
                    maxEntries: 8,
                    maxBytes: 4096,
                  ),
                  traceId: 'compose',
                  child: ZfaIntentShortcuts<_StubController>(
                    bindings: <ShortcutActivator,
                        ZorphyIntentBase Function()>{},
                    child: ZfaPlatformMenuBar(
                      entries: const <ZfaMenuEntry>[],
                      child: CleanView<String>(
                        slice: const AsyncSliceReady<String>(data: 'ready'),
                        ready: (_, _) => ControlledWidget<_StubController>.value(
                          controller: _StubController(owner),
                          builder: (_, _) => ZfaSignalBuilder<int>(
                            signal: ZfaSignal<int>(owner, 1),
                            builder: (_, _) => ZfaFeatureFlagBuilder(
                              service: FeatureFlagService(market: _market),
                              flag: 'absent',
                              builder: (_, _) => ZfaAppVersionGate(
                                gate: AppVersionGateService(market: _market),
                                child: ZfaConnectivityBanner(
                                  // Offline so the banner renders its
                                  // builder: an online link renders nothing
                                  // and would unmount the rest of the tree.
                                  service: ZfaConnectivityService(
                                    initial: ZfaConnectivityState.offline,
                                  ),
                                  builder: (_, _) => ZfaReactionListener(
                                    bus: bus,
                                    intents: ZfaSignal<Object?>(owner, null),
                                    handler: (_, _) async =>
                                        const Result<Object?, AppFailure>.ok(
                                          null,
                                        ),
                                    child: ZfaComputeBuilder<int, int>(
                                      pool: const InlineComputePool(),
                                      input: 2,
                                      work: (value) => value * 2,
                                      builder: (_, _) =>
                                          ZfaStoreQueryBuilder<_TestEntity>(
                                            adapter:
                                                _FakeStoreAdapter<_TestEntity>(),
                                            builder: (_, _) =>
                                                ZfaSyncStatusBuilder<_TestEntity,
                                                    String>(
                                                  outbox: outbox,
                                                  builder: (_, _) =>
                                                      ZfaTaskProgressBuilder(
                                                        storage:
                                                            InMemoryTaskStorage(),
                                                        builder: (_, _) =>
                                                            FlutterUncaughtErrorBridge(
                                                              child:
                                                                  ZuraffaAppRunner(
                                                                    bootstrap:
                                                                        () => ZuraffaBootstrap
                                                                            .run(
                                                                      descriptors:
                                                                          const <ZorphyEntityDescriptor>[],
                                                                      persistence:
                                                                          ZfaPersistenceDescriptor.inMemory(),
                                                                    ),
                                                                    loading: (_) =>
                                                                        const Text(
                                                                      'loading',
                                                                    ),
                                                                    builder: (_, _) =>
                                                                        ZfaFormField(
                                                                      field:
                                                                          'email',
                                                                      builder: (_, _) =>
                                                                          const Text(
                                                                        'form',
                                                                      ),
                                                                    ),
                                                                  ),
                                                            ),
                                                      ),
                                                ),
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('form'), findsOneWidget);
    // `find.byType` compares the exact runtime type, so a generic bridge has
    // to be named with its type arguments or it never matches. One row per
    // bridge in lib/src/bridges/, so this list and that directory agree.
    // composition-list:begin
    expect(find.byType(ZfaScope<String>), findsOneWidget);
    expect(find.byType(ZfaMarketScope), findsOneWidget);
    expect(find.byType(ZfaWindowScope), findsOneWidget);
    expect(find.byType(ZfaAppLifecycleBridge), findsOneWidget);
    expect(find.byType(ZfaFlightRecorderTrigger), findsOneWidget);
    expect(find.byType(ZfaIntentShortcuts<_StubController>), findsOneWidget);
    expect(find.byType(ZfaPlatformMenuBar), findsOneWidget);
    expect(find.byType(CleanView<String>), findsOneWidget);
    expect(find.byType(ControlledWidget<_StubController>), findsOneWidget);
    expect(find.byType(ZfaSignalBuilder<int>), findsOneWidget);
    expect(find.byType(ZfaFeatureFlagBuilder), findsOneWidget);
    expect(find.byType(ZfaAppVersionGate), findsOneWidget);
    expect(find.byType(ZfaConnectivityBanner), findsOneWidget);
    expect(find.byType(ZfaReactionListener), findsOneWidget);
    expect(find.byType(ZfaComputeBuilder<int, int>), findsOneWidget);
    expect(find.byType(ZfaStoreQueryBuilder<_TestEntity>), findsOneWidget);
    expect(
      find.byType(ZfaSyncStatusBuilder<_TestEntity, String>),
      findsOneWidget,
    );
    expect(find.byType(ZfaTaskProgressBuilder), findsOneWidget);
    expect(find.byType(FlutterUncaughtErrorBridge), findsOneWidget);
    expect(find.byType(ZuraffaAppRunner), findsOneWidget);
    expect(find.byType(ZfaFormField), findsOneWidget);
    // composition-list:end

    // The two polling bridges own periodic timers; unmounting cancels them.
    await tester.pumpWidget(const SizedBox());
  });
}
DART
}

run_consumer() {
  local label="$1" dir="$2"
  say "stage: $label — flutter pub get"
  if ! ( cd "$dir" && flutter pub get ); then
    fail "$label failed to resolve. Read the resolver output above: an
  unsatisfiable constraint is a pubspec/regression problem (the gate's job),
  not an override. The consumer pubspec itself has no dependency_overrides."
  fi
  say "stage: $label — flutter analyze"
  ( cd "$dir" && flutter analyze --no-pub ) || fail "$label failed to analyze."
  say "stage: $label — flutter test"
  ( cd "$dir" && flutter test --concurrency=2 --reporter compact ) \
    || fail "$label failed under flutter test."
  say "stage OK: $label resolves, analyzes, and renders with zero overrides"
}

TMP_ROOT=""
cleanup() { [[ -n "$TMP_ROOT" && -d "$TMP_ROOT" ]] && rm -rf "$TMP_ROOT"; }
trap cleanup EXIT
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/zfa-flutter-smoke.XXXXXX")"

# ---------------------------------------------------------------- stage 2
if [[ "$RUN_PUBLISHED" == 1 ]]; then
  command -v curl >/dev/null 2>&1 \
    || fail "curl is required to check pub.dev for zuraffa_flutter $VERSION"
  # Capture the body FIRST: `curl | grep -q` under pipefail dies on SIGPIPE
  # once the response outgrows the pipe buffer, which reads as "not
  # published" and silently skips this stage. The HTTP code separates a
  # package that is not published (404, a legitimate skip) from a lookup
  # that failed (anything else, which must not be read as unpublished).
  raw="$(curl -sS --max-time 20 -w '\n%{http_code}' \
    https://pub.dev/api/packages/zuraffa_flutter)" \
    || fail "pub.dev lookup for zuraffa_flutter failed (curl could not complete the request)"
  http="${raw##*$'\n'}"
  resp="${raw%$'\n'*}"
  if [[ "$http" == 404 ]]; then
    say "stage 2/3: SKIP — zuraffa_flutter is not on pub.dev yet"
  elif [[ "$http" != 200 ]]; then
    fail "pub.dev lookup for zuraffa_flutter answered HTTP $http"
  elif grep -q "\"version\":\"$VERSION\"" <<<"$resp"; then
    say "stage 2/3: published consumer — zuraffa_flutter ^$VERSION from pub.dev"
    write_consumer "$TMP_ROOT/published" "  zuraffa_flutter: ^$VERSION"
    run_consumer "published consumer (^$VERSION)" "$TMP_ROOT/published"
  else
    say "stage 2/3: SKIP — zuraffa_flutter $VERSION is not on pub.dev yet"
  fi
fi

# ---------------------------------------------------------------- stage 3
if [[ "$RUN_PATH" == 1 ]]; then
  say "stage 3/3: path consumer — zuraffa_flutter path: $REPO_ROOT"
  write_consumer "$TMP_ROOT/path" "  zuraffa_flutter:
    path: $(yaml_scalar "$REPO_ROOT")"
  run_consumer "path consumer ($REPO_ROOT)" "$TMP_ROOT/path"
fi

# ---------------------------------------------------------------- negative
if [[ "$VERIFY_GUARD" == 1 ]]; then
  say "stage 4/4: negative path — an injected dependency_overrides must be refused"
  injected="$TMP_ROOT/injected"
  mkdir -p "$injected"
  cp "$PUBSPEC" "$injected/pubspec.yaml"
  cat >> "$injected/pubspec.yaml" <<'YAML'

dependency_overrides:
  zuraffa:
    path: /nonexistent/zuraffa
YAML
  if "$0" --repo "$injected" --guard-only >/dev/null 2>&1; then
    fail "the guard accepted an injected dependency_overrides — negative path is broken."
  fi
  say "stage 4 OK: injected override refused (gate exits non-zero)"
fi

say "PASS: zero-override Flutter consumer gate is green (issue #30)."
