/// zuraffa_background_android — the Android WorkManager implementation.
///
/// The Dart-side glue (method channel, durable ledger, adapter) lives in
/// `zuraffa_background` / `zuraffa_background_platform_interface`; this
/// package provides the Android side: a method-channel handler
/// (android/src/main/kotlin/dev/arrrrny/zuraffa_background/ZuraffaBackgroundPlugin.kt)
/// that places and removes WorkManager wakeups, and a headless worker that
/// reports each wakeup's outcome back to Dart so the ledger records it.
library;
