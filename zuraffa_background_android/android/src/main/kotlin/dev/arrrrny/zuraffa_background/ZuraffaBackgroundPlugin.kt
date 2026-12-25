package dev.arrrrny.zuraffa_background

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import androidx.work.WorkManager

/**
 * The Android method-channel entry point. Dart places/removes wakeups through
 * this channel; the OS reports finished wakeups back over the same channel
 * (`reportOutcome`) and the app-facing glue routes them into the ledger.
 *
 * The work hook (`workHandler`) is the integration seam: the application (or
 * zik_zak's background graph) sets it to run the actual background work for a
 * wakeup. When unset, the worker parks the task for the foreground tier.
 */
class ZuraffaBackgroundPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
  private lateinit var channel: MethodChannel
  private lateinit var scheduler: BackgroundWorkScheduler

  companion object {
    @Volatile private var channelRef: MethodChannel? = null

    /// The integration hook: runs the background work for a wakeup and answers
    /// a BackgroundRunOutcomeWire index. Set by the application.
    @Volatile
    var workHandler: ((taskId: String, taskName: String) -> Int)? = null

    internal fun reportOutcome(taskId: String, outcomeCode: Int) {
      channelRef?.invokeMethod("reportOutcome", mapOf("id" to taskId, "outcome" to outcomeCode))
    }
  }

  override fun onAttachedToEngine(binding: io.flutter.plugin.common.FlutterPluginBinding) {
    val messenger: BinaryMessenger = binding.binaryMessenger
    channel = MethodChannel(messenger, "zuraffa_background")
    channel.setMethodCallHandler(this)
    channelRef = channel
    val context = binding.applicationContext
    scheduler = BackgroundWorkScheduler(WorkManager.getInstance(context))
  }

  override fun onDetachedFromEngine(binding: io.flutter.plugin.common.FlutterPluginBinding) {
    channel.setMethodCallHandler(null)
    channelRef = null
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    val args = call.arguments as? Map<*, *>
    when (call.method) {
      "initialize" -> result.success(null)
      "registerPeriodic" -> {
        if (args == null) return result.error("BAD_ARGS", "registerPeriodic needs a map", null)
        runCatching {
          scheduler.schedulePeriodic(
            id = requiredString(args, "id"),
            taskName = requiredString(args, "taskName"),
            intervalMs = args["intervalMs"] as? Long ?: (args["intervalMs"] as? Number)?.toLong() ?: 0L,
            initialDelayMs = (args["initialDelayMs"] as? Number)?.toLong() ?: 0L,
            requiresNetwork = args["requiresNetwork"] as? Boolean ?: false,
            requiresUnmetered = args["requiresUnmetered"] as? Boolean ?: false,
            requiresCharging = args["requiresCharging"] as? Boolean ?: false,
            backoffPolicy = (args["backoffPolicy"] as? Number)?.toInt() ?: 0,
          )
          result.success(null)
        }.onFailure { result.error("SCHEDULE_FAILED", it.message, null) }
      }
      "registerOneOff" -> {
        if (args == null) return result.error("BAD_ARGS", "registerOneOff needs a map", null)
        runCatching {
          scheduler.scheduleOneOff(
            id = requiredString(args, "id"),
            taskName = requiredString(args, "taskName"),
            initialDelayMs = (args["initialDelayMs"] as? Number)?.toLong() ?: 0L,
            requiresNetwork = args["requiresNetwork"] as? Boolean ?: false,
            requiresUnmetered = args["requiresUnmetered"] as? Boolean ?: false,
            requiresCharging = args["requiresCharging"] as? Boolean ?: false,
            backoffPolicy = (args["backoffPolicy"] as? Number)?.toInt() ?: 0,
          )
          result.success(null)
        }.onFailure { result.error("SCHEDULE_FAILED", it.message, null) }
      }
      "cancel" -> {
        val id = (args?.get("id") as? String)
        if (id == null) return result.error("BAD_ARGS", "cancel needs an id", null)
        scheduler.cancel(id)
        result.success(null)
      }
      "cancelAll" -> {
        scheduler.cancelAll()
        result.success(null)
      }
      else -> result.notImplemented()
    }
  }

  private fun requiredString(args: Map<*, *>, key: String): String =
    args[key] as? String ?: throw IllegalArgumentException("missing $key")
}