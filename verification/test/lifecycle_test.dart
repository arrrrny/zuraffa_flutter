// Lifecycle contracts for the emitted Layer 3 bridges (issue #79).
//
// These are the behavioural reproductions of the three lifecycle defects:
// `ZfaComputeBuilder` must cancel its per-run context on update/unmount,
// `ZuraffaAppRunner` must serialize rapid retries and never leak a failing
// `bootstrap.dispose()`, and `ZfaSignalBuilder` / `ControlledWidget` must
// never call `setState` synchronously from the build phase.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

/// Boots a real [ZuraffaBootstrap] over in-memory persistence, so the runner
/// tests exercise the production artifact instead of a mock.
Future<Result<ZuraffaBootstrap, AppFailure>> _boot({
  List<ZfaModule> modules = const <ZfaModule>[],
}) {
  return ZuraffaBootstrap.run(
    descriptors: const <ZorphyEntityDescriptor>[],
    modules: modules,
    persistence: ZfaPersistenceDescriptor.inMemory(),
  );
}

/// A pool that records every context it is handed, so a test can assert the
/// cancellation contract of the bridge that owns them.
final class _RecordingComputePool implements ZfaComputePool {
  final List<ZfaContext?> contexts = <ZfaContext?>[];

  @override
  Future<Result<O, AppFailure>> run<I, O>(
    I input,
    O Function(I) work, {
    ZfaContext? context,
  }) async {
    contexts.add(context);
    final failure = context?.abortFailure;
    if (failure != null) {
      return Err<O, AppFailure>(failure);
    }
    return Ok<O, AppFailure>(work(input));
  }
}

/// A module whose `stop()` waits on [gate], so a test can hold a bootstrap's
/// disposal pending and observe what the runner does meanwhile.
final class _GatedStopModule extends ZfaModule {
  _GatedStopModule(this.id, this.gate);

  @override
  final String id;

  final Future<void> gate;

  int starts = 0;

  int stops = 0;

  @override
  Future<Result<void, AppFailure>> start(ZfaContext context) async {
    starts++;
    return const Result<void, AppFailure>.ok(null);
  }

  @override
  Future<void> stop() async {
    stops++;
    await gate;
  }
}

/// A controller that owns one signal, mirroring `_StubController` in
/// `bridges_test.dart`.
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
  ) async {
    return const Result<Object?, AppFailure>.ok(null);
  }

  @override
  void dispose() {}
}

void main() {
  group('ZfaComputeBuilder lifecycle', () {
    testWidgets('derives a child context and cancels it on unmount', (
      tester,
    ) async {
      final pool = _RecordingComputePool();
      final ambient = ZfaContext.root(traceId: 'compute-trace');
      await _pump(
        tester,
        ZfaComputeBuilder<int, int>(
          pool: pool,
          input: 1,
          work: (value) => value * 2,
          zfaContext: ambient,
          builder: (_, _) => const SizedBox(),
        ),
      );
      await tester.pumpAndSettle();

      expect(pool.contexts, hasLength(1));
      final run = pool.contexts.single!;
      expect(
        identical(run, ambient),
        isFalse,
        reason:
            'the bridge must derive a child context, never borrow the '
            'ambient one: cancelling it would cancel the whole subtree',
      );
      expect(run.traceId, ambient.traceId);
      expect(run.cancellation.isCancelled, isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      expect(
        run.cancellation.isCancelled,
        isTrue,
        reason: 'unmount must cancel the in-flight compute work',
      );
    });

    testWidgets('cancels the superseded context when the input changes', (
      tester,
    ) async {
      final pool = _RecordingComputePool();
      Widget app(int input) => ZfaComputeBuilder<int, int>(
        pool: pool,
        input: input,
        work: (value) => value * 2,
        builder: (_, snapshot) => Text('${snapshot.data?.valueOrNull}'),
      );

      await _pump(tester, app(1));
      await tester.pumpAndSettle();
      final first = pool.contexts.single!;

      await _pump(tester, app(2));
      await tester.pumpAndSettle();

      expect(pool.contexts, hasLength(2));
      expect(
        first.cancellation.isCancelled,
        isTrue,
        reason: 'a superseded run keeps consuming compute slots otherwise',
      );
      expect(pool.contexts.last!.cancellation.isCancelled, isFalse);
      expect(find.text('4'), findsOneWidget);
    });
  });

  group('ZuraffaAppRunner lifecycle', () {
    testWidgets('rapid retries wait for the pending bootstrap disposal', (
      tester,
    ) async {
      final gate = Completer<void>();
      var boots = 0;
      late void Function() retry;

      await _pump(
        tester,
        ZuraffaAppRunner(
          bootstrap: () async {
            boots++;
            if (boots == 1) {
              return Result<ZuraffaBootstrap, AppFailure>.err(
                AppFailure.notFound(message: 'first boot failed'),
              );
            }
            return _boot(
              modules: <ZfaModule>[_GatedStopModule('slow', gate.future)],
            );
          },
          builder: (_, _) => const Text('ready'),
          error: (_, _, retryFn) {
            retry = retryFn;
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(boots, 1);

      // Boot once so the runner owns a live bootstrap.
      retry();
      await tester.pumpAndSettle();
      expect(boots, 2);
      expect(find.text('ready'), findsOneWidget);

      // Two rapid retries: the second must not start another bootstrap while
      // the first is still disposing the previous one.
      retry();
      retry();
      await tester.pump();

      expect(
        boots,
        2,
        reason:
            'a retry must not interleave with the disposal of the '
            'bootstrap the previous retry is tearing down',
      );

      gate.complete();
      await tester.pumpAndSettle();
      expect(boots, 3);
    });
  });

  group('setState during build', () {
    // Flutter allows marking a DESCENDANT of the element being built; it throws
    // when the marked element is a sibling or ancestor. A sibling widget that
    // updates the shared signal while it builds is exactly that shape, and is
    // the reported "setState() or markNeedsBuild() called during build".
    testWidgets('a signal written from a sibling during build does not throw', (
      tester,
    ) async {
      final signal = ZfaSignal<int>(Object(), 0);
      var write = false;
      late StateSetter rebuild;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return Column(
              children: <Widget>[
                ZfaSignalBuilder<int>(
                  signal: signal,
                  builder: (_, value) => Text('$value'),
                ),
                Builder(
                  builder: (_) {
                    if (write) {
                      signal.value = signal.value + 1;
                    }
                    return const SizedBox();
                  },
                ),
              ],
            );
          },
        ),
      );

      write = true;
      rebuild(() {});
      await tester.pump();

      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets(
      'a controller state written from a sibling during build does not throw',
      (tester) async {
        final controller = _StubController(Object());
        var write = false;
        late StateSetter rebuild;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Column(
                children: <Widget>[
                  ControlledWidget<_StubController>.value(
                    controller: controller,
                    builder: (_, scoped) => Text('${scoped.state.value}'),
                  ),
                  Builder(
                    builder: (_) {
                      if (write) {
                        controller.state.value = 'second';
                      }
                      return const SizedBox();
                    },
                  ),
                ],
              );
            },
          ),
        );

        write = true;
        rebuild(() {});
        await tester.pump();

        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(find.text('second'), findsOneWidget);
      },
    );
  });
}
