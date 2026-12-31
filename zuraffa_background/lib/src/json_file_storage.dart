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
  Map<String, Object?> read() {
    try {
      final decoded = jsonDecode(_file.readAsStringSync());
      return decoded is Map
          ? decoded.cast<String, Object?>()
          : <String, Object?>{};
    } on PathNotFoundException {
      // The document is gone (never written, or removed between reads): start
      // clean rather than crash the scheduler.
      return <String, Object?>{};
    } on FileSystemException {
      // Unreadable document (permission or I/O error): start clean rather than
      // crash the scheduler; the OS registrations remain authoritative for
      // wakeups and the next schedule re-persists a valid document.
      return <String, Object?>{};
    } on FormatException {
      // Corrupt or hand-edited document: start clean rather than crash the
      // scheduler; the OS registrations remain authoritative for wakeups and
      // the next schedule re-persists a valid document.
      return <String, Object?>{};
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
