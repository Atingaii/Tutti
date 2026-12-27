package cn.sparkon.tutti.ui.bots

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.artifacts.ArtifactExportFormat
import cn.sparkon.tutti.ui.artifacts.ArtifactSortKey
import cn.sparkon.tutti.ui.artifacts.exportFormatsForKind
import cn.sparkon.tutti.ui.artifacts.sanitizeExportFileName
import cn.sparkon.tutti.ui.artifacts.sortArtifactsList
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactSummary

class BotAVAndPagesStateLogicTest {

    @Test
    fun botStatusCapsuleFollowsStrictPriorityOrder() {
        assertEquals(
            BotStatusCapsuleState.Offline,
            resolveBotStatusCapsule(online = false, paused = true, waitingCount = 3, activeCount = 2),
        )
        assertEquals(
            BotStatusCapsuleState.Paused,
            resolveBotStatusCapsule(online = true, paused = true, waitingCount = 3, activeCount = 2),
        )
        assertEquals(
            BotStatusCapsuleState.Waiting(3),
            resolveBotStatusCapsule(online = true, paused = false, waitingCount = 3, activeCount = 2),
        )
        assertEquals(
            BotStatusCapsuleState.Working(2),
            resolveBotStatusCapsule(online = true, paused = false, waitingCount = 0, activeCount = 2),
        )
        assertEquals(
            BotStatusCapsuleState.Idle,
            resolveBotStatusCapsule(online = true, paused = false, waitingCount = 0, activeCount = 0),
        )
    }

    @Test
    fun botSettingsAnchorMapsLegacyTabsToUnifiedSections() {
        assertEquals(BotSettingsAnchor.Role, BotSettingsAnchor.fromInitialTab(BotSettingsTab.Brain))
        assertEquals(BotSettingsAnchor.Access, BotSettingsAnchor.fromInitialTab(BotSettingsTab.Access))
        assertEquals(BotSettingsAnchor.WhoCanCall, BotSettingsAnchor.fromInitialTab(BotSettingsTab.Triggers))
        assertEquals(BotSettingsAnchor.Computer, BotSettingsAnchor.fromInitialTab(BotSettingsTab.System))
    }

    @Test
    fun extractRoleFirstSentenceSkipsGenericHeadingsAndStopsAtPunctuation() {
        val md = """
            # Role
            - **Monitors CI failures** across core repos. Opens draft PRs with minimal fixes.
            ## Delivery
            Push to feature branches only.
        """.trimIndent()
        assertEquals(
            "Monitors CI failures across core repos.",
            extractRoleFirstSentence(md, botName = "BuildBot", fallbackDescription = "Fallback"),
        )

        val zhMd = "# 助手\n负责每日代码巡检与构建告警排查。支持自动汇总周报。"
        assertEquals(
            "负责每日代码巡检与构建告警排查。",
            extractRoleFirstSentence(zhMd, botName = "助手", fallbackDescription = "Fallback"),
        )

        val dottedToken = "Maintains ROLE.md and v2.0 builds. Reports failures."
        assertEquals(
            "Maintains ROLE.md and v2.0 builds.",
            extractRoleFirstSentence(dottedToken, botName = "Bot"),
        )

        assertEquals(
            "Fallback summary",
            extractRoleFirstSentence("", botName = "Kettu", fallbackDescription = "  Fallback summary  "),
        )
    }

    @Test
    fun artifactExportAndSortHelpersWorkDeterministically() {
        assertEquals(listOf(ArtifactExportFormat.PDF), exportFormatsForKind(ArtifactKind.WEB))
        assertEquals(listOf(ArtifactExportFormat.PDF), exportFormatsForKind(ArtifactKind.CANVAS))
        assertEquals(
            listOf(ArtifactExportFormat.WORD, ArtifactExportFormat.MARKDOWN),
            exportFormatsForKind(ArtifactKind.DOCUMENT),
        )
        assertEquals(listOf(ArtifactExportFormat.POWERPOINT), exportFormatsForKind(ArtifactKind.SLIDES))
        assertEquals(emptyList<ArtifactExportFormat>(), exportFormatsForKind(ArtifactKind.UNKNOWN))

        assertEquals("Q2-Report.pdf", sanitizeExportFileName("Q2/Report", "pdf"))
        assertEquals("spec.md", sanitizeExportFileName("spec.md", "md"))
        assertEquals("artifact.docx", sanitizeExportFileName("   ", "docx"))

        val a = "h1" to ArtifactSummary(id = "a", title = "Beta", project = "/p", updatedAt = 100.0)
        val b = "h1" to ArtifactSummary(id = "b", title = "Alpha", project = "/p", updatedAt = 300.0)
        val c = "h1" to ArtifactSummary(id = "c", title = "Gamma", project = "/p", updatedAt = 200.0)

        val byOpened = sortArtifactsList(
            items = listOf(a, b, c),
            sortKey = ArtifactSortKey.RECENTLY_OPENED,
            openedTimestamps = mapOf("h1/a" to 900L),
        )
        assertEquals(listOf("a", "b", "c"), byOpened.map { it.second.id })

        val byUpdated = sortArtifactsList(
            items = listOf(a, b, c),
            sortKey = ArtifactSortKey.RECENTLY_UPDATED,
            openedTimestamps = emptyMap(),
        )
        assertEquals(listOf("b", "c", "a"), byUpdated.map { it.second.id })

        val byName = sortArtifactsList(
            items = listOf(a, b, c),
            sortKey = ArtifactSortKey.NAME,
            openedTimestamps = emptyMap(),
        )
        assertEquals(listOf("b", "a", "c"), byName.map { it.second.id })
    }
}
