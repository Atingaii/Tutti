package sh.kettu.kit.client

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderUpdatePatch

class ProviderEditsTest {
    /** A computer with one provider, which replaces what a patch names as a whole. */
    private class Computer {
        var provider: JsonObject? = parse(
            """{"id":"relay","name":"Relay","endpoints":{"chat":"https://a.example/v1","gemini":"https://g.example"},
            "models":[
              {"id":"m1","enabled":true,"contextWindow":1000,"contextFilled":true,"edits":{"xhigh":true},"price":{"input":1}},
              {"id":"m2","enabled":false,"reported":true}
            ]}""",
        )
        var unreadable = false

        /** Holds writes back until it is completed. */
        var gate: CompletableDeferred<Unit>? = null

        val channel = FixtureChannel()
            .handle("providers.get") {
                if (unreadable) throw HostRpcException("timeout", "No answer")
                provider ?: JsonNull
            }
            .handle("providers.update") { params ->
                gate?.await()
                val patch = params.getValue("patch").jsonObject
                JsonObject(provider!! + (patch - "addedModelIds")).also { provider = it }
            }
            .handle("providers.remove") {
                provider = null
                JsonNull
            }

        val saves = ProviderSaves(HostClient(channel))
        val writes get() = channel.recorded.filter { it.method != "providers.get" }
        val models get() = provider!!.getValue("models").jsonArray.map { it.jsonObject }
        val ids get() = models.map { it.str("id") }

        fun model(id: String) = models.first { it.str("id") == id }

        fun addThere(id: String) {
            provider = JsonObject(
                provider!! + ("models" to parse("""{"m":[${(models + parse("""{"id":"$id","enabled":true}""")).joinToString()}]}""").getValue("m")),
            )
        }
    }

    @Test
    fun `keeps a model added on the computer`() = runTest {
        val edits = mapOf(
            "switch" to modelEnabledEdit("m2", true),
            "context" to modelContextEdit("m2", 64_000),
            "add" to addModelEdit(ProviderModel(id = "m3", enabled = true)),
            "remove" to removeModelEdit("m2"),
        )
        for ((name, edit) in edits) {
            val computer = Computer()
            computer.saves.read("relay")
            computer.addThere("new")
            val outcome = computer.saves.save("relay", edit)
            assertNull(outcome.problem, name)
            assertTrue("new" in computer.ids, name)
            assertEquals(computer.ids, outcome.provider?.models?.map { it.id }, name)
        }
    }

    @Test
    fun `changes only the field the user changed`() = runTest {
        val computer = Computer()
        val before = computer.model("m1")
        computer.saves.save("relay", modelEnabledEdit("m2", true))
        assertEquals(before, computer.model("m1"))
        assertEquals(JsonPrimitive(true), computer.model("m2")["reported"])

        computer.saves.save("relay", modelEnabledEdit("m1", false))
        val changed = mapOf("enabled" to JsonPrimitive(false), "userModified" to JsonPrimitive(true))
        assertEquals(JsonObject(before + changed), computer.model("m1"))
    }

    @Test
    fun `a context length the user set is no longer marked as filled in`() = runTest {
        val computer = Computer()
        computer.saves.save("relay", modelContextEdit("m1", 64_000))
        assertEquals(JsonPrimitive(64_000), computer.model("m1")["contextWindow"])
        assertFalse("contextFilled" in computer.model("m1"))
        assertTrue("edits" in computer.model("m1"))
    }

    @Test
    fun `writes nothing when the provider cannot be read`() = runTest {
        val computer = Computer()
        computer.unreadable = true
        val outcomes = listOf(
            computer.saves.save("relay", modelEnabledEdit("m1", false)),
            computer.saves.save("relay", providerSettingEdit(ProviderUpdatePatch(name = "Other"))),
            computer.saves.saveKey("relay", "key"),
            computer.saves.remove("relay"),
        )
        outcomes.forEach {
            assertEquals(ProviderSaveProblem.UNREAD, it.problem)
            assertEquals("No answer", it.error?.message)
        }
        assertTrue(computer.writes.isEmpty())
    }

