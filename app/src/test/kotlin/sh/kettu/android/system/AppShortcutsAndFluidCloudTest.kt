package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.share.SharedLinkPreview
import cn.sparkon.tutti.share.buildSharedDraftText
import cn.sparkon.tutti.share.extractSharedLinkPreview
import cn.sparkon.tutti.share.selectableShareAgents
import cn.sparkon.tutti.ui.settings.FluidCloudPreviewTab
import cn.sparkon.tutti.ui.settings.resolveFluidCloudPreviewSpec
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ExternalNavigationPlanner
import sh.kettu.kit.model.ExternalShortcutDestination
import sh.kettu.kit.push.HostAttention

class AppShortcutsAndFluidCloudTest {

    @Test
    fun `dynamic shortcut specs include waiting count and parse back to canonical destinations`() {
        val specs = AppShortcutsController.buildSpecs(waitingCount = 3, hasPairedHosts = true)
        assertEquals(4, specs.size)
        assertEquals(
            listOf(
                ExternalNavigationPlanner.SHORTCUT_REQUESTS,
                ExternalNavigationPlanner.SHORTCUT_NEW_SESSION,
                ExternalNavigationPlanner.SHORTCUT_SEARCH,
                ExternalNavigationPlanner.SHORTCUT_USAGE,
            ),
            specs.map { it.id },
        )
        assertTrue(specs[0].shortLabel.contains("3"))

        val destinations = specs.map { ExternalNavigationPlanner.parseShortcutDestination(it.deepLinkUri) }
        assertEquals(
            listOf(
                ExternalShortcutDestination.Requests,
                ExternalShortcutDestination.NewSession(),
                ExternalShortcutDestination.Search(),
                ExternalShortcutDestination.Usage(),
            ),
            destinations,
        )
    }

    @Test
    fun `dynamic shortcut specs swap Usage for Scan a pairing code when no computer is paired`() {
        val specs = AppShortcutsController.buildSpecs(waitingCount = 0, hasPairedHosts = false)
        assertEquals(ExternalNavigationPlanner.SHORTCUT_SCAN_PAIR, specs[3].id)
        assertEquals(
            ExternalShortcutDestination.ScanPairingCode,
            ExternalNavigationPlanner.parseShortcutDestination(specs[3].deepLinkUri),
        )
        assertFalse(specs[0].shortLabel.contains("("))
    }

    @Test
    fun `Fluid Cloud WAITING preview aligns waiting count and switches Allow once to Open when biometric required`() {
        val normal = resolveFluidCloudPreviewSpec(
            tab = FluidCloudPreviewTab.WAITING,
            redacted = false,
            requireBiometricForAllow = false,
            isChinese = false,
        )
        assertEquals("3 need you", normal.title)
        assertEquals("3 wait", normal.capsuleText)
        assertTrue(normal.showApprovalActions)
        assertTrue(normal.showAllowOnceAction)
        assertFalse(normal.showOpenAction)

        val biometric = resolveFluidCloudPreviewSpec(
            tab = FluidCloudPreviewTab.WAITING,
            redacted = false,
            requireBiometricForAllow = true,
            isChinese = false,
        )
        assertTrue(biometric.showApprovalActions)
        assertFalse(biometric.showAllowOnceAction)
        assertTrue(biometric.showOpenAction)

        val redacted = resolveFluidCloudPreviewSpec(
            tab = FluidCloudPreviewTab.WAITING,
            redacted = true,
            requireBiometricForAllow = false,
            isChinese = false,
        )
        assertEquals("3 need you", redacted.title)
        assertFalse(redacted.showApprovalActions)
        assertFalse(redacted.showAllowOnceAction)
    }

    @Test
    fun `Live Updates multi-waiting state exposes Deny and Allow once plus View all requests`() {
        val state = LiveUpdateState(
            phase = LiveUpdatePhase.WAITING,
            waitingRequestCount = 3,
            runningSessionCount = 1,
            leadHostId = "h1",
            leadHostName = "MacBook Pro",
            leadSessionId = "s1",
            leadTitle = "Fix midnight streak reset",
            leadAgentId = "claude-code",
            leadAgentName = "Claude Code",
            leadDenyRequestId = "req-1",
            leadAllowOnce = HostAttention.AllowOnce(
                requestId = "req-1",
                optionId = "allow_once",
            ),
            leadApprovalIsDestructive = false,
            redacted = false,
            requireBiometricForAllow = false,
        )
        val actions = resolveLiveNotificationActions(state)
        val approval = actions as LiveNotificationActionsSpec.Approval
        assertEquals("req-1", approval.requestId)
        assertEquals("allow_once", approval.optionId)
        assertTrue(approval.allowOnceEnabled)
        assertFalse(approval.openActionEnabled)
        assertTrue(approval.openOverviewEnabled)
    }

    @Test
    fun `Live Updates destructive waiting request keeps Deny and replaces Allow once with Open`() {
        val state = LiveUpdateState(
            phase = LiveUpdatePhase.WAITING,
            waitingRequestCount = 1,
            runningSessionCount = 0,
            leadHostId = "h1",
            leadHostName = "MacBook Pro",
            leadSessionId = "s1",
            leadTitle = "Clean workspace",
            leadDenyRequestId = "req-2",
            leadAllowOnce = null,
            leadApprovalIsDestructive = true,
            redacted = false,
            requireBiometricForAllow = false,
        )
        val actions = resolveLiveNotificationActions(state)
        val approval = actions as LiveNotificationActionsSpec.Approval
        assertEquals("req-2", approval.requestId)
        assertFalse(approval.allowOnceEnabled)
        assertTrue(approval.openActionEnabled)
        assertFalse(approval.openOverviewEnabled)
    }

    @Test
    fun `Share link preview extracts standalone URL and merges user note cleanly`() {
        val preview = extractSharedLinkPreview(
            rawText = "https://blog.example.com/streaks-midnight/",
            subject = "Why streaks break at midnight",
        )
        assertNotNull(preview)
        assertEquals("Why streaks break at midnight", preview!!.title)
        assertEquals("blog.example.com/streaks-midnight", preview.subtitle)

        assertEquals(
            "Use this for the midnight case\nhttps://blog.example.com/streaks-midnight/",
            buildSharedDraftText("Use this for the midnight case", preview),
        )
        assertEquals(
            "https://blog.example.com/streaks-midnight/",
            buildSharedDraftText("   ", preview),
        )
        assertNull(extractSharedLinkPreview("Some plain note text", "Subject"))
        assertEquals(
            "Plain note",
            buildSharedDraftText("  Plain note ", null),
        )
        assertEquals(
            "https://blog.example.com/streaks-midnight/",
            buildSharedDraftText(
                "https://blog.example.com/streaks-midnight/",
                SharedLinkPreview("https://blog.example.com/streaks-midnight/", "t", "s"),
            ),
        )
    }

    @Test
    fun `selectableShareAgents filters disabled, hidden, and uninstalled agents`() {
        val agents = listOf(
            AgentStatus(id = "claude-code", name = "Claude Code", state = "ready", isDefault = true),
            AgentStatus(id = "codex", name = "Codex", state = "ready", disabled = true),
            AgentStatus(id = "gemini", name = "Gemini CLI", state = "uninstalled", uninstalled = true),
            AgentStatus(id = "pi", name = "Pi", state = "ready", hidden = true),
        )
        val filtered = selectableShareAgents(agents)
        assertEquals(listOf("claude-code"), filtered.map { it.id })
    }
}
