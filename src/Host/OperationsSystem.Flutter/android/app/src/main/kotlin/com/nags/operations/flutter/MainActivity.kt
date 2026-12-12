package com.nags.operations.flutter

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.text.Collator
import java.text.Normalizer
import java.util.Locale
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var alerts: MethodChannel? = null
    private var settingsChannel: MethodChannel? = null
    private var remoteChannel: MethodChannel? = null
    private var recipientOrderChannel: MethodChannel? = null
    private var activeScope: String? = null
    // Keep an alert in front even if Flutter has already acknowledged its receipt.
    private var notificationTapScope: String? = null
    private var permissionResult: MethodChannel.Result? = null
    private var retryLegacyTapId: String? = null
    private val uncommittedTapIds = mutableSetOf<String>()
    private val syncIssues by lazy { SyncIssueNotifications(applicationContext) }
    private val remoteNotifications by lazy { RemoteNotifications(applicationContext) }
    private val alertState get() = getSharedPreferences("nags_local_alerts", MODE_PRIVATE)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState?.getBoolean(TAP_HANDOFF_SETTLED) == true) {
            // The old launch Intent can reappear after a newer tap was persisted.
            removeTapExtras(intent)
        } else {
            trackNotificationIntent(intent)
        }
        trackRemoteNotificationIntent(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean(
            TAP_HANDOFF_SETTLED,
            intent?.action != SYNC_TAP || intent?.getStringExtra(PENDING_TAP) == null,
        )
        super.onSaveInstanceState(outState)
    }

    override fun onResume() {
        super.onResume()
        trackNotificationIntent(intent)
        trackRemoteNotificationIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        OperationsBackgroundSync.attachForeground(applicationContext, flutterEngine)
        recipientOrderChannel = MethodChannel(
            messenger,
            "nags.operations/recipient-order",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "groupRoster") {
                    result.success(groupShareRecipients(call.arguments as? Map<*, *>))
                } else {
                    result.notImplemented()
                }
            }
        }
        remoteChannel = MethodChannel(messenger, REMOTE_PUSH_CHANNEL).apply {
            RemoteNotifications.attach(this)
            setMethodCallHandler { call, result ->
                val args = call.arguments as? Map<*, *>
                val scope = OperationsBackgroundWorker.validScope(args?.get("scope"))
                if (scope == null || !OperationsBackgroundSync.ownsForeground(flutterEngine)) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "prepare" -> {
                        val origin = args?.get("origin") as? String
                        val recipient = notificationGuid(args?.get("recipient"))
                        result.success(if (origin != null && recipient != null) {
                            remoteNotifications.prepare(origin, scope, recipient)
                        } else null)
                    }
                    "confirm" -> {
                        val fid = args?.get("fid") as? String
                        result.success(fid != null && remoteNotifications.confirm(scope, fid))
                    }
                    "stop" -> result.success(remoteNotifications.stop(scope, args?.get("unregister") == true))
                    "peekTap" -> result.success(
                        remoteNotifications.peekTap(scope)?.also { notificationTapScope = scope },
                    )
                    "ackTap" -> {
                        val tap = notificationGuid(args?.get("tapId"))
                        result.success(tap != null && remoteNotifications.acknowledgeTap(scope, tap))
                    }
                    "post" -> {
                        val signal = OperationsBackgroundSync.admittedRemote(flutterEngine)
                        result.success(if (signal != null && args != null && signal.scope == scope &&
                            args["id"] == signal.id
                        ) remoteNotifications.post(signal, args).wire else DrainOutcome.RETRY.wire)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        settingsChannel = MethodChannel(messenger, "nags.operations/settings").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNotificationSettings" -> result.success(openSettings())
                    "notificationPermission" -> result.success(notificationPermission())
                    "requestNotificationPermission" -> askNotificationPermission(result)
                    "shouldOfferNotificationPermission" -> result.success(
                        OperationsBackgroundSync.ownsForeground(flutterEngine) &&
                            shouldOfferNotificationPermission(
                                call.argument<String>("origin"),
                                OperationsBackgroundWorker.validScope(call.argument<String>("scope")),
                            ),
                    )
                    "dismissNotificationPermissionOffer" -> result.success(
                        OperationsBackgroundSync.ownsForeground(flutterEngine) &&
                            OperationsBackgroundWorker.validScope(call.argument<String>("scope")) != null &&
                            supportsNotificationPermissionOffer(call.argument<String>("origin")) &&
                            alertState.edit().putBoolean(PERMISSION_OFFER_DISMISSED, true).commit(),
                    )
                    else -> result.notImplemented()
                }
            }
        }
        alerts = MethodChannel(messenger, SYNC_ISSUE_ALERTS_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                val scope = call.argument<String>("scope")
                if (scope == null || !SCOPE_PATTERN.matches(scope)) {
                    result.success(if (call.method == "peekTap") null else false)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "activate" -> {
                        activeScope = scope
                        result.success(true)
                    }
                    "deactivate" -> {
                        if (activeScope == scope) activeScope = null
                        result.success(true)
                    }
                    "peekTap" -> result.success(
                        if (activeScope == scope) {
                            peekTap(scope)?.also { notificationTapScope = scope }
                        } else null,
                    )
                    "ackTap" -> {
                        val tapId = call.argument<String>("tapId")
                        result.success(
                            activeScope == scope && tapId != null &&
                                peekTap(scope) == tapId && removePendingTap(scope),
                        )
                    }
                    "clear" -> {
                        syncIssues.dismiss(scope)
                        if (activeScope == scope) activeScope = null
                        result.success(removePendingTap(scope))
                    }
                    "dismissAlert" -> {
                        syncIssues.dismiss(scope)
                        result.success(true)
                    }
                    "postSyncIssue" -> result.success(
                        activeScope == scope && syncIssues.post(
                            scope,
                            call.argument<String>("title").orEmpty(),
                            call.argument<String>("message").orEmpty(),
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    // The sync arbiter destroys this engine after all native credential calls settle.
    override fun shouldDestroyEngineWithHost() = false

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        alerts?.setMethodCallHandler(null)
        alerts = null
        settingsChannel?.setMethodCallHandler(null)
        settingsChannel = null
        recipientOrderChannel?.setMethodCallHandler(null)
        recipientOrderChannel = null
        remoteChannel?.let {
            RemoteNotifications.detach(it)
            it.setMethodCallHandler(null)
        }
        remoteChannel = null
        permissionResult?.success(false)
        permissionResult = null
        OperationsBackgroundSync.retireForeground(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        retryLegacyTapId = null
        trackNotificationIntent(intent)
        trackRemoteNotificationIntent(intent)
    }

    private fun trackRemoteNotificationIntent(intent: Intent?) {
        if (remoteNotifications.receiveTap(intent)) remoteChannel?.invokeMethod("remoteTapped", null)
    }

    private fun trackNotificationIntent(intent: Intent?) {
        if (intent?.action != SYNC_TAP) return
        val scope = intent.getStringExtra(PENDING_TAP)
            ?.takeIf(SCOPE_PATTERN::matches) ?: return
        val providedTapId = intent.getStringExtra(TAP_ID)?.takeIf(TAP_ID_PATTERN::matches)
        val tapId = providedTapId ?: retryLegacyTapId ?: UUID.randomUUID().toString()
        if (alertState.getString(lastTapKey(scope), null) != tapId ||
            tapId in uncommittedTapIds
        ) {
            val edit = alertState.edit()
                .putString(pendingTapKey(scope), tapId)
                .putString(lastTapKey(scope), tapId)
            if (alertState.getString(PENDING_TAP, null) == scope) edit.remove(PENDING_TAP)
            // Retain the Intent when persistence failed so resume can retry.
            if (!edit.commit()) {
                if (providedTapId == null) retryLegacyTapId = tapId
                uncommittedTapIds.add(tapId)
                return
            }
            uncommittedTapIds.clear()
        }
        retryLegacyTapId = null
        removeTapExtras(intent)
        alerts?.invokeMethod("syncIssueTapped", null)
    }

    private fun removeTapExtras(intent: Intent?) {
        intent?.removeExtra(PENDING_TAP)
        intent?.removeExtra(TAP_ID)
    }

    private fun peekTap(scope: String): String? {
        val tapId = alertState.getString(pendingTapKey(scope), null)
        if (tapId != null) return tapId.takeUnless { it in uncommittedTapIds }
        // Builds before receipt acknowledgments stored only one pending scope.
        return if (alertState.getString(PENDING_TAP, null) == scope) LEGACY_TAP_ID else null
    }

    private fun removePendingTap(scope: String): Boolean {
        val edit = alertState.edit().remove(pendingTapKey(scope))
        if (alertState.getString(PENDING_TAP, null) == scope) edit.remove(PENDING_TAP)
        return edit.commit()
    }

    private fun pendingTapKey(scope: String): String = "$PENDING_TAP.$scope"

    private fun lastTapKey(scope: String): String = "last_sync_tap.$scope"

    private fun supportsNotificationPermissionOffer(origin: String?): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && remoteNotifications.isConfiguredFor(origin)

    private fun shouldOfferNotificationPermission(origin: String?, scope: String?): Boolean =
        scope != null && supportsNotificationPermissionOffer(origin) && notificationPermission() == "prompt" &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !alertState.getBoolean(PERMISSION_OFFER_DISMISSED, false) && notificationTapScope != scope &&
            remoteNotifications.peekTap(scope) == null && peekTap(scope) == null

    private fun notificationPermission(): String = when {
        syncIssues.notificationsEnabled -> "allowed"
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !alertState.getBoolean(PERMISSION_ASKED, false) -> "prompt"
        else -> "blocked"
    }

    private fun askNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(syncIssues.notificationsEnabled)
            return
        }
        if (permissionResult != null) {
            result.success(false)
            return
        }
        permissionResult = result
        alertState.edit().putBoolean(PERMISSION_ASKED, true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), SYNC_PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == SYNC_PERMISSION_REQUEST) {
            permissionResult?.success(syncIssues.notificationsEnabled)
            permissionResult = null
        }
    }

    private fun openSettings(): Boolean {
        val appSettings = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", packageName, null),
        )
        val notificationSettings = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        return try {
            startActivity(notificationSettings)
            true
        } catch (_: ActivityNotFoundException) {
            try {
                startActivity(appSettings)
                true
            } catch (_: ActivityNotFoundException) {
                false
            }
        }
    }

    private companion object {
        const val TAP_HANDOFF_SETTLED = "nags.sync-tap.handoff-settled"
        const val LEGACY_TAP_ID = "legacy"
        val SCOPE_PATTERN = Regex("[a-f0-9]{64}")
        val TAP_ID_PATTERN = Regex("[a-f0-9-]{36}")
        const val PERMISSION_ASKED = "notification_permission_asked"
        const val PERMISSION_OFFER_DISMISSED = "notification_permission_offer_dismissed"
        const val SYNC_PERMISSION_REQUEST = 132
    }
}

