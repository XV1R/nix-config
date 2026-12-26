package com.xv1r.healthbridge

import android.Manifest
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Bundle
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.updatePadding
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class MainActivity : AppCompatActivity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var settings: BridgeSettings
    private val intervals = listOf(30L, 60L, 120L, 240L)
    private var afterNotificationPermission: (() -> Unit)? = null
    private val healthPermissions = registerForActivityResult(PermissionController.createRequestPermissionResultContract()) {
        refreshStatus()
    }
    private val notificationsPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val callback = afterNotificationPermission
        afterNotificationPermission = null
        if (granted && ReminderNotificationManager(this).allowed()) callback?.invoke()
        else show("Notifications are disabled. Allow them in Android settings.")
    }
    private val statusListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == "sync_time" || key == "sync_message") displayLastSync()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        settings = BridgeSettings(this)
        setContentView(R.layout.activity_main)
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.settings_root)) { view, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            view.updatePadding(left = bars.left, top = bars.top, right = bars.right, bottom = bars.bottom)
            insets
        }
        val config = settings.config()
        val url = findViewById<EditText>(R.id.server_url)
        val token = findViewById<EditText>(R.id.bearer_token)
        val interval = findViewById<Spinner>(R.id.sync_interval)
        url.setText(config.url)
        token.setText(config.token)
        interval.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, resources.getStringArray(R.array.sync_intervals))
        interval.setSelection(intervals.indexOf(config.interval).coerceAtLeast(0))
        findViewById<Button>(R.id.save).setOnClickListener {
            try {
                if (settings.save(url.text.toString(), token.text.toString().trim(), intervals[interval.selectedItemPosition])) {
                    ReminderNotificationManager(this).clearServerReminders()
                }
                BridgeWork.schedule(this, settings.config().interval)
                displayLastSync()
                show("Settings saved")
            } catch (e: IllegalArgumentException) {
                show(e.message ?: "Invalid settings")
            }
        }
        findViewById<Button>(R.id.grant_permissions).setOnClickListener {
            if (HealthConnectClient.getSdkStatus(this) == HealthConnectClient.SDK_AVAILABLE) {
                healthPermissions.launch(HealthConnectClient.getOrCreate(this).requiredPermissions())
            } else {
                show("Install or update Health Connect first.")
            }
        }
        findViewById<Button>(R.id.sync_now).setOnClickListener { button ->
            button.isEnabled = false
            scope.launch {
                try {
                    runHealthSync(this@MainActivity, background = false)
                } catch (_: IOException) {
                    // The sync status already records why the request failed.
                } finally {
                    button.isEnabled = true
                    displayLastSync()
                }
            }
        }
        findViewById<Button>(R.id.check_reminders).setOnClickListener {
            withNotifications {
                BridgeWork.checkReminders(this)
                show("Reminder check queued")
            }
        }
        findViewById<Button>(R.id.test_notification).setOnClickListener {
            withNotifications { ReminderNotificationManager(this).test() }
        }
        BridgeWork.schedule(this, config.interval)
        showRationale(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        showRationale(intent)
    }

    override fun onResume() {
        super.onResume()
        settings.prefs.registerOnSharedPreferenceChangeListener(statusListener)
        refreshStatus()
        displayLastSync()
    }

    override fun onPause() {
        settings.prefs.unregisterOnSharedPreferenceChangeListener(statusListener)
        super.onPause()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun refreshStatus() {
        val availability = findViewById<TextView>(R.id.availability)
        val permissions = findViewById<TextView>(R.id.permissions)
        when (HealthConnectClient.getSdkStatus(this)) {
            HealthConnectClient.SDK_AVAILABLE -> {
                availability.text = "Health Connect: available"
                scope.launch {
                    try {
                        val health = HealthConnectClient.getOrCreate(this@MainActivity)
                        val granted = health.permissionController.getGrantedPermissions()
                        val count = HealthRecords.permissions.count { it in granted }
                        val background = (health.requiredPermissions() - HealthRecords.permissions).singleOrNull()
                        val status = when {
                            background == null -> "background unavailable"
                            background in granted -> "background granted"
                            else -> "background not granted"
                        }
                        permissions.text = "Permissions: $count/${HealthRecords.permissions.size} read; $status"
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        permissions.text = "Permissions: could not read status"
                    }
                }
            }
            HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED -> {
                availability.text = "Health Connect: install or update the provider"
                permissions.text = "Permissions: unavailable"
            }
            else -> {
                availability.text = "Health Connect: unavailable on this device"
                permissions.text = "Permissions: unavailable"
            }
        }
    }

    private fun displayLastSync() {
        val instant = settings.prefs.getString("sync_time", null)?.let(Instant::parse)
        val localTime = instant?.let {
            DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM).withZone(ZoneId.systemDefault()).format(it)
        } ?: "never"
        val message = settings.prefs.getString("sync_message", "No sync run yet.")
        findViewById<TextView>(R.id.sync_status).text = "Last successful sync: $localTime\n$message"
    }

    private fun withNotifications(action: () -> Unit) {
        if (ReminderNotificationManager(this).allowed()) action()
        else if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            afterNotificationPermission = action
            notificationsPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            show("Notifications are disabled. Allow them in Android settings.")
        }
    }

    private fun showRationale(intent: Intent?) {
        if (intent?.action in setOf("androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE", Intent.ACTION_VIEW_PERMISSION_USAGE)) {
            AlertDialog.Builder(this).setTitle("Health Connect permissions")
                .setMessage(R.string.health_rationale)
                .setPositiveButton(android.R.string.ok, null).show()
        }
    }

    private fun show(message: String) = Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
}
