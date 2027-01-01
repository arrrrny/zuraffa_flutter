package dev.arrrrny.zuraffa_background

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * Regression for #176: `resolveOutcome` must invoke the native `workHandler`
 * even when no Flutter engine is attached (headless cold start). The old code
 * returned null on `channelRef == null` before invoking the hook, so the
 * worker requeued the wakeup and looped in `Result.retry()`.
 *
 * `channelRef` is the companion engine handle and stays null in a unit test
 * (no engine is attached), which is exactly the headless cold-start state the
 * issue reports.
 */
@RunWith(RobolectricTestRunner::class)
class ZuraffaBackgroundPluginResolveOutcomeTest {
  @After
  fun resetWorkHandler() {
    ZuraffaBackgroundPlugin.workHandler = null
  }

  @Test
  fun `resolveOutcome runs the workHandler with no engine attached`() {
    var seenId: String? = null
    var seenName: String? = null
    ZuraffaBackgroundPlugin.workHandler = { taskId, taskName ->
      seenId = taskId
      seenName = taskName
      BackgroundWorkScheduler.OUTCOME_COMPLETED
    }
    // channelRef is null: no engine attached (headless cold start).
    val outcome = ZuraffaBackgroundPlugin.resolveOutcome("t1", "sync")
    // Red on the unfixed tree: it returned null before invoking the hook.
    assertEquals(BackgroundWorkScheduler.OUTCOME_COMPLETED, outcome)
    assertEquals("t1", seenId)
    assertEquals("sync", seenName)
  }

  @Test
  fun `resolveOutcome returns null with no hook and no engine so the worker requeues`() {
    ZuraffaBackgroundPlugin.workHandler = null
    // channelRef is null and there is no hook: nothing ran, so the outcome is
    // null and the worker must requeue (the preserved behavior).
    val outcome = ZuraffaBackgroundPlugin.resolveOutcome("t2", "sync")
    assertNull(outcome)
  }
}
