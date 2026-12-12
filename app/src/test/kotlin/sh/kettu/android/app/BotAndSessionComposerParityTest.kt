package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.composer.formatPendingSwitchConfigSummary
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.PromptSuggestion
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.remote.KnownHost

class BotAndSessionComposerParityTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun claudeOptions(): AgentOptions = AgentOptions(
        agentId = "claude-code",
        config = listOf(
            ConfigOption(
                id = "model",
                name = "Model",
                category = ConfigOption.Category.MODEL,
                type = "select",
                value = ConfigValue.Text("claude-sonnet-4-6"),
                choices = listOf(
                    ConfigOption.Choice("claude-sonnet-4-6", "Sonnet 4.6"),
                    ConfigOption.Choice("claude-opus-4-6", "Opus 4.6"),
                ),
            ),
            ConfigOption(
                id = "thought_level",
                name = "Thinking",
                category = ConfigOption.Category.THOUGHT_LEVEL,
                type = "select",
                value = ConfigValue.Text("medium"),
                choices = listOf(
                    ConfigOption.Choice("low", "Low"),
                    ConfigOption.Choice("medium", "Medium"),
                    ConfigOption.Choice("high", "High"),
                ),
            ),
            ConfigOption(
                id = "mode",
                name = "Permission mode",
                category = ConfigOption.Category.MODE,
                type = "select",
                value = ConfigValue.Text("default"),
                choices = listOf(
                    ConfigOption.Choice("default", "Ask"),
                    ConfigOption.Choice("acceptEdits", "Auto-edit"),
                    ConfigOption.Choice("bypassPermissions", "Full access"),
                ),
            ),
        ),
    )

    private fun codexOptions(): AgentOptions = AgentOptions(
        agentId = "codex",
        config = listOf(
            ConfigOption(
                id = "model",
                name = "Model",
                category = ConfigOption.Category.MODEL,
                type = "select",
                value = ConfigValue.Text("gpt-5.4"),
                choices = listOf(
                    ConfigOption.Choice("gpt-5.4", "GPT-5.4"),
                    ConfigOption.Choice("gpt-5.3-codex", "GPT-5.3 Codex"),
                    ConfigOption.Choice("o3-mini", "o3-mini"),
                ),
            ),
            ConfigOption(
                id = "reasoning_effort",
                name = "Reasoning",
                category = ConfigOption.Category.THOUGHT_LEVEL,
                type = "select",
                value = ConfigValue.Text("medium"),
                choices = listOf(
                    ConfigOption.Choice("low", "Low"),
                    ConfigOption.Choice("medium", "Medium"),
                    ConfigOption.Choice("high", "High"),
                ),
            ),
            ConfigOption(
                id = "mode",
                name = "Permission mode",
                category = ConfigOption.Category.MODE,
                type = "select",
                value = ConfigValue.Text("agent"),
                choices = listOf(
                    ConfigOption.Choice("read-only", "Read-only"),
                    ConfigOption.Choice("workspace-write", "Auto-edit"),
                    ConfigOption.Choice("agent-full-access", "Full access"),
                ),
            ),
        ),
        noLevels = listOf("o3-mini"),
        remembered = mapOf(
            "model" to ConfigValue.Text("gpt-5.4"),
            "reasoning_effort" to ConfigValue.Text("high"),
        ),
    )

    private fun sampleHost(channel: FixtureChannel): HostModel = HostModel(
        knownHost = KnownHost(
            name = "Studio",
            publicKey = ByteArray(32) { 7 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    private fun sessionSnapshotJson(
        sessionId: String,
        agentId: String,
        origin: SessionOrigin = SessionOrigin.USER,
        bot: BotSessionRef? = null,
        suggestion: String? = null,
        config: List<ConfigOption> = emptyList(),
    ): JsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = agentId,
            projectPath = "/work/demo",
            status = SessionStatus.READY,
            title = "Demo Session",
            config = config,
            origin = origin,
            bot = bot,
            suggestion = suggestion,
        )
        return buildJsonObject {
            put("session", KettuJson.encodeToJsonElement(view))
            put("entries", buildJsonArray {})
            put("seq", 1)
        }
    }

    @Test
    fun `Bot pre-session agent override resets stale picks and sends BotChatStart on both sendMain and sendChat`() = runBlocking {
        val bot = BotView(
            id = "bot-ops",
            name = "Ops",
            handle = "ops",
            agentId = "claude-code",
            model = "claude-opus-4-6",
            effort = "high",
            chatLevel = BotGrantLevel.WRITE,
            chats = listOf(BotChat(id = "main", kind = BotChatKind.MAIN, sessionId = null)),
        )
        val allAgentOptions = listOf(claudeOptions(), codexOptions())
        val channel = FixtureChannel()
            .handle("agents.options") { KettuJson.encodeToJsonElement(allAgentOptions) }
            .handle("bots.list") { KettuJson.encodeToJsonElement(BotList(bots = listOf(bot))) }
            .respondJson(
                "bots.sendMain",
                """{"sessionId":"sess-main-1","bot":{"id":"bot-ops","name":"Ops","handle":"ops","agentId":"claude-code","mainSessionId":"sess-main-1"}}""",
            )
            .respondJson(
                "bots.sendChat",
                """{"sessionId":"sess-chat-1","bot":{"id":"bot-ops","name":"Ops","handle":"ops","agentId":"claude-code"}}""",
            )
        val host = sampleHost(channel)
        try {
            host.refreshAgentOptions()
            host.refreshBots()

            val controller = BotComposerController(botId = bot.id, host = host)
            try {
                // Stage Claude-specific picks first
                controller.pickPreSessionOption("model", ConfigValue.Text("claude-sonnet-4-6"), "claude-code", allAgentOptions)
                controller.pickPreSessionOption("thought_level", ConfigValue.Text("low"), "claude-code", allAgentOptions)
                assertEquals(2, controller.state.value.preSessionPicks.size)

                // Switch pre-session agent to Codex: clears incompatible Claude picks
                controller.selectPreSessionAgent("codex", bot, allAgentOptions)
                assertEquals("codex", controller.state.value.agentId)
                assertTrue(controller.state.value.preSessionPicks.isEmpty())

                // Options & label follow Codex (never leaking bot's Claude model/effort)
                val resolved = resolveBotComposerOptions(
                    bot = bot,
                    sessionOptions = emptyList(),
                    agentOptions = allAgentOptions,
                    preSessionPicks = controller.state.value.preSessionPicks,
                    preSessionAgentId = controller.state.value.agentId,
                )
                assertEquals(
                    "GPT-5.4",
                    resolveBotActiveModelLabel(bot, resolved, agentDisplayName = "Codex", effectiveAgentId = "codex"),
                )
                val resolvedMode = resolveBotModeOption(
                    bot = bot,
                    chat = bot.chats!!.first(),
                    sessionOptions = emptyList(),
                    agentOptions = allAgentOptions,
                    preSessionPicks = controller.state.value.preSessionPicks,
                    preSessionAgentId = controller.state.value.agentId,
                )
                assertEquals(ConfigValue.Text("workspace-write"), resolvedMode?.value)

                // Customize Codex model & effort, then send via bots.sendMain
                controller.pickPreSessionOption("model", ConfigValue.Text("gpt-5.3-codex"), "codex", allAgentOptions)
                controller.pickPreSessionOption("reasoning_effort", ConfigValue.Text("low"), "codex", allAgentOptions)
                controller.updateDraft("Deploy staging")

                var sentMainSessionId: String? = null
                controller.sendFirstMessage(
                    bot = bot,
                    agentOptions = allAgentOptions,
                    onSuccess = { sentMainSessionId = it },
                )
                assertEquals("sess-main-1", sentMainSessionId)
                assertEquals("bots.sendMain", channel.lastRequest?.method)
                val mainStart = channel.lastRequest?.params?.obj("start")
                assertNotNull(mainStart)
                assertEquals("codex", mainStart!!.str("agentId"))
                assertEquals("gpt-5.3-codex", mainStart.str("model"))
                assertEquals("low", mainStart.str("effort"))
                assertNull(controller.state.value.agentId)
                assertTrue(controller.state.value.preSessionPicks.isEmpty())

                // Agent-only override (no explicit model pick) still forwards start.agentId on bots.sendChat
                controller.selectPreSessionAgent("codex", bot, allAgentOptions)
                controller.updateDraft("Check logs")
                var sentChatSessionId: String? = null
                controller.sendFirstChatMessage(
                    bot = bot,
                    chatId = "main",
                    agentOptions = allAgentOptions,
                    onSuccess = { sentChatSessionId = it },
                )
                assertEquals("sess-chat-1", sentChatSessionId)
                assertEquals("bots.sendChat", channel.lastRequest?.method)
                val chatStart = channel.lastRequest?.params?.obj("start")
                assertNotNull(chatStart)
                assertEquals("codex", chatStart!!.str("agentId"))
                assertNull(chatStart.str("model"))
            } finally {
                controller.dispose()
            }
        } finally {
            host.stop()
        }
    }

    @Test
    fun `SessionModel stages target agent model and effort, prunes incompatible effort, and sends options in switchAgent`() = runBlocking {
        val allAgentOptions = listOf(claudeOptions(), codexOptions())
        val channel = FixtureChannel()
            .handle("agents.options") { KettuJson.encodeToJsonElement(allAgentOptions) }
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") {
                sessionSnapshotJson(
                    sessionId = "s-switch",
                    agentId = "claude-code",
                    config = claudeOptions().config,
                )
            }
            .respondOk("sessions.switchAgent")
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            host.refreshAgentOptions()
            val model = host.sessionModel("s-switch")
            model.open()

            // Staging Codex seeds its remembered model + effort without mutating live Claude config
            model.stageAgentSwitch("codex")
            assertEquals("codex", model.state.value.pendingSwitchAgentId)
            assertEquals(ConfigValue.Text("gpt-5.4"), model.state.value.pendingSwitchOptions["model"])
            assertEquals(ConfigValue.Text("high"), model.state.value.pendingSwitchOptions["reasoning_effort"])
            assertEquals(
                ConfigValue.Text("claude-sonnet-4-6"),
                model.state.value.configOptions.first { it.id == "model" }.value,
            )
            val resolvedInitial = resolvePendingSwitchOptions(
                "codex",
                model.state.value.pendingSwitchOptions,
                host.state.value.agentOptions,
            )
            assertEquals("GPT-5.4 · High", formatPendingSwitchConfigSummary(resolvedInitial))

            // Picking a model in noLevels prunes incompatible reasoning_effort
            model.setPendingSwitchOption("model", ConfigValue.Text("o3-mini"))
            assertEquals(ConfigValue.Text("o3-mini"), model.state.value.pendingSwitchOptions["model"])
            assertFalse("reasoning_effort" in model.state.value.pendingSwitchOptions)

            // Picking GPT-5.3 Codex + low effort updates pendingSwitchOptions cleanly
            model.setPendingSwitchOption("model", ConfigValue.Text("gpt-5.3-codex"))
            model.setPendingSwitchOption("reasoning_effort", ConfigValue.Text("low"))
            val resolvedUpdated = resolvePendingSwitchOptions(
                "codex",
                model.state.value.pendingSwitchOptions,
                host.state.value.agentOptions,
            )
            assertEquals("GPT-5.3 Codex · Low", formatPendingSwitchConfigSummary(resolvedUpdated))

            // Sending passes pendingSwitchOptions to sessions.switchAgent and clears pending switch state
            model.updateDraft("Continue refactor with Codex")
            model.send()

            val switchReq = channel.recorded.last { it.method == "sessions.switchAgent" }
            assertEquals("codex", switchReq.params.str("agentId"))
            val wireOptions = switchReq.params.obj("options")
            assertNotNull(wireOptions)
            assertEquals("gpt-5.3-codex", wireOptions!!.str("model"))
            assertEquals("low", wireOptions.str("reasoning_effort"))
            assertNull(model.state.value.pendingSwitchAgentId)
            assertTrue(model.state.value.pendingSwitchOptions.isEmpty())

            // Re-staging then picking original session agent cancels pending switch & options
            model.stageAgentSwitch("codex")
            assertNotNull(model.state.value.pendingSwitchAgentId)
            model.stageAgentSwitch("claude-code")
            assertNull(model.state.value.pendingSwitchAgentId)
            assertTrue(model.state.value.pendingSwitchOptions.isEmpty())
            model.close()
        } finally {
            host.stop()
        }
    }

    @Test
    fun `SessionModel routes leading @handle in regular session to bots handoff and ignores bot_main`() = runBlocking {
        val opsBot = BotView(id = "bot-ops", name = "Ops", handle = "ops")
        var failNextHandoff = false
        val channel = FixtureChannel()
            .handle("bots.list") { KettuJson.encodeToJsonElement(BotList(bots = listOf(opsBot))) }
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") { params ->
                val sid = params.str("sessionId")!!
                if (sid == "s-bot-main") {
                    sessionSnapshotJson(
                        sessionId = sid,
                        agentId = "claude-code",
                        origin = SessionOrigin.BOT_MAIN,
                        bot = BotSessionRef(botId = "bot-ops", botName = "Ops", role = BotSessionRef.Role.MAIN),
                    )
                } else {
                    sessionSnapshotJson(sessionId = sid, agentId = "claude-code")
                }
            }
            .handle("bots.handoff") {
                if (failNextHandoff) throw HostRpcException("internal", "Bot busy")
                buildJsonObject {
                    put("botSessionId", "s-bot-main")
                    put("entryId", "ent-h1")
                }
            }
            .respondOk("sessions.prompt")
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            host.refreshBots()

            // 1. Regular session: leading @ops strips prefix, sends bots.handoff, clears draft
            val userSession = host.sessionModel("s-user")
            userSession.open()
            userSession.updateDraft("@ops run nightly checks")
            userSession.send()

            val handoffReq = channel.recorded.last { it.method == "bots.handoff" }
            assertEquals("bot-ops", handoffReq.params.str("botId"))
            assertEquals("s-user", handoffReq.params.str("sessionId"))
            assertEquals("run nightly checks", handoffReq.params.str("text"))
            assertEquals("Demo Session", handoffReq.params.str("contextSummary"))
            assertEquals("", userSession.state.value.draft)
            assertTrue(channel.recorded.none { it.method == "sessions.prompt" })

            // 2. Empty body after @ops does NOT fall through to sessions.prompt
            userSession.updateDraft("@ops   ")
            userSession.send()
            assertTrue(channel.recorded.none { it.method == "sessions.prompt" })

            // 3. Failed handoff restores the original draft
            failNextHandoff = true
            userSession.updateDraft("@ops retry deployment")
            userSession.send()
            assertEquals("@ops retry deployment", userSession.state.value.draft)
            userSession.close()

            // 4. Bot main session does NOT hijack @ops into bots.handoff
            failNextHandoff = false
            val botMainSession = host.sessionModel("s-bot-main")
            botMainSession.open()
            botMainSession.updateDraft("@ops echo hello")
            botMainSession.send()
            val promptReq = channel.recorded.last { it.method == "sessions.prompt" }
            assertEquals("s-bot-main", promptReq.params.str("sessionId"))
            botMainSession.close()
        } finally {
            host.stop()
        }
    }

    @Test
    fun `active Bot chat SessionModel surfaces suggestion, hides on dismiss and send, and gates visibility`() = runBlocking {
        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") {
                sessionSnapshotJson(
                    sessionId = "s-bot-sug",
                    agentId = "claude-code",
                    origin = SessionOrigin.BOT_MAIN,
                    bot = BotSessionRef(botId = "bot-ops", botName = "Ops", role = BotSessionRef.Role.MAIN),
                    suggestion = "Check the latest CI failures on dev",
                )
            }
            .respondOk("sessions.prompt")
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            val botSession = host.sessionModel("s-bot-sug")
            botSession.open()

            // Suggestion surfaces when idle with empty draft
            assertEquals("Check the latest CI failures on dev", botSession.state.value.activeSuggestion)
            assertTrue(
                PromptSuggestion.canDisplay(
                    PromptSuggestion.VisibilityInput(
                        suggestion = botSession.state.value.activeSuggestion,
                        draftText = botSession.state.value.draft,
                        hasAttachments = false,
                        isRunning = false,
                        isDisabled = false,
                        hasPendingRequests = false,
                        isHeldOut = false,
                        isSwitchingAgent = false,
                    ),
                ),
            )

            // Typing or staging an agent switch suppresses visibility
            assertFalse(
                PromptSuggestion.canDisplay(
                    PromptSuggestion.VisibilityInput(
                        suggestion = botSession.state.value.activeSuggestion,
                        draftText = "",
                        hasAttachments = false,
                        isRunning = false,
                        isDisabled = false,
                        hasPendingRequests = false,
                        isHeldOut = false,
                        isSwitchingAgent = true,
                    ),
                ),
            )

            // Dismissing hides the current suggestion
            botSession.dismissSuggestion()
            assertNull(botSession.state.value.activeSuggestion)

            // Accepting + sending a fresh suggestion hides it after send completes
            val freshChannel = FixtureChannel()
                .handle("sessions.watch") { JsonNull }
                .handle("sessions.open") {
                    sessionSnapshotJson(
                        sessionId = "s-bot-sug-2",
                        agentId = "claude-code",
                        origin = SessionOrigin.BOT_MAIN,
                        suggestion = "Summarize open PRs",
                    )
                }
                .respondOk("sessions.prompt")
                .handle("sessions.context") { JsonNull }
                .handle("workflows.suggestions") { buildJsonArray {} }
                .handle("browser.tabs") { buildJsonArray {} }
            val host2 = sampleHost(freshChannel)
            try {
                val botSession2 = host2.sessionModel("s-bot-sug-2")
                botSession2.open()
                assertEquals("Summarize open PRs", botSession2.state.value.activeSuggestion)
                botSession2.sendSuggestion("Summarize open PRs")
                assertNull(botSession2.state.value.activeSuggestion)
                assertEquals("sessions.prompt", freshChannel.recorded.last { it.method == "sessions.prompt" }.method)
                botSession2.close()
            } finally {
                host2.stop()
            }
            botSession.close()
        } finally {
            host.stop()
        }
    }
}
