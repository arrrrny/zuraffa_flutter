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

class _ConnectivityHost extends StatelessWidget {
  final ZfaConnectivityService service;
  final bool mutate;
  const _ConnectivityHost({required this.service, required this.mutate});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        if (mutate) _ConnectivityMutator(service: service),
        ZfaConnectivityBanner(service: service),
      ],
    ),
  );
}

class _FlagHost extends StatelessWidget {
  final FeatureFlagService service;
  final bool mutate;
  const _FlagHost({required this.service, required this.mutate});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        if (mutate) _FlagMutator(service: service),
        ZfaFeatureFlagBuilder(
          service: service,
          flag: 'feature_x',
          orElse: false,
          builder: (context, value) => Text('flag=$value'),
        ),
      ],
    ),
  );
}

class _GateHost extends StatelessWidget {
  final AppVersionGateService gate;
  final bool mutate;
  const _GateHost({required this.gate, required this.mutate});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        if (mutate) _GateMutator(gate: gate),
        ZfaAppVersionGate(
          gate: gate,
          child: const Text('allowed'),
          blocked: (context, status) => const Text('blocked'),
        ),
      ],
    ),
  );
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
