package cn.sparkon.tutti.ui.marketplace

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.McpTerminalRow

class McpTerminalSwitchTest {
    @Test
    fun `the switch asks with the plan in both directions`() {
        val off = McpTerminalRow(target = "claude-code", file = "~/.claude.json")
        assertEquals(TerminalSheetAction.TurnOn(off), terminalSwitchAction(off, on = true))
        val on = off.copy(on = true)
        assertEquals(TerminalSheetAction.TurnOff(on), terminalSwitchAction(on, on = false))
    }
}
