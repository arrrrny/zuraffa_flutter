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
  ///
  /// Non-throwing: an unreadable or corrupt document also surfaces as an
  /// empty map here. Callers that must not lose data need [readOrNull], which
  /// distinguishes a failed read from an absent one.
  Map<String, Object?> read();

  /// Replaces the stored document with [document].
  void write(Map<String, Object?> document);

  /// Reads the current document, distinguishing a failed read from an absent
  /// one.
  ///
  /// Returns the stored document when it could be read — including an empty
  /// map when the document does not exist yet, which is a legitimate empty
  /// document — and null when the read failed (unreadable or corrupt). A
  /// caller that mutates must treat null as "do not write": writing a document
  /// derived from a failed read would erase the existing registrations and
  /// checkpoint.
  Map<String, Object?>? readOrNull();
}

/// A [BackgroundStorage] held in memory — the conformance suite's backend and
/// a starting point for embedders that persist elsewhere.
final class InMemoryBackgroundStorage implements BackgroundStorage {
  Map<String, Object?> _document = <String, Object?>{};

  @override
  Map<String, Object?> read() => _document;

  @override
  Map<String, Object?>? readOrNull() => _document;

  @override
  void write(Map<String, Object?> document) => _document = document;
}
