package cn.sparkon.tutti.ui.hosts

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.push.NotificationChoices

class OptimisticOverlayStateTest {

    @Test
    fun `toggling one setting updates effective state immediately without marking sibling keys pending`() {
        val initial = HostSettings(
            general = HostSettings.General(
                sessionTitles = true,
                promptSuggestions = true,
                lightModel = HostSettings.LightModel.Small,
            ),
        )
        val state0 = OptimisticOverlayState(initial)

        val (state1, token1) = state0.begin("lightModel") { cur ->
            cur.copy(general = cur.general.copy(lightModel = HostSettings.LightModel.Session))
        }

        assertEquals(HostSettings.LightModel.Session, state1.effective.general.lightModel)
        assertTrue(state1.effective.general.sessionTitles)
        assertTrue(state1.effective.general.promptSuggestions == true)
        assertTrue(state1.isPending("lightModel"))
        assertFalse(state1.isPending("sessionTitles"))
        assertFalse(state1.isPending("promptSuggestions"))

        val updated = initial.copy(
            general = initial.general.copy(lightModel = HostSettings.LightModel.Session),
        )
        val state2 = state1.commit("lightModel", token1, updated)
        assertFalse(state2.hasPending)
        assertEquals(HostSettings.LightModel.Session, state2.effective.general.lightModel)
    }

    @Test
    fun `concurrent mutations on two switches do not snap back when first RPC commits early`() {
        val initial = HostSettings(
            general = HostSettings.General(
                sessionTitles = true,
                promptSuggestions = true,
            ),
        )
        var state = OptimisticOverlayState(initial)

        val (s1, tokenA) = state.begin("sessionTitles") { cur ->
            cur.copy(general = cur.general.copy(sessionTitles = false))
        }
        state = s1

        val (s2, tokenB) = state.begin("promptSuggestions") { cur ->
            cur.copy(general = cur.general.copy(promptSuggestions = false))
        }
        state = s2

        assertFalse(state.effective.general.sessionTitles)
        assertEquals(false, state.effective.general.promptSuggestions)

        // First RPC completes with a snapshot that does not yet reflect the second toggle.
        val serverAfterA = initial.copy(
            general = initial.general.copy(sessionTitles = false, promptSuggestions = true),
        )
        state = state.commit("sessionTitles", tokenA, serverAfterA)

        // Second switch stays optimistically false without snapping back to true.
        assertFalse(state.isPending("sessionTitles"))
        assertTrue(state.isPending("promptSuggestions"))
        assertFalse(state.effective.general.sessionTitles)
        assertEquals(false, state.effective.general.promptSuggestions)

        val serverAfterB = serverAfterA.copy(
            general = serverAfterA.general.copy(promptSuggestions = false),
        )
        state = state.commit("promptSuggestions", tokenB, serverAfterB)
        assertFalse(state.hasPending)
        assertFalse(state.effective.general.sessionTitles)
        assertEquals(false, state.effective.general.promptSuggestions)
    }

    @Test
    fun `rapid double toggle on same key keeps newer intent across stale commit and rollback`() {
        val initial = HostSettings(general = HostSettings.General(sessionTitles = false))
        var state = OptimisticOverlayState(initial)

        val (s1, token1) = state.begin("sessionTitles") { cur ->
            cur.copy(general = cur.general.copy(sessionTitles = true))
        }
        state = s1
        assertTrue(state.effective.general.sessionTitles)

        val (s2, token2) = state.begin("sessionTitles") { cur ->
            cur.copy(general = cur.general.copy(sessionTitles = false))
        }
        state = s2
        assertFalse(state.effective.general.sessionTitles)

        // Stale first RPC settles as true; newer intent (token2 = false) must still win.
        val serverAfterFirst = initial.copy(general = initial.general.copy(sessionTitles = true))
        state = state.commit("sessionTitles", token1, serverAfterFirst)
        assertTrue(state.isPending("sessionTitles"))
        assertFalse(state.effective.general.sessionTitles)

        // Stale rollback of token1 must also leave token2 untouched.
        state = state.rollback("sessionTitles", token1)
        assertTrue(state.isPending("sessionTitles"))
        assertFalse(state.effective.general.sessionTitles)

        // Final RPC settles as false.
        val serverAfterSecond = initial.copy(general = initial.general.copy(sessionTitles = false))
        state = state.commit("sessionTitles", token2, serverAfterSecond)
        assertFalse(state.hasPending)
        assertFalse(state.effective.general.sessionTitles)
    }

    @Test
    fun `rollback reverts only failed key and preserves unrelated in-flight overlays`() {
        val initial = HostSettings(
            general = HostSettings.General(sessionTitles = true),
            git = HostSettings.Git(backgroundFetch = true),
        )
        var state = OptimisticOverlayState(initial)

        val (s1, tokenA) = state.begin("sessionTitles") { cur ->
            cur.copy(general = cur.general.copy(sessionTitles = false))
        }
        state = s1

        val (s2, tokenB) = state.begin("backgroundFetch") { cur ->
            cur.copy(git = cur.git.copy(backgroundFetch = false))
        }
        state = s2

        state = state.rollback("sessionTitles", tokenA)

        assertTrue(state.effective.general.sessionTitles)
        assertFalse(state.effective.git.backgroundFetch)
        assertFalse(state.isPending("sessionTitles"))
        assertTrue(state.isPending("backgroundFetch"))

        val updated = initial.copy(git = initial.git.copy(backgroundFetch = false))
        state = state.commit("backgroundFetch", tokenB, updated)
        assertFalse(state.hasPending)
        assertTrue(state.effective.general.sessionTitles)
        assertFalse(state.effective.git.backgroundFetch)
    }

    @Test
    fun `out-of-band server snapshot preserves pending overlays without flicker`() {
        val initial = HostSettings(
            general = HostSettings.General(sessionTitles = true, promptSuggestions = true),
            usage = HostSettings.Usage(fromComputer = false),
        )
        val (pending, _) = OptimisticOverlayState(initial).begin("sessionTitles") { cur ->
            cur.copy(general = cur.general.copy(sessionTitles = false))
        }

        val remoteBroadcast = initial.copy(usage = HostSettings.Usage(fromComputer = true))
        val merged = pending.onServerSnapshot(remoteBroadcast)

        assertFalse(merged.effective.general.sessionTitles)
        assertTrue(merged.effective.usage.fromComputer)
    }

    @Test
    fun `overlapping master and child notification overlays apply in user tap order`() {
        val initial = NotificationChoices(
            permission = true,
            turnEnded = true,
            errors = true,
            routines = true,
        )
        var state = OptimisticOverlayState(initial)

        val (s1, _) = state.begin("master") { cur ->
            cur.copy(permission = false, turnEnded = false, errors = false, routines = false)
        }
        state = s1

        val (s2, _) = state.begin("permission") { cur ->
            cur.copy(permission = true)
        }
        state = s2

        assertTrue(state.effective.permission)
        assertFalse(state.effective.turnEnded)
        assertFalse(state.effective.errors)
        assertFalse(state.effective.routines)
    }

    @Test
    fun `effectiveOver overlays in-flight toggle onto external parameter value`() {
        val (overlay, token) = OptimisticOverlayState<Double?>(null).begin("verboseUntil") { 12345.0 }
        assertEquals(12345.0, overlay.effectiveOver(null))
        assertEquals(12345.0, overlay.effectiveOver(999.0))

        val cleared = overlay.commit("verboseUntil", token, 12345.0)
        assertEquals(999.0, cleared.effectiveOver(999.0))
    }
}
