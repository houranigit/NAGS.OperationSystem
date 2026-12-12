package com.nags.operations.flutter

import android.content.Context
import android.os.Build
import android.os.UserManager
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class OperationsFirebaseMessagingService : FirebaseMessagingService() {
    override fun onRegistered(installationId: String) {
        RemoteNotifications.fidChanged(installationId)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val notifications = RemoteNotifications(applicationContext)
        val signal = RemoteNotificationSignal.fromFcm(message.data, notifications::scopeForRecipient) ?: return
        val builder = OneTimeWorkRequestBuilder<RemoteNotificationWorker>()
            .setInputData(Data.Builder().putAll(signal.wire()).build())
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && message.priority == RemoteMessage.PRIORITY_HIGH) {
            builder.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
        }
        WorkManager.getInstance(applicationContext).enqueueUniqueWork(
            "nags-employee-notification-${signal.scope}-${signal.id}", ExistingWorkPolicy.KEEP, builder.build(),
        )
    }
}

class RemoteNotificationWorker(context: Context, parameters: WorkerParameters) :
    CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val signal = RemoteNotificationSignal.fromWire(inputData.keyValueMap) ?: return Result.success()
        if (applicationContext.getSystemService(UserManager::class.java)?.isUserUnlocked != true) return Result.retry()
        if (!RemoteNotifications(applicationContext).accepts(signal)) return Result.success()
        return try {
            when (withContext(Dispatchers.Main.immediate) {
                OperationsBackgroundSync.deliverRemote(applicationContext, signal)
            }) {
                DrainOutcome.DONE -> Result.success()
                DrainOutcome.RETRY -> Result.retry()
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Result.retry()
        }
    }
}
