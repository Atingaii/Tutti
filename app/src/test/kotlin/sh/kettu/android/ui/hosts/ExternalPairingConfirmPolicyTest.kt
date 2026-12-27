package cn.sparkon.tutti.ui.hosts

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ExternalPairingConfirmPolicyTest {

    @Test
    fun `external pairing links wait for explicit confirmation before starting`() {
        assertFalse(
            shouldAutoStartPairingLink(
                initialLink = "K7M9-P4X2",
                locked = false,
                confirmExternalLink = true,
                confirmed = false,
            ),
        )
        assertTrue(
            shouldAutoStartPairingLink(
                initialLink = "K7M9-P4X2",
                locked = false,
                confirmExternalLink = true,
                confirmed = true,
            ),
        )
        assertFalse(
            shouldAutoStartPairingLink(
                initialLink = "K7M9-P4X2",
                locked = true,
                confirmExternalLink = true,
                confirmed = true,
            ),
        )
    }

    @Test
    fun `in-app pairing links start immediately once unlocked`() {
        assertTrue(
            shouldAutoStartPairingLink(
                initialLink = "K7M9-P4X2",
                locked = false,
                confirmExternalLink = false,
                confirmed = false,
            ),
        )
        assertFalse(
            shouldAutoStartPairingLink(
                initialLink = null,
                locked = false,
                confirmExternalLink = false,
                confirmed = true,
            ),
        )
    }
}
