package com.xv1r.healthbridge

import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType
import org.json.JSONArray
import org.json.JSONObject

internal data class SyncResult(val upserted: Int, val deleted: Int) {
    operator fun plus(other: SyncResult) = SyncResult(upserted + other.upserted, deleted + other.deleted)
}

internal data class Reminder(
    val id: String,
    val title: String,
    val body: String?,
    val persistent: Boolean,
    val revision: String,
)

internal enum class ReminderAction(val endpoint: String, val minutes: Int? = null) {
    DONE("done"), SNOOZE_30("snooze", 30), SNOOZE_120("snooze", 120),
}

internal class BridgeHttpException(val status: Int) : IOException("Bridge HTTP $status") {
    val retryable get() = status == 408 || status == 429 || status >= 500
}

internal class BridgeClient(private val url: HttpUrl, private val token: String = "") {
    fun sync(deviceId: String, upserts: List<JSONObject>, deletions: List<String>): SyncResult =
        sendSync(syncBody(deviceId, upserts, deletions))

    fun reconcile(deviceId: String, since: String, seenIds: Set<String>): SyncResult =
        sendSync(syncBody(deviceId, emptyList(), emptyList())
            .put("reconcile_since", since)
            .put("reconcile_ids", JSONArray(seenIds)))

    private fun syncBody(deviceId: String, upserts: List<JSONObject>, deletions: List<String>): JSONObject =
        JSONObject()
            .put("device_id", deviceId)
            .put("upserts", JSONArray(upserts))
            .put("deletions", JSONArray(deletions))

    private fun sendSync(data: JSONObject): SyncResult {
        val response = JSONObject(request(
            endpoint("v1", "health", "sync").build(), data.toString().toRequestBody(JSON), client = syncHttp,
        ))
        return SyncResult(response.getInt("upserted"), response.getInt("deleted"))
    }

    fun pendingReminders(): List<Reminder> {
        val data = JSONArray(request(endpoint("v1", "reminders").addQueryParameter("status", "pending").build()))
        return List(data.length()) { index ->
            val row = data.getJSONObject(index)
            Reminder(
                row.getString("id"),
                row.getString("title"),
                if (row.isNull("body")) null else row.getString("body"),
                row.getBoolean("persistent"),
                row.getString("updated_at"),
            )
        }
    }

    fun act(id: String, action: ReminderAction) {
        val target = endpoint("v1", "reminders", id, action.endpoint)
        action.minutes?.let { target.addQueryParameter("minutes", it.toString()) }
        request(target.build(), ByteArray(0).toRequestBody())
    }

    private fun endpoint(vararg path: String): HttpUrl.Builder = url.newBuilder().apply {
        if (url.pathSegments.last() == "") removePathSegment(url.pathSegments.lastIndex)
        path.forEach { addPathSegment(it) }
    }

    private fun request(target: HttpUrl, body: RequestBody? = null, client: OkHttpClient = http): String {
        val request = Request.Builder().url(target).header("Accept", "application/json").apply {
            if (token.isNotEmpty()) header("Authorization", "Bearer $token")
            if (body != null) post(body)
        }.build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw BridgeHttpException(response.code)
            return response.body?.string().orEmpty()
        }
    }

    private companion object {
        val JSON = "application/json".toMediaType()
        val http = OkHttpClient.Builder()
            .callTimeout(6, TimeUnit.SECONDS)
            .followRedirects(false)
            .build()
        val syncHttp = http.newBuilder()
            .callTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .build()
    }
}
