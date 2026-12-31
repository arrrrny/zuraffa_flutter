import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_background/zuraffa_background.dart';

/// Direct 1:1 mirrored unit tests for the handwritten
/// `zuraffa_background/lib/src/json_file_storage.dart`
/// (`JsonFileBackgroundStorage`), per issue #196.
void main() {
  group('JsonFileBackgroundStorage (mirrored)', () {
    late Directory dir;
    late JsonFileBackgroundStorage storage;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('zuraffa_json_storage_');
      storage = JsonFileBackgroundStorage(dir.path);
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('returns empty map on missing file and survives corrupt JSON without '
        'throwing uncaught FormatException', () async {
      // Missing file: a clean empty document, not a throw.
      expect(storage.read(), isEmpty);

      // Corrupt JSON: the FormatException from jsonDecode must be contained
      // and surface as an empty map, never an uncaught FormatException.
      File('${dir.path}/zuraffa_background.json')
          .writeAsStringSync('{ this is not valid json');
      expect(
        storage.read(),
        isEmpty,
        reason: 'corrupt JSON must degrade to an empty map, not throw',
      );
    });

    test('round-trips rapid sequential writes atomically without leaking .tmp files', () async {
      var seq = 0;
      Map<String, Object?> last = const <String, Object?>{};
      for (var i = 0; i < 50; i++) {
        seq++;
        last = <String, Object?>{
          'seq': seq,
          'payload': 'payload-$seq',
          'nested': <String, Object?>{'n': seq},
        };
        storage.write(last);
        // Each write is an atomic rename: the document reads back exactly
        // what was written, with no torn/partial content.
        expect(storage.read(), last);
        // No temp file may linger after a successful atomic replace.
        final leftovers = (await dir.list().toList())
            .where((e) => e.path.endsWith('.tmp'))
            .toList();
        expect(leftovers, isEmpty, reason: 'write $i left a .tmp file');
      }
      // The final document is the last write.
      expect(storage.read(), last);
    });
  });
}
