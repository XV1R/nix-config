package com.xv1r.healthbridge

import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.changes.DeletionChange
import androidx.health.connect.client.changes.UpsertionChange
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.request.ChangesTokenRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.io.IOException
import java.time.Duration
import java.time.Instant
import kotlin.reflect.KClass
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONObject

internal class HealthConnectSyncer(
    private val health: HealthConnectClient,
    private val bridge: BridgeClient,
    private val settings: BridgeSettings,
    private val destination: String,
) {
    suspend fun sync(): SyncResult {
        val deviceId = settings.deviceId()
        var token = settings.changesToken(destination)
        var total = SyncResult(0, 0)
        var usedBackfill = false
        var uploaded = false
        while (true) {
            currentCoroutineContext().ensureActive()
            if (token == null) {
                if (usedBackfill) throw IOException("Health Connect change token expired during backfill")
                usedBackfill = true
                // Capture changes during the snapshot as well as changes after it.
                token = health.getChangesToken(ChangesTokenRequest(HealthRecords.types))
                total += backfill(deviceId)
                uploaded = true
                settings.checkpoint(destination, token)
            }
            val page = health.getChanges(token)
            if (page.changesTokenExpired) {
                token = null
                continue
            }
            val delta = linkedMapOf<String, JSONObject?>()
            for (change in page.changes) {
                when (change) {
                    is UpsertionChange -> delta[change.record.metadata.id] = HealthRecords.serialize(change.record)
                    is DeletionChange -> delta[change.recordId] = null
                }
            }
            total += push(deviceId, delta)
            uploaded = uploaded || delta.isNotEmpty()
            if (!page.hasMore && !uploaded) {
                settings.changesToken(destination)
                total += bridge.sync(deviceId, emptyList(), emptyList())
            }
            token = page.nextChangesToken
            settings.checkpoint(destination, token)
            if (!page.hasMore) return total
        }
    }

    private suspend fun backfill(deviceId: String): SyncResult {
        val end = Instant.now()
        val start = end.minus(Duration.ofDays(7))
        val window = TimeRangeFilter.between(start, end)
        val seenIds = mutableSetOf<String>()
        var total = SyncResult(0, 0)
        for (type in HealthRecords.types) {
            total += readType(deviceId, type, window, seenIds)
        }
        currentCoroutineContext().ensureActive()
        settings.changesToken(destination)
        return total + bridge.reconcile(deviceId, start.toString(), seenIds)
    }

    private suspend fun <T : Record> readType(
        deviceId: String,
        type: KClass<T>,
        window: TimeRangeFilter,
        seenIds: MutableSet<String>,
    ): SyncResult {
        var pageToken: String? = null
        var total = SyncResult(0, 0)
        do {
            val page = health.readRecords(ReadRecordsRequest(type, window, pageSize = 100, pageToken = pageToken))
            val records = page.records.associate { it.metadata.id to HealthRecords.serialize(it) }
            total += push(deviceId, records)
            seenIds.addAll(records.keys)
            pageToken = page.pageToken
        } while (pageToken != null)
        return total
    }

    private suspend fun push(deviceId: String, delta: Map<String, JSONObject?>): SyncResult {
        val upserts = mutableListOf<JSONObject>()
        val deletions = mutableListOf<String>()
        var total = SyncResult(0, 0)
        var bytes = 0
        suspend fun flush() {
            if (upserts.isEmpty() && deletions.isEmpty()) return
            currentCoroutineContext().ensureActive()
            settings.changesToken(destination)
            total += bridge.sync(deviceId, upserts, deletions)
            upserts.clear()
            deletions.clear()
            bytes = 0
        }
        for ((id, record) in delta) {
            val size = (record?.toString() ?: JSONObject.quote(id)).toByteArray().size + 1
            if (bytes + size > 3_500_000 || upserts.size + deletions.size >= 100) flush()
            if (size > 3_500_000) throw IOException("A Health Connect record exceeds the bridge upload limit")
            if (record == null) deletions.add(id) else upserts.add(record)
            bytes += size
        }
        flush()
        return total
    }
}
