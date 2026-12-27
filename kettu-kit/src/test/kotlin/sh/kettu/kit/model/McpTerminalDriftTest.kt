package sh.kettu.kit.model

import kotlinx.serialization.builtins.ListSerializer
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class McpTerminalDriftTest {
    private fun drifts(json: String) =
        ModelJson.decodeFromString(ListSerializer(McpTerminalDrift.serializer()), json)

    @Test
    fun `what was changed by hand stays unless the user picks Kettu's`() {
        val drifts = drifts(
            """[{"name":"github","kind":"changed","command":"npx -y @modelcontextprotocol/server-github","keys":true},
                {"name":"sentry","kind":"removed"}]""",
        )
        assertEquals(mapOf("github" to "file", "sentry" to "file"), drifts.firstChoices())
        assertTrue(drifts.areDecided(drifts.firstChoices()))
    }

    @Test
    fun `nothing is picked for an entry that can't be read, and nothing can be applied until it is`() {
        val drifts = drifts(
            """[{"name":"github","kind":"changed","command":"npx -y @modelcontextprotocol/server-github"},
                {"name":"linear","kind":"changed","command":""},
                {"name":"postgres","kind":"moved","command":"uvx postgres-mcp"}]""",
        )
        assertEquals(mapOf("github" to "file"), drifts.firstChoices())
        assertFalse(drifts.areDecided(drifts.firstChoices()))
        assertTrue(drifts.areDecided(drifts.firstChoices() + mapOf("linear" to "file", "postgres" to "kettu")))
    }

    @Test
    fun `nothing can be applied when nothing was read`() {
        assertFalse(emptyList<McpTerminalDrift>().areDecided(emptyMap()))
    }
}
