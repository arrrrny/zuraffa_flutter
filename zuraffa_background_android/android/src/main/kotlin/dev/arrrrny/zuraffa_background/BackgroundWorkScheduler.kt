package dev.arrrrny.zuraffa_background

import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.Operation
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
 *   id (`ExistingPeriodicWorkPolicy.REPLACE`, which also replaces an existing
 *   one-off); a one-off replaces too (`ExistingWorkPolicy.REPLACE`), so
 *   scheduling an existing id replaces it across kinds. UPDATE is not used:
 *   WorkManager 2.9.1 rejects it over an existing one-off. Both builders carry
 *   a plugin tag so cancelAll cannot touch other plugins' work.
 * - The WorkManager unique-work name is plugin-prefixed (`zuraffa_background:<id>`)
 *   while the original id stays in the input data (fix: a host app's own unique
 *   work named like a schedule id is neither replaced nor cancelled by this
 *   plugin; periodic/one-off/cancel share the prefixed name so cross-kind
 *   replacement still works).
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
    epoch: Int,
    taskName: String,
    intervalMs: Long,
    initialDelayMs: Long,
    requiresNetwork: Boolean,
    requiresUnmetered: Boolean,
    requiresCharging: Boolean,
    backoffPolicy: Int,
  ): Operation {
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
      flooredIntervalMs,
      TimeUnit.MILLISECONDS,
    )
      .setInitialDelay(initialDelayMs.coerceAtLeast(0), TimeUnit.MILLISECONDS)
      .setConstraints(buildConstraints(requiresNetwork, requiresUnmetered, requiresCharging))
      .applyBackoff(backoffPolicy)
      .setInputData(workInput(id, taskName, epoch))
      .addTag(WORK_TAG)
      .build()
    // REPLACE, not UPDATE: WorkManager 2.9.1 rejects UPDATE when the existing
    // unique work is a one-off (cross-kind replacement), and REPLACE handles
    // both directions (fix: one-off-to-periodic replacement). The unique-work
    // name is plugin-prefixed so host work with a matching id is untouched.
    return workManager.enqueueUniquePeriodicWork(
      workName(id),
      ExistingPeriodicWorkPolicy.REPLACE,
      request,
    )
  }

  fun scheduleOneOff(
    id: String,
    epoch: Int,
    taskName: String,
    initialDelayMs: Long,
    requiresNetwork: Boolean,
    requiresUnmetered: Boolean,
    requiresCharging: Boolean,
    backoffPolicy: Int,
  ): Operation {
    val request = OneTimeWorkRequest.Builder(BackgroundWorker::class.java)
      .setInitialDelay(initialDelayMs.coerceAtLeast(0), TimeUnit.MILLISECONDS)
      .setConstraints(buildConstraints(requiresNetwork, requiresUnmetered, requiresCharging))
      .applyBackoff(backoffPolicy)
      .setInputData(workInput(id, taskName, epoch))
      .addTag(WORK_TAG)
      .build()
    return workManager.enqueueUniqueWork(
      workName(id),
      ExistingWorkPolicy.REPLACE,
      request,
    )
  }

  fun cancel(id: String): Operation {
    // Cancel by the same plugin-prefixed unique-work name, so a host app's work
    // named like the schedule id is untouched (fix).
    return workManager.cancelUniqueWork(workName(id))
  }

  fun cancelAll(): Operation {
    // Cancel only work tagged with this plugin (fix: cancelAllWork would
    // cancel other plugins'/app modules' work in the shared database).
    return workManager.cancelAllWorkByTag(WORK_TAG)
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

  private fun workInput(id: String, taskName: String, epoch: Int): Data =
    Data.Builder()
      .putString(KEY_ID, id)
      .putString(KEY_TASK_NAME, taskName)
      .putInt("epoch", epoch)
      .build()

  /** The plugin-prefixed WorkManager unique-work name for [id]. The original
   * id is kept in the input data (see [workInput]); the prefix namespaces the
   * unique work so host work with a matching id is not selected/cancelled
   * (fix: work-name namespacing). Periodic, one-off and cancel all use this
   * same name, so cross-kind replacement by id still works. */
  private fun workName(id: String): String = "$WORK_TAG:$id"

  /**
   * Applies the Dart backoff index onto a request builder (fluent).
   *
   * Backoff floor (issue #194): WorkManager's [BackoffPolicy] offers LINEAR
   * and EXPONENTIAL only — there is no "none" — and a request that never
   * calls setBackoffCriteria still carries the WorkManager defaults
   * `backoffPolicy = EXPONENTIAL` and `backoffDelayDuration =
   * DEFAULT_BACKOFF_DELAY_MILLIS` (30_000ms). So index 0 ('none') cannot
   * disable backoff; it leaves the 30s EXPONENTIAL floor in place. This
   * function therefore never sets an invalid zero-delay exponential: for 0
   * and any out-of-range index it returns the builder untouched, and the
   * resulting request still carries the 30s EXPONENTIAL floor — documented
   * here because the Dart contract's 'none' cannot express "no backoff" on
   * Android.
   */
  private fun <B : androidx.work.WorkRequest.Builder<B, *>> B.applyBackoff(policy: Int): B {
    val (backoffPolicy, delaySeconds) = when (policy) {
      1 -> BackoffPolicy.LINEAR to 30L
      2 -> BackoffPolicy.EXPONENTIAL to 30L
      // 0 ('none') / out-of-range: leave the builder untouched so no
      // zero-delay exponential is set; the 30s EXPONENTIAL floor still applies
      // (WorkManager has no "none" policy) — see the KDoc above.
      else -> return this
    }
    return setBackoffCriteria(backoffPolicy, delaySeconds, TimeUnit.SECONDS)
  }

  /** The OS floor for a periodic interval, clamped (Android: 15 minutes). */
  fun flooredPeriodicMs(intervalMs: Long): Long = intervalMs.coerceAtLeast(MIN_PERIODIC_MS)

  companion object {
    const val TAG = "ZuraffaBackground"
    /// The tag every work request this plugin schedules carries, so cancelAll
    /// targets only this plugin's work (fix: cancelAllWork is app-wide).
    const val WORK_TAG = "zuraffa_background"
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