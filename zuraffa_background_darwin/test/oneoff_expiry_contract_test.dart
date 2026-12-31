import 'dart:io';

import 'package:test/test.dart';

/// Regression contract for issue #221 (arrrrny/zuraffa_flutter) and the
/// CodeRabbit fixes round on PR #224:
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
/// 3. The resubmit must be epoch-owned (a stale run cannot replace a newer
///    registration), return the submission result and recover natively (re
///    submit the stored request) when the fresh submit is rejected — the Dart
///    adapter does not re-place on `failedRetryable` (it only updates the
///    ledger), so the native re-submit is the re-placement — and apply a
///    bounded increasing delay for repeated parked outcomes instead of a tight
///    1s loop.
/// 4. The macOS one-off completion must use the shared success rule (defer a
///    parked/requires-auth one-off instead of finishing it), matching iOS.
///
/// The Swift plugin cannot compile offline (no Swift toolchain/Apple SDK on
/// the Linux host), so, exactly like `darwin_channel_parity_test.dart`, the
/// contract is asserted against the Swift source; the native XCTest in
/// `darwin/test/` drives the same pure helpers on the macOS lane.
///
/// Red on the unfixed tree: the one-off expiration completed success:true
/// without resubmitting, `isAckedResult` was undefined, no explicit one-off
/// success decision existed, `resubmitOneOff` took no epoch and deleted the
/// stored request on rejection, and the macOS one-off finished parked results.
void main() {
  final swift = File('darwin/src/ZuraffaBackgroundPlugin.swift')
      .readAsStringSync();

  /// The one-off expiration closure: the LAST `task.expirationHandler = {`
  /// — now the shared `runAndComplete`'s handler (issue #192 dedup), which
  /// serves both the periodic park and the one-off resubmit-and-fail — up to
  /// its `self.runWork(`.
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

  /// The shared run-and-complete block (issue #192): `runAndComplete` holds
  /// the gate, expiration handler, work completion and one-off resubmit for
  /// all four Darwin handlers. Returns its work-completion region from the
  /// `self.runWork(` call to the first `private func cancel(`, so the helper
  /// calls it must make and the resubmit-before-false ordering are pinned on
  /// the shared body.
  String oneOffWorkCompletionTail() {
    final start = swift.indexOf('private func runAndComplete<T: BGTask>(');
    expect(
      start,
      isNonNegative,
      reason: 'runAndComplete must exist (issue #192 dedup)',
    );
    final runWork = swift.indexOf(
      'self.runWork(id: id, taskName: meta.taskName) { outcome in',
      start,
    );
    expect(
      runWork,
      greaterThan(start),
      reason: 'runAndComplete must run work through runWork',
    );
    final end = swift.indexOf('private func cancel(', runWork);
    expect(
      end,
      greaterThan(runWork),
      reason: 'the work block must lead to cancel',
    );
    return swift.substring(runWork, end);
  }

  test('issue #221: one-off expiry resubmits with stored constraints, then fails (never success)', () {
    final closure = oneOffExpirationClosure();
    // The fix introduces the epoch-owned resubmit (finding @5111422849 passed
    // the captured fireEpoch; @5111422861 returns the submission result and
    // recovers natively).
    expect(
      closure,
      contains(
        'resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: .checkpointedForForeground)',
      ),
      reason: 'one-off expiry must resubmit the stored one-off (epoch-guarded) before failing',
    );
    // Resubmit happens before the false completion (item 3), and the one-off
    // branch reports failure rather than the periodic checkpoint park.
    final resubmitIdx = closure.indexOf(
      'resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: .checkpointedForForeground)',
    );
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

  test('review @5111422849: resubmitOneOff is epoch-owned and serialized with registration changes', () {
    // The helper takes the captured epoch and verifies ownership before
    // rebuilding/submitting, so a superseded run cannot replace a newer
    // registration or alter its earliest-begin.
    expect(
      swift,
      contains(
        'resubmitOneOff(id: String, fireEpoch: Int, outcome: Outcome) -> Bool',
      ),
      reason: 'resubmitOneOff must take the caller fireEpoch and return the submission result',
    );
    expect(
      swift,
      contains('taskEpoch[id] == fireEpoch'),
      reason: 'the resubmit must verify the caller still owns the registration via the epoch',
    );
    // The check-and-submit is serialized with the register path (which records
    // the epoch under the same lock).
    expect(
      swift,
      contains('registrationLock.lock()'),
      reason: 'the resubmit check-and-submit must be serialized with registration changes',
    );
  });

  test('review @5111422861: resubmit returns the result and recovers natively by re-submitting the stored request', () {
    // Both callers pass the captured epoch and the live outcome.
    expect(
      swift,
      contains(
        'resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: .checkpointedForForeground)',
      ),
      reason: 'the expiration caller must pass the captured epoch',
    );
    expect(
      swift,
      contains(
        'resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: outcome)',
      ),
      reason:
          'the work-completion caller must pass the captured epoch and outcome',
    );
    // On a rejected fresh submit the helper re-submits the stored request as
    // recovery (preserving constraints) and keeps it rather than deleting it —
    // the Dart adapter does not re-place on failedRetryable, so the native
    // re-submit is the re-placement.
    expect(
      swift,
      contains('submit(stored)'),
      reason: 'rejection must recover by re-submitting the stored request, not dropping it',
    );
    expect(
      swift,
      contains('periodicTasks[id] = stored'),
      reason: 'the stored request must be preserved when both submits fail, not deleted',
    );
  });

  test('review @5111422868: bounded increasing delay for repeated parked outcomes', () {
    // A per-id consecutive-parked counter drives an increasing, capped delay so
    // a one-off that cannot finish in the background does not resubmit on a
    // tight 1s loop.
    expect(
      swift,
      contains('oneOffParkedResubmits'),
      reason: 'repeated parked resubmits must be counted',
    );
    expect(
      swift,
      contains('5_000'),
      reason: 'the parked delay must increase after the first retry',
    );
    expect(
      swift,
      contains('30_000'),
      reason: 'the parked delay must keep increasing',
    );
    expect(
      swift,
      contains('300_000'),
      reason: 'the parked delay must be capped (bounded retries)',
    );
  });

  test('review: the work-completion block requires the helper calls and resubmits before completing false', () {
    // Finding 4: the assertions must inspect the work-completion block and
    // require the helper calls there, not just helper declarations. The block
    // computes success via completesSuccess, resubmits via needsResubmit +
    // resubmitOneOff (with the epoch/outcome), and only then completes false.
    final tail = oneOffWorkCompletionTail();
    expect(
      tail,
      contains('completesSuccess'),
      reason: 'the work-completion block must use the shared success decision',
    );
    expect(
      tail,
      contains('needsResubmit'),
      reason: 'the work-completion block must use the resubmit decision',
    );
    final resubmitIdx = tail.indexOf(
      'resubmitOneOff(id: id, fireEpoch: fireEpoch, outcome: outcome)',
    );
    expect(
      resubmitIdx,
      greaterThan(-1),
      reason: 'the work block must resubmit with epoch+outcome',
    );
    expect(
      tail.indexOf('setTaskCompleted(success: false)', resubmitIdx),
      greaterThan(resubmitIdx),
      reason: 'the work block must resubmit BEFORE completing false (never consume a parked one-off as success)',
    );
  });

  test('review (outside diff): the macOS schedule shares the #221 success rule via scheduleDarwin', () {
    // The macOS one-off defers a parked/requires-auth outcome instead of
    // finishing it, matching the iOS rule — through the shared scheduleDarwin
    // helper (issue #192 dedup), not a duplicated one-off body.
    expect(
      swift,
      contains(
        'Self.completesSuccess(isPeriodic: isPeriodic, outcome: outcome, acked: acked)',
      ),
      reason: 'the shared macOS completion must use the shared success rule',
    );
    expect(
      swift,
      contains('completion(isPeriodic || success ? .finished : .deferred)'),
      reason: 'a periodic finishes on ack; a one-off finishes only on computed success (parked defers)',
    );
  });

  test('issue #192: all four handlers delegate to the shared helpers (no duplicated bodies)', () {
    // iOS: both wakeup handlers run through runAndComplete.
    expect(
      swift,
      contains(
        'runAndComplete(task: task, id: id, meta: meta, fireEpoch: fireEpoch)',
      ),
      reason:
          'handlePeriodic and handleProcessing must delegate to runAndComplete',
    );
    // macOS: both schedule handlers delegate to scheduleDarwin.
    expect(
      swift,
      contains(
        'try scheduleDarwin(id: id, taskName: taskName, intervalMs: intervalMs, initialDelayMs: initialDelayMs, repeats: true, isPeriodic: true)',
      ),
      reason:
          'schedulePeriodicDarwin must delegate to scheduleDarwin (periodic)',
    );
    expect(
      swift,
      contains(
        'try scheduleDarwin(id: id, taskName: taskName, intervalMs: 0, initialDelayMs: initialDelayMs, repeats: false, isPeriodic: false)',
      ),
      reason: 'scheduleOneOffDarwin must delegate to scheduleDarwin (one-off)',
    );
    // The extracted helpers exist with the issue's names.
    expect(
      swift,
      contains('private func runAndComplete<T: BGTask>('),
      reason: 'runAndComplete(task:id:meta:fireEpoch:) must exist',
    );
    expect(
      swift,
      contains('private func scheduleDarwin('),
      reason: 'scheduleDarwin(...) must exist',
    );
  });

  test('review @5111422868: a completed one-off cancels its pending resubmit (epoch-guarded)', () {
    // Foreground/OS completion of a one-off cancels any pending resubmit so
    // completed work cannot run again, but only when this wakeup still owns
    // the registration (a superseded one must not cancel a newer
    // re-registration), and never for a periodic (which keeps its cadence).
    expect(
      swift,
      contains('if !meta.isPeriodic, self.taskEpoch[id] == fireEpoch {'),
      reason: 'the one-off success path must cancel only when it still owns the registration',
    );
    expect(
      swift,
      contains('cancel(id: id)'),
      reason: 'a completed one-off must cancel the pending resubmit',
    );
  });
}
