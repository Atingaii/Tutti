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
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.remote.KnownHost

class SessionPendingConfigOptionTest {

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

    private fun sampleHost(channel: FixtureChannel): HostModel = HostModel(
        knownHost = KnownHost(
            name = "WorkPC",
            publicKey = ByteArray(32) { 7 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    private fun agyModeOption(
        value: String = "default",
        pending: ConfigOption.Pending? = null,
    ): ConfigOption = ConfigOption(
        id = "mode",
        name = "Permission mode",
        category = ConfigOption.Category.MODE,
        type = "select",
        value = ConfigValue.Text(value),
        choices = listOf(
            ConfigOption.Choice("default", "Default"),
            ConfigOption.Choice("auto", "Auto"),
            ConfigOption.Choice("dangerously-skip-permissions", "Full access"),
        ),
        pending = pending,
    )

    private fun snapshotJson(
        sessionId: String,
        seq: Int,
        status: SessionStatus,
        mode: ConfigOption,
    ): JsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = "antigravity",
            projectPath = "/work/demo",
            status = status,
            title = "AGY Session",
            config = listOf(mode),
        )
        return buildJsonObject {
            put("session", KettuJson.encodeToJsonElement(view))
            put("entries", buildJsonArray {})
            put("seq", seq)
        }
    }

    @Test
    fun `retains host pending mode across snapshot refresh, deduplicates same pending pick, and supports cancel`() = runBlocking {
        var currentSeq = 1
        var currentMode = agyModeOption(value = "default", pending = null)
        var setCalls = 0
        val requestedValues = mutableListOf<String?>()

        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") { snapshotJson("s-agy", currentSeq, SessionStatus.RUNNING, currentMode) }
            .handle("sessions.snapshot") { snapshotJson("s-agy", currentSeq, SessionStatus.RUNNING, currentMode) }
            .handle("sessions.setConfigOption") { params ->
                setCalls += 1
                val chosen = params.str("value")
                requestedValues.add(chosen)
                currentSeq += 1
                currentMode = when (chosen) {
                    "dangerously-skip-permissions" -> agyModeOption(
                        value = "default",
                        pending = ConfigOption.Pending(
                            value = "dangerously-skip-permissions",
                            wait = ConfigOption.PendingWait.TURN,
                        ),
                    )
                    else -> agyModeOption(value = chosen ?: "default", pending = null)
                }
                JsonNull
            }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            val model = host.sessionModel("s-agy")
            model.open()

            // Switching to Full access while AGY runs keeps host-reported pending instead of reverting.
            model.setConfigOption("mode", ConfigValue.Text("dangerously-skip-permissions"))
            assertEquals(1, setCalls)
            assertTrue(model.state.value.pendingConfigPicks.isEmpty())
            val afterPick = model.state.value.configOptions.single()
            assertEquals(ConfigValue.Text("default"), afterPick.value)
            assertEquals(
                ConfigOption.Pending("dangerously-skip-permissions", ConfigOption.PendingWait.TURN),
                afterPick.pending,
            )
            assertEquals("Full access", afterPick.pendingValueName)
            assertNull(host.state.value.actionError)

            // Re-picking the already-pending target is a no-op and does not fire a duplicate RPC.
            model.setConfigOption("mode", ConfigValue.Text("dangerously-skip-permissions"))
            assertEquals(1, setCalls)

            // Live session.update patches advance wait state and settle once the turn ends.
            currentSeq += 1
            val restartingMode = agyModeOption(
                value = "default",
                pending = ConfigOption.Pending(
                    value = "dangerously-skip-permissions",
                    wait = ConfigOption.PendingWait.RESTARTING,
                ),
            )
            channel.emitEvent(
                "session.patches",
                buildJsonObject {
                    put(
                        "batch",
                        buildJsonObject {
                            put("sessionId", "s-agy")
                            put("first", currentSeq)
                            put("seq", currentSeq)
                            put(
                                "patches",
                                buildJsonArray {
                                    add(
                                        buildJsonObject {
                                            put("op", "session.update")
                                            put(
                                                "changes",
                                                buildJsonObject {
                                                    put("config", KettuJson.encodeToJsonElement(listOf(restartingMode)))
                                                },
                                            )
                                        },
                                    )
                                },
                            )
                        },
                    )
                },
            )
            assertEquals(
                ConfigOption.PendingWait.RESTARTING,
                model.state.value.configOptions.single().pending?.wait,
            )

            // Cancelling back to the active value dispatches sessions.setConfigOption and clears pending.
            model.setConfigOption("mode", ConfigValue.Text("default"))
            assertEquals(2, setCalls)
            assertEquals(listOf("dangerously-skip-permissions", "default"), requestedValues)
            val afterCancel = model.state.value.configOptions.single()
            assertEquals(ConfigValue.Text("default"), afterCancel.value)
            assertNull(afterCancel.pending)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `surfaces host busy message and localized busy fallback on setConfigOption failure`() = runBlocking {
        var nextError: HostRpcException = HostRpcException(
            code = "busy",
            message = "请先处理当前的确认或提问卡片，再切换完全访问",
        )
        val initialMode = agyModeOption(value = "default", pending = null)

        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") { snapshotJson("s-busy", 1, SessionStatus.AWAITING_PERMISSION, initialMode) }
            .handle("sessions.setConfigOption") { throw nextError }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            val model = host.sessionModel("s-busy")
            model.open()

            // Explicit host busy message is preserved verbatim and optimistic pick is reverted.
            model.setConfigOption("mode", ConfigValue.Text("dangerously-skip-permissions"))
            assertTrue(model.state.value.pendingConfigPicks.isEmpty())
            assertEquals(ConfigValue.Text("default"), model.state.value.configOptions.single().value)
            assertNull(model.state.value.configOptions.single().pending)
            assertEquals("请先处理当前的确认或提问卡片，再切换完全访问", host.state.value.actionError)

            // Blank or bare "busy" error falls back to localized computer-busy copy in EN and ZH.
            host.clearActionError()
            nextError = HostRpcException(code = "busy", message = "")
            model.setConfigOption("mode", ConfigValue.Text("dangerously-skip-permissions"))
            assertEquals(
                "WorkPC is busy with this right now. Try again in a moment.",
                host.state.value.actionError,
            )

            host.clearActionError()
            KettuStrings.currentLocale = "zh-Hans"
            nextError = HostRpcException(code = "busy", message = "busy")
            model.setConfigOption("mode", ConfigValue.Text("dangerously-skip-permissions"))
            assertEquals(
                "WorkPC 正在处理这件事，请稍后再试。",
                host.state.value.actionError,
            )
        } finally {
            host.stop()
        }
    }
}
