package com.nags.operations.flutter

import android.content.Context
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal fun registerOperationsStorage(context: Context, messenger: BinaryMessenger): MethodChannel =
    MethodChannel(messenger, "nags.operations/storage").apply {
        setMethodCallHandler { call, result ->
            if (call.method != "privateDirectory") {
                result.notImplemented()
            } else {
                val directory = context.noBackupFilesDir
                if (directory?.isDirectory == true) result.success(directory.absolutePath)
                else result.error("directory_unavailable", "Private storage is unavailable.", null)
            }
        }
    }

/** Tracks calls into the pinned plugin because its worker thread can outlive the Dart engine. */
internal class OwnedCredentialStorage(private val accessGranted: () -> Boolean) :
    FlutterSecureStoragePlugin() {
    private val calls = OperationsCredentialCalls()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (!accessGranted() || !calls.start()) {
            result.error("credential_storage_unavailable", "Credential storage is unavailable.", null)
            return
        }
        var settled = false
        fun finish(reply: () -> Unit) {
            if (settled) return
            settled = true
            try {
                reply()
            } finally {
                calls.finish()
            }
        }

        try {
            super.onMethodCall(call, object : MethodChannel.Result {
                override fun success(value: Any?) = finish { result.success(value) }
                override fun error(code: String, message: String?, details: Any?) =
                    finish { result.error(code, message, details) }
                override fun notImplemented() = finish { result.notImplemented() }
            })
        } catch (_: Exception) {
            finish {
                result.error("credential_storage_unavailable", "Credential storage is unavailable.", null)
            }
        }
    }

    fun stopWhenIdle(onIdle: () -> Unit) = calls.stopWhenIdle(onIdle)
}

/** These callbacks and the underlying plugin's results run on Android's main thread. */
internal class OperationsCredentialCalls {
    private var pending = 0
    private var accepting = true
    private var onIdle: (() -> Unit)? = null

    fun start(): Boolean {
        if (!accepting) return false
        pending++
        return true
    }

    fun finish() {
        check(pending > 0)
        pending--
        notifyWhenIdle()
    }

    fun stopWhenIdle(callback: () -> Unit) {
        check(accepting)
        accepting = false
        onIdle = callback
        notifyWhenIdle()
    }

    private fun notifyWhenIdle() {
        if (pending != 0) return
        val callback = onIdle
        onIdle = null
        callback?.invoke()
    }
}