private data class ShareRecipient(val id: String, val name: String, val employeeId: String)

private fun groupShareRecipients(arguments: Map<*, *>?): List<Map<String, Any>>? {
    val locale = Locale.forLanguageTag(arguments?.get("locale") as? String ?: return null)
    val rows = arguments["recipients"] as? List<*> ?: return null
    val recipients = rows.map { value ->
        val row = value as? Map<*, *> ?: return null
        val name = row["name"] as? String ?: return null
        ShareRecipient(
            id = row["id"] as? String ?: return null,
            name = Normalizer.normalize(name.trim(), Normalizer.Form.NFC),
            employeeId = row["employeeId"] as? String ?: return null,
        )
    }
    val collator = Collator.getInstance(locale).apply { strength = Collator.PRIMARY }
    val groups = recipients.sortedWith { first, second ->
        collator.compare(first.name, second.name).takeIf { it != 0 }
            ?: collator.compare(first.employeeId, second.employeeId).takeIf { it != 0 }
            ?: first.id.compareTo(second.id)
    }.groupBy { recipient ->
        val scalar = recipient.name.takeIf { it.isNotEmpty() }?.codePointAt(0)
        if (scalar != null && Character.isLetter(scalar)) {
            String(Character.toChars(scalar)).uppercase(locale)
        } else {
            "#"
        }
    }
    val letters = groups.keys.sortedWith { first, second ->
        when {
            first == second -> 0
            first == "#" -> 1
            second == "#" -> -1
            else -> collator.compare(first, second).takeIf { it != 0 } ?: first.compareTo(second)
        }
    }
    return letters.map { letter ->
        mapOf("letter" to letter, "ids" to groups.getValue(letter).map { it.id })
    }
}
