package com.xv1r.healthbridge

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

internal class ReminderNotificationManager(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val delivered = context.getSharedPreferences("reminder_notifications", Context.MODE_PRIVATE)

    fun allowed(): Boolean =
        (Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED) && manager.areNotificationsEnabled() &&
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

    fun reconcile(reminders: List<Reminder>, destination: String) {
        val current = reminders.associateBy { tag(it.id) }
        val active = manager.activeNotifications.filter { it.id == ID }.associateBy { it.tag }
        val edit = delivered.edit()
        for (old in active.keys - current.keys) manager.cancel(old, ID)
        for (old in delivered.all.keys - current.keys) edit.remove(old)
        for ((tag, reminder) in current) {
            val revision = "$destination:${reminder.revision}"
            val seen = delivered.getString(tag, null) == revision
            if (!seen || (reminder.persistent && tag !in active)) {
                post(reminder, destination)
                edit.putString(tag, revision)
            }
        }
        edit.apply()
    }

    fun cancel(id: String) = manager.cancel(tag(id), ID)

    fun clearServerReminders() {
        manager.activeNotifications.filter { it.id == ID }.forEach { manager.cancel(it.tag, ID) }
        delivered.edit().clear().apply()
    }

    fun test() {
        post(Reminder("test", "Test persistent reminder", "Choose Done or Snooze to dismiss this local test.", true, ""), TEST)
    }

    private fun post(reminder: Reminder, destination: String) {
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Hermes reminders", NotificationManager.IMPORTANCE_HIGH))
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_reminder)
            .setContentTitle(reminder.title)
            .setContentText(reminder.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(reminder.body))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setOngoing(reminder.persistent)
            .setOnlyAlertOnce(true)
            .addAction(0, "Done", action(reminder.id, destination, ReminderAction.DONE))
            .addAction(0, "Snooze 30m", action(reminder.id, destination, ReminderAction.SNOOZE_30))
            .addAction(0, "Snooze 2h", action(reminder.id, destination, ReminderAction.SNOOZE_120))
            .build()
        manager.notify(tag(reminder.id), if (destination == TEST) TEST_ID else ID, notification)
    }

    private fun action(id: String, destination: String, action: ReminderAction): PendingIntent {
        val intent = Intent(context, ReminderActionReceiver::class.java)
            .setAction(action.name)
            .setData(Uri.Builder().scheme("healthbridge").authority("reminders")
                .appendPath(destination).appendPath(id).build())
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
    }

    fun cancelTest() = manager.cancel(tag("test"), TEST_ID)

    private fun tag(id: String) = "hermes:$id"

    companion object {
        const val TEST = "local_test"
        private const val CHANNEL = "hermes_reminders"
        private const val ID = 1
        private const val TEST_ID = 2
    }
}
