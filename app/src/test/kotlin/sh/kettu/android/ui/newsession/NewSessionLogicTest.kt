package cn.sparkon.tutti.ui.newsession

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.theme.agentColorValue
import sh.kettu.kit.model.AgentAccount
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.menuAgents
import java.util.Calendar

class NewSessionLogicTest {
    private fun project(path: String, name: String, lastOpenedAt: Double = 1.0): Project = Project(
        path = path,
        name = name,
        lastOpenedAt = lastOpenedAt,
    )

    private fun agent(id: String, name: String, isDefault: Boolean? = true, state: String = "ready"): AgentStatus =
        AgentStatus(
            id = id,
            name = name,
            state = state,
            isDefault = isDefault,
        )

    @Test
    fun crossComputerSwitch_preservesMatchingProjectByFolderNameAndAgentByHarness() {
        val result = resolveCrossComputerSwitch(
            prevNoProject = false,
            prevProjectPath = "/Users/me/work/kettu",
            prevProjectName = "kettu",
            prevAgentId = "claude-code~work",
            prevAgentName = "Claude Code · Work",
            targetHostName = "Linux Box",
            targetProjects = listOf(project("/home/dev/repos/kettu", "kettu")),
            targetUsableAgents = listOf(agent("claude-code", "Claude Code")),
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )

        assertEquals("/home/dev/repos/kettu", result.projectPath)
        assertFalse(result.noProject)
        assertFalse(result.projectNeedsChoice)
        assertNull(result.projectSwitchNote)
        assertEquals("claude-code", result.agentId)
        assertFalse(result.agentNeedsChoice)
        assertNull(result.agentSwitchNote)
    }

    @Test
    fun crossComputerSwitch_flagsMissingProjectAndAgentWithNotice() {
        val result = resolveCrossComputerSwitch(
            prevNoProject = false,
            prevProjectPath = "/Users/me/work/ios-app",
            prevProjectName = "ios-app",
            prevAgentId = "codex",
            prevAgentName = "Codex",
            targetHostName = "Mac mini",
            targetProjects = listOf(project("/Users/mini/server", "server")),
            targetUsableAgents = listOf(agent("claude-code", "Claude Code")),
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )

        assertNull(result.projectPath)
        assertFalse(result.noProject)
        assertTrue(result.projectNeedsChoice)
        assertEquals("ios-app missing on Mac mini", result.projectSwitchNote)
        assertNull(result.agentId)
        assertTrue(result.agentNeedsChoice)
        assertEquals("Codex missing on Mac mini", result.agentSwitchNote)
    }

    @Test
    fun crossComputerSwitch_preservesNoProjectAcrossHosts() {
        val result = resolveCrossComputerSwitch(
            prevNoProject = true,
            prevProjectPath = null,
            prevProjectName = null,
            prevAgentId = "claude-code",
            prevAgentName = "Claude Code",
            targetHostName = "Mac mini",
            targetProjects = listOf(project("/Users/mini/server", "server")),
            targetUsableAgents = listOf(agent("claude-code", "Claude Code")),
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )

        assertNull(result.projectPath)
        assertTrue(result.noProject)
        assertFalse(result.projectNeedsChoice)
        assertNull(result.projectSwitchNote)
    }

    @Test
    fun findActiveAtTrigger_matchesBoundaryAndIgnoresEmails() {
        val startMention = findActiveAtTrigger(TextFieldValue("@src/App", TextRange(8)))
        assertNotNull(startMention)
        assertEquals(0, startMention!!.start)
        assertEquals("src/App", startMention.query)

        val midMention = findActiveAtTrigger(TextFieldValue("Check @main.kt please", TextRange(14)))
        assertNotNull(midMention)
        assertEquals(6, midMention!!.start)
        assertEquals(14, midMention.end)
        assertEquals("main.kt", midMention.query)

        // Email address should NOT trigger mention
        assertNull(findActiveAtTrigger(TextFieldValue("user@example.com", TextRange(16))))
        // Non-ASCII boundary SHOULD trigger mention
        val cjkMention = findActiveAtTrigger(TextFieldValue("查看＠foo", TextRange(6)))
        assertNotNull(cjkMention)
        assertEquals("foo", cjkMention!!.query)
    }

    @Test
    fun applyAtMentionSelection_replacesTriggerAndPreservesRestOfDraft() {
        val current = TextFieldValue("Fix @app/M in login", TextRange(10))
        val updated = applyAtMentionSelection(current, "app/Main.kt")
        assertEquals("Fix @app/Main.kt in login", updated.text)
        assertEquals(TextRange(17), updated.selection)
    }

