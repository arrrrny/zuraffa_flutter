package dev.arrrrny.zuraffa_background

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * The headless OS wakeup. Runs outside the Flutter widget tree with no Flutter
 * dependency; it runs the app's background work (the integration hook, e.g.
 * zik_zak's `DwsBackgroundGraph`) and reports the outcome back to Dart over the
 * method channel so the adapter's checkpoint ledger records it.
 *
 * When no work hook is installed (the plugin is used for scheduling only), the
 * wakeup reports `checkpointedForForeground`: the task is parked with its
 * checkpoint intact and no retry burned, so the foreground tier resumes it. A
 * background wakeup that the app has not hooked work for must not burn the
 * retry budget.
 */
internal class BackgroundWorker(
  context: Context,
  parameters: WorkerParameters,
) : Worker(context, parameters) {
  override fun doWork(): Result {
    val id = inputData.getString(BackgroundWorkScheduler.KEY_ID) ?: return Result.failure()
    val taskName = inputData.getString(BackgroundWorkScheduler.KEY_TASK_NAME) ?: id
    val epoch = inputData.getInt("epoch", 0)
    val outcome = ZuraffaBackgroundPlugin.resolveOutcome(id, taskName, epoch)
      ?: run {
        // No Flutter engine attached (cold start): the outcome cannot be
        // recorded in the Dart ledger, so do not consume the wakeup as a
        // successful park — requeue it for when an engine is available (fix).
        android.util.Log.w(
          BackgroundWorkScheduler.TAG,
          "no Flutter engine attached for wakeup $id; requeueing",
        )
        return Result.retry()
      }
    // Bounds-check the resolved outcome before reporting it (fail-closed: an
    // out-of-range code must not be reported as a parked success).
    if (outcome !in 0..3) {
      android.util.Log.w(BackgroundWorkScheduler.TAG, "outcome $outcome out of range for wakeup $id; failing closed")
      return Result.failure()
    }
    // Deliver the outcome on the main thread and wait for the Dart
    // acknowledgement before returning the WorkManager result (fix: the old
    // latch counted down on send, so the worker reported success even when the
    // Dart ledger never recorded the outcome).
    val ack = ZuraffaBackgroundPlugin.reportOutcome(id, outcome, epoch)
      ?: run {
        android.util.Log.w(
          BackgroundWorkScheduler.TAG,
          "no Flutter engine attached for wakeup $id; requeueing",
        )
        return Result.retry()
      }
    if (!ack.latch.await(5, TimeUnit.SECONDS) || !ack.acked.get()) {
      // Not acked: the checkpoint was not recorded, so requeue for replay
      // rather than consume the wakeup as a successful park. The latch is
      // counted down immediately on an error/notImplemented/dead-channel reply,
      // so this returns at once instead of stalling the full 5 seconds (fix:
      // issue 163); the timeout remains as the backstop for a reply that never
      // arrives at all.
      android.util.Log.w(
        BackgroundWorkScheduler.TAG,
        "no Dart acknowledgement for wakeup $id outcome $outcome; requeueing",
      )
      return Result.retry()
    }
    return when (outcome) {
      BackgroundWorkScheduler.OUTCOME_COMPLETED -> Result.success()
      BackgroundWorkScheduler.OUTCOME_FAILED_RETRYABLE -> Result.retry()
      else -> Result.success() // parked outcomes are reported; the OS stops here
    }
  }
}