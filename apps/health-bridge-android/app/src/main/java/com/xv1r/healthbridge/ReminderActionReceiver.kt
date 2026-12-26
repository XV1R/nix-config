package com.xv1r.healthbridge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.widget.Toast
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

class ReminderActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = ReminderAction.entries.firstOrNull { it.name == intent.action } ?: return
        val parts = intent.data?.pathSegments ?: return
        if (parts.size != 2) return
        val (destination, id) = parts
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val notifications = ReminderNotificationManager(context)
                if (destination == ReminderNotificationManager.TEST) {
                    notifications.cancelTest()
                    return@launch
                }
                val config = BridgeSettings(context).config()
                if (destination != config.destination) return@launch
                try {
                    val handled = withTimeoutOrNull(8_000) {
                        reminderLock.withLock {
                            if (BridgeSettings(context).config().destination != destination) return@withLock true
                            config.client().act(id, action)
                            notifications.cancel(id)
                            true
                        }
                    }
                    if (handled == null) failed(context)
                } catch (e: BridgeHttpException) {
                    if (e.status == 404 || e.status == 409) notifications.cancel(id) else failed(context)
                } catch (_: IOException) {
                    failed(context)
                }
            } finally {
                pending.finish()
            }
        }
    }

    private suspend fun failed(context: Context) = withContext(Dispatchers.Main) {
        Toast.makeText(context, "Reminder action failed. Check the connection and try again.", Toast.LENGTH_SHORT).show()
    }
}
