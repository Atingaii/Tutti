package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

class SessionDraftsTest {

    private fun samplePluginMention(
        item: String = "ENG-42",
        word: String = "ENG-42",
        name: String = "Fix cold-start draft restore",
    ): PluginMentionRef = PluginMentionRef(
        pluginId = "linear",
        source = "issues",
        item = item,
        word = word,
        name = name,
    )

    @Test
    fun `DraftStore round-trips plugin mentions and custom switchProvider across restarts`(
        @TempDir tempDir: File,
    ) {
        val pluginMention = samplePluginMention()
        val pageRef = DraftPageRef(tabId = "tab-1", name = "Release notes")
        val provider = SessionProviderView(
            providerId = "prov-openrouter",
            model = "anthropic/claude-sonnet-4-6",
            protocol = ProviderProtocol.ANTHROPIC,
        )
        val draft = SessionDraft(
            text = "@ENG-42 check this",
            files = listOf("app/Main.kt"),
            pluginMentions = listOf(pluginMention),
            pages = listOf(pageRef),
            switchAgentId = "claude-code",
            switchOptions = mapOf("effort" to ConfigValue.Text("high")),
            switchProvider = provider,
            switchProviderOfficial = false,
            summarize = false,
        )

        val store = DraftStore(folder = tempDir, delayMillis = 0L)
        store.save("host-1", "sess-1", draft)
        store.flushNow()

        // Fresh DraftStore reads directly from disk to simulate cold start.
        val reloaded = DraftStore(folder = tempDir, delayMillis = 0L).read("host-1", "sess-1")
        assertNotNull(reloaded)
        assertEquals(draft, reloaded)
        assertEquals(listOf(pluginMention), reloaded!!.pluginMentions)
        assertEquals(SessionProviderArg.Provider(provider), reloaded.resolveSwitchProviderArg())
        assertEquals(listOf(pageRef), reloaded.pages)
        assertEquals("claude-code", reloaded.switchAgentId)
        assertEquals(mapOf("effort" to ConfigValue.Text("high")), reloaded.switchOptions)
        assertFalse(reloaded.summarize)
    }

    @Test
    fun `DraftStore round-trips explicit official switchProvider across restarts`(
        @TempDir tempDir: File,
    ) {
        val draft = SessionDraft(
            text = "back to official",
            switchAgentId = "claude-code",
            switchOptions = mapOf("model" to ConfigValue.Text("claude-opus-4-6")),
            switchProvider = null,
            switchProviderOfficial = true,
            summarize = true,
        )

        val store = DraftStore(folder = tempDir, delayMillis = 0L)
        store.save("host-1", "sess-official", draft)
        store.flushNow()

        val reloaded = DraftStore(folder = tempDir, delayMillis = 0L).read("host-1", "sess-official")
        assertNotNull(reloaded)
        assertNull(reloaded!!.switchProvider)
        assertTrue(reloaded.switchProviderOfficial)
        assertEquals(SessionProviderArg.Official, reloaded.resolveSwitchProviderArg())
    }

    @Test
    fun `SessionDraft isEmpty treats plugin-mention-only drafts as non-empty and ignores orphan switch provider`(
        @TempDir tempDir: File,
    ) {
        val mention = samplePluginMention()
        val mentionOnly = SessionDraft(pluginMentions = listOf(mention))
        assertFalse(mentionOnly.isEmpty)

        val store = DraftStore(folder = tempDir, delayMillis = 0L)
        store.save("host-1", "sess-mention-only", mentionOnly)
        store.flushNow()

        val reloaded = DraftStore(folder = tempDir, delayMillis = 0L).read("host-1", "sess-mention-only")
        assertNotNull(reloaded)
        assertEquals(listOf(mention), reloaded!!.pluginMentions)

        val switchOnly = SessionDraft(
            switchAgentId = "claude-code",
            switchProvider = SessionProviderView("prov-1", "m-1"),
        )
        assertFalse(switchOnly.isEmpty)

        val orphanProvider = SessionDraft(
            switchAgentId = null,
            switchProvider = SessionProviderView("prov-1", "m-1"),
            switchProviderOfficial = true,
        )
        assertTrue(orphanProvider.isEmpty)

        val blankSwitchAgent = SessionDraft(
            switchAgentId = "   ",
            switchProvider = SessionProviderView("prov-1", "m-1"),
        )
        assertTrue(blankSwitchAgent.isEmpty)
    }

    @Test
    fun `SessionDraft resolveSwitchProviderArg handles provider, official, null, and conflict precedence`() {
        val provider = SessionProviderView("prov-1", "model-1", ProviderProtocol.CHAT)
        assertEquals(
            SessionProviderArg.Provider(provider),
            SessionDraft(switchProvider = provider, switchProviderOfficial = false).resolveSwitchProviderArg(),
        )
        assertEquals(
            SessionProviderArg.Provider(provider),
            SessionDraft(switchProvider = provider, switchProviderOfficial = true).resolveSwitchProviderArg(),
        )
        assertEquals(
            SessionProviderArg.Official,
            SessionDraft(switchProvider = null, switchProviderOfficial = true).resolveSwitchProviderArg(),
        )
        assertNull(
            SessionDraft(switchProvider = null, switchProviderOfficial = false).resolveSwitchProviderArg(),
        )
    }

