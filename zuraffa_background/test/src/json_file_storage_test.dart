import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_background/zuraffa_background.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/runtime.dart';

/// The read()-permission regression needs a non-root POSIX user to produce a
/// real [FileSystemException]; as root (or on Windows) `chmod` cannot block
/// reads, so the test would pass vacuously there — skip it instead of masking.
/// Mirrors the convention in zuraffa_background_test.dart.
final bool _posixNonRoot =
    !Platform.isWindows && Process.runSync('id', ['-u']).stdout.trim() != '0';

/// Direct 1:1 mirrored unit tests for the handwritten
/// `zuraffa_background/lib/src/json_file_storage.dart`
/// (`JsonFileBackgroundStorage`), per issue #196.

/// A platform that succeeds, so the adapter's durable-document path is what
/// the assertions exercise.
class _OkPlatform implements ZfaBackgroundPlatform {
  @override
  Future<void> initialize() async {}
  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) async {}
  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) async {}
  @override
  Future<void> cancel(String id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> dispose() async {}
}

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

  group('a failed read must not erase the existing document (issue #220)', () {
    late Directory dir;
    late JsonFileBackgroundStorage storage;
    late BackgroundSchedulerAdapter adapter;
    final context = ZfaContext.root();

    /// The document file the storage owns, and a one-off schedule to place.
    File docFile() =>
        File('${dir.path}${Platform.pathSeparator}zuraffa_background.json');
    ZfaBackgroundSchedule schedule(String id) => ZfaBackgroundSchedule(
      id: id,
      taskName: 'task_$id',
      interval: const Duration(minutes: 1),
    );

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('zuraffa_220_');
      storage = JsonFileBackgroundStorage(dir.path);
      adapter = BackgroundSchedulerAdapter(
        platform: _OkPlatform(),
        storage: storage,
      );
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    /// Places one schedule so the document exists and holds a registration.
    Future<void> seed() async {
      final result = await adapter.scheduleOneOff(schedule('seed'), context);
      expect(result.isOk, isTrue, reason: 'the seed schedule must succeed');
    }

    test('a valid non-object document (`[]`): scheduling returns Err and does not rewrite it', () async {
      await seed();

      docFile().writeAsStringSync('[]');
      final tampered = docFile().readAsStringSync();

      final result = await adapter.scheduleOneOff(schedule('second'), context);

      expect(
        result.isErr,
        isTrue,
        reason: 'a non-object JSON root is a failed read and must fail closed',
      );
      expect(docFile().readAsStringSync(), tampered);
    });

    test(
      'a corrupt document: scheduling returns Err and does not rewrite it',
      () async {
        await seed();

        docFile().writeAsStringSync('{ this is not valid json');
        final tampered = docFile().readAsStringSync();

        final result = await adapter.scheduleOneOff(
          schedule('second'),
          context,
        );

        expect(
          result.isErr,
          isTrue,
          reason: 'a failed read must not silently reset the document',
        );
        expect(
          docFile().readAsStringSync(),
          tampered,
          reason: 'the document must not be rewritten from a failed read',
        );
      },
    );

    test(
      'an unreadable (permissions) document: scheduling returns Err and '
      'does not rewrite it',
      // A permission FileSystemException needs a non-root POSIX user; as root
      // or on Windows chmod cannot block reads, so the test would pass
      // vacuously — skip it instead of masking (CodeRabbit, PR #231).
      skip: _posixNonRoot
          ? null
          : 'POSIX non-root required to produce the error',
      () async {
        await seed();
        final before = docFile().readAsStringSync();

        await Process.run('chmod', ['000', docFile().path]);

        final result = await adapter.scheduleOneOff(
          schedule('second'),
          context,
        );

        expect(result.isErr, isTrue);
        // Restore readability and prove the bytes were not replaced.
        await Process.run('chmod', ['600', docFile().path]);
        expect(docFile().readAsStringSync(), before);
      },
    );

    test(
      'a corrupt document: cancelling returns Err and does not rewrite it',
      () async {
        await seed();

        docFile().writeAsStringSync('{ this is not valid json');
        final tampered = docFile().readAsStringSync();

        final result = await adapter.cancel('seed', context);

        expect(result.isErr, isTrue);
        expect(docFile().readAsStringSync(), tampered);
      },
    );

    test('a corrupt document: saveCheckpoint does not rewrite it', () async {
      await seed();

      docFile().writeAsStringSync('{ this is not valid json');
      final tampered = docFile().readAsStringSync();

      adapter.saveCheckpoint('seed', {'step': 1});

      expect(
        docFile().readAsStringSync(),
        tampered,
        reason:
            'a checkpoint write derived from a failed read must not '
            'erase the document',
      );
    });

    test('an absent document (never written) still schedules — absent is not '
        'a failed read', () async {
      final result = await adapter.scheduleOneOff(schedule('fresh'), context);
      expect(result.isOk, isTrue);
      expect(await docFile().exists(), isTrue);
    });
  });
}
