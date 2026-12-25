/// The zuraffa_background platform interface: the OS-tier background
/// scheduler contract, the durable storage seam, and the pure-Dart adapter
/// that implements `ZfaBackgroundSchedulerPort` +
/// `ZfaBackgroundCheckpointLedger` over them.
///
/// This package depends on `zuraffa_core` only — it is the kernel-facing
/// contract, with no Flutter import and no third-party platform SDK. The OS
/// implementations (`zuraffa_background_android`,
/// `zuraffa_background_darwin`) and the method-channel glue
/// (`zuraffa_background`) live outside it and satisfy [ZfaBackgroundPlatform].
library;

export 'src/background_scheduler_adapter.dart';
export 'src/background_storage.dart';
export 'src/zfa_background_platform.dart';
