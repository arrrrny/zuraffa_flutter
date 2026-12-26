/// The durable seam behind [BackgroundSchedulerAdapter].
///
/// One document holds the authoritative registration registry and the
/// checkpoint/retry ledger as JSON maps. The adapter reads it before every
/// operation and writes it back after every mutation, so a process termination
/// loses nothing the OS did not lose. The concrete persistent store lives in
/// `zuraffa_background` (a JSON file under the app data directory);
/// [InMemoryBackgroundStorage] backs tests and the conformance suite.
abstract interface class BackgroundStorage {
  /// The current document, or an empty map when nothing is stored.
  Map<String, Object?> read();

  /// Replaces the stored document with [document].
  void write(Map<String, Object?> document);
}

/// A [BackgroundStorage] held in memory — the conformance suite's backend and
/// a starting point for embedders that persist elsewhere.
final class InMemoryBackgroundStorage implements BackgroundStorage {
  Map<String, Object?> _document = <String, Object?>{};

  @override
  Map<String, Object?> read() => _document;

  @override
  void write(Map<String, Object?> document) => _document = document;
}
