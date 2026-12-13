package cn.sparkon.tutti.ui.newsession

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Project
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
}
