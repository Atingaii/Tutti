package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.RemoteDesktopNoticeEffect.CLEAR
import sh.kettu.kit.model.RemoteDesktopNoticeEffect.KEEP
import sh.kettu.kit.model.RemoteDesktopNoticeEffect.SHOW
import sh.kettu.kit.model.RemoteDesktopNoticeEffect.SHOW_BRIEFLY

class RemoteDesktopNoticesTest {
    @Test
    fun `a cleared notice takes away only the one it belongs to`() {
        assertEquals(CLEAR, remoteDesktopNoticeEffect("uipi_blocked", "uipi_cleared", ""))
        assertEquals(CLEAR, remoteDesktopNoticeEffect("screen_saver_protected", "screen_saver_cleared", ""))
        assertEquals(CLEAR, remoteDesktopNoticeEffect("screen_locked", "screen_unlocked", ""))
        assertEquals(CLEAR, remoteDesktopNoticeEffect("display_waiting", "display_ready", ""))
        assertEquals(KEEP, remoteDesktopNoticeEffect("screen_locked", "display_ready", ""))
        assertEquals(KEEP, remoteDesktopNoticeEffect("from_a_newer_host", "display_ready", ""))
        assertEquals(KEEP, remoteDesktopNoticeEffect("permission_lost", "screen_saver_cleared", ""))
        assertEquals(KEEP, remoteDesktopNoticeEffect(null, "uipi_cleared", ""))
    }

    @Test
    fun `a notice is shown when there are words for it`() {
        assertEquals(SHOW, remoteDesktopNoticeEffect(null, "screen_saver_active", ""))
        assertEquals(SHOW, remoteDesktopNoticeEffect(null, "display_waiting", "Capture is set up again."))
        assertEquals(SHOW, remoteDesktopNoticeEffect("from_a_newer_host", "display_waiting", ""))
    }

    @Test
    fun `a picture ends only the wait for one`() {
        assertEquals(true, remoteDesktopNoticeEndsWithPicture("display_waiting"))
        for (code in listOf("screen_locked", "screen_saver_protected", "permission_lost", "from_a_newer_host", null)) {
            assertEquals(false, remoteDesktopNoticeEndsWithPicture(code))
        }
    }

    @Test
    fun `an unknown notice is shown for a while and never over a known one`() {
        assertEquals(SHOW_BRIEFLY, remoteDesktopNoticeEffect(null, "from_a_newer_host", "Something new."))
        assertEquals(SHOW_BRIEFLY, remoteDesktopNoticeEffect("from_a_newer_host", "another_new_one", "More."))
        assertEquals(KEEP, remoteDesktopNoticeEffect("uipi_blocked", "from_a_newer_host", "Something new."))
        assertEquals(KEEP, remoteDesktopNoticeEffect("display_waiting", "from_a_newer_host", "Something new."))
        assertEquals(KEEP, remoteDesktopNoticeEffect(null, "from_a_newer_host", ""))
    }
}
