package com.xv1r.healthbridge

import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.HeartRateVariabilityRmssdRecord
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.records.RestingHeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import java.time.Duration
import java.time.Instant
import kotlin.reflect.KClass
import org.json.JSONArray
import org.json.JSONObject

internal object HealthRecords {
    val types: Set<KClass<out Record>> = setOf(
        SleepSessionRecord::class, StepsRecord::class, RestingHeartRateRecord::class,
        HeartRateVariabilityRmssdRecord::class, HeartRateRecord::class,
        ActiveCaloriesBurnedRecord::class, ExerciseSessionRecord::class,
    )
    val permissions = types.mapTo(mutableSetOf(), HealthPermission::getReadPermission)

    fun serialize(record: Record): JSONObject {
        val payload = JSONObject()
        val (type, start, end) = when (record) {
            is SleepSessionRecord -> Triple("sleep", record.startTime, record.endTime).also {
                payload.put("duration_minutes", durationMinutes(record.startTime, record.endTime))
                payload.put("stages", JSONArray(record.stages.map { stage ->
                    JSONObject().put("start_time", stage.startTime.toString()).put("end_time", stage.endTime.toString())
                        .put("stage", stage.stage)
                }))
            }
            is StepsRecord -> Triple("steps", record.startTime, record.endTime).also { payload.put("count", record.count) }
            is RestingHeartRateRecord -> Triple("resting_heart_rate", record.time, null).also {
                payload.put("bpm", record.beatsPerMinute)
            }
            is HeartRateVariabilityRmssdRecord -> Triple("heart_rate_variability", record.time, null).also {
                payload.put("rmssd_millis", record.heartRateVariabilityMillis)
            }
            is HeartRateRecord -> Triple("heart_rate", record.startTime, record.endTime).also {
                payload.put("samples", JSONArray(record.samples.map { sample ->
                    JSONObject().put("time", sample.time.toString()).put("bpm", sample.beatsPerMinute)
                }))
            }
            is ActiveCaloriesBurnedRecord -> Triple("active_calories", record.startTime, record.endTime).also {
                payload.put("kilocalories", record.energy.inKilocalories)
            }
            is ExerciseSessionRecord -> Triple("exercise_session", record.startTime, record.endTime).also {
                payload.put("duration_minutes", durationMinutes(record.startTime, record.endTime))
                    .put("exercise_type", record.exerciseType)
            }
            else -> error("Unsupported Health Connect record")
        }
        return JSONObject()
            .put("record_id", record.metadata.id)
            .put("record_type", type)
            .put("start_time", start.toString())
            .put("end_time", end?.toString() ?: JSONObject.NULL)
            .put("source_app", record.metadata.dataOrigin.packageName)
            .put("payload", payload)
    }

    private fun durationMinutes(start: Instant, end: Instant) =
        Duration.between(start, end).toMillis() / 60_000.0
}
