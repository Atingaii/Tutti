package cn.sparkon.tutti.theme

import androidx.compose.ui.graphics.Color
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.HostThemes
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.KettuThemeConstants
import sh.kettu.kit.model.KettuThemeDefinition
import sh.kettu.kit.model.KettuThemeVariant

class ThemeEngineTest {

    private class MemoryPersistence : ThemePersistence {
        private val data = HashMap<String, String>()
        override fun getString(key: String): String? = data[key]
        override fun putString(key: String, value: String?) {
            if (value == null) data.remove(key) else data[key] = value
        }
    }

    private fun sampleNordTheme(): InstalledTheme = InstalledTheme(
        id = "nord",
        theme = KettuThemeDefinition(
            name = "Nord",
            author = "Arctic",
            version = "1.0.0",
            light = KettuThemeVariant(
                colors = mapOf(
                    "bg-app" to "#eceff4",
                    "bg-surface" to "#e5e9f0",
                    "text-primary" to "#2e3440",
                    "attention" to "#5e81ac",
                    "success" to "#a3be8c",
                ),
            ),
            dark = KettuThemeVariant(
                colors = mapOf(
                    "bg-app" to "#2e3440",
                    "bg-surface" to "#3b4252",
                    "text-primary" to "#eceff4",
                    "control-on" to "#88c0d0",
                    "switch-on" to "#81a1c1",
                ),
            ),
        ),
    )

    @Test
    fun builtinThemePreservesDefaultKettuLightAndDarkPalette() {
        val store = ThemeStore(MemoryPersistence())
        assertTrue(store.state.value.isDefaultTheme)
        assertEquals("Kettu", store.state.value.activeThemeName)
        assertEquals(LightKettuColors, store.state.value.resolveColors(isDark = false))
        assertEquals(DarkKettuColors, store.state.value.resolveColors(isDark = true))
        // Built-in switches stay exact Kettu blue.
        assertEquals(Color(0xFF3C85E9), store.state.value.resolveColors(isDark = false).switchOn)
        assertEquals(Color(0xFF4D8DFF), store.state.value.resolveColors(isDark = true).switchOn)
    }

    @Test
    fun selectingInstalledThemeAppliesLightDarkTokensPersistsAndResets() {
        val persistence = MemoryPersistence()
        val store = ThemeStore(persistence)
        val nord = sampleNordTheme()

        store.applyHostThemesSnapshot(HostThemes(installed = listOf(nord)), hostId = "h1", hostName = "Studio Mac")
        store.select("nord")

        assertFalse(store.state.value.isDefaultTheme)
        assertEquals("Nord", store.state.value.activeThemeName)
        assertEquals("Studio Mac", store.state.value.sourceHostName)

        val light = store.state.value.resolveColors(isDark = false)
        assertEquals(Color(0xFFECEFF4), light.app)
        assertEquals(Color(0xFFE5E9F0), light.card)
        assertEquals(Color(0xFF2E3440), light.ink)
        // Fallback chain: switch-on -> control-on -> attention.
        assertEquals(Color(0xFF5E81AC), light.control)
        assertEquals(Color(0xFF5E81AC), light.switchOn)
        // Brand fox color stays invariant.
        assertEquals(LightKettuColors.fox, light.fox)

        val dark = store.state.value.resolveColors(isDark = true)
        assertEquals(Color(0xFF2E3440), dark.app)
        assertEquals(Color(0xFF3B4252), dark.card)
        assertEquals(Color(0xFF88C0D0), dark.control)
        assertEquals(Color(0xFF81A1C1), dark.switchOn)

        // Fresh ThemeStore instance reloads persisted theme selection & cache across restart.
        val restored = ThemeStore(persistence)
        assertEquals("nord", restored.state.value.selectedId)
        assertEquals("Nord", restored.state.value.activeThemeName)
        assertEquals(Color(0xFF2E3440), restored.state.value.resolveColors(isDark = true).app)

        // Reset restores built-in Kettu immediately.
        restored.resetToDefault()
        assertEquals(KettuThemeConstants.BUILTIN_ID, restored.state.value.selectedId)
        assertNull(restored.state.value.activeInstalledTheme)
        assertEquals(DarkKettuColors, restored.state.value.resolveColors(isDark = true))
    }

    @Test
    fun removingSelectedThemeFromHostFallsBackToBuiltinKettu() {
        val store = ThemeStore(MemoryPersistence())
        store.applyHostThemesSnapshot(HostThemes(installed = listOf(sampleNordTheme())), hostId = "h1", hostName = "Mac")
        store.select("nord")
        assertEquals("nord", store.state.value.selectedId)

        // Host snapshot no longer contains "nord".
        store.applyHostThemesSnapshot(HostThemes.EMPTY, hostId = "h1", hostName = "Mac")
        assertEquals(KettuThemeConstants.BUILTIN_ID, store.state.value.selectedId)
        assertEquals(LightKettuColors, store.state.value.resolveColors(isDark = false))
    }

    @Test
    fun fontPreferencePersistsAcrossRestarts() {
        val persistence = MemoryPersistence()
        val store = ThemeStore(persistence)
        assertEquals(ThemeFontPreference.Default, store.state.value.fontPreference)

        store.setFontPreference(ThemeFontPreference.Serif)
        assertEquals(ThemeFontPreference.Serif, store.state.value.fontPreference)

        val restored = ThemeStore(persistence)
        assertEquals(ThemeFontPreference.Serif, restored.state.value.fontPreference)
    }
}
