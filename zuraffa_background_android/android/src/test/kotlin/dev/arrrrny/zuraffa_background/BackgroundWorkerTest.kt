package dev.arrrrny.zuraffa_background

import android.content.Context
import android.os.Looper
import androidx.work.Data
import androidx.work.ListenableWorker
import androidx.work.testing.TestListenableWorkerBuilder
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Robolectric coverage for the BackgroundWorker outcome path (issue #183):
 *
 *  - a Dart `error`/not-acknowledged `reportOutcome` must NOT stall the worker
 *    for the full 5s latch timeout — it must retry immediately (the latch is
 *    counted down on the ack and an `AtomicBoolean` records whether it was acked);
 *  - a 5s `runWork` timeout must NOT fire a duplicate `Result.retry()` while the
 *    first task still runs — engine-absent still requeues, but a timeout stops;
 *  - an out-of-range outcome code must NOT be reported as a parked success.
 *
 * The plugin's `dartInvoke` seam is driven directly (it defaults to the method
 * channel in production), so the test controls each Dart reply — success, error,
 * or no-reply (the 5s timeout) — without a live FlutterEngine. The companion
 * `channelRef` is installed reflectively (the plugin's FlutterPluginBinding needs
 * a live FlutterEngine, which a plain Robolectric test does not have); the worker
 * only reads the static channel + workHandler.
 */
@RunWith(RobolectricTestRunner::class)
class BackgroundWorkerTest {
  private lateinit var context: Context

  /** Every `reportOutcome` call's outcome code, for the ordering assertion
   *  (fix: an out-of-range outcome must never reach the Dart seam). */
  private val reportOutcomeCalls = mutableListOf<Int>()

  private fun inputData(id: String, epoch: Int = 0): Data = Data.Builder()
    .putString(BackgroundWorkScheduler.KEY_ID, id)
    .putString(BackgroundWorkScheduler.KEY_TASK_NAME, "sync")
    .putInt("epoch", epoch)
    .build()

  private fun worker(id: String = "w1", epoch: Int = 0): BackgroundWorker =
    TestListenableWorkerBuilder.from(context, BackgroundWorker::class.java)
      .setInputData(inputData(id, epoch))
      .build()

  private fun setChannelRef(channel: MethodChannel?) {
    // channelRef is a private static field on the OUTER class (not the companion)
    // and is an AtomicReference since #193; install the wrapped handle so the
    // worker sees the same engine channel (or null when detached).
    val field = ZuraffaBackgroundPlugin::class.java.declaredFields.first {
      it.name == "channelRef" && java.lang.reflect.Modifier.isStatic(it.modifiers)
    }
    field.isAccessible = true
    field.set(null, java.util.concurrent.atomic.AtomicReference(channel))
  }

  /** Drives the plugin's Dart seam: reportOutcome ack (true=success, false=error,
   *  null=no reply -> 5s timeout) and the runWork reply (null=no reply -> 5s
   *  timeout, else the outcome index). */
  private fun setDart(reportOutcomeAck: Boolean? = true, runWorkReply: Int? = null) {
    ZuraffaBackgroundPlugin.dartInvoke = { method, args, onSuccess, onFailure ->
      if (method == "reportOutcome") {
        // Record the reported outcome code so a test can assert the ordering
        // (fix: an out-of-range outcome must never reach reportOutcome).
        reportOutcomeCalls.add((args["outcome"] as? Int) ?: -1)
      }
      when (method) {
        "reportOutcome" -> when (reportOutcomeAck) {
          true -> onSuccess(0)
          false -> onFailure()
          null -> { /* no reply -> caller's latch times out */ }
        }
        "runWork" -> when (runWorkReply) {
          null -> { /* no reply -> 5s timeout */ }
          else -> onSuccess(runWorkReply)
        }
        else -> onFailure()
      }
    }
  }

  @Before
  fun setUp() {
    reportOutcomeCalls.clear()
    context = RuntimeEnvironment.getApplication()
    // Non-null channel so resolveOutcome does not take the engine-absent path;
    // the dartInvoke seam answers every call, so the channel itself is unused.
    setChannelRef(MethodChannel(NoopMessenger(), "zuraffa_background"))
    ZuraffaBackgroundPlugin.workHandler = null
    ZuraffaBackgroundPlugin.dartInvoke = null
  }

  @After
  fun tearDown() {
    setChannelRef(null)
    ZuraffaBackgroundPlugin.workHandler = null
    ZuraffaBackgroundPlugin.dartInvoke = null
  }

  /** Runs [worker] on a background thread while the test thread idles the main
   *  looper so the plugin's posted channel calls reach the seam. Returns the
   *  classified result and the wall-clock elapsed ms. */
  private fun runWorker(worker: BackgroundWorker, idleMainLooper: Boolean = true): Pair<String, Long> {
    val done = CountDownLatch(1)
    val outcome = AtomicReference<ListenableWorker.Result>()
    val start = System.currentTimeMillis()
    val t = Thread { outcome.set(worker.doWork()); done.countDown() }
    t.isDaemon = true
    t.start()
    val deadline = System.currentTimeMillis() + 20_000
    while (!done.await(20, TimeUnit.MILLISECONDS)) {
      if (idleMainLooper) shadowOf(Looper.getMainLooper()).idle()
      check(System.currentTimeMillis() < deadline) { "worker did not finish within 20s" }
    }
    t.join()
    return classify(outcome.get()) to (System.currentTimeMillis() - start)
  }

