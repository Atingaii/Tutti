package cn.sparkon.tutti.ui.hosts

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.hostSettings
import sh.kettu.kit.client.updateHostSettings
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.HostSettingsPatch

class HostSettingsSwitcherStateTest {

    @Test
    fun `single paired computer disables switcher affordance`() {
        val resolution = resolveHostSettingsTarget(
            activeHostId = "host-mac",
            hosts = listOf(
                HostSettingsCandidate("host-mac", "MacBook Pro", "macOS", HostLinkVisual.Online),
            ),
        )

        assertEquals(HostSettingsActiveStatus.ONLINE, resolution.status)
        assertFalse(resolution.canSwitchHost)
        assertFalse(resolution.hasOtherOnlineHost)
        assertEquals(1, resolution.choices.size)
        assertTrue(resolution.choices[0].selected)
        assertTrue(resolution.choices[0].selectable)
        assertNull(resolution.choices[0].disabledReasonKey)
    }

    @Test
    fun `multiple computers list offline and connecting hosts as non-selectable with explicit reasons`() {
        val resolution = resolveHostSettingsTarget(
            activeHostId = "host-mac",
            hosts = listOf(
                HostSettingsCandidate("host-mac", "MacBook Pro", "macOS", HostLinkVisual.Online),
                HostSettingsCandidate("host-linux", "Ubuntu Workstation", "linux", HostLinkVisual.Online),
                HostSettingsCandidate("host-build", "build-01", "linux", HostLinkVisual.Offline),
                HostSettingsCandidate("host-reconn", "Studio Mac", "macOS", HostLinkVisual.Reconnecting),
                HostSettingsCandidate("host-failed", "Lab Box", "linux", HostLinkVisual.Failed),
            ),
        )

        assertEquals(HostSettingsActiveStatus.ONLINE, resolution.status)
        assertTrue(resolution.canSwitchHost)
        assertTrue(resolution.hasOtherOnlineHost)
        assertEquals(listOf("host-mac", "host-linux", "host-build", "host-reconn", "host-failed"), resolution.choices.map { it.hostId })

        val mac = resolution.choices[0]
        assertTrue(mac.selected)
        assertTrue(mac.selectable)
        assertNull(mac.disabledReasonKey)

        val linux = resolution.choices[1]
        assertFalse(linux.selected)
        assertTrue(linux.selectable)
        assertNull(linux.disabledReasonKey)

        val offline = resolution.choices[2]
        assertFalse(offline.selected)
        assertFalse(offline.selectable)
        assertNotNull(offline.disabledReasonKey)
        assertTrue(offline.disabledReasonKey!!.contains("Offline"))

        val reconnecting = resolution.choices[3]
        assertFalse(reconnecting.selected)
        assertFalse(reconnecting.selectable)
        assertNotNull(reconnecting.disabledReasonKey)
        assertTrue(reconnecting.disabledReasonKey!!.contains("Connecting"))

        val failed = resolution.choices[4]
        assertFalse(failed.selected)
        assertFalse(failed.selectable)
        assertNotNull(failed.disabledReasonKey)
        assertTrue(failed.disabledReasonKey!!.contains("Offline"))
    }

    @Test
    fun `active computer going offline mid-session reports OFFLINE and detects other online computers`() {
        val withFallback = resolveHostSettingsTarget(
            activeHostId = "host-mac",
            hosts = listOf(
                HostSettingsCandidate("host-mac", "MacBook Pro", "macOS", HostLinkVisual.Offline),
                HostSettingsCandidate("host-linux", "Ubuntu Workstation", "linux", HostLinkVisual.Online),
            ),
        )
        assertEquals(HostSettingsActiveStatus.OFFLINE, withFallback.status)
        assertTrue(withFallback.canSwitchHost)
        assertTrue(withFallback.hasOtherOnlineHost)
        assertTrue(withFallback.choices[0].selected)
        assertFalse(withFallback.choices[0].selectable)

        val noFallback = resolveHostSettingsTarget(
            activeHostId = "host-mac",
            hosts = listOf(
                HostSettingsCandidate("host-mac", "MacBook Pro", "macOS", HostLinkVisual.Offline),
                HostSettingsCandidate("host-build", "build-01", "linux", HostLinkVisual.Offline),
            ),
        )
        assertEquals(HostSettingsActiveStatus.OFFLINE, noFallback.status)
        assertTrue(noFallback.canSwitchHost)
        assertFalse(noFallback.hasOtherOnlineHost)
    }

