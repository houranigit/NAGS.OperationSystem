package com.nags.operations.flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import java.util.UUID

internal const val SYNC_ISSUE_ALERTS_CHANNEL = "nags.operations/alerts"
internal const val SYNC_TAP = "com.nags.operations.flutter.OPEN_SYNC_HUB"
internal const val PENDING_TAP = "pending_sync_tap"
internal const val TAP_ID = "sync_tap_id"

/** The Activity and the admitted background engine post the same scoped alert. */
internal class SyncIssueNotifications(private val context: Context) {
    private val manager get() = context.getSystemService(NotificationManager::class.java)
    val notificationsEnabled: Boolean get() = manager.areNotificationsEnabled()

    fun dismiss(scope: String) {
        manager.cancel(scope, NOTIFICATION_ID)
    }

    fun post(scope: String, title: String, message: String): Boolean {
        if (!notificationsEnabled || title.isBlank() || message.isBlank()) return false
        return try {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Sync issues", NotificationManager.IMPORTANCE_DEFAULT),
            )
            if (manager.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE) {
                return false
            }
            val tap = Intent(context, MainActivity::class.java)
                .setAction(SYNC_TAP)
                .addCategory("com.nags.operations.flutter.SYNC_TAP.$scope")
                .putExtra(PENDING_TAP, scope)
                .putExtra(TAP_ID, UUID.randomUUID().toString())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pending = PendingIntent.getActivity(
                context,
                scope.hashCode(),
                tap,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val alert = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_notify_error)
                .setContentTitle(title)
                .setContentText(message)
                .setContentIntent(pending)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setAutoCancel(true)
                .build()
            manager.notify(scope, NOTIFICATION_ID, alert)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    private companion object {
        const val CHANNEL_ID = "saved_work_sync_issues"
        const val NOTIFICATION_ID = 100
    }
}

/** A headless engine only posts or dismisses its admitted account's alert. */
internal fun dispatchHeadlessSyncIssueAlert(
    method: String,
    arguments: Any?,
    admittedScope: String?,
    post: (scope: String, title: String, message: String) -> Boolean,
    dismiss: (scope: String) -> Unit,
): Boolean? {
    if (method != "postSyncIssue" && method != "dismissAlert") return null
    val args = arguments as? Map<*, *> ?: return false
    val scope = OperationsBackgroundWorker.validScope(args["scope"]) ?: return false
    if (scope != admittedScope) return false

    if (method == "dismissAlert") {
        dismiss(scope)
        return true
    }
    val title = args["title"] as? String ?: return false
    val message = args["message"] as? String ?: return false
    return post(scope, title, message)
}
