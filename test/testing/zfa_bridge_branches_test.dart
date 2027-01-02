// Hand-written coverage test for bridge branches the generated smoke tests
// do not exercise: `of` outside a scope throwing, `maybeOf` outside returning
// null, `updateShouldNotify` firing on rebuild, and the `FieldViolation.matches`
// path branches. This file is deliberately NOT emitted by zuraffa_codegen (no
// GENERATED header) — it complements, and never edits, the generated
// test/bridges/*_test.dart files, which the codegen owns.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

ZfaMarketContext _market(String countryCode) => ZfaMarketContext(
  languageTag: 'en',
  countryCode: countryCode,
  currencyCode: 'USD',
  timeZoneId: 'UTC',
  isRtl: false,
);

void main() {
  group('ZfaScope', () {
    testWidgets('of outside a scope throws a FlutterError', (tester) async {
      BuildContext? captured;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (c) {
              captured = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(() => ZfaScope.of<int>(captured!), throwsA(isA<FlutterError>()));
    });

    testWidgets('maybeOf outside returns null, inside returns the value', (
      tester,
    ) async {
      BuildContext? outside;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (c) {
              outside = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(ZfaScope.maybeOf<int>(outside!), isNull);

      String? inside;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ZfaScope<int>(
            value: 42,
            child: Builder(
              builder: (c) {
                inside = ZfaScope.maybeOf<int>(c)?.toString();
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(inside, '42');
    });

    testWidgets(
      'updateShouldNotify fires and rebuilds when the value changes',
      (tester) async {
        // The dependent is created once and reused across both pumps so the
        // test proves the EXISTING element is notified and rebuilt in place
        // (same BuildContext), not replaced by a fresh subtree.
        BuildContext? firstContext;
        BuildContext? secondContext;
        final child = Builder(
          builder: (c) {
            if (firstContext == null) {
              firstContext = c;
            } else {
              secondContext = c;
            }
            return Text('${ZfaScope.of<int>(c)}');
          },
        );
        Widget build(int v) => Directionality(
          textDirection: TextDirection.ltr,
          child: ZfaScope<int>(value: v, child: child),
        );
        await tester.pumpWidget(build(7));
        expect(find.text('7'), findsOneWidget);
        await tester.pumpWidget(build(8));
        expect(find.text('8'), findsOneWidget);
        expect(
          identical(firstContext, secondContext),
          isTrue,
          reason:
              'the dependent must persist and rebuild in place via '
              'updateShouldNotify, not be recreated',
        );
      },
    );
  });

  group('ZfaMarketScope', () {
    testWidgets('of outside a scope throws a FlutterError', (tester) async {
      BuildContext? captured;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (c) {
              captured = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(() => ZfaMarketScope.of(captured!), throwsA(isA<FlutterError>()));
    });

    testWidgets('maybeOf outside returns null, inside returns the market', (
      tester,
    ) async {
      BuildContext? outside;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (c) {
              outside = c;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(ZfaMarketScope.maybeOf(outside!), isNull);

      String? inside;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ZfaMarketScope(
            market: _market('US'),
            child: Builder(
              builder: (c) {
                inside = ZfaMarketScope.maybeOf(c)?.countryCode;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(inside, 'US');
    });

    testWidgets(
      'updateShouldNotify fires and rebuilds when the market changes',
      (tester) async {
        // The dependent is created once and reused across both pumps so the
        // test proves the EXISTING element is notified and rebuilt in place
        // (same BuildContext), not replaced by a fresh subtree.
        BuildContext? firstContext;
        BuildContext? secondContext;
        final child = Builder(
          builder: (c) {
            if (firstContext == null) {
              firstContext = c;
            } else {
              secondContext = c;
            }
            return Text(ZfaMarketScope.of(c).countryCode);
          },
        );
        Widget build(String code) => Directionality(
          textDirection: TextDirection.ltr,
          child: ZfaMarketScope(market: _market(code), child: child),
        );
        await tester.pumpWidget(build('US'));
        expect(find.text('US'), findsOneWidget);
        await tester.pumpWidget(build('CA'));
        expect(find.text('CA'), findsOneWidget);
        expect(
          identical(firstContext, secondContext),
          isTrue,
          reason:
              'the dependent must persist and rebuild in place via '
              'updateShouldNotify, not be recreated',
        );
      },
    );
  });

  group('ZfaFormField violation matching', () {
    testWidgets('matches a nested path under the field (field/)', (
      tester,
    ) async {
      await _pumpViolation(tester, '/email/sub', 'email');
      expect(find.text('invalid'), findsOneWidget);
    });

    testWidgets('matches an indexed path under the field (field[)', (
      tester,
    ) async {
      await _pumpViolation(tester, '/email[0]', 'email');
      expect(find.text('invalid'), findsOneWidget);
    });

    testWidgets(
      'does not match a path that only ends in the field (/x/email)',
      (tester) async {
        // #2104: a leaf field must not false-attach a nested path that merely
        // ends in it; matching is prefix-only (ZfaFieldViolationMatch.matches).
        await _pumpViolation(tester, '/x/email', 'email');
        expect(find.text('ok'), findsOneWidget);
      },
    );

    testWidgets('does not match an unrelated path', (tester) async {
      await _pumpViolation(tester, '/other', 'email');
      expect(find.text('ok'), findsOneWidget);
    });

    testWidgets('does not match a sibling name that contains the field as a '
        'prefix (/emailAddress)', (tester) async {
      await _pumpViolation(tester, '/emailAddress', 'email');
      expect(find.text('ok'), findsOneWidget);
    });

    testWidgets('does not match a sibling name that contains the field as a '
        'suffix (/myemail)', (tester) async {
      await _pumpViolation(tester, '/myemail', 'email');
      expect(find.text('ok'), findsOneWidget);
    });

    testWidgets('updateShouldNotify fires when the violations list changes', (
      tester,
    ) async {
      // The dependent (ZfaFormField) is created once and reused across both
      // pumps so the test proves the EXISTING element is notified and rebuilt
      // in place (same BuildContext), not replaced by a fresh subtree.
      BuildContext? firstContext;
      BuildContext? secondContext;
      final field = ZfaFormField(
        field: 'email',
        builder: (context, v) {
          if (firstContext == null) {
            firstContext = context;
          } else {
            secondContext = context;
          }
          return Text(v?.path ?? 'ok');
        },
      );
      Widget build(List<FieldViolation> violations) => Directionality(
        textDirection: TextDirection.ltr,
        child: ZfaViolationScope(violations: violations, child: field),
      );
      await tester.pumpWidget(
        build([
          FieldViolation(path: '/email', expected: 'String', actual: 'int'),
        ]),
      );
      expect(find.text('/email'), findsOneWidget);
      await tester.pumpWidget(
        build([
          FieldViolation(path: '/email/sub', expected: 'String', actual: 'int'),
        ]),
      );
      expect(find.text('/email/sub'), findsOneWidget);
      expect(
        identical(firstContext, secondContext),
        isTrue,
        reason:
            'the dependent must persist and rebuild in place via '
            'updateShouldNotify, not be recreated',
      );
    });
  });
}

Future<void> _pumpViolation(
  WidgetTester tester,
  String path,
  String field,
) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ZfaViolationScope(
        violations: [
          FieldViolation(path: path, expected: 'String', actual: 'int'),
        ],
        child: ZfaFormField(
          field: field,
          builder: (context, v) => Text(v == null ? 'ok' : 'invalid'),
        ),
      ),
    ),
  );
}