    @Test
    fun greetingMoment_resolvesFirstBackWeekdayAndWeekend() {
        val now = 1_700_000_000_000L
        assertEquals(
            NewSessionGreetingLogic.Moment.FIRST,
            NewSessionGreetingLogic.resolveMoment(9, Calendar.TUESDAY, now, null).moment,
        )
        assertEquals(
            NewSessionGreetingLogic.Moment.BACK,
            NewSessionGreetingLogic.resolveMoment(9, Calendar.TUESDAY, now, (now - 8L * 86_400_000L).toDouble()).moment,
        )
        assertEquals(
            NewSessionGreetingLogic.Moment.MONDAY,
            NewSessionGreetingLogic.resolveMoment(9, Calendar.MONDAY, now, (now - 3_600_000L).toDouble()).moment,
        )
        assertEquals(
            NewSessionGreetingLogic.Moment.FRIDAY,
            NewSessionGreetingLogic.resolveMoment(15, Calendar.FRIDAY, now, (now - 3_600_000L).toDouble()).moment,
        )
        assertEquals(
            NewSessionGreetingLogic.Moment.WEEKEND,
            NewSessionGreetingLogic.resolveMoment(14, Calendar.SATURDAY, now, (now - 3_600_000L).toDouble()).moment,
        )
        assertEquals(
            NewSessionGreetingLogic.Moment.LATE,
            NewSessionGreetingLogic.resolveMoment(1, Calendar.SATURDAY, now, (now - 3_600_000L).toDouble()).moment,
        )
    }

    @Test
    fun agentFormat_titlePrioritizesCustomAliasWithoutLongHarnessPrefix() {
        val defaultAntigravity = AgentStatus(
            id = "antigravity",
            name = "Google Antigravity",
            state = "ready",
            harnessId = "antigravity",
            harnessName = "Google Antigravity",
            isDefault = true,
        )
        val customAlias = AgentStatus(
            id = "antigravity~only",
            name = "only",
            state = "ready",
            harnessId = "antigravity",
            harnessName = "Google Antigravity",
            isDefault = false,
            color = "teal",
        )
        val customBlankName = AgentStatus(
            id = "codex~work",
            name = "   ",
            state = "ready",
            harnessId = "codex",
            harnessName = null,
            isDefault = false,
        )
        val customContainingHarness = AgentStatus(
            id = "claude-code~pro",
            name = "Claude Code Pro",
            state = "ready",
            harnessId = "claude-code",
            harnessName = "Claude Code",
            isDefault = false,
        )

        assertEquals("Google Antigravity", NewSessionAgentFormat.title(defaultAntigravity))
        assertEquals("only", NewSessionAgentFormat.title(customAlias, fallbackHarnessName = "Google Antigravity"))
        assertEquals("Codex", NewSessionAgentFormat.title(customBlankName, fallbackHarnessName = "Codex"))
        assertEquals("codex~work", NewSessionAgentFormat.title(customBlankName, fallbackHarnessName = null))
        assertEquals("Claude Code Pro", NewSessionAgentFormat.title(customContainingHarness))

        assertNull(NewSessionAgentFormat.harnessLabel(defaultAntigravity))
        assertEquals("Google Antigravity", NewSessionAgentFormat.harnessLabel(customAlias))
        assertNull(NewSessionAgentFormat.harnessLabel(customContainingHarness))
    }

    @Test
    fun agentFormat_subtitlesKeepCardConciseAndAddHarnessContextInSheet() {
        val customWithTier = AgentStatus(
            id = "antigravity~only",
            name = "only",
            state = "ready",
            harnessId = "antigravity",
            harnessName = "Google Antigravity",
            isDefault = false,
            account = AgentAccount(kind = "oauth", label = "only", tier = "20x", email = "only@example.com"),
        )
        val customWithoutAccount = AgentStatus(
            id = "antigravity~bare",
            name = "bare",
            state = "ready",
            harnessId = "antigravity",
            harnessName = "Google Antigravity",
            isDefault = false,
        )
        val defaultWithTier = AgentStatus(
            id = "antigravity",
            name = "Google Antigravity",
            state = "ready",
            harnessId = "antigravity",
            harnessName = "Google Antigravity",
            isDefault = true,
            account = AgentAccount(kind = "oauth", label = "main", tier = "20x", email = "main@example.com"),
        )

        assertEquals("20x", NewSessionAgentFormat.cardSubtitle(customWithTier).text)
        assertEquals("Google Antigravity", NewSessionAgentFormat.cardSubtitle(customWithoutAccount).text)
        assertEquals(
            "Google Antigravity · 20x · only@example.com",
            NewSessionAgentFormat.sheetSubtitle(customWithTier).text,
        )
        assertEquals(
            "Google Antigravity",
            NewSessionAgentFormat.sheetSubtitle(customWithoutAccount).text,
        )
        assertEquals(
            "20x · main@example.com",
            NewSessionAgentFormat.sheetSubtitle(defaultWithTier).text,
        )
    }

