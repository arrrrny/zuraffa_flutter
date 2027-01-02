// Regression test for #185 — [E7] missing SchedulerPhase.persistentCallbacks
// guard in the three generated ZfaEffect bridge widgets.
//
// ZfaFeatureFlagBuilder, ZfaConnectivityBanner and ZfaAppVersionGate previously
// called setState() synchronously from their effect callback, so a source write
// that lands while the tree is building threw "setState() or markNeedsBuild()
// called during build". Each widget now routes its rebuild through the shared
// post-frame deferral — the same guard ControlledWidget/ZfaSignalBuilder use —
// so a build-phase write defers one frame instead of throwing.
//
// Hand-written regression test (not codegen output): fails on the pre-fix
// generated widgets, passes on the fixed ones.
//
// Isolation (per the CodeRabbit finding on this PR): each host holds its
// bridge widget instance constant, so the mutation pump's parent rebuild skips
// the bridge element and the bridge's only update path is its effect callback.
// A test that rebuilt the bridge through the parent could still pass with the
// deferral dropped — the parent re-ran the bridge build and re-read current
// state — so the deferral is now what the assertion proves: drop it and the
// bridge stays stale and this test fails.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

const _market = ZfaMarketContext(
  languageTag: 'en',
  countryCode: 'US',
  currencyCode: 'USD',
  timeZoneId: 'UTC',
  isRtl: false,
);

/// A sibling that writes [target] from inside its build pass. It sits next to
/// the bridge so the bridge is not rebuilt from the mutator's own state — the
/// bridge's only update path is its effect callback, which is exactly what #185
/// broke. The sibling build shares the bridge's buildScope, so a synchronous
/// setState in the bridge lands during build.
class _ConnectivityMutator extends StatelessWidget {
  final ZfaConnectivityService service;
  const _ConnectivityMutator({required this.service});

  @override
  Widget build(BuildContext context) {
    service.update(ZfaConnectivityState.offline); // mid-build write
    return const SizedBox.shrink();
  }
}

class _FlagMutator extends StatelessWidget {
  final FeatureFlagService service;
  const _FlagMutator({required this.service});

  @override
  Widget build(BuildContext context) {
    service.applySnapshot(const [
      ZfaFeatureFlag(key: 'feature_x', boolValue: true),
    ]);
    return const SizedBox.shrink();
  }
}

class _GateMutator extends StatelessWidget {
  final AppVersionGateService gate;
  const _GateMutator({required this.gate});

  @override
  Widget build(BuildContext context) {
    gate.currentVersion = '1.0.0'; // below the minimum → blocks the app
    return const SizedBox.shrink();
  }
}

class _ConnectivityHost extends StatefulWidget {
  final ZfaConnectivityService service;
  final bool mutate;
  const _ConnectivityHost({required this.service, required this.mutate});

  @override
  State<_ConnectivityHost> createState() => _ConnectivityHostState();
}

class _ConnectivityHostState extends State<_ConnectivityHost> {
  // Held identical across the mutation pump so the parent's rebuild skips the
  // bridge element: only the bridge's effect callback can update it.
  late final ZfaConnectivityBanner _banner = ZfaConnectivityBanner(
    service: widget.service,
  );

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          if (widget.mutate) _ConnectivityMutator(service: widget.service),
          _banner,
        ],
      ),
    );
  }
}

class _FlagHost extends StatefulWidget {
  final FeatureFlagService service;
  final bool mutate;
  const _FlagHost({required this.service, required this.mutate});

  @override
  State<_FlagHost> createState() => _FlagHostState();
}

class _FlagHostState extends State<_FlagHost> {
  // Held identical across the mutation pump so the parent's rebuild skips the
  // bridge element: only the bridge's effect callback can update it.
  late final ZfaFeatureFlagBuilder _builder = ZfaFeatureFlagBuilder(
    service: widget.service,
    flag: 'feature_x',
    orElse: false,
    builder: (context, value) => Text('flag=$value'),
  );

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          if (widget.mutate) _FlagMutator(service: widget.service),
          _builder,
        ],
      ),
    );
  }
}

class _GateHost extends StatefulWidget {
  final AppVersionGateService gate;
  final bool mutate;
  const _GateHost({required this.gate, required this.mutate});

  @override
  State<_GateHost> createState() => _GateHostState();
}

class _GateHostState extends State<_GateHost> {
  // Held identical across the mutation pump so the parent's rebuild skips the
  // bridge element: only the bridge's effect callback can update it.
  late final ZfaAppVersionGate _gate = ZfaAppVersionGate(
    gate: widget.gate,
    child: const Text('allowed'),
    blocked: (context, status) => const Text('blocked'),
  );

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          if (widget.mutate) _GateMutator(gate: widget.gate),
          _gate,
        ],
      ),
    );
  }
}

void main() {
  testWidgets('ZfaConnectivityBanner defers a mid-build link change (#185)', (
    tester,
  ) async {
    final service = ZfaConnectivityService(initial: ZfaConnectivityState.wifi);
    await tester.pumpWidget(_ConnectivityHost(service: service, mutate: false));
    expect(find.text('Offline'), findsNothing); // online → shrink

    await tester.pumpWidget(_ConnectivityHost(service: service, mutate: true));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('Offline'), findsOneWidget);
  });

  testWidgets('ZfaFeatureFlagBuilder defers a mid-build flag change (#185)', (
    tester,
  ) async {
    final service = FeatureFlagService(
      market: _market,
      defaults: const [ZfaFeatureFlag(key: 'feature_x', boolValue: false)],
    );
    await tester.pumpWidget(_FlagHost(service: service, mutate: false));
    expect(find.text('flag=false'), findsOneWidget);

    await tester.pumpWidget(_FlagHost(service: service, mutate: true));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('flag=true'), findsOneWidget);
  });

  testWidgets('ZfaAppVersionGate defers a mid-build status change (#185)', (
    tester,
  ) async {
    final gate = AppVersionGateService(
      market: _market,
      currentVersion: '3.0.0',
    );
    gate.applyPolicy(
      const ZfaAppVersionPolicy(minimumSupportedVersion: '2.0.0'),
    );
    await tester.pumpWidget(_GateHost(gate: gate, mutate: false));
    expect(find.text('allowed'), findsOneWidget);

    await tester.pumpWidget(_GateHost(gate: gate, mutate: true));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('blocked'), findsOneWidget);
  });
}
