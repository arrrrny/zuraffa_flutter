// The X-Ray acceptance proof (arrrrny/zuraffa_flutter#110).
//
// The live Element walker and the programmatic UI action handler are owned by
// the UI kit (arrrrny/zuraffa_ui#266) because the kit is the package that
// consumes this facade; this harness puts both in one graph with the facade it
// takes by path and drives them against a really mounted Flutter tree:
// contract markers and plain widgets across an open `showDialog` and
// `showModalBottomSheet` overlay, then `tap`, `enterText`, `scrollIntoView`
// and `waitFor` through real pointer dispatch, plus the release-mode refusal.
//
// The SDK's Material entrypoint is deprecated in favour of `material_ui` on
// this Flutter line; `showDialog` / `showModalBottomSheet` are the Flutter
// primitives the issue names and `material_ui` is their replacement here
// (added as a dev_dependency, so the harness takes it directly as the emitted
// E2E test does) — no file-level suppression is needed.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_ui/dynamic_ui.dart';
import 'package:zuraffa_ui/zfa.dart';

/// A mounted surface carrying every shape the driver must reach.
final class _Harness extends StatefulWidget {
  const _Harness();

  @override
  State<_Harness> createState() => _HarnessState();
}

final class _HarnessState extends State<_Harness> {
  int _taps = 0;
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ZfaContractMarker(
          contractId: 'row.counter',
          child: GestureDetector(
            onTap: () => setState(() => _taps++),
            child: Text('taps $_taps'),
          ),
        ),
        ZfaContractMarker(
          contractId: 'form.name',
          child: SizedBox(
            height: 40,
            child: EditableText(
              controller: _text,
              focusNode: _focus,
              style: const TextStyle(color: Color(0xFF000000)),
              cursorColor: const Color(0xFF000000),
              backgroundCursorColor: const Color(0xFF000000),
            ),
          ),
        ),
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ZfaContractMarker(
                    contractId: 'dialog.hello',
                    child: Text('dialog body'),
                  ),
                  // Unmarked on purpose: capture must report this plain
                  // widget as its own node, not fold its text into the
                  // marker above.
                  Text('dialog plain copy'),
                ],
              ),
            ),
            child: const Text('open dialog'),
          ),
        ),
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => const ZfaContractMarker(
                contractId: 'sheet.hello',
                child: Text('sheet body'),
              ),
            ),
            child: const Text('open sheet'),
          ),
        ),
        SizedBox(
          height: 200,
          child: SingleChildScrollView(
            child: Column(
              children: <Widget>[
                for (var index = 0; index < 50; index++)
                  ZfaContractMarker(
                    contractId: 'row.$index',
                    child: SizedBox(height: 60, child: Text('row $index')),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Widget _app() => const MaterialApp(home: Scaffold(body: _Harness()));

ZfaXrayTreeSnapshot _capture(WidgetTester tester) =>
    ZfaXrayElementCapture.capture(
      tester.element(find.byType(_Harness)),
      context: const ZfaXrayCaptureContext(locale: 'en'),
    );

Map<String, Object?> _firstMatch(
  ZfaXrayElementActionHandler handler,
  Map<String, Object?> request,
) {
  final matches =
      handler.query(request)['matches']! as List<Map<String, Object?>>;
  return matches.first;
}

/// Runs [request] and pumps the frame the action schedules before it answers.
Future<Map<String, Object?>> _act(
  WidgetTester tester,
  ZfaXrayElementActionHandler handler,
  Map<String, Object?> request,
) async {
  final pending = handler.act(request);
  await tester.pump();
  return await pending;
}

void main() {
  Future<ZfaXrayElementActionHandler> pump(WidgetTester tester) async {
    await tester.pumpWidget(_app());
    final root = tester.element(find.byType(_Harness));
    return ZfaXrayElementActionHandler(() => root);
  }

  group('ZfaXrayElementCapture over the emitted facade', () {
    testWidgets('discovers contract markers and plain widgets', (tester) async {
      await tester.pumpWidget(_app());

      final snapshot = _capture(tester);
      final counter = snapshot.byContractId['row.counter']!;

      expect(counter.resolvedText, 'taps 0');
      expect(counter.bounds, isNotNull);
      expect(counter.bounds!.width, greaterThan(0));
      expect(counter.hitTestable, isTrue);
      expect(snapshot.byContractId['form.name'], isNotNull);
      // The scroll view's plain widgets are reachable as well, not only the
      // marked contract ids.
      expect(snapshot.nodes, isNotEmpty);
      expect(
        snapshot.nodes.where((node) => node.contractId.startsWith('row.')),
        isNotEmpty,
      );
    });

    testWidgets('discovers an open showDialog overlay', (tester) async {
      await tester.pumpWidget(_app());
      expect(_capture(tester).byContractId['dialog.hello'], isNull);

      await tester.tap(find.text('open dialog'));
      await tester.pumpAndSettle();

      final snapshot = _capture(tester);
      final node = snapshot.byContractId['dialog.hello']!;
      expect(node.resolvedText, 'dialog body');
      expect(node.layer, 'overlay');
      expect(node.bounds, isNotNull);

      // The unmarked widget beside the marker is discovered as a separate
      // node of its own, not as text aggregated into the marker node.
      final plain = snapshot.nodes
          .where((candidate) => candidate.resolvedText == 'dialog plain copy')
          .toList();
      expect(plain, isNotEmpty);
      expect(
        plain.every((candidate) => candidate.contractId != 'dialog.hello'),
        isTrue,
      );
    });

    testWidgets('discovers an open showModalBottomSheet overlay', (
      tester,
    ) async {
      await tester.pumpWidget(_app());

      await tester.tap(find.text('open sheet'));
      await tester.pumpAndSettle();

      final node = _capture(tester).byContractId['sheet.hello']!;
      expect(node.resolvedText, 'sheet body');
      expect(node.layer, 'overlay');
    });
  });

  group('ZfaXrayElementActionHandler over the emitted facade', () {
    testWidgets('tap runs the real gesture arena', (tester) async {
      final handler = await pump(tester);

      final result = await _act(tester, handler, <String, Object?>{
        'action': 'tap',
        'contractId': 'row.counter',
      });

      expect(result['ok'], isTrue, reason: '${result['error']}');
      expect(
        _firstMatch(handler, <String, Object?>{
          'contractId': 'row.counter',
        })['resolvedText'],
        'taps 1',
      );
    });

    testWidgets('enterText updates the editable state', (tester) async {
      final handler = await pump(tester);

      final result = await _act(tester, handler, <String, Object?>{
        'action': 'enterText',
        'contractId': 'form.name',
        'text': 'hello xray',
      });

      expect(result['ok'], isTrue, reason: '${result['error']}');
      final match = _firstMatch(handler, <String, Object?>{
        'contractId': 'form.name',
      });
      expect(match['resolvedText'], 'hello xray');
      expect(match['resolvedValue'], 'hello xray');
      expect(match['interactiveActions'], contains('enterText'));
    });

    testWidgets('scrollIntoView brings an offscreen row into view', (
      tester,
    ) async {
      final handler = await pump(tester);

      final before = _firstMatch(handler, <String, Object?>{
        'contractId': 'row.40',
      });
      expect(
        (before['bounds']! as Map<String, Object?>)['y'],
        greaterThan(200),
      );

      final result = await _act(tester, handler, <String, Object?>{
        'action': 'scrollIntoView',
        'contractId': 'row.40',
      });

      expect(result['ok'], isTrue, reason: '${result['error']}');
      final after = _firstMatch(handler, <String, Object?>{
        'contractId': 'row.40',
      });
      final bounds = after['bounds']! as Map<String, Object?>;
      final rowRect = Rect.fromLTWH(
        (bounds['x']! as num).toDouble(),
        (bounds['y']! as num).toDouble(),
        (bounds['width']! as num).toDouble(),
        (bounds['height']! as num).toDouble(),
      );
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      expect(rowRect.left, greaterThanOrEqualTo(viewport.left));
      expect(rowRect.top, greaterThanOrEqualTo(viewport.top));
      expect(rowRect.right, lessThanOrEqualTo(viewport.right));
      expect(rowRect.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(after['scrollable'], isTrue);
    });

    testWidgets('waitFor resolves once the UI matches', (tester) async {
      final handler = await pump(tester);
      var completed = false;
      final waiting = handler
          .act(<String, Object?>{
            'action': 'waitFor',
            'contractId': 'row.counter',
            'text': 'taps 1',
          })
          .then((result) {
            completed = true;
            return result;
          });

      // The text still reads "taps 0": waitFor must keep polling rather than
      // answer success immediately.
      await tester.pump(const Duration(milliseconds: 50));
      expect(completed, isFalse);
      expect(
        _firstMatch(handler, <String, Object?>{
          'contractId': 'row.counter',
        })['resolvedText'],
        'taps 0',
      );

      await _act(tester, handler, <String, Object?>{
        'action': 'tap',
        'contractId': 'row.counter',
      });
      await tester.pump(const Duration(milliseconds: 100));
      final result = await waiting;

      expect(result['ok'], isTrue, reason: '${result['error']}');
    });

    testWidgets('waitFor reports no success when the text never matches', (
      tester,
    ) async {
      final handler = await pump(tester);

      final pending = handler.act(<String, Object?>{
        'action': 'waitFor',
        'contractId': 'row.counter',
        'text': 'taps 99',
        'timeoutMs': 150,
      });
      await tester.pump(const Duration(milliseconds: 100));
      final result = await pending;

      expect(result['ok'], isFalse);
      expect('${result['error']}', contains('timed out'));
    });

    testWidgets('a release-mode handler refuses and captures nothing', (
      tester,
    ) async {
      await tester.pumpWidget(_app());
      final handler = ZfaXrayElementActionHandler(
        () => tester.element(find.byType(_Harness)),
        mode: ZfaXrayBuildMode.release,
      );

      final pending = handler.act(<String, Object?>{
        'action': 'tap',
        'contractId': 'row.counter',
      });
      await tester.pump();
      final acted = await pending;
      expect(acted['ok'], isFalse);
      expect(find.text('taps 0'), findsOneWidget);
      expect(
        handler.query(<String, Object?>{'contractId': 'row.counter'}),
        <String, Object?>{'count': 0, 'matches': <Object?>[]},
      );
    });
  });
}