    @Test
    fun `active computer removed mid-session allows switching when other hosts remain and disables when empty`() {
        val withRemaining = resolveHostSettingsTarget(
            activeHostId = "host-removed",
            hosts = listOf(
                HostSettingsCandidate("host-linux", "Ubuntu Workstation", "linux", HostLinkVisual.Online),
            ),
        )
        assertEquals(HostSettingsActiveStatus.REMOVED, withRemaining.status)
        assertTrue(withRemaining.canSwitchHost)
        assertTrue(withRemaining.hasOtherOnlineHost)
        assertTrue(withRemaining.choices.none { it.selected })

        val empty = resolveHostSettingsTarget(
            activeHostId = "host-removed",
            hosts = emptyList(),
        )
        assertEquals(HostSettingsActiveStatus.REMOVED, empty.status)
        assertFalse(empty.canSwitchHost)
        assertFalse(empty.hasOtherOnlineHost)
    }

    @Test
    fun `request guard drops stale reads and saves after switching computers and across return visits`() {
        val guard = HostSettingsRequestGuard("host-mac")
        val macLoad1 = guard.beginLoad()
        val macSave1 = guard.beginSave()

        assertTrue(guard.isCurrentLoad(macLoad1))
        assertTrue(guard.isCurrentHost(macSave1))

        // A newer reload on the same host supersedes an older slower load, without dropping saves.
        val macLoad2 = guard.beginLoad()
        assertFalse(guard.isCurrentLoad(macLoad1))
        assertTrue(guard.isCurrentLoad(macLoad2))
        assertTrue(guard.isCurrentHost(macSave1))

        // Switching to the same host is a no-op.
        assertFalse(guard.switchTo("host-mac"))
        assertTrue(guard.isCurrentLoad(macLoad2))
        assertTrue(guard.isCurrentHost(macSave1))

        // Switching to another computer invalidates all earlier loads and saves.
        assertTrue(guard.switchTo("host-linux"))
        assertFalse(guard.isCurrentLoad(macLoad2))
        assertFalse(guard.isCurrentHost(macSave1))
        assertFalse(guard.isCurrentHost("host-mac"))
        assertTrue(guard.isCurrentHost("host-linux"))

        val linuxLoad = guard.beginLoad()
        assertTrue(guard.isCurrentLoad(linuxLoad))

        // Switching back to host-mac advances epoch, so requests from the earlier visit stay invalid.
        assertTrue(guard.switchTo("host-mac"))
        assertFalse(guard.isCurrentLoad(macLoad1))
        assertFalse(guard.isCurrentLoad(macLoad2))
        assertFalse(guard.isCurrentHost(macSave1))
        assertFalse(guard.isCurrentLoad(linuxLoad))
    }

    @Test
    fun `late read and save from previous computer never overwrite or target newly selected computer`() = runTest {
        val gateMacRead = CompletableDeferred<Unit>()
        val gateMacSave = CompletableDeferred<Unit>()

        val macChannel = FixtureChannel()
        macChannel.handle("settings.get") {
            gateMacRead.await()
            KettuJson.parseToJsonElement("""{ "general": { "sessionTitles": true }, "terminal": { "shellPath": "/bin/zsh" } }""")
        }
        macChannel.handle("settings.update") {
            gateMacSave.await()
            KettuJson.parseToJsonElement("""{ "general": { "sessionTitles": false }, "terminal": { "shellPath": "/bin/zsh" } }""")
        }

        val linuxChannel = FixtureChannel()
        linuxChannel.respondJson(
            "settings.get",
            """{ "general": { "sessionTitles": false }, "terminal": { "shellPath": "/bin/bash" } }""",
        )

        val macClient = HostClient(macChannel)
        val linuxClient = HostClient(linuxChannel)

        val guard = HostSettingsRequestGuard("host-mac")
        var displayedSettings: HostSettings? = null

        val macLoadTicket = guard.beginLoad()
        val macSaveTicket = guard.beginSave()

        val lateMacRead = async {
            val loaded = macClient.hostSettings()
            if (guard.isCurrentLoad(macLoadTicket)) {
                displayedSettings = loaded
            }
        }
        val lateMacSave = async {
            val saved = macClient.updateHostSettings(HostSettingsPatch().sessionTitles(false))
            if (guard.isCurrentHost(macSaveTicket)) {
                displayedSettings = saved
            }
        }

        // User switches to Linux before Mac's read or save resolves.
        guard.switchTo("host-linux")
        val linuxLoadTicket = guard.beginLoad()
        val linuxLoaded = linuxClient.hostSettings()
        if (guard.isCurrentLoad(linuxLoadTicket)) {
            displayedSettings = linuxLoaded
        }

        // Now Mac's late read and save complete out of order.
        gateMacRead.complete(Unit)
        gateMacSave.complete(Unit)
        lateMacRead.await()
        lateMacSave.await()

        // Displayed settings must stay Linux's values, and Linux never received Mac's settings.update.
        assertEquals("/bin/bash", displayedSettings?.terminal?.shellPath)
        assertEquals(false, displayedSettings?.general?.sessionTitles)
        assertTrue(linuxChannel.recorded.none { it.method == "settings.update" })
        assertTrue(macChannel.recorded.any { it.method == "settings.update" })
    }
}
