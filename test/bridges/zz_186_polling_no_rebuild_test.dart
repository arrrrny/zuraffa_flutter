// Regression test for arrrrny/zuraffa_flutter#186.
//
// Defect: the polling bridges (`ZfaSyncStatusBuilder`, `ZfaTaskProgressBuilder`)
// call `setState` on every `Timer.periodic` tick even when the polled value is
// unchanged, rebuilding the full subtree each tick. The fix guards the rebuild
// with equality on the polled value, so an unchanged value produces no rebuild.
//
// This test is RED on the unfixed tree (the builder rebuilds every tick) and
// GREEN after the re-emit carries the equality guard. It lives here (not in the
// generated `test/bridges/zfa_*_builder_test.dart`, which only smoke-test the
// barrel) so re-emitting the facade does not clobber it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

final class _TestEntity implements ZorphyEntityBase<String> {
  const _TestEntity();

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

final class _TestCodec implements ZfaOutboxCodec<_TestEntity, String> {
  const _TestCodec();

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  testWidgets(
    'ZfaSyncStatusBuilder does not rebuild when the polled value is unchanged',
    (tester) async {
      var builds = 0;
      Widget app() => Directionality(
            textDirection: TextDirection.ltr,
            child: ZfaSyncStatusBuilder<_TestEntity, String>(
              outbox: ZfaSyncOutbox<_TestEntity, String>(
                storage: InMemoryOutboxStorage(),
                codec: const _TestCodec(),
              ),
              interval: const Duration(milliseconds: 100),
              builder: (context, value) {
                builds++;
                return const SizedBox.shrink();
              },
            ),
          );

      await tester.pumpWidget(app());
      // Let the initial read/settle settle before measuring.
      await tester.pump();
      final buildsAfterInitial = builds;
      expect(buildsAfterInitial, greaterThan(0));

      // Advance several polling intervals with a CONSTANT value (0 pending,
      // 0 conflicts). The fixed bridge must not rebuild; the unfixed one
      // rebuilds on every tick.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(); // flush the async _refresh microtask + frame
      }

      expect(
        builds,
        buildsAfterInitial,
        reason: 'rebuilt $builds times total (${builds - buildsAfterInitial} '
            'extra) across 5 unchanged ticks; the equality guard must suppress '
            'rebuilds when pending/conflicts are unchanged',
      );
    },
  );

  testWidgets(
    'ZfaTaskProgressBuilder does not rebuild when the polled value is unchanged',
    (tester) async {
      var builds = 0;
      Widget app() => Directionality(
            textDirection: TextDirection.ltr,
            child: ZfaTaskProgressBuilder(
              storage: InMemoryTaskStorage(),
              clock: ZfaVirtualClock.atEpoch(DateTime.utc(2027, 1, 2, 12, 0, 0)),
              interval: const Duration(milliseconds: 100),
              builder: (context, value) {
                builds++;
                return const SizedBox.shrink();
              },
            ),
          );

      await tester.pumpWidget(app());
      await tester.pump(); // let the initial read/settle settle
      final buildsAfterInitial = builds;
      expect(buildsAfterInitial, greaterThan(0));

      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(); // flush the async _refresh microtask + frame
      }

      expect(
        builds,
        buildsAfterInitial,
        reason: 'rebuilt $builds times total (${builds - buildsAfterInitial} '
            'extra) across 5 unchanged ticks; the equality guard must suppress '
            'rebuilds when the task snapshot is unchanged',
      );
    },
  );
}