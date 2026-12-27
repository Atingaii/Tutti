package cn.sparkon.tutti.ui.settings

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.RelayDisplay
import sh.kettu.kit.account.AccountProfile
import sh.kettu.kit.account.SignedInAccount
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayPreference

class OfficialRelayRegionEntitlementTest {

    private val officialRow = RelayDisplay.ConnectionRegionRow(
        regionId = "sg",
        origin = "https://sg.relay.kettu.sh",
        name = "Singapore",
        pin = null,
        rtt = 38,
        inUse = false,
        group = RelayGroup.OFFICIAL,
    )

    private val communityRow = RelayDisplay.ConnectionRegionRow(
        regionId = "community-us",
        origin = "https://us.community.kettu.sh",
        name = "US West",
        pin = null,
        rtt = 112,
        inUse = false,
        group = RelayGroup.COMMUNITY,
    )

    private val legacyUngroupedRow = RelayDisplay.ConnectionRegionRow(
        regionId = "main",
        origin = "https://relay.kettu.sh",
        name = "Main relay",
        pin = null,
        rtt = 60,
        inUse = false,
        group = null,
    )

    @Test
    fun `free account locks Official Relay rows and blocks selection`() {
        val freeAccount = SignedInAccount(
            profile = AccountProfile(id = "u1", email = "free@example.com"),
            subscription = "none",
            relayGroups = listOf(RelayGroup.COMMUNITY),
        )
        val hasEntitlement = freeAccount.hasOfficialRelayEntitlement
        assertFalse(hasEntitlement)

        assertTrue(OfficialRelayRegionEntitlement.isRowLocked(officialRow, hasEntitlement))
        assertFalse(OfficialRelayRegionEntitlement.canSelectRow(officialRow, hasEntitlement))
        assertNull(OfficialRelayRegionEntitlement.nextPreferenceForTap(officialRow, hasEntitlement))

        // Previously persisted official selection is not shown as active when locked.
        assertFalse(
            OfficialRelayRegionEntitlement.isRowSelected(
                normalizedPreference = RelayPreference.Official("sg"),
                row = officialRow,
                hasOfficialEntitlement = hasEntitlement,
            ),
        )
    }

    @Test
    fun `free account can still select Community and ungrouped rows`() {
        val hasEntitlement = false

        assertFalse(OfficialRelayRegionEntitlement.isRowLocked(communityRow, hasEntitlement))
        assertTrue(OfficialRelayRegionEntitlement.canSelectRow(communityRow, hasEntitlement))
        assertEquals(
            RelayPreference.Official("community-us"),
            OfficialRelayRegionEntitlement.nextPreferenceForTap(communityRow, hasEntitlement),
        )
        assertTrue(
            OfficialRelayRegionEntitlement.isRowSelected(
                normalizedPreference = RelayPreference.Official("community-us"),
                row = communityRow,
                hasOfficialEntitlement = hasEntitlement,
            ),
        )

        assertFalse(OfficialRelayRegionEntitlement.isRowLocked(legacyUngroupedRow, hasEntitlement))
        assertEquals(
            RelayPreference.Official("main"),
            OfficialRelayRegionEntitlement.nextPreferenceForTap(legacyUngroupedRow, hasEntitlement),
        )
    }

    @Test
    fun `entitled Pro account unlocks Official Relay rows and allows selection`() {
        val proAccount = SignedInAccount(
            profile = AccountProfile(id = "u2", email = "pro@example.com"),
            subscription = "active",
            relayGroups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
        )
        val hasEntitlement = proAccount.hasOfficialRelayEntitlement
        assertTrue(hasEntitlement)

        assertFalse(OfficialRelayRegionEntitlement.isRowLocked(officialRow, hasEntitlement))
        assertTrue(OfficialRelayRegionEntitlement.canSelectRow(officialRow, hasEntitlement))
        assertEquals(
            RelayPreference.Official("sg"),
            OfficialRelayRegionEntitlement.nextPreferenceForTap(officialRow, hasEntitlement),
        )
        assertTrue(
            OfficialRelayRegionEntitlement.isRowSelected(
                normalizedPreference = RelayPreference.Official("sg"),
                row = officialRow,
                hasOfficialEntitlement = hasEntitlement,
            ),
        )
    }

    @Test
    fun `selectableRows filters out locked Official Relay nodes for free accounts`() {
        val allRows = listOf(officialRow, communityRow, legacyUngroupedRow)

        val freeSelectable = OfficialRelayRegionEntitlement.selectableRows(allRows, hasOfficialEntitlement = false)
        assertEquals(listOf(communityRow, legacyUngroupedRow), freeSelectable)

        val proSelectable = OfficialRelayRegionEntitlement.selectableRows(allRows, hasOfficialEntitlement = true)
        assertEquals(allRows, proSelectable)
    }

    @Test
    fun `locked row opacity matches approved 0_56f constant`() {
        assertEquals(0.56f, OfficialRelayRegionEntitlement.LOCKED_ROW_ALPHA, 0.0001f)
    }
}
