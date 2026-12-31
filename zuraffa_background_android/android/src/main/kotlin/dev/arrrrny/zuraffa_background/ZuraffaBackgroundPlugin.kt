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
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The Android method-channel entry point. Dart places/removes wakeups through
 * this channel; the OS reports finished wakeups back over the same channel
 * (`reportOutcome`) and the app-facing glue routes them into the ledger.
 *
 * The work hook (`workHandler`) is an optional native fast path; when unset
 * the Dart `runWork` entrypoint runs the app's work (fix: a reachable work
 * hook). With neither, the wakeup parks for the foreground tier without
 * burning the retry budget. Outcomes are delivered on the Android main thread
 * and the WorkManager Operation is observed before the channel answers.
 */
class ZuraffaBackgroundPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
  private lateinit var channel: MethodChannel
  private lateinit var scheduler: BackgroundWorkScheduler

  companion object {
    @Volatile private var channelRef: MethodChannel? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    /// The integration hook: runs the background work for a wakeup and answers
    /// a BackgroundRunOutcomeWire index. Set by the application. When unset,
    /// the Dart `runWork` entrypoint runs the app's work (fix: reachable work
    /// hook); with neither, the wakeup parks for the foreground tier.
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
      val channel = channelRef ?: return onFailure()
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

    /// Ack handle for [reportOutcome]: the latch the worker awaits and whether
    /// the Dart side acknowledged (vs rejected) the outcome.
    internal class OutcomeAck(val latch: CountDownLatch, val acked: AtomicBoolean)

    /// Resolves a wakeup's outcome: the native hook when set, else the Dart
    /// entrypoint, else park. Returns null only when there is no Flutter
    /// engine attached (cold start) so the worker can requeue instead of
    /// silently consuming the wakeup (fix).
    internal fun resolveOutcome(taskId: String, taskName: String): Int? {
      val channel = channelRef ?: return null
      return try {
        workHandler?.invoke(taskId, taskName)
          ?: runWorkOnMain(taskId, taskName)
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
    private fun runWorkOnMain(taskId: String, taskName: String): Int? {
      if (dartInvoke == null && channelRef == null) return null // engine absent
      val outcome = java.util.concurrent.atomic.AtomicInteger(-1)
      val latch = CountDownLatch(1)
      invokeDart(
        "runWork",
        mapOf("id" to taskId, "taskName" to taskName),
        onSuccess = { outcome.set(it); latch.countDown() },
        onFailure = { outcome.set(BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND); latch.countDown() },
      )
      // Timeout (Dart never answered) while an engine is attached: the work is
      // still running, so park instead of returning null and retrying a
      // duplicate (fix). Engine-absent is handled earlier (resolveOutcome null).
      return if (latch.await(5, TimeUnit.SECONDS)) outcome.get() else BackgroundWorkScheduler.OUTCOME_CHECKPOINTED_FOREGROUND
    }

    /// Reports an outcome on the Android main thread (MethodChannel requires
    /// the UI thread) and returns an ack handle so the worker can await delivery
    /// and know whether the Dart side acknowledged before returning its
    /// WorkManager result. Null when no engine is attached (fix: the nullable
    /// channel call must not be a recorded outcome).
    ///
    /// The latch is counted down on BOTH ack and rejection and `acked` records
    /// which: the worker retries immediately on rejection (no 5s stall) and maps
    /// the outcome on ack (fix). A total timeout (no reply in 5s) leaves the
    /// latch uncounted so the worker replays.
    internal fun reportOutcome(taskId: String, outcomeCode: Int, epoch: Int): OutcomeAck? {
      if (dartInvoke == null && channelRef == null) return null // engine absent
      val latch = CountDownLatch(1)
      val acked = AtomicBoolean(false)
      invokeDart(
        "reportOutcome",
        mapOf("id" to taskId, "outcome" to outcomeCode, "epoch" to epoch),
        onSuccess = { acked.set(true); latch.countDown() },
        onFailure = { acked.set(false); latch.countDown() }, // rejection counts down -> immediate retry, no stall
      )
      return OutcomeAck(latch, acked)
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
            intervalMs = args["intervalMs"] as? Long ?: (args["intervalMs"] as? Number)?.toLong() ?: 0L,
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