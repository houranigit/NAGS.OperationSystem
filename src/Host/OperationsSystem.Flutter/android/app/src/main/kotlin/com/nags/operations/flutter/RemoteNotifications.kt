package com.nags.operations.flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Handler
import android.os.Looper
import androidx.core.graphics.ColorUtils
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.time.Instant
import java.time.OffsetDateTime
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToInt
import org.json.JSONObject

internal const val REMOTE_PUSH_CHANNEL = "nags.operations/remote-notifications"
private const val REMOTE_TAP = "com.nags.operations.flutter.OPEN_NOTIFICATION"
private const val NOTIFICATION_CHANNEL = "employee_notifications"
private const val NOTIFICATION_ID = 101
private const val DAY_MILLIS = 86_400_000L

private val guidPattern = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
internal fun notificationGuid(value: Any?): String? =
    (value as? String)?.lowercase(Locale.ROOT)?.takeIf(guidPattern::matches)

private fun notificationTime(value: Any?): Instant? =
    (value as? String)?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.getOrNull() }

private fun notificationMillis(value: Any?): Long? =
    runCatching { notificationTime(value)?.toEpochMilli() }.getOrNull()

private fun hash(value: String): String =
    MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }

internal data class RemoteNotificationAppearance(val icon: Int, val accent: Int)

internal fun remoteNotificationAppearance(kind: String): RemoteNotificationAppearance = when (kind) {
    "FlightReminder" -> RemoteNotificationAppearance(R.drawable.ic_notification_reminder, 0xFFC76A0A.toInt())
    "FlightScheduleUpdated", "FlightSubmissionUpdated" ->
        RemoteNotificationAppearance(R.drawable.ic_notification_schedule, 0xFF1689B9.toInt())
    "EmployeeInvitedToFlight" ->
        RemoteNotificationAppearance(R.drawable.ic_notification_invitation, 0xFF248A3D.toInt())
    "FlightSharedWithEmployee", "FlightSharedWithStation" ->
        RemoteNotificationAppearance(R.drawable.ic_notification_share, 0xFF248A3D.toInt())
    else -> RemoteNotificationAppearance(R.drawable.ic_notification_assignment, 0xFF007AFF.toInt())
}

internal data class RemoteNotificationSignal(
    val scope: String,
    val id: String,
    val kind: String,
    val createdAt: String,
    val expiresAt: Long,
) {
    fun wire(): Map<String, Any> = mapOf(
        "scope" to scope, "id" to id, "kind" to kind, "createdAt" to createdAt, "expiresAt" to expiresAt,
    )

    fun isExpired(now: Long = System.currentTimeMillis()): Boolean = now >= expiresAt

    companion object {
        private val kinds = setOf(
            "StaffAssignedToFlight", "EmployeeInvitedToFlight", "FlightScheduleUpdated",
            "FlightSubmissionUpdated", "FlightReminder", "FlightSharedWithEmployee", "FlightSharedWithStation",
        )

        fun fromFcm(
            data: Map<String, String>,
            scopeForRecipient: (String) -> String?,
            now: Long = System.currentTimeMillis(),
        ): RemoteNotificationSignal? {
            val recipient = notificationGuid(data["recipientUserId"]) ?: return null
            val scope = scopeForRecipient(recipient) ?: return null
            val id = notificationGuid(data["notificationId"]) ?: return null
            val kind = data["kind"]?.takeIf(kinds::contains) ?: return null
            val createdAt = data["createdAtUtc"] ?: return null
            val created = notificationMillis(createdAt) ?: return null
            if (created > now + 300_000L) return null
            val normalExpiry = created + DAY_MILLIS
            val expiry = if (kind == "FlightReminder") {
                val arrival = notificationMillis(data["scheduledArrivalUtc"]) ?: return null
                if ((data["leadTimeMinutes"]?.toIntOrNull() ?: 0) <= 0) return null
                minOf(normalExpiry, arrival)
            } else {
                normalExpiry
            }
            return RemoteNotificationSignal(scope, id, kind, createdAt, expiry).takeUnless { it.isExpired(now) }
        }

        fun fromWire(data: Map<*, *>): RemoteNotificationSignal? {
            val scope = OperationsBackgroundWorker.validScope(data["scope"]) ?: return null
            val id = notificationGuid(data["id"]) ?: return null
            val kind = (data["kind"] as? String)?.takeIf(kinds::contains) ?: return null
            val createdAt = (data["createdAt"] as? String)?.takeIf { notificationTime(it) != null } ?: return null
            val expires = (data["expiresAt"] as? Number)?.toLong() ?: return null
            return RemoteNotificationSignal(scope, id, kind, createdAt, expires).takeUnless { it.isExpired() }
        }
    }
}

/** The Firebase receiver queues identifiers only. The leased Dart session obtains the display text. */
internal class RemoteNotifications(private val context: Context) {
    private val state get() = context.getSharedPreferences("nags_remote_notifications", Context.MODE_PRIVATE)
    private val manager get() = context.getSystemService(NotificationManager::class.java)

