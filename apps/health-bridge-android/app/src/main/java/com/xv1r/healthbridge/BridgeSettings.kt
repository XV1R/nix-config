package com.xv1r.healthbridge

import android.content.Context
import java.io.IOException
import java.time.Instant
import java.util.UUID
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal data class BridgeConfig(val url: String, val token: String, val interval: Long, val destination: String) {
    fun client() = BridgeClient(url.toHttpUrl(), token)
}

internal class BridgeSettings(context: Context) {
    val prefs = context.getSharedPreferences("health_bridge", Context.MODE_PRIVATE)

    fun config() = BridgeConfig(
        prefs.getString("url", DEFAULT_URL)!!,
        prefs.getString("token", "")!!,
        prefs.getLong("interval", 60),
        prefs.getString("destination", DEFAULT_URL)!!,
    )

    fun save(rawUrl: String, token: String, interval: Long): Boolean = synchronized(lock) {
        val url = rawUrl.trim().toHttpUrlOrNull()
        require(url != null && url.isHttps && url.username.isEmpty() && url.password.isEmpty() &&
            url.query == null && url.fragment == null) { "Enter an HTTPS server URL without credentials or a query." }
        require(token.all { it in '!'..'~' }) { "The bearer token cannot contain spaces or control characters." }
        val previous = config()
        val changed = previous.url.toHttpUrl() != url
        val edit = prefs.edit().putString("url", url.toString()).putString("token", token).putLong("interval", interval)
        if (changed) {
            edit.putString("destination", UUID.randomUUID().toString()).remove("changes_token")
                .remove("sync_time").remove("sync_message")
        }
        edit.apply()
        changed
    }

    fun deviceId(): String = synchronized(lock) {
        prefs.getString("device_id", null) ?: UUID.randomUUID().toString().also {
            if (!prefs.edit().putString("device_id", it).commit()) throw IOException("Could not save device ID")
        }
    }

    fun changesToken(destination: String): String? = synchronized(lock) {
        ensureDestination(destination)
        prefs.getString("changes_token", null)
    }

    fun checkpoint(destination: String, token: String) = synchronized(lock) {
        ensureDestination(destination)
        if (!prefs.edit().putString("changes_token", token).commit()) throw IOException("Could not save change token")
    }

    fun syncStatus(destination: String, message: String, successful: Boolean) = synchronized(lock) {
        if (config().destination == destination) {
            val edit = prefs.edit().putString("sync_message", message)
            if (successful) edit.putString("sync_time", Instant.now().toString())
            edit.apply()
        }
    }

    private fun ensureDestination(destination: String) {
        if (config().destination != destination) throw IOException("Bridge destination changed")
    }

    companion object {
        const val DEFAULT_URL = "https://titan.taildcacd.ts.net:8443"
        private val lock = Any()
    }
}