    @Test
    fun agentColorValue_resolvesAllCanonicalPaletteTokensAndRejectsUnknown() {
        listOf("teal", "violet", "amber", "rose", "green", "slate", " TEAL ", "Violet").forEach { token ->
            assertNotNull(agentColorValue(token), "Expected valid color for $token")
        }
        assertNull(agentColorValue(null))
        assertNull(agentColorValue(""))
        assertNull(agentColorValue("unknown"))
    }

    @Test
    fun resolveNewSessionAgentId_respectsConfiguredDefaultAgentOverFirstDefaultHarness() {
        val agents = listOf(
            agent("claude-code", "Claude Code", isDefault = true),
            agent("codex", "Codex", isDefault = true),
            agent("antigravity", "Google Antigravity", isDefault = true),
            agent("antigravity~skauto", "skauto", isDefault = false),
        )

        assertEquals(
            "antigravity",
            resolveNewSessionAgentId(
                usableAgents = agents,
                configuredDefaultAgentId = "antigravity",
            ),
        )
        assertEquals(
            "antigravity~skauto",
            resolveNewSessionAgentId(
                usableAgents = agents,
                configuredDefaultAgentId = "  antigravity~skauto  ",
            ),
        )
        assertEquals(
            "antigravity~skauto",
            resolveConfiguredDefaultAgentId(
                usableAgents = agents,
                configuredDefaultAgentId = "antigravity~skauto",
            ),
        )
        // Explicit caller agent wins when usable, otherwise falls back to host's configured default.
        assertEquals(
            "codex",
            resolveNewSessionAgentId(
                usableAgents = agents,
                configuredDefaultAgentId = "antigravity",
                explicitAgentId = "codex",
            ),
        )
        assertEquals(
            "antigravity",
            resolveNewSessionAgentId(
                usableAgents = agents,
                configuredDefaultAgentId = "antigravity",
                explicitAgentId = "missing-agent",
            ),
        )
    }

    @Test
    fun resolveNewSessionAgentId_safelyFallsBackWhenDefaultAgentIsUnavailableOrDisabled() {
        val rawAgents = listOf(
            AgentStatus(id = "antigravity", name = "Google Antigravity", state = "not-installed", isDefault = true),
            AgentStatus(id = "opencode", name = "OpenCode", state = "ready", isDefault = true, disabled = true),
            AgentStatus(id = "pi", name = "Pi", state = "ready", isDefault = true, hidden = true),
            agent("codex", "Codex", isDefault = true),
            agent("claude-code", "Claude Code", isDefault = true),
        )
        val usable = rawAgents.menuAgents()

        // Uninstalled default falls back to first usable agent.
        assertEquals(
            "codex",
            resolveNewSessionAgentId(usableAgents = usable, configuredDefaultAgentId = "antigravity"),
        )
        assertNull(resolveConfiguredDefaultAgentId(usableAgents = usable, configuredDefaultAgentId = "antigravity"))

        // Disabled / hidden default falls back to first usable agent.
        assertEquals(
            "codex",
            resolveNewSessionAgentId(usableAgents = usable, configuredDefaultAgentId = "opencode"),
        )
        assertEquals(
            "codex",
            resolveNewSessionAgentId(usableAgents = usable, configuredDefaultAgentId = "pi"),
        )

        // Default listed in settings.disabledAgents (ahead of agent.status) is skipped safely.
        assertEquals(
            "claude-code",
            resolveNewSessionAgentId(
                usableAgents = usable,
                configuredDefaultAgentId = "codex",
                disabledAgentIds = setOf("codex"),
            ),
        )
        assertNull(
            resolveConfiguredDefaultAgentId(
                usableAgents = usable,
                configuredDefaultAgentId = "codex",
                disabledAgentIds = setOf("codex"),
            ),
        )

        // Unset ("Ask each time") safely falls back to first usable agent; empty list returns null.
        assertEquals("codex", resolveNewSessionAgentId(usableAgents = usable, configuredDefaultAgentId = null))
        assertNull(
            resolveNewSessionAgentId(
                usableAgents = usable,
                configuredDefaultAgentId = "codex",
                disabledAgentIds = setOf("codex", "claude-code"),
            ),
        )
        assertNull(resolveNewSessionAgentId(usableAgents = emptyList(), configuredDefaultAgentId = "antigravity"))
    }