    private fun firebase(): FirebaseApp? =
        if (BuildConfig.REMOTE_PUSH_ORIGIN.isEmpty()) null
        else runCatching { FirebaseApp.getInstance() }.getOrNull()

    fun isConfiguredFor(origin: String?): Boolean =
        origin == BuildConfig.REMOTE_PUSH_ORIGIN && firebase() != null

    private fun projectMatches(): Boolean {
        val app = firebase() ?: return false
        val approvedOrigin = state.getString("origin.${hash(app.options.applicationId)}", null)
        return approvedOrigin == BuildConfig.REMOTE_PUSH_ORIGIN
    }

    fun scopeForRecipient(recipient: String): String? = synchronized(lock) {
        if (!projectMatches() || state.getString("recipient", null) != hash(recipient)) return null
        OperationsBackgroundWorker.validScope(state.getString("scope", null))
    }

    fun accepts(signal: RemoteNotificationSignal): Boolean = synchronized(lock) {
        projectMatches() && state.getString("scope", null) == signal.scope && !signal.isExpired()
    }

    fun isActiveScope(scope: String): Boolean = synchronized(lock) {
        projectMatches() && state.getString("scope", null) == scope
    }

    fun prepare(origin: String, scope: String, recipient: String): Map<String, Any>? = synchronized(lock) {
        val app = firebase() ?: return null
        if (origin != BuildConfig.REMOTE_PUSH_ORIGIN) return null
        val originKey = "origin.${hash(app.options.applicationId)}"
        val existingOrigin = state.getString(originKey, null)
        if (existingOrigin != null && existingOrigin != origin) return null
        if (existingOrigin == null && !state.edit().putString(originKey, origin).commit()) return null
        val deviceId = state.getString("device", null) ?: UUID.randomUUID().toString().also {
            if (!state.edit().putString("device", it).commit()) return null
        }
        active = ActiveRegistration(scope, hash(recipient))
        val result: Map<String, Any> = mapOf(
            "deviceId" to deviceId,
            "appVersion" to BuildConfig.VERSION_NAME,
            "fid" to (latestFid ?: storedFid(scope)).orEmpty(),
        )
        FirebaseMessaging.getInstance().register()
        result
    }

    private fun storedFid(scope: String): String? =
        if (state.getString("scope", null) == scope) state.getString("fid", null) else null

    fun confirm(scope: String, fid: String): Boolean = synchronized(lock) {
        val registration = active ?: return false
        if (registration.scope != scope || !projectMatches() || fid.isBlank() ||
            fid != (latestFid ?: storedFid(scope))
        ) return false
        val previousScope = state.getString("scope", null)
        if (previousScope != null && previousScope != scope) dismissScope(previousScope)
        state.edit().putString("scope", scope)
            .putString("recipient", registration.recipientHash).putString("fid", fid).commit()
    }

    fun stop(scope: String, unregister: Boolean): String? = synchronized(lock) {
        val wasActive = active?.scope == scope
        if (wasActive) active = null
        val fid = storedFid(scope)
        if (state.getString("scope", null) == scope) {
            val edit = state.edit().remove("scope").remove("recipient").remove("fid").remove("tap.$scope")
            if (!edit.commit()) return null
            dismissScope(scope)
        }
        if (unregister && (wasActive || fid != null) && firebase() != null) {
            latestFid = null
            FirebaseMessaging.getInstance().unregister()
        }
        fid
    }

    private fun dismissScope(scope: String) {
        manager.activeNotifications.filter { it.tag?.startsWith("employee.$scope.") == true }
            .forEach { manager.cancel(it.tag, it.id) }
    }

