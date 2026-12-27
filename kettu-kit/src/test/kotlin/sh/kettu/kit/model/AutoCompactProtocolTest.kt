package sh.kettu.kit.model

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

class AutoCompactProtocolTest {

    @Test
    fun `IdleSessions decodes legacy payloads without compact fields and modern payloads with compact fields`() {
        val legacy = ModelJson.decodeFromJsonElement<HostSettings>(
            KettuJson.parseToJsonElement(
                """
                {
                  "idleSessions": {
                    "release": "auto",
                    "outOfView": 15,
                    "inView": 30,
                    "limit": 3
                  }
                }
                """.trimIndent(),
            ),
        )
        val legacyIdle = legacy.idleSessions
        assertNotNull(legacyIdle)
        assertEquals("auto", legacyIdle!!.release)
        assertEquals(15, legacyIdle.outOfView)
        assertEquals(30, legacyIdle.inView)
        assertEquals(3, legacyIdle.limit)
        assertNull(legacyIdle.compact)
        assertNull(legacyIdle.compactMinPercent)
        assertNull(legacyIdle.compactLeadMinutes)
        assertNull(legacyIdle.compactShortCache)

        val modern = ModelJson.decodeFromJsonElement<HostSettings>(
            KettuJson.parseToJsonElement(
                """
                {
                  "idleSessions": {
                    "release": "custom",
                    "outOfView": 5,
                    "inView": 15,
                    "limit": null,
                    "compact": true,
                    "compactMinPercent": 60,
                    "compactLeadMinutes": 10,
                    "compactShortCache": true
                  }
                }
                """.trimIndent(),
            ),
        )
        val modernIdle = modern.idleSessions
        assertNotNull(modernIdle)
        assertEquals(true, modernIdle!!.compact)
        assertEquals(60, modernIdle.compactMinPercent)
        assertEquals(10, modernIdle.compactLeadMinutes)
        assertEquals(true, modernIdle.compactShortCache)

        assertEquals(listOf(30, 40, 50, 60, 70, 80, 90), HostSettings.IdleSessions.compactMinPercents)
        assertEquals(listOf(2, 5, 10, 15), HostSettings.IdleSessions.compactLeadMinutesOptions)
    }

    @Test
    fun `HostSettingsPatch encodes idleSessions compact fields selectively and builds partial patches`() {
        val legacyIdle = HostSettings.IdleSessions(
            release = "auto",
            outOfView = 15,
            inView = 30,
            limit = null,
        )
        val legacyPatchObj = HostSettingsPatch().idleSessions(legacyIdle).json["idleSessions"] as JsonObject
        assertEquals(JsonPrimitive("auto"), legacyPatchObj["release"])
        assertEquals(JsonNull, legacyPatchObj["limit"])
        assertFalse("compact" in legacyPatchObj)
        assertFalse("compactMinPercent" in legacyPatchObj)
        assertFalse("compactLeadMinutes" in legacyPatchObj)
        assertFalse("compactShortCache" in legacyPatchObj)

        val modernIdle = legacyIdle.copy(
            compact = true,
            compactMinPercent = 70,
            compactLeadMinutes = 5,
            compactShortCache = false,
        )
        val modernPatchObj = HostSettingsPatch().idleSessions(modernIdle).json["idleSessions"] as JsonObject
        assertEquals(JsonPrimitive(true), modernPatchObj["compact"])
        assertEquals(JsonPrimitive(70), modernPatchObj["compactMinPercent"])
        assertEquals(JsonPrimitive(5), modernPatchObj["compactLeadMinutes"])
        assertEquals(JsonPrimitive(false), modernPatchObj["compactShortCache"])

        val compactOnly = HostSettingsPatch().idleCompact(true)
        val compactObj = compactOnly.json["idleSessions"] as JsonObject
        assertEquals(setOf("compact"), compactObj.keys)
        assertEquals(JsonPrimitive(true), compactObj["compact"])

        val chained = HostSettingsPatch()
            .idleCompact(true)
            .idleCompactMinPercent(80)
            .idleCompactLeadMinutes(15)
            .idleCompactShortCache(false)
        val chainedObj = chained.json["idleSessions"] as JsonObject
        assertEquals(JsonPrimitive(true), chainedObj["compact"])
        assertEquals(JsonPrimitive(80), chainedObj["compactMinPercent"])
        assertEquals(JsonPrimitive(15), chainedObj["compactLeadMinutes"])
        assertEquals(JsonPrimitive(false), chainedObj["compactShortCache"])
        assertTrue(RemoteAccessPolicy.isRemoteSettingsPatchAllowedForAndroid(chained))
    }

