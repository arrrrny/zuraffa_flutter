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
    @Volatile private var channelRef: MethodChannel? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    /// The integration hook: runs the background work for a wakeup and answers
    /// a BackgroundRunOutcomeWire index. Set by the application. When unset,
    /// the Dart `runWork` entrypoint runs the app's work (fix: reachable work
    /// hook); with neither an engine nor a hook, `resolveOutcome` returns null
    /// and the worker requeues (consuming the retry budget) so the wakeup
    /// replays once an engine is available.
    @Volatile
    var workHandler: ((taskId: String, taskName: String) -> Int)? = null

    /// Resolves a wakeup's outcome: the native hook when set (it needs no engine
    /// and runs on a headless cold start), else the Dart entrypoint, else park.
    /// Returns null only when there is no engine AND no hook ran, so the worker
    /// can requeue instead of silently consuming the wakeup (fix: #176 - the old
    /// guard returned null on channelRef == null before invoking the hook, which
    /// looped the worker in Result.retry on a headless wakeup).
    internal fun resolveOutcome(taskId: String, taskName: String): Int? {
      return try {
        // The native hook is engine-independent: run it first even on a headless
        // cold start so the wakeup is not requeued into a retry loop.
        workHandler?.invoke(taskId, taskName)
          ?: runWorkOnMain(taskId, taskName) // returns null when channelRef == null
          ?: return null // 5s pending reply, or no engine with no hook: requeue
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
    private fun runWorkOnMain(taskId: String, taskName: String): Int? {
      val channel = channelRef ?: return null
      val outcome = java.util.concurrent.atomic.AtomicInteger(-1)
      val latch = CountDownLatch(1)
      mainHandler.post {
        try {
          channel.invokeMethod(
            "runWork",
            mapOf("id" to taskId, "taskName" to taskName),
            object : MethodChannel.Result {
              override fun success(result: Any?) {
                outcome.set((result as? Number)?.toInt() ?: BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
                latch.countDown()
              }
              override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                outcome.set(BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
                latch.countDown()
              }
              override fun notImplemented() {
                outcome.set(BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
                latch.countDown()
              }
            },
          )
        } catch (e: Exception) {
          outcome.set(BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND)
          latch.countDown()
        }
      }
      return if (latch.await(5, TimeUnit.SECONDS)) outcome.get() else null
    }

    /// Reports an outcome on the Android main thread (MethodChannel requires
    /// the UI thread) and returns an [OutcomeAck] the worker awaits. The latch
    /// is counted down on EVERY terminal reply (success, error, notImplemented,
    /// messenger exception) so the worker never blocks the full 5 seconds; the
    /// acked flag is true only on success. Null when no engine is attached (fix:
    /// the nullable channel call must not be a recorded outcome).
    internal fun reportOutcome(taskId: String, outcomeCode: Int, epoch: Int): OutcomeAck? {
      val channel = channelRef ?: return null
      val ack = OutcomeAck()
      val message = mapOf("id" to taskId, "outcome" to outcomeCode, "epoch" to epoch)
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
    private fun awaitOperation(operation: Operation, result: MethodChannel.Result) {
      operation.getResult().addListener({
        val success = try {
          operation.getResult().get()
          true
        } catch (error: Exception) {
          false
        }
        mainHandler.post {
          if (success) {
            result.success(null)
          } else {
            result.error("SCHEDULE_FAILED", "background operation failed", null)
          }
        }
      }, operationExecutor)
    }
  }

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    val messenger: BinaryMessenger = binding.binaryMessenger
    channel = MethodChannel(messenger, "zuraffa_background")
    channel.setMethodCallHandler(this)
    channelRef = channel
    val context = binding.applicationContext
    scheduler = BackgroundWorkScheduler(WorkManager.getInstance(context))
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    channel.setMethodCallHandler(null)
    // Clear the shared channelRef only if it still refers to THIS instance's
    // channel, so detaching engine A while engine B is attached does not null
    // out B's channel and strand its workers (fix: channelRef ownership).
    if (channelRef == channel) {
      channelRef = null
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
          scheduler.schedulePeriodic(
            id = requiredString(args, "id"),
            epoch = epoch,
            taskName = requiredString(args, "taskName"),
            intervalMs = (args["intervalMs"] as? Number)?.toLong() ?: 0L,
            initialDelayMs = (args["initialDelayMs"] as? Number)?.toLong() ?: 0L,
            requiresNetwork = args["requiresNetwork"] as? Boolean ?: false,
            requiresUnmetered = args["requiresUnmetered"] as? Boolean ?: false,
            requiresCharging = args["requiresCharging"] as? Boolean ?: false,
            backoffPolicy = (args["backoffPolicy"] as? Number)?.toInt() ?: 0,
          )
        }.getOrElse { error -> return result.error("SCHEDULE_FAILED", error.message, null) }
        awaitOperation(operation, result)
      }
      "registerOneOff" -> {
        if (args == null) return result.error("BAD_ARGS", "registerOneOff needs a map", null)
        val epoch = (args["epoch"] as? Number)?.toInt() ?: 0
        val operation = runCatching {
          scheduler.scheduleOneOff(
            id = requiredString(args, "id"),
            epoch = epoch,
            taskName = requiredString(args, "taskName"),
            initialDelayMs = (args["initialDelayMs"] as? Number)?.toLong() ?: 0L,
            requiresNetwork = args["requiresNetwork"] as? Boolean ?: false,
            requiresUnmetered = args["requiresUnmetered"] as? Boolean ?: false,
            requiresCharging = args["requiresCharging"] as? Boolean ?: false,
            backoffPolicy = (args["backoffPolicy"] as? Number)?.toInt() ?: 0,
          )
        }.getOrElse { error -> return result.error("SCHEDULE_FAILED", error.message, null) }
        awaitOperation(operation, result)
      }
      "cancel" -> {
        val id = (args?.get("id") as? String)
        if (id == null) return result.error("BAD_ARGS", "cancel needs an id", null)
        awaitOperation(scheduler.cancel(id), result)
      }
      "cancelAll" -> {
        awaitOperation(scheduler.cancelAll(), result)
      }
      else -> result.notImplemented()
    }
  }

  private fun requiredString(args: Map<*, *>, key: String): String =
    args[key] as? String ?: throw IllegalArgumentException("missing $key")
}