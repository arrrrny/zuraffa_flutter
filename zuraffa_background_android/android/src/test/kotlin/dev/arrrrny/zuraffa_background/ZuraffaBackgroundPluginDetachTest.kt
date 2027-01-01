package dev.arrrrny.zuraffa_background

import android.os.Looper
import com.google.common.util.concurrent.SettableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

/**
 * Regression for #193: `awaitOperation` must not answer a `MethodChannel.Result`
 * once the engine has detached (or been replaced). The old code posted
 * `result.success/error` on completion with no check that the channel was still
 * the attached engine, so a schedule that completed after detach wrote a stale
 * result to a dead channel.
 *
 * The guard is exercised through the internal seam (the production
 * `awaitOperation` takes the async `ListenableFuture` from the enqueue
 * Operation) with a controllable future. The guard reads the real companion
 * `channelRef` (an AtomicReference since #193) and compares channel identity,
 * exactly as production does; the channel handle is a real MethodChannel. The
 * static `channelRef` is installed/cleared reflectively, matching how
 * BackgroundWorkerTest already reaches it. `settleAsync` waits for the async
 * answer chain (operationExecutor -> mainHandler) so assertions are
 * deterministic rather than racy.
 */
@RunWith(RobolectricTestRunner::class)
class ZuraffaBackgroundPluginDetachTest {
  private class NoopMessenger : BinaryMessenger {
    override fun send(input: String, data: ByteBuffer?) = Unit
    override fun send(input: String, data: ByteBuffer?, reply: BinaryMessenger.BinaryReply?) = Unit
    override fun setMessageHandler(input: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
  }

  private class RecordingResult : MethodChannel.Result {
    val answered = AtomicReference(false)
    override fun success(result: Any?) { answered.set(true) }
    override fun error(code: String, msg: String?, details: Any?) { answered.set(true) }
    override fun notImplemented() { answered.set(true) }
  }

  private fun channelRefField() = ZuraffaBackgroundPlugin::class.java.declaredFields.first {
    it.name == "channelRef" && java.lang.reflect.Modifier.isStatic(it.modifiers)
  }

  private fun setChannelRef(channel: MethodChannel?) {
    val f = channelRefField()
    f.isAccessible = true
    f.set(null, java.util.concurrent.atomic.AtomicReference(channel))
  }

  /** Bounded wait for the async answer chain (operationExecutor -> mainHandler)
   *  to land, so assertions are deterministic rather than racy. Returns early
   *  once the result is answered; the bound is the deadline, not a fixed sleep. */
  private fun settleAsync(result: RecordingResult) {
    val end = System.currentTimeMillis() + 3000
    while (!result.answered.get() && System.currentTimeMillis() < end) {
      shadowOf(Looper.getMainLooper()).idle()
      Thread.sleep(5)
    }
  }

  @Before
  fun setUp() { setChannelRef(null) }

  @After
  fun tearDown() { setChannelRef(null) }

  @Test
  fun `result is delivered while the engine is attached`() {
    val channel = MethodChannel(NoopMessenger(), "zuraffa_background")
    setChannelRef(channel)
    val future = SettableFuture.create<Unit>()
    val result = RecordingResult()
    ZuraffaBackgroundPlugin.awaitOperation(future, channel, result)
    future.set(Unit)
    settleAsync(result)
    assertTrue("attached engine must receive the result", result.answered.get())
  }

  @Test
  fun `stale result is dropped when the engine detaches (channelRef cleared)`() {
    val channel = MethodChannel(NoopMessenger(), "zuraffa_background")
    setChannelRef(null) // detached
    val future = SettableFuture.create<Unit>()
    val result = RecordingResult()
    ZuraffaBackgroundPlugin.awaitOperation(future, channel, result)
    future.set(Unit)
    settleAsync(result)
    assertFalse("stale result must not be delivered after detach", result.answered.get())
  }

  @Test
  fun `stale result is dropped when a different engine takes over the channel`() {
    val channel = MethodChannel(NoopMessenger(), "zuraffa_background")
    val other = MethodChannel(NoopMessenger(), "zuraffa_background")
    setChannelRef(other) // engine replaced; this channel is stale
    val future = SettableFuture.create<Unit>()
    val result = RecordingResult()
    ZuraffaBackgroundPlugin.awaitOperation(future, channel, result)
    future.set(Unit)
    settleAsync(result)
    assertFalse("stale result must not be delivered to a replaced engine", result.answered.get())
  }
}
