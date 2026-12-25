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

  @override
  Map<String, Object?> read() {
    if (!_file.existsSync()) return <String, Object?>{};
    try {
      final decoded = jsonDecode(_file.readAsStringSync());
      return decoded is Map
          ? decoded.cast<String, Object?>()
          : <String, Object?>{};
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
    _file.writeAsStringSync(const JsonEncoder().convert(document));
  }
}