    @Test
    fun reconcileNewSessionAgent_appliesLateDefaultAndLiveChangesWithoutOverridingUserChoice() {
        val agents = listOf(
            agent("claude-code", "Claude Code", isDefault = true),
            agent("codex", "Codex", isDefault = true),
            agent("antigravity", "Google Antigravity", isDefault = true),
        )

        // Before settings.get finishes, New Session falls back to claude-code; once settings arrive
        // with defaultAgent = antigravity, auto-selected agent updates to antigravity.
        val lateDefault = reconcileNewSessionAgent(
            currentAgentId = "claude-code",
            agentNeedsChoice = false,
            agentUserSelected = false,
            usableAgents = agents,
            configuredDefaultAgentId = "antigravity",
        )
        assertEquals("antigravity", lateDefault.agentId)
        assertFalse(lateDefault.agentUserSelected)
        assertTrue(lateDefault.agentChanged)

        // If the user explicitly selected codex, arriving or changed defaultAgent must not override it.
        val preservedUserPick = reconcileNewSessionAgent(
            currentAgentId = "codex",
            agentNeedsChoice = false,
            agentUserSelected = true,
            usableAgents = agents,
            configuredDefaultAgentId = "antigravity",
        )
        assertEquals("codex", preservedUserPick.agentId)
        assertTrue(preservedUserPick.agentUserSelected)
        assertFalse(preservedUserPick.agentChanged)

        // If the user's explicitly selected agent becomes disabled/unavailable, safely fall back to
        // the host's configured default agent and clear agentUserSelected.
        val fallbackAfterDisable = reconcileNewSessionAgent(
            currentAgentId = "codex",
            agentNeedsChoice = false,
            agentUserSelected = true,
            usableAgents = agents,
            configuredDefaultAgentId = "antigravity",
            disabledAgentIds = setOf("codex"),
        )
        assertEquals("antigravity", fallbackAfterDisable.agentId)
        assertFalse(fallbackAfterDisable.agentUserSelected)
        assertTrue(fallbackAfterDisable.agentChanged)

        // Pending explicit target.agentId is applied once agents load and marked explicit.
        val pendingTarget = reconcileNewSessionAgent(
            currentAgentId = null,
            agentNeedsChoice = false,
            agentUserSelected = false,
            usableAgents = agents,
            configuredDefaultAgentId = "antigravity",
            explicitTargetAgentId = "codex",
        )
        assertEquals("codex", pendingTarget.agentId)
        assertTrue(pendingTarget.agentUserSelected)
        assertTrue(pendingTarget.agentChanged)

        // While waiting for user choice after a host switch, reconciliation keeps selection cleared.
        val waitingChoice = reconcileNewSessionAgent(
            currentAgentId = null,
            agentNeedsChoice = true,
            agentUserSelected = false,
            usableAgents = agents,
            configuredDefaultAgentId = "antigravity",
        )
        assertNull(waitingChoice.agentId)
        assertFalse(waitingChoice.agentChanged)
    }

