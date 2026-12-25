package dev.arrrrny.zuraffa_background

import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * Robolectric coverage of the Android scheduling logic: place periodic/one-off,
 * replace by id (across kinds), cancel one / cancel all, and the 15-minute
 * periodic floor. Run on an Android/CI host (Robolectric is JVM-based; this
 * Linux lane has no Android SDK, so the sources are delivered and verified by
 * inspection, not executed here).
 */
@RunWith(RobolectricTestRunner::class)
class BackgroundWorkSchedulerTest {
  private lateinit var context: android.content.Context
  private lateinit var workManager: WorkManager
  private lateinit var scheduler: BackgroundWorkScheduler

  @Before
  fun setUp() {
    context = RuntimeEnvironment.getApplication()
    WorkManagerTestInitHelper.initializeTestWorkManager(context)
    workManager = WorkManager.getInstance(context)
    scheduler = BackgroundWorkScheduler(workManager)
  }

  @After
  fun tearDown() {
    workManager.cancelAllWork()
  }

  @Test
  fun `periodic floor clamps a sub-15-minute interval`() {
    assertEquals(
      BackgroundWorkScheduler.MIN_PERIODIC_MS,
      scheduler.flooredPeriodicMs(5 * 60 * 1000L),
    )
    assertEquals(
      30 * 60 * 1000L,
      scheduler.flooredPeriodicMs(30 * 60 * 1000L),
    )
  }

  @Test
  fun `schedules a periodic wakeup and replaces it by id`() {
    scheduler.schedulePeriodic(
      id = "t1", taskName = "sync", intervalMs = 30_000L,
      initialDelayMs = 0L, requiresNetwork = true, requiresUnmetered = false,
      requiresCharging = false, backoffPolicy = 2,
    ).getResult().get()
    scheduler.schedulePeriodic(
      id = "t1", taskName = "sync", intervalMs = 60_000L,
      initialDelayMs = 0L, requiresNetwork = true, requiresUnmetered = false,
      requiresCharging = false, backoffPolicy = 2,
    ).getResult().get()
    val infos = workManager.getWorkInfosForUniqueWork("t1").get()
    assertEquals(1, infos.size) // replacement, not a duplicate
    assertEquals(
      androidx.work.WorkInfo.State.ENQUEUED,
      infos[0].state,
    )
  }

  @Test
  fun `a one-off replaces a periodic registration with the same id`() {
    scheduler.schedulePeriodic(
      id = "same", taskName = "a", intervalMs = 60_000L,
      initialDelayMs = 0L, requiresNetwork = false, requiresUnmetered = false,
      requiresCharging = false, backoffPolicy = 0,
    ).getResult().get()
    scheduler.scheduleOneOff(
      id = "same", taskName = "b", initialDelayMs = 0L,
      requiresNetwork = false, requiresUnmetered = false,
      requiresCharging = true, backoffPolicy = 1,
    ).getResult().get()
    val infos = workManager.getWorkInfosForUniqueWork("same").get()
    assertEquals(1, infos.size) // cross-kind replace (REPLACE, not UPDATE)
    assertEquals(androidx.work.WorkInfo.State.ENQUEUED, infos[0].state)
  }

  @Test
  fun `cancel removes one registration and cancelAll removes every one`() {
    scheduler.schedulePeriodic(
      id = "a", taskName = "a", intervalMs = 60_000L, initialDelayMs = 0L,
      requiresNetwork = false, requiresUnmetered = false,
      requiresCharging = false, backoffPolicy = 0,
    ).getResult().get()
    scheduler.schedulePeriodic(
      id = "b", taskName = "b", intervalMs = 60_000L, initialDelayMs = 0L,
      requiresNetwork = false, requiresUnmetered = false,
      requiresCharging = false, backoffPolicy = 0,
    ).getResult().get()
    scheduler.cancel("a").getResult().get()
    // WorkManager 2.9.1 cancellation keeps the record with state CANCELLED
    // (fix: assert the state, not the record's absence).
    val aInfos = workManager.getWorkInfosForUniqueWork("a").get()
    assertEquals(1, aInfos.size)
    assertEquals(androidx.work.WorkInfo.State.CANCELLED, aInfos[0].state)
    // b is untouched and still active after cancelling only a.
    val bStates = workManager.getWorkInfosForUniqueWork("b").get().map { it.state }
    assertTrue(bStates.all { it == androidx.work.WorkInfo.State.ENQUEUED })

    scheduler.cancelAll().getResult().get()
    val bInfos = workManager.getWorkInfosForUniqueWork("b").get()
    assertEquals(1, bInfos.size)
    assertEquals(androidx.work.WorkInfo.State.CANCELLED, bInfos[0].state)
  }
}