package cn.sparkon.tutti.ui.hosts

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings

class HostRemoteAccessReadOnlyGuidanceTest {

    private val previousLocale = KettuStrings.currentLocale

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = previousLocale
    }

    @Test
    fun `host-only remote access guidance strings resolve cleanly in English and Simplified Chinese`() {
        val desktopHost = "Mac Studio"
        val daemonHost = "prod-box"

        val generators: List<(String, Boolean) -> String> = listOf(
            ::hostOnlyRemoteAccessGuidance,
            ::hostOnlyRelayGuidance,
            ::hostOnlyDirectGuidance,
            ::hostOnlyDevicesGuidance,
            ::hostOnlyRemoveOtherDeviceGuidance,
            ::hostOnlyResetGuidance,
        )

        for (generator in generators) {
            KettuStrings.currentLocale = "en"
            val enDesktop = generator(desktopHost, false)
            val enDaemon = generator(daemonHost, true)

            assertTrue(enDesktop.contains(desktopHost), "EN desktop guidance missing host name: $enDesktop")
            assertTrue(enDaemon.contains(daemonHost), "EN daemon guidance missing host name: $enDaemon")
            assertFalse(enDesktop.contains("%"), "EN desktop guidance leaked format specifier: $enDesktop")
            assertFalse(enDaemon.contains("%"), "EN daemon guidance leaked format specifier: $enDaemon")
            assertNotEquals(enDesktop.replace(desktopHost, "X"), enDaemon.replace(daemonHost, "X"))

            KettuStrings.currentLocale = "zh-CN"
            val zhDesktop = generator(desktopHost, false)
            val zhDaemon = generator(daemonHost, true)

            assertTrue(zhDesktop.contains(desktopHost), "ZH desktop guidance missing host name: $zhDesktop")
            assertTrue(zhDaemon.contains(daemonHost), "ZH daemon guidance missing host name: $zhDaemon")
            assertFalse(zhDesktop.contains("%"), "ZH desktop guidance leaked format specifier: $zhDesktop")
            assertFalse(zhDaemon.contains("%"), "ZH daemon guidance leaked format specifier: $zhDaemon")
            assertNotEquals(enDesktop, zhDesktop, "Missing Simplified Chinese translation for desktop guidance: $enDesktop")
            assertNotEquals(enDaemon, zhDaemon, "Missing Simplified Chinese translation for daemon guidance: $enDaemon")
            assertNotEquals(zhDesktop.replace(desktopHost, "X"), zhDaemon.replace(daemonHost, "X"))
        }

        // Verify explicit host-local Settings / CLI hints.
        KettuStrings.currentLocale = "en"
        assertTrue(hostOnlyRelayGuidance(desktopHost, isDaemon = false).contains("Settings › Remote access"))
        assertTrue(hostOnlyDirectGuidance(desktopHost, isDaemon = false).contains("Settings › Remote access"))
        assertTrue(hostOnlyResetGuidance(desktopHost, isDaemon = false).contains("Settings › Remote access"))
        assertTrue(hostOnlyDevicesGuidance(daemonHost, isDaemon = true).contains("kettu pair"))
        assertTrue(hostOnlyRemoveOtherDeviceGuidance(daemonHost, isDaemon = true).contains("kettu CLI"))

        KettuStrings.currentLocale = "zh-CN"
        assertTrue(hostOnlyRelayGuidance(desktopHost, isDaemon = false).contains("设置 › 远程访问"))
        assertTrue(hostOnlyDirectGuidance(desktopHost, isDaemon = false).contains("设置 › 远程访问"))
        assertTrue(hostOnlyResetGuidance(desktopHost, isDaemon = false).contains("设置 › 远程访问"))
        assertTrue(hostOnlyDevicesGuidance(daemonHost, isDaemon = true).contains("kettu pair"))
        assertTrue(hostOnlyRemoveOtherDeviceGuidance(daemonHost, isDaemon = true).contains("kettu 命令行"))
    }
}
