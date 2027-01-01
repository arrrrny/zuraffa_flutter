import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';

/// The [zuraffa_background] plugin lifecycle as a [ZfaModule].
///
/// It owns the platform seam's release: [stop] disposes the platform, so a
/// supervisor shutdown tears the method-channel seam down instead of leaking
/// the channel registration (the audit's "dispose the platform in
/// [ZfaModule.stop]"). Disposing releases the seam without cancelling durable
/// OS registrations, so a shutdown leaves durable schedules alive; callers
/// that intend to erase them call `cancelAll` explicitly. Initialization is
/// unchanged — [ZfaBackground.create] (or the composition) prepares the seam;
/// this module guarantees its release. [ZfaPlatformPort.dispose] is idempotent
/// and safe after a partial setup.
class ZfaBackgroundModule extends ZfaModule {
  /// Creates a module around an already-constructed platform seam.
  ZfaBackgroundModule(this._platform);

  final ZfaBackgroundPlatform _platform;

  @override
  String get id => 'zuraffa_background';

  /// Releases the platform seam. Idempotent and safe after a partial setup.
  @override
  Future<void> stop() async {
    await _platform.dispose();
  }
}
