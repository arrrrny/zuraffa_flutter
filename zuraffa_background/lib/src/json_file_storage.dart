import 'dart:convert';
import 'dart:io';

import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';

/// The file name of the durable document under the app data directory.
const String _kDocumentName = 'zuraffa_background.json';

/// [BackgroundStorage] backed by a single JSON file under [appDataDirectory].
///
/// The registration registry and the checkpoint/retry ledger live in that one
/// document, so a process termination (the OS may kill a background app at any
/// point) loses nothing the OS did not lose: the next use re-reads the file.
class JsonFileBackgroundStorage implements BackgroundStorage {
  JsonFileBackgroundStorage(String appDataDirectory)
    : _file = File('$appDataDirectory${Platform.pathSeparator}$_kDocumentName');

  final File _file;

  /// Monotonic suffix making temp names unique within the process even when
  /// two writes share a microsecond.
  static int _nextTempSeq = 0;

  @override
  Map<String, Object?> read() => readOrNull() ?? <String, Object?>{};

  /// Reads the document, distinguishing a failed read from an absent one.
  ///
  /// Returns the document when it could be read — an absent document reads as
  /// an empty map, which is a legitimate empty document — and null when the
  /// read failed: the file is unreadable (permission or I/O error) or corrupt
  /// (not valid JSON). [read] stays non-throwing and maps a failed read and an
  /// absent document both to an empty map for callers that only need the
  /// value; callers that must not lose data use [readOrNull] and refuse to
  /// write when it returns null, because writing a document derived from a
  /// failed read would erase the existing registrations/checkpoint.
  @override
  Map<String, Object?>? readOrNull() {
    try {
      final decoded = jsonDecode(_file.readAsStringSync());
      // A valid JSON root that is not an object (e.g. `[]`) is a FAILED read,
      // not an empty document: the mutation must fail closed and leave the
      // original bytes untouched (CodeRabbit, PR #231).
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on PathNotFoundException {
      // The document is gone (never written, or removed between reads): a
      // clean empty document — readable, not a failure.
      return <String, Object?>{};
    } on FileSystemException {
      // Unreadable document (permission or I/O error): a FAILED read, not an
      // absent one.
      return null;
    } on FormatException {
      // Corrupt or hand-edited document: a FAILED read, not an absent one.
      return null;
    }
  }

  @override
  void write(Map<String, Object?> document) {
    _file.parent.createSync(recursive: true);
    // Write the replacement to a temporary file in the same directory and
    // rename it over the destination: rename is atomic, so a process killed
    // mid-write leaves the previous complete document intact instead of a
    // truncated one (which read() would treat as empty, losing the ledger).
    // The pid + microsecond stamp + monotonic sequence make the temp name
    // unique across isolates and processes, so concurrent writes never
    // collide; any write/rename failure removes the temp before rethrowing.
    final temp = File(
      '${_file.path}.$pid.'
      '${DateTime.now().microsecondsSinceEpoch}.${_nextTempSeq++}.tmp',
    );
    try {
      temp.writeAsStringSync(const JsonEncoder().convert(document));
      temp.renameSync(_file.path);
    } on Object {
      try {
        if (temp.existsSync()) temp.deleteSync();
      } on FileSystemException {
        // Preserve the original write/rename failure.
      }
      rethrow;
    }
  }
}
