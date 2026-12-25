import 'package:flutter/services.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';
import 'package:zuraffa_core/durable.dart';

/// The [ZfaBackgroundPlatform] implementation over a Flutter method channel.
///
/// The native implementations (`zuraffa_background_android`,
/// `zuraffa_background_darwin`) register a handler on the same channel and
/// report finished wakeups back to [onRunOutcome], which the app-facing factory
/// wires to the adapter's checkpoint ledger.
class MethodChannelZfaBackgroundPlatform implements ZfaBackgroundPlatform {
  MethodChannelZfaBackgroundPlatform({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  /// The method channel every implementation shares.
  static const String channelName = _channelName;
  static const String _channelName = 'zuraffa_background';

  final MethodChannel _channel;

  /// Invoked when the OS reports a finished wakeup, so the ledger can record
  /// the outcome. Null when the embedder drives outcomes itself.
  void Function(String taskId, ZfaBackgroundRunOutcome outcome)? onRunOutcome;

  @override
  Future<void> initialize() async {
    // Register the incoming-outcome handler. The native side is attached by
    // the plugin before Dart runs, so no handshake call is needed here.
    _channel.setMethodCallHandler(_handleCall);
  }

  @override
  Future<void> registerPeriodic(BackgroundScheduleDesc schedule) =>
      _channel.invokeMethod<void>('registerPeriodic', schedule.toMap());

  @override
  Future<void> registerOneOff(BackgroundScheduleDesc schedule) =>
      _channel.invokeMethod<void>('registerOneOff', schedule.toMap());

  @override
  Future<void> cancel(String id) =>
      _channel.invokeMethod<void>('cancel', <String, Object?>{'id': id});

  @override
  Future<void> cancelAll() =>
      _channel.invokeMethod<void>('cancelAll', <String, Object?>{});

  Future<Object?> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'reportOutcome':
        final args = (call.arguments as Map).cast<String, Object?>();
        final id = args['id']! as String;
        final wire = BackgroundRunOutcomeWire.values[args['outcome']! as int];
        onRunOutcome?.call(id, outcomeFromWire(wire));
        return null;
      default:
        // An unhandled method: answer null rather than throwing, so a native
        // probe never surfaces as a raw channel error.
        return null;
    }
  }
}
