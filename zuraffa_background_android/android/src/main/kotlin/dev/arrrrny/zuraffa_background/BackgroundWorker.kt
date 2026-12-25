package dev.arrrrny.zuraffa_background

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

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
    val outcome = ZuraffaBackgroundPlugin.workHandler?.invoke(id, taskName)
      ?: BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND
    ZuraffaBackgroundPlugin.reportOutcome(id, outcome)
    return when (outcome) {
      BackgroundWorkScheduler.OUTCOME_COMPLETED -> Result.success()
      BackgroundWorkScheduler.OUTCOME_FAILED_RETRYABLE -> Result.retry()
      else -> Result.success() // parked outcomes are reported; the OS stops here
    }
  }
}