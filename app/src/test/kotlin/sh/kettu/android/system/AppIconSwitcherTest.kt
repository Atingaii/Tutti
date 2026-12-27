package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.system.KettuAppIcon.Default
import cn.sparkon.tutti.system.KettuAppIcon.Ink
import cn.sparkon.tutti.system.KettuAppIcon.Paper

class AppIconSwitcherTest {
    private class Entries(vararg on: KettuAppIcon, override var chosen: KettuAppIcon? = null) : LauncherEntries {
        val on = on.toMutableSet()

        override fun isOn(icon: KettuAppIcon) = icon in on

        override fun turn(icon: KettuAppIcon, on: Boolean) {
            if (on) this.on.add(icon) else this.on.remove(icon)
        }
    }

    @Test
    fun `the old entry stays on while the app is on screen`() {
        val entries = Entries(Default)
        entries.choose(Ink)
        assertEquals(setOf(Default, Ink), entries.on)
        assertEquals(Ink, entries.current())

        // Off screen, only the new one is left.
        assertTrue(entries.turnOffOthers())
        assertEquals(setOf(Ink), entries.on)
        assertEquals(Ink, entries.current())
    }

    @Test
    fun `the last of several choices is the one that stays`() {
        val entries = Entries(Default)
        entries.choose(Ink)
        entries.choose(Paper)
        assertEquals(Paper, entries.current())
        entries.turnOffOthers()
        assertEquals(setOf(Paper), entries.on)

        entries.choose(Ink)
        entries.choose(Paper)
        entries.turnOffOthers()
        assertEquals(setOf(Paper), entries.on)
    }

    @Test
    fun `at a start one entry is on`() {
        // The app went away before the old entry was turned off.
        val left = Entries(Default, Ink, chosen = Ink)
        assertTrue(left.turnOffOthers(except = Ink))
        assertEquals(setOf(Ink), left.on)

        val none = Entries()
        assertTrue(none.turnOffOthers())
        assertEquals(setOf(Default), none.on)

        // An install from before the choice was kept.
        val before = Entries(Paper)
        assertTrue(before.turnOffOthers(except = Paper))
        assertEquals(setOf(Paper), before.on)
        assertEquals(Paper, before.current())
    }

    @Test
    fun `a start from an old entry does not turn that one off under the app`() {
        val entries = Entries(Default, Ink, Paper, chosen = Ink)
        assertFalse(entries.turnOffOthers(except = Default))
        assertEquals(setOf(Default, Ink), entries.on)
        assertTrue(entries.turnOffOthers())
        assertEquals(setOf(Ink), entries.on)
    }
}
