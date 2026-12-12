package com.nags.operations.flutter

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.Operation
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

internal enum class DrainOutcome(val wire: String) {
    DONE("done"),
    RETRY("retry");

    companion object {
        fun fromWire(value: Any?): DrainOutcome? = entries.firstOrNull { it.wire == value }
    }
}

/** One process owns both the Activity and WorkManager engines. All access is on the main thread. */
internal object OperationsBackgroundSync {
    private const val CHANNEL = "nags.operations/background-sync"
    private const val DRAIN_TIMEOUT_MS = 75_000L
    private const val CLAIM_TIMEOUT_MS = 12_000L
    private val main = Handler(Looper.getMainLooper())
    private val arbiter = OperationsEngineArbiter<FlutterEngine>()
    private val foregroundBindings = mutableMapOf<FlutterEngine, ForegroundBinding>()
    private var headless: HeadlessRun? = null

    private class ForegroundBinding(
        val background: MethodChannel,
        val storage: MethodChannel,
        val credentials: OwnedCredentialStorage,
    ) {
        var retiring = false
        var closing = false
        var claimed = false
        var drain: ForegroundDrain? = null
        var remote: RemoteNotificationSignal? = null
    }

    private class ForegroundDrain(val scope: String) {
        val result = CompletableDeferred<DrainOutcome>()
    }

    private class HeadlessRun(
        val scope: String,
        val remote: RemoteNotificationSignal?,
        val engine: FlutterEngine,
        val background: MethodChannel,
        val alerts: MethodChannel,
        val storage: MethodChannel,
        val credentials: OwnedCredentialStorage,
    ) {
        val result = CompletableDeferred<DrainOutcome>()
        var stopRequested = false
        var scopeGranted = false
        var outcomeReported = false
        var closing = false
    }

