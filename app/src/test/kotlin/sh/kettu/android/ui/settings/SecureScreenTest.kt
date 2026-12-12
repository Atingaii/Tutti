package cn.sparkon.tutti.ui.settings

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** Verifies screenshot protection window flag toggling and preference observation lifecycle. */
class SecureScreenTest {

    private class FakeSecureScreenWindow : SecureScreenWindow {
        var flagSecure: Boolean = false
        var allowsRecentsScreenshot: Boolean = true
        val actions = mutableListOf<String>()

        override fun addSecureFlag() {
            flagSecure = true
            actions += "add"
        }

        override fun clearSecureFlag() {
            flagSecure = false
            actions += "clear"
        }

        override fun setRecentsScreenshotEnabled(enabled: Boolean) {
            allowsRecentsScreenshot = enabled
            actions += "recents:$enabled"
        }
    }

    @Test
    fun `applySecureScreen enables FLAG_SECURE and disables recents screenshots when turned on`() {
        val window = FakeSecureScreenWindow()

        applySecureScreen(window, enabled = true)

        assertTrue(window.flagSecure)
        assertFalse(window.allowsRecentsScreenshot)
        assertEquals(listOf("add", "recents:false"), window.actions)
    }

    @Test
    fun `applySecureScreen clears FLAG_SECURE and allows recents screenshots when turned off`() {
        val window = FakeSecureScreenWindow()
        applySecureScreen(window, enabled = true)
        window.actions.clear()

        applySecureScreen(window, enabled = false)

        assertFalse(window.flagSecure)
        assertTrue(window.allowsRecentsScreenshot)
        assertEquals(listOf("clear", "recents:true"), window.actions)
    }

    @Test
    fun `observer syncs on start, reacts to setting changes, ignores unrelated keys, and stops cleanly`() {
        var stored = true
        val window = FakeSecureScreenWindow()
        var registeredListener: ((String?) -> Unit)? = null
        var registerCount = 0
        var unregisterCount = 0

        val observer = SecureScreenObserver(
            readEnabled = { stored },
            registerListener = { listener ->
                registerCount++
                registeredListener = listener
                val unregister: () -> Unit = {
                    unregisterCount++
                    if (registeredListener === listener) registeredListener = null
                }
                unregister
            },
            apply = { enabled -> applySecureScreen(window, enabled) },
        )

        // Initial creation sync applies FLAG_SECURE before the first frame.
        observer.sync()
        assertTrue(window.flagSecure)
        assertFalse(window.allowsRecentsScreenshot)
        assertEquals(0, registerCount)

        // Starting observes changes; calling start twice does not register a duplicate listener.
        observer.start()
        observer.start()
        assertEquals(1, registerCount)

        // Unrelated preference keys do not trigger redundant window flag updates.
        window.actions.clear()
        registeredListener?.invoke("otherKey")
        assertTrue(window.actions.isEmpty())

        // Turning the setting off clears FLAG_SECURE immediately.
        stored = false
        registeredListener?.invoke(KEY_FLAG_SECURE)
        assertFalse(window.flagSecure)
        assertTrue(window.allowsRecentsScreenshot)

        // Turning it back on re-applies FLAG_SECURE.
        stored = true
        registeredListener?.invoke(KEY_FLAG_SECURE)
        assertTrue(window.flagSecure)
        assertFalse(window.allowsRecentsScreenshot)

        // Clearing preferences (key == null) re-reads the fallback value (false).
        stored = false
        registeredListener?.invoke(null)
        assertFalse(window.flagSecure)
        assertTrue(window.allowsRecentsScreenshot)

        // Stopping unregisters the listener so later preference changes are ignored.
        observer.stop()
        assertEquals(1, unregisterCount)
        assertEquals(null, registeredListener)

        // Syncing on resume still reads the latest preference after stopping.
        stored = true
        observer.sync()
        assertTrue(window.flagSecure)
        assertFalse(window.allowsRecentsScreenshot)
    }
}