    @Test
    fun crossComputerSwitch_autoSelectedAgentSwitchesToTargetHostDefaultAcrossProjectStates() {
        val targetAgents = listOf(
            agent("claude-code", "Claude Code", isDefault = true),
            agent("antigravity", "Google Antigravity", isDefault = true),
            agent("codex", "Codex", isDefault = true),
        )

        // Switching host with matching project and non-explicit agent applies target host's defaultAgent.
        val matchingProject = resolveCrossComputerSwitch(
            prevNoProject = false,
            prevProjectPath = "/Users/me/work/kettu",
            prevProjectName = "kettu",
            prevAgentId = "claude-code",
            prevAgentName = "Claude Code",
            targetHostName = "Mac Studio",
            targetProjects = listOf(project("/Volumes/Dev/kettu", "kettu")),
            targetUsableAgents = targetAgents,
            prevAgentExplicit = false,
            targetDefaultAgentId = "antigravity",
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )
        assertEquals("/Volumes/Dev/kettu", matchingProject.projectPath)
        assertFalse(matchingProject.projectNeedsChoice)
        assertEquals("antigravity", matchingProject.agentId)
        assertFalse(matchingProject.agentNeedsChoice)
        assertFalse(matchingProject.agentUserSelected)
        assertNull(matchingProject.agentSwitchNote)

        // Switching host when the previous project is missing flags projectNeedsChoice while still
        // applying target host's defaultAgent (so picking a project on target host keeps its default).
        val missingProject = resolveCrossComputerSwitch(
            prevNoProject = false,
            prevProjectPath = "/Users/me/work/only-on-host-a",
            prevProjectName = "only-on-host-a",
            prevAgentId = "claude-code",
            prevAgentName = "Claude Code",
            targetHostName = "Mac Studio",
            targetProjects = listOf(project("/Volumes/Dev/other", "other")),
            targetUsableAgents = targetAgents,
            prevAgentExplicit = false,
            targetDefaultAgentId = "antigravity",
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )
        assertNull(missingProject.projectPath)
        assertTrue(missingProject.projectNeedsChoice)
        assertEquals("only-on-host-a missing on Mac Studio", missingProject.projectSwitchNote)
        assertEquals("antigravity", missingProject.agentId)
        assertFalse(missingProject.agentNeedsChoice)
        assertFalse(missingProject.agentUserSelected)

        // Switching host with No project preserves No project and applies target host's defaultAgent,
        // falling back safely when target host's defaultAgent is disabled/unavailable.
        val fallbackOnTarget = resolveCrossComputerSwitch(
            prevNoProject = true,
            prevProjectPath = null,
            prevProjectName = null,
            prevAgentId = "claude-code",
            prevAgentName = "Claude Code",
            targetHostName = "Mac Studio",
            targetProjects = listOf(project("/Volumes/Dev/other", "other")),
            targetUsableAgents = targetAgents,
            prevAgentExplicit = false,
            targetDefaultAgentId = "antigravity",
            targetDisabledAgentIds = setOf("antigravity"),
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )
        assertTrue(fallbackOnTarget.noProject)
        assertNull(fallbackOnTarget.projectPath)
        assertEquals("claude-code", fallbackOnTarget.agentId)
        assertFalse(fallbackOnTarget.agentNeedsChoice)
        assertFalse(fallbackOnTarget.agentUserSelected)
    }

    @Test
    fun crossComputerSwitch_explicitHarnessMatchPrefersTargetHostDefaultAndRecoversFromClearedAgent() {
        val targetAgents = listOf(
            agent("antigravity", "Google Antigravity", isDefault = true),
            agent("antigravity~skauto", "skauto", isDefault = false),
            agent("claude-code", "Claude Code", isDefault = true),
        )

        // Explicit custom profile from same harness matches target's configured default in that harness.
        val matchedHarnessDefault = resolveCrossComputerSwitch(
            prevNoProject = false,
            prevProjectPath = "/Users/me/work/kettu",
            prevProjectName = "kettu",
            prevAgentId = "antigravity~work",
            prevAgentName = "Work Antigravity",
            targetHostName = "Mac Studio",
            targetProjects = listOf(project("/Volumes/Dev/kettu", "kettu")),
            targetUsableAgents = targetAgents,
            prevAgentExplicit = true,
            targetDefaultAgentId = "antigravity~skauto",
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )
        assertEquals("antigravity~skauto", matchedHarnessDefault.agentId)
        assertTrue(matchedHarnessDefault.agentUserSelected)
        assertFalse(matchedHarnessDefault.agentNeedsChoice)

        // Switching from a host with no selected agent (e.g., agentNeedsChoice) adopts target default.
        val fromClearedAgent = resolveCrossComputerSwitch(
            prevNoProject = false,
            prevProjectPath = null,
            prevProjectName = null,
            prevAgentId = null,
            prevAgentName = null,
            targetHostName = "Mac Studio",
            targetProjects = listOf(project("/Volumes/Dev/kettu", "kettu", lastOpenedAt = 10.0)),
            targetUsableAgents = targetAgents,
            prevAgentExplicit = false,
            targetDefaultAgentId = "antigravity~skauto",
            formatProjectMissing = { p, h -> "$p missing on $h" },
            formatAgentMissing = { a, h -> "$a missing on $h" },
        )
        assertEquals("/Volumes/Dev/kettu", fromClearedAgent.projectPath)
        assertEquals("antigravity~skauto", fromClearedAgent.agentId)
        assertFalse(fromClearedAgent.agentNeedsChoice)
        assertFalse(fromClearedAgent.agentUserSelected)
    }
}