    fun attachForeground(context: Context, engine: FlutterEngine) {
        val appContext = context.applicationContext
        val messenger = engine.dartExecutor.binaryMessenger
        val credentials = OwnedCredentialStorage { arbiter.foreground === engine }
        engine.plugins.remove(FlutterSecureStoragePlugin::class.java)
        engine.plugins.add(credentials)
        val binding = ForegroundBinding(
            MethodChannel(messenger, CHANNEL),
            registerOperationsStorage(appContext, messenger),
            credentials,
        )
        foregroundBindings[engine] = binding
        engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() {
                binding.claimed = false
                arbiter.detachForeground(engine)
                binding.drain?.result?.complete(DrainOutcome.RETRY)
                binding.drain = null
                binding.remote = null
            }

            override fun onEngineWillDestroy() = Unit
        })
        binding.background.setMethodCallHandler { call, reply ->
            when (call.method) {
                "claim" -> {
                    if (binding.retiring) {
                        reply.success(false)
                        return@setMethodCallHandler
                    }
                    lateinit var answer: (Boolean) -> Unit
                    val deadline = Runnable { arbiter.expireForegroundClaim(engine, answer) }
                    answer = { granted ->
                        main.removeCallbacks(deadline)
                        binding.claimed = granted
                        reply.success(granted)
                    }
                    main.postDelayed(deadline, CLAIM_TIMEOUT_MS)
                    arbiter.claimForeground(engine, answer)
                    headless?.let(::requestHeadlessStop)
                }
                "schedule", "cancel" -> {
                    val args = call.arguments as? Map<*, *>
                    val scope = OperationsBackgroundWorker.validScope(args?.get("scope"))
                    if (scope == null || arbiter.foreground !== engine || binding.retiring) {
                        reply.success(false)
                    } else {
                        respondAfterWorkManager(reply) {
                            if (call.method == "schedule") {
                                OperationsBackgroundWorker.schedule(appContext, scope)
                            } else {
                                OperationsBackgroundWorker.cancel(appContext, scope)
                            }
                        }
                    }
                }
                else -> reply.notImplemented()
            }
        }
    }

    fun retireForeground(engine: FlutterEngine) {
        val binding = foregroundBindings[engine] ?: return
        if (binding.retiring) return
        binding.retiring = true
        arbiter.detachForeground(engine)
        binding.drain?.result?.complete(DrainOutcome.RETRY)
        if (arbiter.foreground !== engine) {
            closeForeground(engine, binding)
            return
        }
        // Only Dart can settle its already-submitted filesystem calls. Keep ownership
        // across Activity detachment until that isolate confirms it has stopped.
        try {
            binding.background.invokeMethod("quiesce", null, object : MethodChannel.Result {
                override fun success(value: Any?) {
                    if (value == true) closeForeground(engine, binding)
                }

                override fun error(code: String, message: String?, details: Any?) = Unit
                override fun notImplemented() = Unit
            })
        } catch (_: Exception) {
            // Keep the lease if the abandoned engine cannot confirm it is idle.
        }
    }

    private fun closeForeground(engine: FlutterEngine, binding: ForegroundBinding) {
        if (binding.closing) return
        binding.closing = true
        binding.background.setMethodCallHandler(null)
        binding.storage.setMethodCallHandler(null)
        binding.credentials.stopWhenIdle {
            // FlutterActivity still needs to detach its view and platform plugins.
            main.post {
                engine.destroy()
                foregroundBindings.remove(engine)
                arbiter.foregroundDestroyed(engine)
            }
        }
    }

    suspend fun drain(context: Context, scope: String): DrainOutcome {
        val owner = arbiter.foreground
        if (owner != null) {
            val binding = foregroundBindings[owner] ?: return DrainOutcome.RETRY
            if (!binding.claimed || binding.retiring) return DrainOutcome.RETRY
            return drainForeground(binding, scope)
        }
        if (!arbiter.claimHeadless()) return DrainOutcome.RETRY
        return drainHeadless(context, scope)
    }

    fun ownsForeground(engine: FlutterEngine): Boolean =
        arbiter.foreground === engine && foregroundBindings[engine]?.let {
            it.claimed && !it.retiring
        } == true

    fun admittedRemote(engine: FlutterEngine): RemoteNotificationSignal? =
        if (ownsForeground(engine)) foregroundBindings[engine]?.remote else null

    suspend fun deliverRemote(context: Context, signal: RemoteNotificationSignal): DrainOutcome {
        val owner = arbiter.foreground
        if (owner == null) {
            if (!arbiter.claimHeadless()) return DrainOutcome.RETRY
            return drainHeadless(context, signal.scope, signal)
        }
        val binding = foregroundBindings[owner] ?: return DrainOutcome.RETRY
        if (!ownsForeground(owner) || binding.remote != null) return DrainOutcome.RETRY
        binding.remote = signal
        val result = CompletableDeferred<DrainOutcome>()
        val callback = object : MethodChannel.Result {
            private fun settle(outcome: DrainOutcome) {
                if (binding.remote === signal) binding.remote = null
                result.complete(outcome)
            }

            override fun success(value: Any?) = settle(DrainOutcome.fromWire(value) ?: DrainOutcome.RETRY)
            override fun error(code: String, message: String?, details: Any?) = settle(DrainOutcome.RETRY)
            override fun notImplemented() = settle(DrainOutcome.RETRY)
        }
        try {
            binding.background.invokeMethod("remoteNotification", signal.wire(), callback)
        } catch (_: Exception) {
            callback.notImplemented()
        }
        return withTimeoutOrNull(DRAIN_TIMEOUT_MS) { result.await() } ?: DrainOutcome.RETRY
    }

    private suspend fun drainForeground(binding: ForegroundBinding, scope: String): DrainOutcome {
        val active = binding.drain
        if (active != null && active.scope != scope) return DrainOutcome.RETRY
        val request = active ?: ForegroundDrain(scope).also {
            binding.drain = it
            val callback = object : MethodChannel.Result {
                private fun settle(outcome: DrainOutcome) {
                    if (binding.drain !== it) return
                    binding.drain = null
                    it.result.complete(outcome)
                }

                override fun success(value: Any?) = settle(DrainOutcome.fromWire(value) ?: DrainOutcome.RETRY)
                override fun error(code: String, message: String?, details: Any?) = settle(DrainOutcome.RETRY)
                override fun notImplemented() = settle(DrainOutcome.RETRY)
            }
            try {
                binding.background.invokeMethod("drain", mapOf("scope" to scope), callback)
            } catch (_: Exception) {
                callback.notImplemented()
            }
        }
        return withTimeoutOrNull(DRAIN_TIMEOUT_MS) { request.result.await() } ?: DrainOutcome.RETRY
    }

    private suspend fun drainHeadless(
        context: Context,
        scope: String,
        remote: RemoteNotificationSignal? = null,
    ): DrainOutcome {
        var engine: FlutterEngine? = null
        var run: HeadlessRun? = null
        var dartStarted = false
        try {
            val appContext = context.applicationContext
            val created = FlutterEngine(appContext, null, false)
            engine = created
            val messenger = created.dartExecutor.binaryMessenger
            val credentials = OwnedCredentialStorage { headless?.engine === created }
            created.plugins.add(credentials)
            val execution = HeadlessRun(
                scope,
                remote,
                created,
                MethodChannel(messenger, CHANNEL),
                MethodChannel(messenger, if (remote == null) SYNC_ISSUE_ALERTS_CHANNEL else REMOTE_PUSH_CHANNEL),
                registerOperationsStorage(appContext, messenger),
                credentials,
            )
            run = execution
            headless = execution
            val syncIssues = SyncIssueNotifications(appContext)
            val remoteNotifications = RemoteNotifications(appContext)
            execution.alerts.setMethodCallHandler { call, reply ->
                val admittedScope = execution.scope.takeIf {
                    headless === execution && execution.scopeGranted && !execution.stopRequested &&
                        !execution.outcomeReported && !execution.closing
                }
                val result = if (remote == null) {
                    dispatchHeadlessSyncIssueAlert(
                        call.method, call.arguments, admittedScope, syncIssues::post, syncIssues::dismiss,
                    )
                } else if (call.method == "post") {
                    val args = call.arguments as? Map<*, *>
                    if (args != null && remote.scope == admittedScope &&
                        args["scope"] == remote.scope && args["id"] == remote.id
                    ) remoteNotifications.post(remote, args).wire else DrainOutcome.RETRY.wire
                } else null
                if (result == null) reply.notImplemented() else reply.success(result)
            }
            execution.background.setMethodCallHandler { call, reply ->
                when (call.method) {
                    "nextScope" -> {
                        execution.scopeGranted = true
                        reply.success(execution.scope)
                        if (execution.stopRequested) main.post { sendStop(execution) }
                    }
                    "nextRemote" -> reply.success(
                        execution.remote?.takeIf { execution.scopeGranted && !execution.stopRequested }?.wire(),
                    )
                    "complete" -> {
                        val args = call.arguments as? Map<*, *>
                        val outcome = DrainOutcome.fromWire(args?.get("outcome"))
                        val accepted = outcome != null && !execution.closing && !execution.outcomeReported
                        if (accepted) execution.outcomeReported = true
                        reply.success(accepted)
                        if (accepted) main.post { closeHeadless(execution, outcome) }
                    }
                    else -> reply.notImplemented()
                }
            }
            val flutterBundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            created.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    flutterBundle, if (remote == null) "operationsBackgroundSync" else "operationsRemoteNotification",
                ),
            )
            dartStarted = true
            return withTimeoutOrNull(DRAIN_TIMEOUT_MS) { execution.result.await() } ?: DrainOutcome.RETRY
        } finally {
            if (run == null) {
                engine?.destroy()
                arbiter.headlessDestroyed()
            } else if (!dartStarted || !run.scopeGranted) {
                closeHeadless(run, DrainOutcome.RETRY)
            } else if (!run.closing) {
                // The worker can return retry, but an isolate which read the scope
                // can hold files or credentials until its own completion callback.
                requestHeadlessStop(run)
            }
        }
    }

    private fun requestHeadlessStop(run: HeadlessRun) {
        if (run.closing || run.stopRequested) return
        run.stopRequested = true
        sendStop(run)
    }

    private fun sendStop(run: HeadlessRun) {
        if (!run.closing) run.background.invokeMethod("requestStop", null)
    }

    private fun closeHeadless(run: HeadlessRun, outcome: DrainOutcome) {
        if (run.closing) return
        run.closing = true
        run.background.setMethodCallHandler(null)
        run.alerts.setMethodCallHandler(null)
        run.storage.setMethodCallHandler(null)
        run.credentials.stopWhenIdle {
            run.engine.destroy()
            headless = null
            arbiter.headlessDestroyed()
            run.result.complete(outcome)
        }
    }

    private fun respondAfterWorkManager(reply: MethodChannel.Result, command: () -> Operation) {
        try {
            val completion = command().result
            completion.addListener({
                val succeeded = runCatching { completion.get() }.isSuccess
                reply.success(succeeded)
            }, { work -> main.post(work) })
        } catch (_: Exception) {
            reply.success(false)
        }
    }
}