    @Test
    fun `UnsentMessage resolveSwitchProviderArg and DraftStore round-trip preserve provider, official, and default`(
        @TempDir tempDir: File,
    ) {
        val provider = SessionProviderView("prov-openrouter", "anthropic/claude-sonnet-4-6", ProviderProtocol.ANTHROPIC)
        val customMsg = UnsentMessage(
            id = "u-custom",
            text = "custom switch",
            content = listOf(UserContent.Text("custom switch")),
            createdAt = 1_000L,
            switchAgentId = "claude-code",
            switchOptions = mapOf("effort" to ConfigValue.Text("high")),
            switchProvider = provider,
            switchProviderOfficial = false,
            summarize = false,
            failure = "Temporary failure",
        )
        val officialMsg = UnsentMessage(
            id = "u-official",
            text = "official switch",
            content = listOf(UserContent.Text("official switch")),
            createdAt = 2_000L,
            switchAgentId = "claude-code",
            switchOptions = mapOf("model" to ConfigValue.Text("claude-opus-4-6")),
            switchProvider = null,
            switchProviderOfficial = true,
            summarize = true,
            failure = "Temporary failure",
        )
        val defaultMsg = UnsentMessage(
            id = "u-default",
            text = "default switch",
            content = listOf(UserContent.Text("default switch")),
            createdAt = 3_000L,
            switchAgentId = "claude-code",
            switchProvider = null,
            switchProviderOfficial = false,
            summarize = true,
            failure = "Temporary failure",
        )
        val conflictMsg = customMsg.copy(id = "u-conflict", switchProviderOfficial = true)

        assertEquals(SessionProviderArg.Provider(provider), customMsg.resolveSwitchProviderArg())
        assertEquals(SessionProviderArg.Provider(provider), conflictMsg.resolveSwitchProviderArg())
        assertEquals(SessionProviderArg.Official, officialMsg.resolveSwitchProviderArg())
        assertNull(defaultMsg.resolveSwitchProviderArg())

        val store = DraftStore(folder = tempDir, delayMillis = 0L)
        store.save("host-1", "sess-unsent-prov", SessionDraft(unsent = listOf(customMsg, officialMsg, defaultMsg)))
        store.flushNow()

        val reloaded = DraftStore(folder = tempDir, delayMillis = 0L).read("host-1", "sess-unsent-prov")
        assertNotNull(reloaded)
        assertEquals(3, reloaded!!.unsent.size)
        assertEquals(SessionProviderArg.Provider(provider), reloaded.unsent[0].resolveSwitchProviderArg())
        assertEquals(SessionProviderArg.Official, reloaded.unsent[1].resolveSwitchProviderArg())
        assertNull(reloaded.unsent[2].resolveSwitchProviderArg())
    }

    @Test
    fun `DraftStore decodes legacy v1 draft JSON without pluginMentions or switchProvider fields`(
        @TempDir tempDir: File,
    ) {
        val hostDir = File(tempDir, DeviceCache.hashId("host-1")).apply { mkdirs() }
        val legacyFile = File(hostDir, "${DeviceCache.hashId("sess-legacy")}.json")
        legacyFile.writeText(
            """
            {
              "version": 1,
              "draft": {
                "text": "legacy @ENG-1 text",
                "pasted": [],
                "annotations": [],
                "attachments": [],
                "files": ["src/App.kt"],
                "pages": [{"tabId": "tab-9", "name": "Docs"}],
                "unsent": [],
                "switchAgentId": "claude-code",
                "switchOptions": {"model": "claude-sonnet-4-6"},
                "summarize": false
              }
            }
            """.trimIndent(),
            Charsets.UTF_8,
        )

        val reloaded = DraftStore(folder = tempDir, delayMillis = 0L).read("host-1", "sess-legacy")
        assertNotNull(reloaded)
        assertEquals("legacy @ENG-1 text", reloaded!!.text)
        assertEquals(listOf("src/App.kt"), reloaded.files)
        assertEquals(listOf(DraftPageRef("tab-9", "Docs")), reloaded.pages)
        assertEquals(emptyList<PluginMentionRef>(), reloaded.pluginMentions)
        assertEquals("claude-code", reloaded.switchAgentId)
        assertEquals(mapOf("model" to ConfigValue.Text("claude-sonnet-4-6")), reloaded.switchOptions)
        assertNull(reloaded.switchProvider)
        assertFalse(reloaded.switchProviderOfficial)
        assertNull(reloaded.resolveSwitchProviderArg())
        assertFalse(reloaded.summarize)

        // Minimal legacy payload and explicit nulls for newly added fields also decode safely.
        val minimalFile = File(hostDir, "${DeviceCache.hashId("sess-minimal")}.json")
        minimalFile.writeText(
            """{"version":1,"draft":{"text":"minimal","pluginMentions":null,"switchProvider":null,"switchProviderOfficial":null}}""",
            Charsets.UTF_8,
        )
        val minimal = DraftStore(folder = tempDir, delayMillis = 0L).read("host-1", "sess-minimal")
        assertNotNull(minimal)
        assertEquals("minimal", minimal!!.text)
        assertTrue(minimal.pluginMentions.isEmpty())
        assertNull(minimal.resolveSwitchProviderArg())
    }
}
