package dev.arrrrny.zuraffa_background

import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Data
import java.util.concurrent.TimeUnit

/**
 * Places and removes WorkManager wakeups, keyed by the schedule id (never the
 * task name). The Dart side ([BackgroundSchedulerAdapter]) owns the durable
 * registry and ledger; this class is the OS-side placement only.
 *
 * Contract notes:
 * - A periodic registration replaces any existing registration with the same
 *   id (`ExistingPeriodicWorkPolicy.UPDATE`); a one-off replaces too
 *   (`ExistingWorkPolicy.REPLACE`), so scheduling an existing id replaces it
 *   across kinds.
 * - Android's `PeriodicWorkRequest` floor is 15 minutes; a shorter periodic
 *   interval is clamped to that floor with a logged warning (WorkManager would
 *   reject it otherwise). The Dart contract still requires a positive interval.
 * - `requiresNetwork` / `requiresUnmetered` / `requiresCharging` map to
 *   WorkManager [Constraints]; the backoff policy and initial delay are carried
 *   onto the request.
 */
internal class BackgroundWorkScheduler(
  private val workManager: WorkManager,
) {
  fun schedulePeriodic(
    id: String,
    taskName: String,
    intervalMs: Long,
    initialDelayMs: Long,
    requiresNetwork: Boolean,
    requiresUnmetered: Boolean,
    requiresCharging: Boolean,
    backoffPolicy: Int,
  ) {
    val flooredIntervalMs = flooredPeriodicMs(intervalMs)
    if (flooredIntervalMs != intervalMs) {
      // Documented clamping: Android cannot express a periodic wakeup shorter
      // than 15 minutes, so the OS floor wins (the Dart side already required
      // interval > 0).
      android.util.Log.w(
        TAG,
        "periodic interval ${intervalMs}ms below the 15min WorkManager floor; clamping to ${flooredIntervalMs}ms",
      )
    }
    val request = PeriodicWorkRequest.Builder(
      BackgroundWorker::class.java,
      TimeUnit.MILLISECONDS,
      flooredIntervalMs,
    )
      .setInitialDelay(initialDelayMs.coerceAtLeast(0), TimeUnit.MILLISECONDS)
      .setConstraints(buildConstraints(requiresNetwork, requiresUnmetered, requiresCharging))
      .applyBackoff(backoffPolicy)
      .setInputData(workInput(id, taskName))
      .build()
    workManager.enqueueUniquePeriodicWork(id, ExistingPeriodicWorkPolicy.UPDATE, request)
  }

  fun scheduleOneOff(
    id: String,
    taskName: String,
    initialDelayMs: Long,
    requiresNetwork: Boolean,
    requiresUnmetered: Boolean,
    requiresCharging: Boolean,
    backoffPolicy: Int,
  ) {
    val request = OneTimeWorkRequest.Builder(BackgroundWorker::class.java)
      .setInitialDelay(initialDelayMs.coerceAtLeast(0), TimeUnit.MILLISECONDS)
      .setConstraints(buildConstraints(requiresNetwork, requiresUnmetered, requiresCharging))
      .applyBackoff(backoffPolicy)
      .setInputData(workInput(id, taskName))
      .build()
    workManager.enqueueUniqueWork(id, ExistingWorkPolicy.REPLACE, request)
  }

  fun cancel(id: String) {
    workManager.cancelUniqueWork(id)
  }

  fun cancelAll() {
    workManager.cancelAllWork()
  }

  private fun buildConstraints(
    requiresNetwork: Boolean,
    requiresUnmetered: Boolean,
    requiresCharging: Boolean,
  ): Constraints {
    val builder = Constraints.Builder()
    when {
      requiresUnmetered -> builder.setRequiredNetworkType(NetworkType.UNMETERED)
      requiresNetwork -> builder.setRequiredNetworkType(NetworkType.CONNECTED)
    }
    if (requiresCharging) builder.setRequiresCharging(true)
    return builder.build()
  }

  private fun workInput(id: String, taskName: String): Data =
    Data.Builder()
      .putString(KEY_ID, id)
      .putString(KEY_TASK_NAME, taskName)
      .build()

  /** Applies the Dart backoff index onto a request builder (fluent). */
  private fun <B : androidx.work.WorkRequest.Builder<*>> B.applyBackoff(policy: Int): B {
    val (backoffPolicy, delaySeconds) = when (policy) {
      1 -> BackoffPolicy.LINEAR to 30L
      2 -> BackoffPolicy.EXPONENTIAL to 30L
      else -> BackoffPolicy.EXPONENTIAL to 0L // none => default immediate retry
    }
    return setBackoffCriteria(backoffPolicy, delaySeconds, TimeUnit.SECONDS)
  }

  /** The OS floor for a periodic interval, clamped (Android: 15 minutes). */
  fun flooredPeriodicMs(intervalMs: Long): Long = intervalMs.coerceAtLeast(MIN_PERIODIC_MS)

  companion object {
    const val TAG = "ZuraffaBackground"
    const val KEY_ID = "taskId"
    const val KEY_TASK_NAME = "taskName"
    const val MIN_PERIODIC_MS = 15 * 60 * 1000L // Android's periodic floor.

    // BackgroundRunOutcomeWire indices (keep in sync with the Dart wire enum).
    const val OUTCOME_COMPLETED = 0
    const val OUTCOME_CHECKPOINTED_FOREGROUND = 1
    const val OUTCOME_REQUIRES_USER_AUTH = 2
    const val OUTCOME_FAILED_RETRYABLE = 3
  }
}