    @Test
    fun `does not save over a list it cannot read in full`() = runTest {
        val computer = Computer()
        computer.provider = parse("""{"id":"relay","name":"Relay","models":[{"id":"m1","enabled":true},{"enabled":true}]}""")
        assertEquals(ProviderSaveProblem.UNREAD, computer.saves.save("relay", modelEnabledEdit("m1", false)).problem)
        assertTrue(computer.writes.isEmpty())
    }

    @Test
    fun `saves asked for together are all kept`() = runTest {
        val computer = Computer()
        val gate = CompletableDeferred<Unit>().also { computer.gate = it }
        val saves = listOf(
            async { computer.saves.save("relay", modelEnabledEdit("m1", false)) },
            async { computer.saves.save("relay", modelEnabledEdit("m2", true)) },
        )
        runCurrent()
        assertEquals(1, computer.writes.size)
        gate.complete(Unit)
        saves.awaitAll()
        assertEquals(listOf("false", "true"), computer.models.map { it["enabled"].toString() })
    }

    @Test
    fun `a save under way is finished when its page goes`() = runTest {
        val computer = Computer()
        val gate = CompletableDeferred<Unit>().also { computer.gate = it }
        val page = launch { computer.saves.save("relay", modelEnabledEdit("m1", false)) }
        runCurrent()
        page.cancel()
        gate.complete(Unit)
        page.join()
        assertEquals("false", computer.model("m1")["enabled"].toString())
    }

    @Test
    fun `says when the model or the provider is not what the page shows`() = runTest {
        val computer = Computer()
        val gone = computer.saves.save("relay", modelContextEdit("old", 1))
        assertEquals(ProviderSaveProblem.MODEL_GONE, gone.problem)
        assertEquals(listOf("m1", "m2"), gone.provider?.models?.map { it.id })
        val exists = computer.saves.save("relay", addModelEdit(ProviderModel(id = "m1", enabled = true)))
        assertEquals(ProviderSaveProblem.MODEL_EXISTS, exists.problem)
        assertNull(computer.saves.save("relay", removeModelEdit("old")).problem)
        assertTrue(computer.writes.isEmpty())

        assertEquals(ProviderSaveProblem.PROVIDER_GONE, computer.saves.remove("relay").problem)
        val after = computer.saves.save("relay", modelEnabledEdit("m1", true))
        assertEquals(ProviderSaveProblem.PROVIDER_GONE, after.problem)
        assertEquals(listOf("providers.remove"), computer.writes.map { it.method })
    }

    @Test
    fun `an address changes alone`() = runTest {
        val computer = Computer()
        val shown = ProviderEndpoints(chat = "https://a.example/v1", gemini = "https://g.example")
        val typed = ProviderEndpoints(chat = "https://a.example/v1", anthropic = " https://b.example ")
        // Changed on the computer after the page was read.
        val there = parse("""{"chat":"https://new.example/v1","gemini":"https://g.example"}""")
        computer.provider = JsonObject(computer.provider!! + ("endpoints" to there))
        computer.saves.save("relay", addressEdit(typed, shown))
        assertEquals(
            JsonObject(there + ("anthropic" to JsonPrimitive("https://b.example"))),
            computer.provider!!["endpoints"],
        )
    }

    @Test
    fun `a typed address stays when the computer changes`() {
        assertEquals("https://new", rebasedAddress("https://old", "https://old", "https://new"))
        assertEquals("", rebasedAddress("https://old", "https://old", null))
        assertEquals("https://typ", rebasedAddress("https://typ", "https://old", "https://new"))
    }

    private companion object {
        fun parse(json: String): JsonObject = KettuJson.parseToJsonElement(json).jsonObject
    }
}
