package cn.sparkon.tutti.app

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.home.compactHeaderConnection
import cn.sparkon.tutti.ui.main.pickerConnection
import cn.sparkon.tutti.ui.main.shouldShowInlineAddComputerAction
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.ListedRegion
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayRegionService

class RelayDisplayWordingTest {

    private val previousLocale = KettuStrings.currentLocale

    @AfterEach
    fun restoreLocale() {
        KettuStrings.currentLocale = previousLocale
    }

    @Test
    fun `direct connections render Local network across RelayDisplay, picker, and Home header`() {
        KettuStrings.currentLocale = "en"
        val directHost = HostUiState(
            id = "h1",
            name = "MacBook Pro",
            linkVisual = HostLinkVisual.Online,
            reach = HostReach.Direct(DirectAddress("192.168.1.20", 47821)),
            usesKettuRelay = false,
        )

        assertEquals("Local network", RelayDisplay.formatHostRoutePill(directHost)?.label)
        assertEquals("Local network", RelayDisplay.formatHostListConnectionLine(directHost))
        assertEquals("Local network", RelayDisplay.formatHostDetailCurrentRoute(directHost))
        assertEquals("Local network", RelayDisplay.formatHostReachShort(directHost))
        assertEquals("Local network", RelayDisplay.formatHostReachLabel(directHost))
        assertEquals("Local network / VPN", RelayDisplay.formatHostAvailablePaths(directHost))
        assertEquals(
            "Local network",
            RelayDisplay.formatConnectionHostRoute(directHost, officialRelayOn = true, signedIn = true).detail,
        )
        assertEquals("Local network", directHost.pickerConnection())
        assertEquals("Local network", directHost.compactHeaderConnection())
    }

    @Test
    fun `official relay renders Official relay with localized region and never duplicates generic label`() {
        KettuStrings.currentLocale = "en"
        val tokyoOrigin = "https://jp-tyo.relay.kettu.sh"
        val snapshot = RelayRegionService.Snapshot(
            regions = listOf(
                ListedRegion(
                    id = "jp-tyo",
                    name = "Tokyo",
                    names = mapOf("en" to "Tokyo", "zh-CN" to "东京"),
                    origin = tokyoOrigin,
                ),
            ),
        )
        val relayedHost = HostUiState(
            id = "h2",
            name = "Mac Studio",
            linkVisual = HostLinkVisual.Online,
            reach = HostReach.Relay(origin = tokyoOrigin, region = "jp-tyo"),
            usesKettuRelay = true,
        )

        assertEquals("Official relay · Tokyo", relayedHost.pickerConnection(snapshot, Relay.MAIN))
        assertEquals("Official relay · Tokyo", relayedHost.compactHeaderConnection(snapshot, Relay.MAIN))
        assertEquals("Official relay · Tokyo", RelayDisplay.formatHostReachLabel(relayedHost, snapshot, Relay.MAIN))

        val unknownRegionHost = relayedHost.copy(
            reach = HostReach.Relay(origin = "https://198.51.100.10:24443", region = "node-abc12345"),
        )
        assertEquals("Official relay", unknownRegionHost.pickerConnection(RelayRegionService.Snapshot(), Relay.MAIN))
        assertEquals("Official relay", unknownRegionHost.compactHeaderConnection(RelayRegionService.Snapshot(), Relay.MAIN))
    }

    @Test
    fun `outdated computer shows Update Tutti to connect and inline Add a computer shows for 0 or 1 host`() {
        KettuStrings.currentLocale = "en"
        val outdatedHost = HostUiState(
            id = "h3",
            name = "Old Mac",
            linkVisual = HostLinkVisual.Failed,
            closingReason = ClosingReason.UPDATE_HOST,
        )
        assertEquals("Update Tutti to connect", outdatedHost.pickerConnection())

        assertTrue(shouldShowInlineAddComputerAction(0))
        assertTrue(shouldShowInlineAddComputerAction(1))
        assertFalse(shouldShowInlineAddComputerAction(2))
    }
}
