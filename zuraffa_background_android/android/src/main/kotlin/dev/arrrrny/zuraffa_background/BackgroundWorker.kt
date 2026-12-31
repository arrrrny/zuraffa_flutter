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
 * When no work hook is installed but a Flutter engine is attached (the plugin
 * is used for scheduling only), the wakeup reports `checkpointedForForeground`:
 * the task is parked with its checkpoint intact and no retry burned, so the
 * foreground tier resumes it. With no engine and no work hook,
 * `resolveOutcome` returns null and the worker requeues instead, consuming the
 * retry budget so the wakeup replays once an engine is available.
 */
internal class BackgroundWorker(
  context: Context,
  parameters: WorkerParameters,
) : Worker(context, parameters) {
  override fun doWork(): Result {
    val id = inputData.getString(BackgroundWorkScheduler.KEY_ID) ?: return Result.failure()
    val taskName = inputData.getString(BackgroundWorkScheduler.KEY_TASK_NAME) ?: id
    val outcome = ZuraffaBackgroundPlugin.resolveOutcome(id, taskName)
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
    // Deliver the outcome on the main thread and wait for the Dart
    // acknowledgement before returning the WorkManager result (fix: the old
    // latch counted down on send, so the worker reported success even when the
    // Dart ledger never recorded the outcome).
    val epoch = inputData.getInt("epoch", 0)
    val latch = ZuraffaBackgroundPlugin.reportOutcome(id, outcome, epoch)
    if (latch == null) {
      // Headless (no engine): the channel cannot ack, but with no engine the
      // only non-null resolveOutcome can return is the native workHandler fast
      // path, so the work already ran. Consume it by the outcome instead of
      // requeueing (fix: #176 - no retry loop on a headless wakeup).
      return when (outcome) {
        BackgroundWorkScheduler.OUTCOME_COMPLETED -> Result.success()
        BackgroundWorkScheduler.OUTCOME_FAILED_RETRYABLE -> Result.retry()
        else -> Result.success() // parked outcomes are reported; the OS stops here
      }
    }
    if (!latch.await(5, TimeUnit.SECONDS)) {
      // No Dart acknowledgement: the checkpoint was not recorded, so requeue
      // for replay rather than consume the wakeup as a successful park.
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