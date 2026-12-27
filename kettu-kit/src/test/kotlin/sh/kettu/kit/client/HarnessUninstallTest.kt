package sh.kettu.kit.client

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentStatus

class HarnessUninstallTest {
    private fun minimalSettingsResponse(): JsonObject = buildJsonObject {}

    @Test
    fun `isInstalledHarness matches desktop install-state rules for uninstall visibility`() {
        val notInstalledDefault = AgentStatus(
            id = "antigravity",
            name = "Google Antigravity",
            state = "not-installed",
            harnessId = "antigravity",
            isDefault = true,
            registered = true,
            uninstalled = false,
            cli = AgentStatus.Cli(command = "agy", installed = null),
            pkg = null,
            release = null,
            binaryOverride = null,
            uninstallCommand = null,
        )
        assertFalse(notInstalledDefault.isInstalledHarness)

        val markedUninstalled = AgentStatus(
            id = "codex",
            name = "Codex",
            state = "available",
            harnessId = "codex",
            isDefault = true,
            registered = false,
            uninstalled = true,
            cli = AgentStatus.Cli(
                command = "codex",
                installed = AgentStatus.Cli.Installed(path = "/usr/local/bin/codex", version = "1.0.0"),
            ),
            binaryOverride = "/opt/codex",
        )
        assertFalse(markedUninstalled.isInstalledHarness)
        assertFalse(markedUninstalled.listedInstalled)
        assertFalse(markedUninstalled.canStart)

        val awaitsPkg = AgentStatus(
            id = "opencode",
            name = "OpenCode",
            state = "available",
            harnessId = "opencode",
            pkg = AgentStatus.Package(installed = false),
            cli = null,
        )
        assertFalse(awaitsPkg.isInstalledHarness)

        val installedCli = AgentStatus(
            id = "codex",
            name = "Codex",
            state = "available",
            harnessId = "codex",
            cli = AgentStatus.Cli(
                command = "codex",
                installed = AgentStatus.Cli.Installed(path = "/usr/local/bin/codex", version = "1.0.0"),
            ),
        )
        assertTrue(installedCli.isInstalledHarness)

        val installedPkg = AgentStatus(
            id = "claude-code",
            name = "Claude Code",
            state = "available",
            harnessId = "claude-code",
            pkg = AgentStatus.Package(installed = true, isSdk = true),
        )
        assertTrue(installedPkg.isInstalledHarness)

        val missingBinaryPath = AgentStatus(
            id = "goose",
            name = "Goose",
            state = "failed",
            harnessId = "goose",
            binaryCommand = "goose",
            binaryPath = null,
            release = null,
        )
        assertFalse(missingBinaryPath.isInstalledHarness)

        val customOverride = AgentStatus(
            id = "droid",
            name = "Droid",
            state = "not-installed",
            harnessId = "droid",
            binaryOverride = "/opt/custom/droid",
        )
        assertTrue(customOverride.isInstalledHarness)
    }

    @Test
    fun `uninstallHarnessAndUpdateSettings unregisters harness agents and writes uninstalled patch`() = runTest {
        val channel = FixtureChannel()
            .handle("agents.uninstall") {
                buildJsonObject {
                    put("command", JsonPrimitive("brew uninstall codex"))
                    put("error", JsonPrimitive("brew exited 1"))
                }
            }
            .handle("settings.removeAgent") { buildJsonObject {} }
            .handle("settings.update") { minimalSettingsResponse() }

        val agents = listOf(
            AgentStatus(id = "codex", name = "Codex", state = "available", harnessId = "codex", registered = true),
            AgentStatus(id = "codex~work", name = "Work", state = "available", harnessId = "codex", isDefault = false, registered = true),
            AgentStatus(id = "codex~off", name = "Off", state = "available", harnessId = "codex", isDefault = false, registered = false),
            AgentStatus(id = "claude-code", name = "Claude", state = "available", harnessId = "claude-code", registered = true),
        )

        val result = HostClient(channel).uninstallHarnessAndUpdateSettings(
            harnessId = "codex",
            agents = agents,
            removeProgram = true,
        )

        assertEquals("brew uninstall codex", result.command)
        assertEquals("brew exited 1", result.error)
        assertEquals(
            listOf("agents.uninstall", "settings.removeAgent", "settings.removeAgent", "settings.update"),
            channel.recorded.map { it.method },
        )

        val uninstallParams = channel.recorded[0].params
        assertEquals("codex", uninstallParams.str("agentId"))
        assertEquals(true, uninstallParams["removeProgram"]?.jsonPrimitive?.booleanOrNull)

        assertEquals("codex", channel.recorded[1].params.str("agentId"))
        assertEquals(false, channel.recorded[1].params["trash"]?.jsonPrimitive?.booleanOrNull)
        assertEquals("codex~work", channel.recorded[2].params.str("agentId"))
        assertEquals(false, channel.recorded[2].params["trash"]?.jsonPrimitive?.booleanOrNull)

        val patch = channel.recorded[3].params["patch"]!!.jsonObject
        val codexPatch = patch["agents"]!!.jsonObject["codex"]!!.jsonObject
        assertEquals(true, codexPatch["uninstalled"]?.jsonPrimitive?.booleanOrNull)
        assertEquals(false, codexPatch["enabled"]?.jsonPrimitive?.booleanOrNull)
    }

    @Test
    fun `uninstallHarnessAndUpdateSettings throws when settings update fails`() = runTest {
        val channel = FixtureChannel()
            .handle("agents.uninstall") { buildJsonObject {} }
            .handle("settings.removeAgent") { buildJsonObject {} }
            .handle("settings.update") { throw HostRpcException("unavailable", "settings refused") }

        val agents = listOf(
            AgentStatus(id = "antigravity", name = "Antigravity", state = "available", harnessId = "antigravity", registered = true),
        )

        val error = assertThrows<HostRpcException> {
            HostClient(channel).uninstallHarnessAndUpdateSettings(
                harnessId = "antigravity",
                agents = agents,
                removeProgram = false,
            )
        }
        assertEquals("settings refused", error.message)
    }
}
