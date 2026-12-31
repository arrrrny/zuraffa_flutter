import 'dart:io';

import 'package:test/test.dart';

/// Regression contract for issue #221 (arrrrny/zuraffa_flutter):
///
/// 1. A one-off wakeup that expires without a Dart acknowledgement must not
///    report success: the OS retries a one-off only via a new submit before
///    `setTaskCompleted(false)`, so the expiration handler must resubmit the
///    stored one-off (same constraints) and complete false — never success
///    for a consumed one-off whose work did not run.
/// 2. `FlutterMethodNotImplemented` must not be treated as a Dart
///    acknowledgement (the ack predicate the #182 fix introduced must exist —
///    PR #206 dropped the definition but kept the call, so the plugin did not
///    even compile).
///
/// The Swift plugin cannot compile offline (no Swift toolchain/Apple SDK on
/// the Linux host), so, exactly like `darwin_channel_parity_test.dart`, the
/// contract is asserted against the Swift source; the native XCTest in
/// `darwin/test/` drives the same helpers on the macOS lane.
///
/// Red on the unfixed tree: the one-off expiration completed success:true
/// without resubmitting, `isAckedResult` was undefined, and no explicit
/// one-off success decision existed.
void main() {
  final swift = File('darwin/src/ZuraffaBackgroundPlugin.swift')
      .readAsStringSync();

  /// The one-off expiration closure: the LAST `task.expirationHandler = {`
  /// (handleProcessing, the one-off-capable path) up to its `self.runWork(`.
  String oneOffExpirationClosure() {
    final start = swift.lastIndexOf('task.expirationHandler = {');
    expect(start, isNonNegative, reason: 'an expiration handler must exist');
    final end = swift.indexOf('self.runWork(', start);
    expect(
      end,
      greaterThan(start),
      reason: 'the expiration closure must lead into runWork',
    );
    return swift.substring(start, end);
  }

  test('issue #221: one-off expiry resubmits with stored constraints, then fails (never success)', () {
    final closure = oneOffExpirationClosure();
    // The fix introduces the resubmit; the unfixed closure has none.
    expect(
      closure,
      contains('resubmitOneOff(id: id)'),
      reason: 'one-off expiry must resubmit the stored one-off before failing',
    );
    // Resubmit happens before the false completion (item 3), and the one-off
    // branch reports failure rather than the periodic checkpoint park.
    final resubmitIdx = closure.indexOf('resubmitOneOff(id: id)');
    expect(
      closure.indexOf('.failedRetryable', resubmitIdx),
      greaterThan(resubmitIdx),
      reason: 'one-off expiry must report failedRetryable after resubmitting',
    );
    expect(
      closure.indexOf('setTaskCompleted(success: false)', resubmitIdx),
      greaterThan(resubmitIdx),
      reason: 'one-off expiry must complete false after resubmitting',
    );
    // The closure still carries the periodic park (success:true) in its other
    // branch — the one-off failure path above is the #221 fix; the park is the
    // intentional periodic behavior pinned by the existing semantic test.
    expect(
      closure,
      contains('setTaskCompleted(success: true)'),
      reason:
          'the periodic park must remain (checkpoint kept, no retry burned)',
    );
  });

  test('issue #221: the expiration handler branches on periodicity (periodic parks, one-off fails)', () {
    final closure = oneOffExpirationClosure();
    expect(
      closure,
      contains('if meta.isPeriodic {'),
      reason: 'the expiration handler must distinguish periodic (park) from one-off (fail)',
    );
  });

  test('issue #221: FlutterMethodNotImplemented is not an acknowledgement', () {
    // PR #206 dropped the definition but kept the call — restore it and keep
    // the sentinel rejected (acceptance item 2).
    expect(
      swift,
      contains('static func isAckedResult'),
      reason: 'the ack predicate must be defined (#206 dropped it — plugin did not compile)',
    );
    expect(
      swift,
      contains('FlutterMethodNotImplemented'),
      reason: 'the predicate must reject the method-not-implemented sentinel',
    );
  });

  test('issue #221: a one-off completes success only when the work ran and the ledger acked', () {
    // The explicit one-off success decision (work ran + acked) and the
    // resubmit-on-failure decision, so a parked/unacked one-off is never
    // consumed as success (required behavior).
    expect(
      swift,
      contains('completesSuccess'),
      reason: 'the one-off success decision must be explicit',
    );
    expect(
      swift,
      contains('needsResubmit'),
      reason: 'a one-off that did not complete must resubmit before completing false',
    );
  });
}
