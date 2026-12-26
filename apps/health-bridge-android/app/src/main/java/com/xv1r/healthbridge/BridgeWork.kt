package com.xv1r.healthbridge

import android.content.Context
import android.os.RemoteException
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.permission.HealthPermission
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONException

internal val reminderLock = Mutex()
private val syncLock = Mutex()

internal fun HealthConnectClient.requiredPermissions(): Set<String> {
    val supportsBackground = features.getFeatureStatus(HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_IN_BACKGROUND) ==
        HealthConnectFeatures.FEATURE_STATUS_AVAILABLE
    return if (supportsBackground) HealthRecords.permissions + HealthPermission.PERMISSION_READ_HEALTH_DATA_IN_BACKGROUND
    else HealthRecords.permissions
}

internal suspend fun runHealthSync(context: Context, background: Boolean): Boolean = syncLock.withLock {
    withContext(Dispatchers.IO) {
        val settings = BridgeSettings(context)
        val config = settings.config()
        if (HealthConnectClient.getSdkStatus(context) != HealthConnectClient.SDK_AVAILABLE) {
            settings.syncStatus(config.destination, "Health Connect is unavailable.", false)
            return@withContext false
        }
        try {
            val health = HealthConnectClient.getOrCreate(context)
            val granted = health.permissionController.getGrantedPermissions()
            if (!granted.containsAll(HealthRecords.permissions)) {
                settings.syncStatus(config.destination, "Grant Health Connect read permissions to sync.", false)
                return@withContext false
            }
            if (background && HealthPermission.PERMISSION_READ_HEALTH_DATA_IN_BACKGROUND !in granted) {
                settings.syncStatus(config.destination, "Background read access unavailable or not granted; use Sync Now.", false)
                return@withContext false
            }
            val result = HealthConnectSyncer(health, config.client(), settings, config.destination).sync()
            settings.syncStatus(config.destination, "Synced: ${result.upserted} upserted, ${result.deleted} deleted.", true)
            true
        } catch (e: BridgeHttpException) {
            settings.syncStatus(config.destination, "Bridge rejected sync (HTTP ${e.status}).", false)
            if (e.retryable) throw e
            false
        } catch (e: IOException) {
            settings.syncStatus(config.destination, "Sync interrupted. Check the server and Tailscale connection.", false)
            throw e
        } catch (e: RemoteException) {
            settings.syncStatus(config.destination, "Health Connect is temporarily unavailable.", false)
            throw IOException("Health Connect provider unavailable", e)
        } catch (_: SecurityException) {
            settings.syncStatus(config.destination, "Health Connect access was denied.", false)
            false
        } catch (_: JSONException) {
            settings.syncStatus(config.destination, "The bridge returned an invalid sync response.", false)
            false
        } catch (_: IllegalStateException) {
            settings.syncStatus(config.destination, "Health Connect could not read records.", false)
            false
        }
    }
}

class HealthSyncWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result = try {
        runHealthSync(applicationContext, background = true)
        Result.success()
    } catch (_: IOException) {
        if (runAttemptCount < 3) Result.retry() else Result.failure()
    }
}

class ReminderPollWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result = reminderLock.withLock {
        withContext(Dispatchers.IO) {
            val settings = BridgeSettings(applicationContext)
            val config = settings.config()
            val notifications = ReminderNotificationManager(applicationContext)
            if (!notifications.allowed()) return@withContext Result.success()
            try {
                val reminders = config.client().pendingReminders()
                if (settings.config().destination == config.destination) {
                    notifications.reconcile(reminders, config.destination)
                }
                Result.success()
            } catch (e: BridgeHttpException) {
                if (e.retryable && runAttemptCount < 3) Result.retry() else Result.failure()
            } catch (_: IOException) {
                if (runAttemptCount < 3) Result.retry() else Result.failure()
            } catch (_: JSONException) {
                Result.failure()
            }
        }
    }
}

internal object BridgeWork {
    private val network = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    fun schedule(context: Context, interval: Long) {
        val work = WorkManager.getInstance(context)
        work.enqueueUniquePeriodicWork(
            "health_delta_sync", ExistingPeriodicWorkPolicy.UPDATE,
            PeriodicWorkRequestBuilder<HealthSyncWorker>(interval, TimeUnit.MINUTES).setConstraints(network).build(),
        )
        work.enqueueUniquePeriodicWork(
            "reminder_poll", ExistingPeriodicWorkPolicy.UPDATE,
            PeriodicWorkRequestBuilder<ReminderPollWorker>(15, TimeUnit.MINUTES).setConstraints(network).build(),
        )
    }

    fun checkReminders(context: Context) {
        WorkManager.getInstance(context).enqueueUniqueWork(
            "reminder_poll_now", ExistingWorkPolicy.KEEP,
            OneTimeWorkRequestBuilder<ReminderPollWorker>().setConstraints(network).build(),
        )
    }
}