    fun post(
        signal: RemoteNotificationSignal,
        args: Map<*, *>,
    ): DrainOutcome = synchronized(lock) {
        if (!accepts(signal) || !manager.areNotificationsEnabled()) return DrainOutcome.DONE
        val key = "seen.${signal.scope}.${signal.id}"
        val prepared = decode(state.getString(key, null))
        if (prepared?.optBoolean("posted") == true) return DrainOutcome.DONE
        val title = (args["title"] as? String)?.trim()?.take(160)?.takeIf(String::isNotEmpty)
            ?: return DrainOutcome.DONE
        val body = (args["body"] as? String)?.trim()?.take(480)?.takeIf(String::isNotEmpty)
            ?: return DrainOutcome.DONE
        val flight = notificationGuid(args["flightId"])
        val tap = notificationGuid(prepared?.optString("tapId")) ?: UUID.randomUUID().toString()
        val metadata = JSONObject().put("tapId", tap).put("expiresAt", signal.expiresAt)
        if (flight != null) metadata.put("flightId", flight)
        val stale = System.currentTimeMillis()
        val edit = state.edit().putString(key, metadata.toString())
        state.all.filterKeys { it.startsWith("seen.") }.forEach { (storedKey, value) ->
            if ((decode(value as? String)?.optLong("expiresAt") ?: 0L) <= stale) edit.remove(storedKey)
        }
        if (!edit.commit()) return DrainOutcome.RETRY
        try {
            val channel = manager.getNotificationChannel(NOTIFICATION_CHANNEL)
            if (channel?.importance == NotificationManager.IMPORTANCE_NONE) {
                state.edit().remove(key).apply()
                return DrainOutcome.DONE
            }
            if (channel == null) {
                manager.createNotificationChannel(
                    NotificationChannel(NOTIFICATION_CHANNEL, "Employee alerts", NotificationManager.IMPORTANCE_HIGH)
                        .apply { enableVibration(true) },
                )
            }
            val intent = Intent(context, MainActivity::class.java).setAction(REMOTE_TAP)
                .addCategory("com.nags.operations.flutter.notification.$tap")
                .putExtra("notificationScope", signal.scope)
                .putExtra("notificationId", signal.id)
                .putExtra("notificationTapId", tap)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pending = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
            val appearance = remoteNotificationAppearance(signal.kind)
            val notification = Notification.Builder(context, NOTIFICATION_CHANNEL)
                .setSmallIcon(appearance.icon)
                .setColor(appearance.accent)
                .setLargeIcon(largeKindIcon(appearance))
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setContentIntent(pending)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setAutoCancel(true)
                .build()
            manager.notify("employee.${signal.scope}.${signal.id}", NOTIFICATION_ID, notification)
            val recorded = state.edit().putString(key, metadata.put("posted", true).toString()).commit()
            if (recorded) DrainOutcome.DONE else DrainOutcome.RETRY
        } catch (_: SecurityException) {
            state.edit().remove(key).apply()
            DrainOutcome.DONE
        }
    }

    private fun largeKindIcon(appearance: RemoteNotificationAppearance): Bitmap {
        val size = (48 * context.resources.displayMetrics.density).roundToInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ColorUtils.blendARGB(Color.WHITE, appearance.accent, 0.11f)
        }
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        val icon = requireNotNull(context.getDrawable(appearance.icon)).mutate()
        icon.setTint(appearance.accent)
        val inset = (size * 0.225f).roundToInt()
        icon.setBounds(inset, inset, size - inset, size - inset)
        icon.draw(canvas)
        return bitmap
    }

    fun receiveTap(intent: Intent?): Boolean = synchronized(lock) {
        if (intent?.action != REMOTE_TAP) return false
        val scope = OperationsBackgroundWorker.validScope(intent.getStringExtra("notificationScope")) ?: return false
        val id = notificationGuid(intent.getStringExtra("notificationId")) ?: return false
        val tap = notificationGuid(intent.getStringExtra("notificationTapId")) ?: return false
        val metadata = decode(state.getString("seen.$scope.$id", null)) ?: return false
        if (!isActiveScope(scope) || metadata.optString("tapId") != tap ||
            metadata.optLong("expiresAt") <= System.currentTimeMillis()
        ) return false
        val stored = metadata.put("notificationId", id)
        if (state.getString("lastTap.$scope", null) != tap &&
            !state.edit().putString("tap.$scope", stored.toString()).putString("lastTap.$scope", tap).commit()
        ) return false
        intent.removeExtra("notificationScope")
        intent.removeExtra("notificationId")
        intent.removeExtra("notificationTapId")
        true
    }

    fun peekTap(scope: String): Map<String, String>? = synchronized(lock) {
        if (!isActiveScope(scope)) return null
        val tap = decode(state.getString("tap.$scope", null)) ?: return null
        if (tap.optLong("expiresAt") <= System.currentTimeMillis()) {
            state.edit().remove("tap.$scope").apply()
            return null
        }
        buildMap {
            put("tapId", tap.getString("tapId"))
            notificationGuid(tap.optString("notificationId"))?.let { put("notificationId", it) }
            notificationGuid(tap.optString("flightId"))?.let { put("flightId", it) }
        }
    }

    fun acknowledgeTap(scope: String, tap: String): Boolean = synchronized(lock) {
        peekTap(scope)?.get("tapId") == tap && state.edit().remove("tap.$scope").commit()
    }

    private fun decode(value: String?): JSONObject? =
        value?.let { runCatching { JSONObject(it) }.getOrNull() }

    private data class ActiveRegistration(val scope: String, val recipientHash: String)

    companion object {
        private val lock = Any()
        private var active: ActiveRegistration? = null
        private var latestFid: String? = null
        private var foregroundChannel: MethodChannel? = null

        fun attach(channel: MethodChannel) = synchronized(lock) { foregroundChannel = channel }

        fun detach(channel: MethodChannel) = synchronized(lock) {
            if (foregroundChannel === channel) {
                active = null
                foregroundChannel = null
            }
        }

        fun fidChanged(fid: String) {
            if (BuildConfig.REMOTE_PUSH_ORIGIN.isEmpty() || fid.isBlank()) return
            Handler(Looper.getMainLooper()).post {
                val channel = synchronized(lock) {
                    if (latestFid == fid) return@post
                    latestFid = fid
                    foregroundChannel
                }
                channel?.invokeMethod("registrationChanged", null)
            }
        }
    }
}
