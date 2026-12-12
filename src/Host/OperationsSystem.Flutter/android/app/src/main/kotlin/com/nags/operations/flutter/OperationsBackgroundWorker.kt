package com.nags.operations.flutter

import android.content.Context
import android.os.UserManager
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.Operation
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class OperationsBackgroundWorker(context: Context, parameters: WorkerParameters) :
    CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val scope = validScope(inputData.getString(SCOPE)) ?: return Result.success()
        if (applicationContext.getSystemService(UserManager::class.java)?.isUserUnlocked != true) {
            return Result.retry()
        }
        return try {
            val outcome = withContext(Dispatchers.Main.immediate) {
                OperationsBackgroundSync.drain(applicationContext, scope)
            }
            if (outcome == DrainOutcome.DONE) Result.success() else Result.retry()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Result.retry()
        }
    }

    companion object {
        private const val SCOPE = "scope"
        private val scopePattern = Regex("[a-f0-9]{64}")

        internal fun validScope(value: Any?): String? =
            (value as? String)?.takeIf(scopePattern::matches)

        private fun jobName(scope: String) = "nags-operations-sync-$scope"

        internal fun schedule(context: Context, scope: String): Operation {
            val request = OneTimeWorkRequestBuilder<OperationsBackgroundWorker>()
                .setInputData(workDataOf(SCOPE to scope))
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            return WorkManager.getInstance(context)
                .enqueueUniqueWork(jobName(scope), ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        }

        internal fun cancel(context: Context, scope: String): Operation =
            WorkManager.getInstance(context).cancelUniqueWork(jobName(scope))
    }
}