  private fun classify(result: ListenableWorker.Result): String = when (result.javaClass.simpleName) {
    "Success" -> "success"
    "Retry" -> "retry"
    else -> "failure"
  }

  // ---- the three regressions (RED on the unfixed tree) ----

  @Test
  fun `dart error on reportOutcome retries without a 5s stall`() {
    ZuraffaBackgroundPlugin.workHandler = { _, _ -> BackgroundWorkScheduler.OUTCOME_COMPLETED }
    setDart(reportOutcomeAck = false) // Dart rejects the ledger write
    val (kind, elapsedMs) = runWorker(worker())
    // Fixed: the latch is counted down on the error and acked==false, so the
    // worker retries immediately (well under the 5s latch). Unfixed: the error
    // leaves the latch uncounted, so the worker blocks the full 5s first.
    assertEquals("retry", kind)
    assertTrue("expected no 5s stall, took ${elapsedMs}ms", elapsedMs < 3000)
  }

  @Test
  fun `runWork 5s timeout does not retry while the first task still runs`() {
    ZuraffaBackgroundPlugin.workHandler = null // force the runWorkOnMain path
    setDart(reportOutcomeAck = true, runWorkReply = null) // Dart never answers runWork
    val (kind, elapsedMs) = runWorker(worker())
    // Fixed: engine present but the Dart runWork timed out -> park (success, no
    // duplicate retry) after the 5s. Unfixed: the timeout is conflated with
    // engine-absent -> Result.retry().
    assertEquals("success (park, no duplicate retry)", "success", kind)
    assertTrue("expected the 5s runWork timeout to elapse before parking, took ${elapsedMs}ms", elapsedMs > 4000)
  }

  @Test
  fun `out-of-range outcome is not reported as a parked success`() {
    ZuraffaBackgroundPlugin.workHandler = { _, _ -> 99 } // outside 0..3
    setDart(reportOutcomeAck = true)
    val (kind, _) = runWorker(worker())
    // Fixed: bounds-checked before reporting -> failure. Unfixed: falls through
    // to the parked `else -> success`.
    assertEquals("failure", kind)
    // Fix (CodeRabbit): the final result alone would still pass if the bounds
    // check moved after reportOutcome — assert nothing was reported instead.
    assertTrue(
      "reportOutcome must not be called for an out-of-range outcome, got $reportOutcomeCalls",
      reportOutcomeCalls.isEmpty(),
    )
  }

  // ---- negative controls: the fix must not regress these ----

  @Test
  fun `engine-absent without a work hook requeues with retry`() {
    setChannelRef(null) // no engine -> channelRef null
    ZuraffaBackgroundPlugin.workHandler = null // nothing ran -> must replay later
    val (kind, _) = runWorker(worker(), idleMainLooper = false)
    assertEquals("retry", kind)
  }

  @Test
  fun `engine-absent with a completing work hook consumes the outcome instead of requeueing`() {
    setChannelRef(null) // no engine -> channelRef null
    ZuraffaBackgroundPlugin.workHandler = { _, _ -> BackgroundWorkScheduler.OUTCOME_COMPLETED }
    val (kind, _) = runWorker(worker(), idleMainLooper = false)
    // #176: the headless hook already ran, so consume by outcome instead of
    // requeueing into a retry loop (fix: #176). The old test expected retry
    // here, which contradicted #176's consume-by-outcome behavior; the requeue
    // guarantee is preserved by the no-hook test above.
    assertEquals("success", kind)
  }

  @Test
  fun `valid parked outcomes still succeed`() {
    for (parked in listOf(
      BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND,
      BackgroundWorkScheduler.OUTCOME_REQUIRES_USER_AUTH,
    )) {
      ZuraffaBackgroundPlugin.workHandler = { _, _ -> parked }
      setDart(reportOutcomeAck = true)
      val (kind, _) = runWorker(worker())
      assertEquals("parked $parked still succeeds", "success", kind)
    }
  }

  @Test
  fun `completed succeeds and failedRetryable retries when acked`() {
    for ((outcome, expected) in listOf(
      BackgroundWorkScheduler.OUTCOME_COMPLETED to "success",
      BackgroundWorkScheduler.OUTCOME_FAILED_RETRYABLE to "retry",
    )) {
      ZuraffaBackgroundPlugin.workHandler = { _, _ -> outcome }
      setDart(reportOutcomeAck = true)
      val (kind, _) = runWorker(worker())
      assertEquals("outcome $outcome -> $expected", expected, kind)
    }
  }
}

private class NoopMessenger : BinaryMessenger {
  override fun send(input: String, data: ByteBuffer?) = Unit
  override fun send(input: String, data: ByteBuffer?, reply: BinaryMessenger.BinaryReply?) = Unit
  override fun setMessageHandler(input: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
}