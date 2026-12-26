package com.xv1r.healthbridge

import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.HeartRateVariabilityRmssdRecord
import androidx.health.connect.client.records.RestingHeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.units.Energy
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class HealthRecordsTest {
    private val start = Instant.parse("2026-06-01T02:01:00.123456789Z")
    private val end = start.plusSeconds(3600)
    private val metadata = Metadata.manualEntryWithId("health-connect-id")

    @Test
    fun intervalTypesHaveReceiverNamesAndUnits() {
        val stage = SleepSessionRecord.Stage(start, end, SleepSessionRecord.STAGE_TYPE_LIGHT)
        val exerciseType = ExerciseSessionRecord.EXERCISE_TYPE_WALKING
        val cases = listOf(
            Triple(SleepSessionRecord(start, null, end, null, metadata, stages = listOf(stage)), "sleep", "duration_minutes" to 60.0),
            Triple(StepsRecord(start, null, end, null, 123, metadata), "steps", "count" to 123.0),
            Triple(ActiveCaloriesBurnedRecord(start, null, end, null, Energy.kilocalories(9.5), metadata), "active_calories", "kilocalories" to 9.5),
            Triple(ExerciseSessionRecord(start, null, end, null, metadata, exerciseType), "exercise_session", "duration_minutes" to 60.0),
        )
        for ((record, type, metric) in cases) {
            val row = HealthRecords.serialize(record)
            assertEquals(
                setOf("record_id", "record_type", "start_time", "end_time", "source_app", "payload"),
                row.keys().asSequence().toSet(),
            )
            assertEquals("health-connect-id", row.getString("record_id"))
            assertEquals(metadata.dataOrigin.packageName, row.getString("source_app"))
            assertEquals(type, row.getString("record_type"))
            assertEquals(start.toString(), row.getString("start_time"))
            assertEquals(end.toString(), row.getString("end_time"))
            assertEquals(metric.second, row.getJSONObject("payload").getDouble(metric.first), 0.0001)
        }
        val sleepPayload = HealthRecords.serialize(cases[0].first).getJSONObject("payload")
        assertEquals(stage.stage, sleepPayload.getJSONArray("stages").getJSONObject(0).getInt("stage"))
        val exercisePayload = HealthRecords.serialize(cases[3].first).getJSONObject("payload")
        assertEquals(exerciseType, exercisePayload.getInt("exercise_type"))
    }

    @Test
    fun heartRateUsesBpmSamplesAndInstantaneousTypesUseNullEnd() {
        val series = HeartRateRecord(start, null, end, null, listOf(HeartRateRecord.Sample(start, 70)), metadata)
        val row = HealthRecords.serialize(series)
        assertEquals("heart_rate", row.getString("record_type"))
        val sample = row.getJSONObject("payload").getJSONArray("samples").getJSONObject(0)
        assertEquals(70, sample.getInt("bpm"))
        assertEquals(start.toString(), sample.getString("time"))
        val resting = HealthRecords.serialize(RestingHeartRateRecord(start, null, 54, metadata))
        assertEquals("resting_heart_rate", resting.getString("record_type"))
        assertEquals(54, resting.getJSONObject("payload").getInt("bpm"))
        assertTrue(resting.isNull("end_time"))
        val hrv = HealthRecords.serialize(HeartRateVariabilityRmssdRecord(start, null, 44.2, metadata))
        assertEquals("heart_rate_variability", hrv.getString("record_type"))
        assertEquals(44.2, hrv.getJSONObject("payload").getDouble("rmssd_millis"), 0.0001)
        assertTrue(hrv.isNull("end_time"))
    }
}
