package com.xv1r.healthbridge

import java.util.concurrent.TimeUnit
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class BridgeClientTest {
    @get:Rule val server = MockWebServer()

    @Test
    fun syncPostsEnvelopeAndParsesCounts() {
        server.enqueue(MockResponse().setBody("""{"upserted":1,"deleted":1}"""))
        val row = JSONObject().put("record_id", "a").put("record_type", "steps")
        val result = BridgeClient(server.url("/bridge/"), "token").sync("pixel", listOf(row), listOf("z"))
        assertEquals(SyncResult(1, 1), result)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/bridge/v1/health/sync", request.path)
        assertEquals("Bearer token", request.getHeader("Authorization"))
        assertTrue(request.getHeader("Content-Type")!!.startsWith("application/json"))
        val body = JSONObject(request.body.readUtf8())
        assertEquals("pixel", body.getString("device_id"))
        assertEquals("a", body.getJSONArray("upserts").getJSONObject(0).getString("record_id"))
        assertEquals("z", body.getJSONArray("deletions").getString(0))
    }

    @Test
    fun syncAllowsResponsesBeyondTheReminderCallTimeout() {
        server.enqueue(MockResponse().setBody("""{"upserted":0,"deleted":0}""")
            .setBodyDelay(7, TimeUnit.SECONDS))
        assertEquals(SyncResult(0, 0), BridgeClient(server.url("/")).sync("pixel", emptyList(), emptyList()))
    }

    @Test
    fun emptyAndMalformedSyncResponses() {
        val client = BridgeClient(server.url("/"))
        server.enqueue(MockResponse().setBody("""{"upserted":0,"deleted":0}"""))
        assertEquals(SyncResult(0, 0), client.sync("pixel", emptyList(), emptyList()))
        val request = server.takeRequest()
        assertNull(request.getHeader("Authorization"))
        val body = JSONObject(request.body.readUtf8())
        assertEquals(0, body.getJSONArray("upserts").length())
        assertEquals(0, body.getJSONArray("deletions").length())
        server.enqueue(MockResponse().setBody("{}"))
        assertThrows(JSONException::class.java) { client.sync("pixel", emptyList(), emptyList()) }
    }

    @Test
    fun reconcileSendsCompleteSnapshotIdsWithoutRepeatingUpserts() {
        server.enqueue(MockResponse().setBody("""{"upserted":0,"deleted":2}"""))
        val since = "2026-06-01T00:00:00Z"
        val ids = linkedSetOf("page-one", "page-two")
        val client = BridgeClient(server.url("/"))
        assertEquals(SyncResult(0, 2), client.reconcile("pixel", since, ids))
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/v1/health/sync", request.path)
        val body = JSONObject(request.body.readUtf8())
        assertEquals(since, body.getString("reconcile_since"))
        assertEquals("page-one", body.getJSONArray("reconcile_ids").getString(0))
        assertEquals("page-two", body.getJSONArray("reconcile_ids").getString(1))
        assertEquals(0, body.getJSONArray("upserts").length())
        assertEquals(0, body.getJSONArray("deletions").length())
    }

    @Test
    fun parsesPendingRemindersIncludingEmptyAndNullBody() {
        val client = BridgeClient(server.url("/"))
        server.enqueue(MockResponse().setBody("[]"))
        assertTrue(client.pendingReminders().isEmpty())
        val emptyRequest = server.takeRequest()
        assertEquals("GET", emptyRequest.method)
        assertEquals("/v1/reminders?status=pending", emptyRequest.path)
        server.enqueue(MockResponse().setBody(
            """[{"id":"abc","title":"Walk","body":"Around the block","persistent":true,"updated_at":"first"},
                {"id":"xyz","title":"Water","body":null,"persistent":false,"updated_at":"second"}]""",
        ))
        assertEquals(
            listOf(Reminder("abc", "Walk", "Around the block", true, "first"), Reminder("xyz", "Water", null, false, "second")),
            client.pendingReminders(),
        )
    }

    @Test
    fun doneAndBothSnoozeActionsPostToEncodedPaths() {
        val client = BridgeClient(server.url("/"), "token")
        val expected = listOf("done", "snooze?minutes=30", "snooze?minutes=120")
        ReminderAction.entries.zip(expected).forEach { (action, suffix) ->
            server.enqueue(MockResponse().setBody("{}"))
            client.act("with/slash", action)
            val request = server.takeRequest()
            assertEquals("POST", request.method)
            assertEquals("/v1/reminders/with%2Fslash/$suffix", request.path)
            assertEquals("Bearer token", request.getHeader("Authorization"))
            assertEquals(0L, request.bodySize)
        }
    }

    @Test
    fun exposesHttpFailureForReminderPollingAndActions() {
        val client = BridgeClient(server.url("/"))
        server.enqueue(MockResponse().setResponseCode(503))
        assertTrue(assertThrows(BridgeHttpException::class.java) { client.pendingReminders() }.retryable)
        server.enqueue(MockResponse().setResponseCode(401))
        val failure = assertThrows(BridgeHttpException::class.java) { client.act("unknown", ReminderAction.DONE) }
        assertEquals(401, failure.status)
        assertFalse(failure.retryable)
    }
}