    @Test
    fun `HostSettings Harness autoCompactThreshold decodes false, integer, null, and tolerates unknown inputs`() {
        val settings = ModelJson.decodeFromJsonElement<HostSettings>(
            KettuJson.parseToJsonElement(
                """
                {
                  "agents": {
                    "antigravity": { "autoCompactThreshold": false },
                    "agy-pct": { "autoCompactThreshold": 80 },
                    "agy-min": { "autoCompactThreshold": 10 },
                    "agy-max": { "autoCompactThreshold": 100 },
                    "agy-whole-double": { "autoCompactThreshold": 85.0 },
                    "agy-null": { "autoCompactThreshold": null },
                    "agy-absent": { "enabled": true },
                    "agy-true": { "autoCompactThreshold": true },
                    "agy-too-low": { "autoCompactThreshold": 9 },
                    "agy-too-high": { "autoCompactThreshold": 101 },
                    "agy-fraction": { "autoCompactThreshold": 80.5 },
                    "agy-string": { "autoCompactThreshold": "80" },
                    "agy-object": { "autoCompactThreshold": { "percent": 80 } }
                  }
                }
                """.trimIndent(),
            ),
        )

        assertEquals(
            HostSettings.Harness.AutoCompactThreshold.Off,
            settings.agents["antigravity"]?.autoCompactThreshold,
        )
        assertEquals(
            HostSettings.Harness.AutoCompactThreshold.Percent(80),
            settings.agents["agy-pct"]?.autoCompactThreshold,
        )
        assertEquals(
            HostSettings.Harness.AutoCompactThreshold.Percent(10),
            settings.agents["agy-min"]?.autoCompactThreshold,
        )
        assertEquals(
            HostSettings.Harness.AutoCompactThreshold.Percent(100),
            settings.agents["agy-max"]?.autoCompactThreshold,
        )
        assertEquals(
            HostSettings.Harness.AutoCompactThreshold.Percent(85),
            settings.agents["agy-whole-double"]?.autoCompactThreshold,
        )
        assertNull(settings.agents["agy-null"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-absent"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-true"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-too-low"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-too-high"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-fraction"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-string"]?.autoCompactThreshold)
        assertNull(settings.agents["agy-object"]?.autoCompactThreshold)
    }

    @Test
    fun `HostSettingsPatch autoCompactThreshold encodes false, integer, and JsonNull and merges agent keys`() {
        val offPatch = HostSettingsPatch().autoCompactThreshold(
            "antigravity",
            HostSettings.Harness.AutoCompactThreshold.Off,
        )
        val offAgent = (offPatch.json["agents"] as JsonObject)["antigravity"] as JsonObject
        assertEquals(JsonPrimitive(false), offAgent["autoCompactThreshold"])

        val pctPatch = HostSettingsPatch().autoCompactThreshold(
            "antigravity",
            HostSettings.Harness.AutoCompactThreshold.Percent(80),
        )
        val pctAgent = (pctPatch.json["agents"] as JsonObject)["antigravity"] as JsonObject
        assertEquals(JsonPrimitive(80), pctAgent["autoCompactThreshold"])

        val resetPatch = HostSettingsPatch().autoCompactThreshold("antigravity", null)
        val resetAgent = (resetPatch.json["agents"] as JsonObject)["antigravity"] as JsonObject
        assertEquals(JsonNull, resetAgent["autoCompactThreshold"])

        val merged = HostSettingsPatch()
            .autoUpdate("antigravity", true)
            .autoCompactThreshold("antigravity", HostSettings.Harness.AutoCompactThreshold.Percent(75))
        val mergedAgent = (merged.json["agents"] as JsonObject)["antigravity"] as JsonObject
        assertEquals(JsonPrimitive(true), mergedAgent["autoUpdate"])
        assertEquals(JsonPrimitive(75), mergedAgent["autoCompactThreshold"])
        assertTrue(RemoteAccessPolicy.isRemoteSettingsPatchAllowedForAndroid(merged))
    }

    @Test
    fun `AutoCompactThreshold host version gate honors dev builds, 0_1_109+, and existing field presence`() {
        assertTrue(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.0.0"))
        assertTrue(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.0.0-dev"))
        assertTrue(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.1.109"))
        assertTrue(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("v0.1.109"))
        assertTrue(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.1.110"))
        assertTrue(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.2.0"))
        assertFalse(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.1.108"))
        assertFalse(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost("0.1.99"))
        assertFalse(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost(null))
        assertFalse(HostSettings.Harness.AutoCompactThreshold.isSupportedByHost(""))

        // Presence of the field on the host settings always enables editing.
        assertTrue(
            HostSettings.Harness.AutoCompactThreshold.isSupportedByHost(
                hostVersion = "0.1.108",
                currentValue = HostSettings.Harness.AutoCompactThreshold.Off,
            ),
        )
        assertTrue(
            HostSettings.Harness.AutoCompactThreshold.isSupportedByHost(
                hostVersion = null,
                currentValue = HostSettings.Harness.AutoCompactThreshold.Percent(80),
            ),
        )
    }

    @Test
    fun `CompactionEntry decodes trigger values and omitted trigger or summary`() {
        val cases = listOf(
            """{"id":"c1","kind":"compaction","status":"in_progress","trigger":"idle"}""" to
                CompactionEntry(id = "c1", status = "in_progress", summary = "", trigger = "idle"),
            """{"id":"c2","kind":"compaction","status":"completed","summary":"Trimmed","trigger":"threshold"}""" to
                CompactionEntry(id = "c2", status = "completed", summary = "Trimmed", trigger = "threshold"),
            """{"id":"c3","kind":"compaction","status":"completed","summary":"Done","trigger":"user"}""" to
                CompactionEntry(id = "c3", status = "completed", summary = "Done", trigger = "user"),
            """{"id":"c4","kind":"compaction","status":"failed","summary":""}""" to
                CompactionEntry(id = "c4", status = "failed", summary = "", trigger = null),
            """{"id":"c5","kind":"compaction","status":"cancelled","summary":"","trigger":null}""" to
                CompactionEntry(id = "c5", status = "cancelled", summary = "", trigger = null),
        )

        for ((raw, expected) in cases) {
            val decoded = ThreadEntry.fromJson(KettuJson.parseToJsonElement(raw) as JsonObject)
            assertTrue(decoded is ThreadEntry.Compaction, "Expected Compaction for $raw")
            assertEquals(expected, (decoded as ThreadEntry.Compaction).entry)
        }
    }
}
