package dev.arrrrny.zuraffa_background

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import androidx.work.Operation
import androidx.work.WorkManager
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import com.google.common.util.concurrent.ListenableFuture
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * The Android method-channel entry point. Dart places/removes wakeups through
 * this channel; the OS reports finished wakeups back over the same channel
 * (`reportOutcome`) and the app-facing glue routes them into the ledger.
 *
 * The work hook (`workHandler`) is an optional native fast path; when unset
 * the Dart `runWork` entrypoint runs the app's work (fix: a reachable work
 * hook). With neither an engine nor a hook, `resolveOutcome` returns null and
 * the worker requeues, consuming the retry budget so the wakeup replays once
 * an engine is available; with an engine and no hook, the wakeup parks for
 * the foreground tier without burning the retry budget. Outcomes are delivered
 * on the Android main thread and the WorkManager Operation is observed before
 * the channel answers.
 */

/**
 * The acknowledgement handle for one reportOutcome delivery. The old latch
 * doubled as both the completion signal and the ack signal, so an error or
 * a missing implementation never counted it down and the worker blocked the
 * full 5-second await timeout instead of returning retry() immediately.
 * Splitting them lets the worker tell "delivered but not acked" (retry now)
 * from "no reply at all" (retry after the timeout as a backstop).
 */
internal class OutcomeAck(
  val latch: CountDownLatch = CountDownLatch(1),
  val acked: java.util.concurrent.atomic.AtomicBoolean = java.util.concurrent.atomic.AtomicBoolean(false),
)

/// Applies one terminal reply to [ack]: success acks, every other terminal
/// path (error, notImplemented, dead channel) counts the latch down without
/// acking so the worker requeues instead of consuming the wakeup. The single
/// path keeps the complete/ack signals consistent (fix: issue 163).
internal fun applyReportOutcomeAck(ack: OutcomeAck, acked: Boolean) {
  if (acked) ack.acked.set(true)
  ack.latch.countDown()
}

class ZuraffaBackgroundPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
  private lateinit var channel: MethodChannel
  private lateinit var scheduler: BackgroundWorkScheduler

  companion object {
    private var channelRef = AtomicReference<MethodChannel?>(null)

    private val mainHandler = Handler(Looper.getMainLooper())

    /// The OS-side scheduler, mirrored on the companion so the late-report path
    /// (a companion function) can re-enqueue with the parked work's own kind and
    /// parameters (fix: arrange subsequent work for a late failedRetryable).
    /// Set in onAttachedToEngine, cleared on detach.
    @Volatile private var schedulerRef: BackgroundWorkScheduler? = null

    /// The registration spec per id, recorded by the register handlers so a
    /// late retryable outcome re-enqueues with the SAME kind and parameters
    /// (fix: replacing a parked periodic with a one-off would break the
    /// cadence). Read by [reportLateOutcome], written by the register handlers,
    /// cleared by cancel/cancelAll.
    private data class ScheduleSpec(
      val periodic: Boolean,
      val intervalMs: Long,
      val initialDelayMs: Long,
      val requiresNetwork: Boolean,
      val requiresUnmetered: Boolean,
      val requiresCharging: Boolean,
      val backoffPolicy: Int,
    )

    private val scheduleSpecs = mutableMapOf<String, ScheduleSpec>()

    /// The integration hook: runs the background work for a wakeup and answers
    /// a BackgroundRunOutcomeWire index. Set by the application. When unset,
    /// the Dart `runWork` entrypoint runs the app's work (fix: reachable work
    /// hook); with neither an engine nor a hook, `resolveOutcome` returns null
    /// and the worker requeues (consuming the retry budget) so the wakeup
    /// replays once an engine is available.
    @Volatile
    var workHandler: ((taskId: String, taskName: String) -> Int)? = null

    /// Engine-less unit-test seam (see BackgroundWorkerTest): when set,
    /// [invokeDart] answers method calls through this callback instead of the
    /// method channel, so Robolectric tests can drive success / error /
    /// no-reply (timeout) without a live FlutterEngine reply path. Defaults to
    /// null (production: the real channel).
    var dartInvoke: ((method: String, args: Map<*, *>, onSuccess: (Int) -> Unit, onFailure: () -> Unit) -> Unit)? = null

    private fun invokeDart(
      method: String,
      args: Map<*, *>,
      onSuccess: (Int) -> Unit,
      onFailure: () -> Unit,
    ) {
      val seam = dartInvoke
      if (seam != null) {
        seam(method, args, onSuccess, onFailure)
        return
      }
      val channel = channelRef.get() ?: return onFailure()
      mainHandler.post {
        try {
          channel.invokeMethod(method, args, object : MethodChannel.Result {
            override fun success(result: Any?) {
              onSuccess((result as? Number)?.toInt() ?: BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
            }
            override fun error(code: String, msg: String?, d: Any?) { onFailure() }
            override fun notImplemented() { onFailure() }
          })
        } catch (error: Exception) {
          // A synchronous throw from the channel would otherwise escape the
          // posted Runnable and crash the main looper: count down and park
          // instead (fix: the old runWorkOnMain had this guard).
          onFailure()
        }
      }
    }

    /// Resolves a wakeup's outcome: the native hook when set (it needs no engine
    /// and runs on a headless cold start), else the Dart entrypoint, else park.
    /// Returns null only when there is no engine AND no hook ran, so the worker
    /// can requeue instead of silently consuming the wakeup (fix: #176 - the old
    /// guard returned null on channelRef == null before invoking the hook, which
    /// looped the worker in Result.retry on a headless wakeup). `epoch` defaults
    /// for direct 2-arg callers (the #176 regression test); BackgroundWorker
    /// always passes the real epoch.
    internal fun resolveOutcome(taskId: String, taskName: String, epoch: Int = 0): Int? {
      return try {
        // The native hook is engine-independent: run it first even on a headless
        // cold start so the wakeup is not requeued into a retry loop.
        workHandler?.invoke(taskId, taskName)
          ?: runWorkOnMain(taskId, taskName, epoch)
          ?: return null // engine absent (or the channel detached between the
                        // two reads above): requeue, never a park. A 5s timeout
                        // parks in runWorkOnMain above and never reaches here.
      } catch (error: Exception) {
        // The Dart entrypoint is not installed (scheduling-only usage) or the
        // engine tore down mid-flight: park rather than loop.
        BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND
      }
    }

    /// Runs the Dart `runWork` entrypoint on the Android main thread (Flutter's
    /// platform-message contract — the background-thread invoke throws) and
    /// receives the outcome through a `MethodChannel.Result` callback (fix: the
    /// generic `invokeMethod<Int>` does not compile and the no-result overload
    /// does not return the Dart reply).
    private fun runWorkOnMain(taskId: String, taskName: String, epoch: Int): Int? {
      if (dartInvoke == null && channelRef.get() == null) return null // engine absent
      val outcome = java.util.concurrent.atomic.AtomicInteger(-1)
      val latch = CountDownLatch(1)
      // Set by the worker thread once the 5s window has elapsed; the reply
      // callback (main thread) reads it to tell a late reply from an on-time
      // one (fix: a late reply must not be discarded — it is reported instead).
      val timeoutFired = java.util.concurrent.atomic.AtomicBoolean(false)
      invokeDart(
        "runWork",
        mapOf("id" to taskId, "taskName" to taskName),
        onSuccess = { eventual ->
          outcome.set(eventual)
          latch.countDown()
          if (timeoutFired.get()) reportLateOutcome(taskId, taskName, epoch, eventual)
        },
        onFailure = {
          outcome.set(BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
          latch.countDown()
          if (timeoutFired.get()) reportLateOutcome(taskId, taskName, epoch, BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
        },
      )
      // Timeout (Dart never answered) while an engine is attached: park instead
      // of returning null and retrying a duplicate (fix). Engine-absent is
      // handled earlier (resolveOutcome null). The pending result is retained:
      // a late reply fires reportLateOutcome and reports the eventual outcome
      // with the original epoch (and re-enqueues when retryable).
      val completed = latch.await(5, TimeUnit.SECONDS)
      if (!completed) timeoutFired.set(true)
      return if (completed) outcome.get() else BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND
    }

    /// Reports a `runWork` result that arrived after the wakeup was parked, and
    /// arranges subsequent work when it is retryable: the parked WorkManager
    /// operation already returned success, so the ledger alone cannot trigger
    /// the retry mapping (fix: preserve the real outcome after the timeout).
    /// Fire-and-forget on the main thread — never block on the ack.
    private fun reportLateOutcome(taskId: String, taskName: String, epoch: Int, eventual: Int) {
      if (reportOutcome(taskId, eventual, epoch) == null) return
      if (eventual != BackgroundWorkScheduler.OUTCOME_FAILED_RETRYABLE) return
      val spec = scheduleSpecs[taskId] ?: return
      val scheduler = schedulerRef ?: return
      if (spec.periodic) {
        scheduler.schedulePeriodic(
          id = taskId,
          epoch = epoch,
          taskName = taskName,
          intervalMs = spec.intervalMs,
          initialDelayMs = spec.initialDelayMs,
          requiresNetwork = spec.requiresNetwork,
          requiresUnmetered = spec.requiresUnmetered,
          requiresCharging = spec.requiresCharging,
          backoffPolicy = spec.backoffPolicy,
        )
      } else {
        scheduler.scheduleOneOff(
          id = taskId,
          epoch = epoch,
          taskName = taskName,
          initialDelayMs = spec.initialDelayMs,
          requiresNetwork = spec.requiresNetwork,
          requiresUnmetered = spec.requiresUnmetered,
          requiresCharging = spec.requiresCharging,
          backoffPolicy = spec.backoffPolicy,
        )
      }
    }

    /// Reports an outcome on the Android main thread (MethodChannel requires
/// the UI thread) and returns an [OutcomeAck] the worker awaits. The latch
    /// is counted down on EVERY terminal reply (success, error, notImplemented,
    /// messenger exception) so the worker never blocks the full 5 seconds; the
    /// acked flag is true only on success. Null when no engine is attached (fix:
    /// the nullable channel call must not be a recorded outcome).
    internal fun reportOutcome(taskId: String, outcomeCode: Int, epoch: Int): OutcomeAck? {
      val ack = OutcomeAck()
      val message = mapOf("id" to taskId, "outcome" to outcomeCode, "epoch" to epoch)
      // Engine-less unit-test seam: drive reportOutcome through [dartInvoke] when
      // set so tests can ack/reject the ledger write without a live FlutterEngine
      // (fix: #264 — the #183 seam covered runWork but not reportOutcome, so the
      // NoopMessenger channel never acked and the 5s latch fired in engine-less
      // tests). Production leaves dartInvoke null and takes the channel path
      // unchanged, so behavior is identical outside tests.
      dartInvoke?.let { seam ->
        seam("reportOutcome", message,
          { applyReportOutcomeAck(ack, acked = true) },
          { applyReportOutcomeAck(ack, acked = false) })
        return ack
      }
      val channel = channelRef.get() ?: return null
      mainHandler.post {
        try {
          channel.invokeMethod("reportOutcome", message, object : MethodChannel.Result {
            override fun success(result: Any?) {
              // Acked: the Dart ledger recorded the outcome.
              applyReportOutcomeAck(ack, acked = true)
            }
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
              // Not acknowledged (ledger write failed): count down so the worker
              // does not block, acked stays false so it retries/replays.
              applyReportOutcomeAck(ack, acked = false)
            }
            override fun notImplemented() {
              // Not acknowledged: count down so the worker does not block,
              // acked stays false so the worker retries.
              applyReportOutcomeAck(ack, acked = false)
            }
          })
        } catch (_: Exception) {
          // The channel died mid-flight (engine torn down): unblock the worker
          // without an ack so it requeues instead of blocking the full timeout.
          applyReportOutcomeAck(ack, acked = false)
        }
      }
      return ack
    }

    /// A single daemon thread for observing WorkManager Operations without
    /// blocking the Android main thread (fix: the old `getResult().get()`
    /// froze the UI while queued work finished).
    private val operationExecutor = java.util.concurrent.Executors.newSingleThreadExecutor { runnable ->
      Thread(runnable, "zuraffa-background-operation").apply { isDaemon = true }
    }

    /// Observes the WorkManager Operation without blocking the main thread: the
    /// operation can fail asynchronously (e.g. a REPLACE over a stale one-off),
    /// and runCatching around the enqueue does not establish successful placement
    /// (fix). Failure propagates as SCHEDULE_FAILED so the Dart adapter can roll
    /// back the operation.
    internal fun awaitOperation(
      future: ListenableFuture<*>,
      channel: MethodChannel,
      result: MethodChannel.Result,
    ) {
      future.addListener({
        val success = try {
          future.get()
          true
        } catch (error: Exception) {
          false
        }
        mainHandler.post {
          // Guard (fix: #193): the engine may have detached between scheduling
          // and completion. Never write a stale result to a dead channel - drop
          // the callback when the channel is no longer the attached engine.
          if (channel !== channelRef.get()) return@post
          try {
            if (success) {
              result.success(null)
            } else {
              result.error("SCHEDULE_FAILED", "background operation failed", null)
            }
          } catch (_: Exception) {
            // The channel died mid-flight; drop the stale callback.
          }
        }
      }, operationExecutor)
    }
  }

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    val messenger: BinaryMessenger = binding.binaryMessenger
    channel = MethodChannel(messenger, "zuraffa_background")
    channel.setMethodCallHandler(this)
    channelRef.set(channel)
    val context = binding.applicationContext
    scheduler = BackgroundWorkScheduler(WorkManager.getInstance(context))
    schedulerRef = scheduler
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    channel.setMethodCallHandler(null)
    // Clear the shared channelRef only if it still refers to THIS instance's
    // channel, so detaching engine A while engine B is attached does not null
    // out B's channel and strand its workers (fix: channelRef ownership).
    if (channelRef.compareAndSet(channel, null)) {
      if (schedulerRef == scheduler) schedulerRef = null
    }
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    val args = call.arguments as? Map<*, *>
    when (call.method) {
      "initialize" -> result.success(null)
      "registerPeriodic" -> {
        if (args == null) return result.error("BAD_ARGS", "registerPeriodic needs a map", null)
        val epoch = (args["epoch"] as? Number)?.toInt() ?: 0
        val operation = runCatching {
          val id = requiredString(args, "id")
          val intervalMs = args["intervalMs"] as? Long ?: (args["intervalMs"] as? Number)?.toLong() ?: 0L
          val initialDelayMs = (args["initialDelayMs"] as? Number)?.toLong() ?: 0L
          val requiresNetwork = args["requiresNetwork"] as? Boolean ?: false
          val requiresUnmetered = args["requiresUnmetered"] as? Boolean ?: false
          val requiresCharging = args["requiresCharging"] as? Boolean ?: false
          val backoffPolicy = (args["backoffPolicy"] as? Number)?.toInt() ?: 0
          val scheduled = scheduler.schedulePeriodic(
            id = id,
            epoch = epoch,
            taskName = requiredString(args, "taskName"),
intervalMs = intervalMs,
            initialDelayMs = initialDelayMs,
            requiresNetwork = requiresNetwork,
            requiresUnmetered = requiresUnmetered,
            requiresCharging = requiresCharging,
            backoffPolicy = backoffPolicy,
          )
          // Remember the spec so a late retryable outcome after a park
          // re-enqueues with this id's own kind and parameters (fix:
          // reportLateOutcome) — recorded only after the enqueue succeeds.
          scheduleSpecs[id] = ScheduleSpec(
            periodic = true,
            intervalMs = intervalMs,
            initialDelayMs = initialDelayMs,
            requiresNetwork = requiresNetwork,
            requiresUnmetered = requiresUnmetered,
            requiresCharging = requiresCharging,
            backoffPolicy = backoffPolicy,
          )
          scheduled
        }.getOrElse { error -> return result.error("SCHEDULE_FAILED", error.message, null) }
        awaitOperation(operation.getResult(), channel, result)
      }
      "registerOneOff" -> {
        if (args == null) return result.error("BAD_ARGS", "registerOneOff needs a map", null)
        val epoch = (args["epoch"] as? Number)?.toInt() ?: 0
        val operation = runCatching {
          val id = requiredString(args, "id")
          val initialDelayMs = (args["initialDelayMs"] as? Number)?.toLong() ?: 0L
          val requiresNetwork = args["requiresNetwork"] as? Boolean ?: false
          val requiresUnmetered = args["requiresUnmetered"] as? Boolean ?: false
          val requiresCharging = args["requiresCharging"] as? Boolean ?: false
          val backoffPolicy = (args["backoffPolicy"] as? Number)?.toInt() ?: 0
          val scheduled = scheduler.scheduleOneOff(
            id = id,
            epoch = epoch,
            taskName = requiredString(args, "taskName"),
            initialDelayMs = initialDelayMs,
            requiresNetwork = requiresNetwork,
            requiresUnmetered = requiresUnmetered,
            requiresCharging = requiresCharging,
            backoffPolicy = backoffPolicy,
          )
          // Remember the spec so a late retryable outcome after a park
          // re-enqueues with this id's own kind and parameters (fix:
          // reportLateOutcome) — recorded only after the enqueue succeeds.
          scheduleSpecs[id] = ScheduleSpec(
            periodic = false,
            intervalMs = 0L,
            initialDelayMs = initialDelayMs,
            requiresNetwork = requiresNetwork,
            requiresUnmetered = requiresUnmetered,
            requiresCharging = requiresCharging,
            backoffPolicy = backoffPolicy,
          )
          scheduled
        }.getOrElse { error -> return result.error("SCHEDULE_FAILED", error.message, null) }
        awaitOperation(operation.getResult(), channel, result)
      }
      "cancel" -> {
        val id = (args?.get("id") as? String)
        if (id == null) return result.error("BAD_ARGS", "cancel needs an id", null)
        scheduleSpecs.remove(id)
        awaitOperation(scheduler.cancel(id).getResult(), channel, result)
      }
      "cancelAll" -> {
        scheduleSpecs.clear()
        awaitOperation(scheduler.cancelAll().getResult(), channel, result)
      }
      else -> result.notImplemented()
    }
  }

  private fun requiredString(args: Map<*, *>, key: String): String =
    args[key] as? String ?: throw IllegalArgumentException("missing $key")
}