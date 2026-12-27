package sh.kettu.kit.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.TerminalFlow
import sh.kettu.kit.model.TerminalInfo
import java.nio.charset.StandardCharsets

/**
 * 终端 VT100/xterm/Windows ConPTY 仿真引擎与流协调器单元测试。
 *
 * 覆盖导致远程 Claude Code 等交互式 TUI 出现缺字、错乱、行重叠与错位的各类根因。
 */
class TerminalEmulatorTest {

    @Test
    fun `CUP HVP VPA CHA and relative cursor motions position rows accurately without overlap`() {
        val emu = TerminalEmulator(initialCols = 40, initialRows = 10)
        // Windows ConPTY 典型的绝对行列定位输出：不同行之间完全依赖 CSI row;col H
        emu.feed(
            "\u001B[1;1HRow1-Header" +
                "\u001B[3;5HRow3-Body" +
                "\u001B[5;1HRow5-Footer" +
                "\u001B[2d\u001B[3GRow2-Inserted" +
                "\u001B[1B\u001B[2DOK",
        )

        val lines = emu.plainLines()
        assertEquals("Row1-Header", lines[0])
        assertEquals("  Row2-Inserted", lines[1])
        assertEquals("    Row3-BodyOK", lines[2])
        assertEquals("", lines[3])
        assertEquals("Row5-Footer", lines[4])

        // 向上相对移动（CUU）与 CNL/CPL 局部改写不污染其他行
        emu.feed("\u001B[2A\u001B[1GTop1")
        assertEquals("Top1-Header", emu.plainLines()[0])
        assertEquals("  Row2-Inserted", emu.plainLines()[1])
    }

    @Test
    fun `LF preserves column while CR resets column and pendingWrap prevents extra blank lines`() {
        val emu = TerminalEmulator(initialCols = 20, initialRows = 6)
        // 单独 LF 不归零列：ConPTY/TUI 绘制竖列时依赖此语义
        emu.feed("AB\nCD")
        assertEquals("AB", emu.plainLines()[0])
        assertEquals("  CD", emu.plainLines()[1])

        // 写满行尾第 20 列紧跟 \r\n，因延迟换行（pendingWrap）不会多出空行
        emu.reset()
        emu.feed("12345678901234567890\r\nNEXT")
        assertEquals("12345678901234567890", emu.plainLines()[0])
        assertEquals("NEXT", emu.plainLines()[1])

        // 写满行尾紧跟普通字符才会触发自动换行
        emu.reset()
        emu.feed("12345678901234567890Z")
        assertEquals("12345678901234567890", emu.plainLines()[0])
        assertEquals("Z", emu.plainLines()[1])
    }

    @Test
    fun `ED EL ECH ICH DCH IL DL REP and DECSTBM scroll region work accurately`() {
        val emu = TerminalEmulator(initialCols = 20, initialRows = 6)

        // REP（CSI n b）重复上一打印字符：ConPTY 高频用于绘制横线或填充空格
        emu.feed("─\u001B[9b")
        assertEquals("──────────", emu.plainLines()[0])

        // EL mode 1（行首到光标含光标所在格）与 ECH（擦除 N 格不移动光标）
        emu.reset()
        emu.feed("ABCDEFGHIJ\u001B[1;4H\u001B[1K")
        assertEquals("    EFGHIJ", emu.plainLines()[0])
        emu.feed("\u001B[1;6H\u001B[2X!")
        assertEquals("    E! HIJ", emu.plainLines()[0])

        // ICH 插入空格、DCH 删除字符
        emu.reset()
        emu.feed("HELLO WORLD\u001B[1;6H\u001B[2@")
        assertEquals("HELLO   WORLD", emu.plainLines()[0])
        emu.feed("\u001B[1;6H\u001B[3P")
        assertEquals("HELLOWORLD", emu.plainLines()[0])

        // ED mode 2 清屏但保留光标位置（VT100 / ConPTY 语义）
        emu.reset()
        emu.feed("Line1\r\nLine2\u001B[2;4H\u001B[2JX")
        assertEquals("", emu.plainLines()[0])
        assertEquals("   X", emu.plainLines()[1])

        // DECSTBM 滚动区域：顶行与底行固定不动，仅中间 2..4 行滚动
        emu.reset()
        emu.feed(
            "\u001B[1;1HTOP-FIXED" +
                "\u001B[6;1HBOT-FIXED" +
                "\u001B[2;4r" +
                "\u001B[2;1HM1\r\nM2\r\nM3\r\nM4",
        )
        val lines = emu.plainLines()
        assertEquals("TOP-FIXED", lines[0])
        assertEquals("M2", lines[1])
        assertEquals("M3", lines[2])
        assertEquals("M4", lines[3])
        assertEquals("", lines[4])
        assertEquals("BOT-FIXED", lines[5])
    }

    @Test
    fun `charset designation ESC paren B or 0 and DCS APC OSC sequences do not leak garbage`() {
        val emu = TerminalEmulator(initialCols = 40, initialRows = 6)
        // 旧版解析器会把 ESC ( B 中的 'B' 漏打到屏幕上，也会把 DCS/APC 正文直接打印
        emu.feed(
            "\u001B(BHello" +
                "\u001B]0;Claude Code - Win\u0007" +
                "\u001B]8;;https://example.com\u001B\\ Link\u001B]8;;\u001B\\" +
                "\u001BP+q544e\u001B\\" +
                "\u001B_Gf=32;ignored\u001B\\" +
                "!\r\n" +
                "\u001B(0lqqqk\u001B(B",
        )

        val lines = emu.plainLines()
        assertEquals("Claude Code - Win", emu.windowTitle)
        assertEquals("Hello Link!", lines[0])
        assertEquals("┌───┐", lines[1])
    }

    @Test
    fun `private CSI extensions like modifyOtherKeys and Kitty keyboard never corrupt SGR style`() {
        val emu = TerminalEmulator(initialCols = 40, initialRows = 6)
        // Claude Code 会发送 CSI > 4;2 m（modifyOtherKeys）和 CSI > 1 u（Kitty Keyboard）
        // 旧版因剥离 '>' 而误触发 SGR 4（下划线）与 SGR 2（暗淡）
        emu.feed("\u001B[>4;2m\u001B[>1uPlain")

        val snap = emu.snapshot()
        val cellP = snap.lines[0][0]
        assertEquals("P", cellP.text)
        assertFalse(cellP.underline, "CSI > 4;2 m 不得误触发下划线")
        assertFalse(cellP.dim, "CSI > 4;2 m 不得误触发暗淡样式")

        // ITU 冒号子参数真彩色与下划线样式解析
        emu.feed("\u001B[1;4:3;38:2::217:119:87;48:5:236mHi\u001B[4:0;0mEnd")
        val after = emu.snapshot()
        val cellH = after.lines[0][5]
        assertEquals("H", cellH.text)
        assertTrue(cellH.bold)
        assertTrue(cellH.underline)
        assertEquals(TerminalEmulator.packRgb(217, 119, 87), cellH.fg)
        assertEquals(TerminalEmulator.xterm256Color(236), cellH.bg)

        val cellE = after.lines[0][7]
        assertEquals("E", cellE.text)
        assertFalse(cellE.bold)
        assertFalse(cellE.underline)
        assertEquals(TerminalCell.DEFAULT_COLOR, cellE.fg)

        // reset() 必须彻底归零 SGR 状态，避免重放或重连残留颜色/反色
        emu.feed("\u001B[7;31mDirty")
        emu.reset()
        emu.feed("Clean")
        val cleanCell = emu.snapshot().lines[0][0]
        assertFalse(cleanCell.inverse)
        assertEquals(TerminalCell.DEFAULT_COLOR, cleanCell.fg)
    }

    @Test
    fun `CJK wide chars box drawing emojis VS16 and ZWJ handle cell widths and collisions`() {
        val emu = TerminalEmulator(initialCols = 20, initialRows = 6)
        // 框线占 1 列，中文占 2 列，合起来 1 + 2*4 + 1 = 10 列
        emu.feed("│你好世界│")
        val snap = emu.snapshot()
        val row0 = snap.lines[0]
        assertEquals("│", row0[0].text)
        assertEquals(1, row0[0].width)
        assertEquals("你", row0[1].text)
        assertEquals(2, row0[1].width)
        assertTrue(row0[2].isContinuation)
        assertEquals("好", row0[3].text)
        assertEquals(2, row0[3].width)
        assertTrue(row0[4].isContinuation)
        assertEquals("│", row0[9].text)
        assertEquals(10, emu.cursorCol)

        // 覆盖宽字符右半续格（第 2 列）时必须清理左半格（第 1 列 '你'），不残留半字
        emu.feed("\u001B[1;3HX")
        val row0After = emu.snapshot().lines[0]
        assertEquals(" ", row0After[1].text)
        assertEquals(1, row0After[1].width)
        assertEquals("X", row0After[2].text)
        assertEquals("好", row0After[3].text)

        // 行尾只剩 1 列时写中文，自动整字折到下一行第 0 列
        emu.reset()
        emu.feed("1234567890123456789中A")
        val wrapSnap = emu.snapshot()
        assertEquals("1234567890123456789", emu.plainLines()[0])
        assertEquals(" ", wrapSnap.lines[0][19].text)
        assertEquals("中", wrapSnap.lines[1][0].text)
        assertTrue(wrapSnap.lines[1][1].isContinuation)
        assertEquals("A", wrapSnap.lines[1][2].text)

        // VS16 升级宽字符、ZWJ 复合 Emoji、组合音标与 Claude Code 单宽图标
        emu.reset()
        emu.feed("❯ ✻ ⏺ ⚠️ 👨‍👩‍👧 e\u0301")
        val symSnap = emu.snapshot()
        assertEquals("❯", symSnap.lines[0][0].text)
        assertEquals(1, symSnap.lines[0][0].width)
        assertEquals("✻", symSnap.lines[0][2].text)
        assertEquals(1, symSnap.lines[0][2].width)
        assertEquals("⏺", symSnap.lines[0][4].text)
        assertEquals(1, symSnap.lines[0][4].width)
        assertEquals("⚠️", symSnap.lines[0][6].text)
        assertEquals(2, symSnap.lines[0][6].width)
        assertTrue(symSnap.lines[0][7].isContinuation)
        assertEquals("👨‍👩‍👧", symSnap.lines[0][9].text)
        assertEquals(2, symSnap.lines[0][9].width)
        assertEquals("e\u0301", symSnap.lines[0][12].text)
    }

    @Test
    fun `chunked UTF-8 byte stream and single-char split surrogate or CSI sequences decode without corruption`() {
        val sample = "\u001B(B\u001B[1;1H╭── 中文测试 🚀 ──╮\r\n" +
            "\u001B[2;1H│\u001B[38;2;217;119;87mClaude 正在思考…\u001B[0m│"

        // 1. 逐 1 字节切分 UTF-8 字节流（强制截断每一个中文 3 字节、框线 3 字节与 Emoji 4 字节）
        val bytes = sample.toByteArray(StandardCharsets.UTF_8)
        val byteEmu = TerminalEmulator(initialCols = 40, initialRows = 6)
        for (idx in bytes.indices) {
            byteEmu.feedUtf8(bytes, idx, 1)
        }

        // 2. 逐 1 UTF-16 Char 切分字符串流（强制截断 Emoji 代理对与每一个 CSI/ESC 序列）
        val charEmu = TerminalEmulator(initialCols = 40, initialRows = 6)
        for (ch in sample) {
            charEmu.feed(ch.toString())
        }

        // 3. 整包基准参照
        val wholeEmu = TerminalEmulator(initialCols = 40, initialRows = 6)
        wholeEmu.feed(sample)

        assertEquals(wholeEmu.plainLines(), byteEmu.plainLines())
        assertEquals(wholeEmu.plainLines(), charEmu.plainLines())
        assertFalse(byteEmu.visiblePlainText().contains('\uFFFD'))
        assertFalse(charEmu.visiblePlainText().contains('\uFFFD'))
        assertEquals("╭── 中文测试 🚀 ──╮", byteEmu.plainLines()[0])
        assertEquals("│Claude 正在思考…│", byteEmu.plainLines()[1])
    }

    @Test
    fun `alternate screen 1049 preserves main screen across resize and restores cursor`() {
        val emu = TerminalEmulator(initialCols = 40, initialRows = 10)
        emu.feed("Main-Prompt> claude\r\nMain-Line2")
        val savedRow = emu.cursorRow
        val savedCol = emu.cursorCol

        // 进入备用屏并渲染全屏界面
        emu.feed("\u001B[?1049h\u001B[1;1HAlt-Screen-Header\u001B[5;1HAlt-Footer")
        assertTrue(emu.usingAltScreen)
        assertEquals("Alt-Screen-Header", emu.plainLines()[0])
        assertEquals("Alt-Footer", emu.plainLines()[4])

        // 备用屏打开期间手机键盘弹出触发 resize
        emu.resize(30, 8)
        assertEquals(30, emu.cols)
        assertEquals(8, emu.rows)

        // 退出备用屏：主屏内容与光标应完好还原且网格维度已同步适配
        emu.feed("\u001B[?1049l")
        assertFalse(emu.usingAltScreen)
        assertEquals("Main-Prompt> claude", emu.plainLines()[0])
        assertEquals("Main-Line2", emu.plainLines()[1])
        assertEquals(savedRow, emu.cursorRow)
        assertEquals(savedCol, emu.cursorCol)
    }

    @Test
    fun `realistic Windows ConPTY Claude Code TUI frame update renders cleanly without overlap`() {
        val emu = TerminalEmulator(initialCols = 52, initialRows = 14)

        // 第一帧：ConPTY 发送的典型 Claude Code 启动界面（块元素 Logo + 圆角边框 + 中文 + 同步输出）
        val frame1 = buildString {
            append("\u001B[?2026h\u001B[?25l\u001B(B")
            append("\u001B[2J\u001B[1;1H")
            append("╭").append("─").append("\u001B[49b").append("╮")
            append("\u001B[2;1H│ \u001B[38;2;217;119;87m▐▛███▜▌\u001B[0m  Claude Code v2.1")
            append("\u001B[2;52H│")
            append("\u001B[3;1H│ \u001B[38;2;217;119;87m▝▜█████▛▘\u001B[0m 工作目录: C:\\proj")
            append("\u001B[3;52H│")
            append("\u001B[4;1H╰").append("─").append("\u001B[49b").append("╯")
            append("\u001B[6;1H✻ 正在分析项目文件…")
            append("\u001B[8;1H─\u001B[51b")
            append("\u001B[9;1H❯ 请帮我排查渲染问题")
            append("\u001B[?25h\u001B[?2026l")
        }
        emu.feed(frame1)
        assertFalse(emu.isSynchronizedOutput)
        assertTrue(emu.cursorVisible)

        val lines1 = emu.plainLines()
        assertEquals("╭" + "─".repeat(50) + "╮", lines1[0])
        assertTrue(lines1[1].startsWith("│ ▐▛███▜▌  Claude Code v2.1"))
        assertTrue(lines1[1].endsWith("│"))
        assertEquals(52, emu.snapshot().lines[1].size)
        assertTrue(lines1[2].contains("工作目录: C:\\proj"))
        assertTrue(lines1[2].endsWith("│"))
        assertEquals("╰" + "─".repeat(50) + "╯", lines1[3])
        assertEquals("✻ 正在分析项目文件…", lines1[5])
        assertEquals("─".repeat(52), lines1[7])
        assertEquals("❯ 请帮我排查渲染问题", lines1[8])

        // 第二帧：Ink TUI 光标上移局部擦除更新 Spinner 与回答文本（验证无行重叠/旧字残留）
        val frame2 = buildString {
            append("\u001B[?2026h\u001B[?25l")
            append("\u001B[6;1H\u001B[2K⏺ 已定位根因：CUP 行定位与宽字符网格缺失")
            append("\u001B[7;1H\u001B[2K  ⎿  修复完成")
            append("\u001B[9;1H\u001B[2K❯ ")
            append("\u001B[?25h\u001B[?2026l")
        }
        emu.feed(frame2)

        val lines2 = emu.plainLines()
        assertEquals("⏺ 已定位根因：CUP 行定位与宽字符网格缺失", lines2[5])
        assertEquals("  ⎿  修复完成", lines2[6])
        assertEquals("❯", lines2[8])
        assertFalse(lines2[5].contains("正在分析"))

        // 模拟手机视口收缩后重新 resize（确保截断宽字符不残留半字）
        emu.resize(36, 10)
        assertEquals(36, emu.cols)
        assertEquals(10, emu.rows)
        val resizedSnap = emu.snapshot()
        for (row in resizedSnap.lines) {
            assertFalse(row[row.lastIndex].width == 2, "收缩列宽后最右一列不得残留无续格的宽字符左半格")
        }
    }

    @Test
    fun `stream coordinator resolves attach vs early data race, replay reset, ack and DEC 2026 buffering`() {
        val coord = TerminalStreamCoordinator(initialCols = 40, initialRows = 10)

        // 1. 防止并发重复 attach
        val gen1 = coord.tryBeginAttach()
        assertNotNull(gen1)
        assertNull(coord.tryBeginAttach(), "attach 进行中不得重复发起第二次 attach")

        // 2. 请求尚未返回时到达的输出先暂存：应答之前的已在回放中，之后的接在回放后面
        assertFalse(coord.enqueueData("Replay-Line1", order = 1L))
        assertFalse(coord.enqueueData("\r\nLive-After-Attach", order = 2L))

        // 3. 模拟旧代次响应被淘汰，以及正常完成 attach：先重放 replay（不计 ack），再按序接上应答之后的输出
        val staleResult = coord.completeAttach(gen1!! - 1, "STALE")
        assertFalse(staleResult.applied)

        val attachResult = coord.completeAttach(gen1, "\u001B[1;1HReplay-Line1", place = 1L, nowMs = 1000L)
        assertTrue(attachResult.applied)
        assertTrue(attachResult.publishFrame)
        assertEquals(0, attachResult.ackChars)
        assertEquals("Replay-Line1", coord.emulator.plainLines()[0])
        assertEquals("Live-After-Attach", coord.emulator.plainLines()[1])
        // replay 不计入 unackedChars，只有 early 的实时数据计入
        assertEquals("\r\nLive-After-Attach".length, coord.currentUnackedChars)

        // 4. DEC 2026 同步输出保护：收到半帧暂缓发布，收到 ?2026l 后统一发布完整帧
        assertTrue(coord.enqueueData("\u001B[?2026h\u001B[1;1H\u001B[2KHalf-Frame"))
        val halfFlush = coord.flushPending(nowMs = 2000L)
        assertFalse(halfFlush.publishFrame, "同步输出块未闭合时应暂缓发布中间半帧")
        assertTrue(halfFlush.syncFallbackDelayMs > 0L)

        // 若超时 150ms 仍未闭合，兜底释放避免画面假死
        val fallbackFlush = coord.flushPending(nowMs = 2000L + TerminalStreamCoordinator.SYNC_OUTPUT_MAX_HOLD_MS)
        assertTrue(fallbackFlush.publishFrame, "超过最大暂缓时长必须兜底提交帧")

        // 正常闭合的同步块：前半暂缓，后半闭合后立即提交
        assertTrue(coord.enqueueData("\u001B[?2026h\u001B[1;1H\u001B[2KNew"))
        val holdRes = coord.flushPending(nowMs = 3000L)
        assertFalse(holdRes.publishFrame)
        assertTrue(coord.enqueueData("-Complete\u001B[?2026l"))
        val commitRes = coord.flushPending(nowMs = 3016L)
        assertTrue(commitRes.publishFrame)
        assertEquals("New-Complete", coord.emulator.plainLines()[0])

        // 5. 5,000 字符流控 ack 触发
        val burst = "A".repeat(TerminalFlow.ACK_CHARS)
        assertTrue(coord.enqueueData(burst))
        val ackFlush = coord.flushPending(nowMs = 4000L)
        assertTrue(ackFlush.ackChars >= TerminalFlow.ACK_CHARS)
        assertEquals(0, coord.currentUnackedChars)

        // 6. terminal.replay 清空待刷队列、归零 unackedChars 并完整复位屏幕
        assertTrue(coord.enqueueData("Pending-Should-Drop"))
        assertTrue(coord.applyReplay("\u001B[1;1HFresh-Replay"))
        assertEquals(0, coord.currentUnackedChars)
        assertEquals("Fresh-Replay", coord.emulator.plainLines()[0])

        // 7. Resize 去重与失败恢复 + DECCKM 方向键编码
        assertTrue(coord.needsRemoteResize(48, 22))
        coord.markRemoteResizeSent(48, 22)
        assertFalse(coord.needsRemoteResize(48, 22))
        coord.invalidateRemoteResize(48, 22)
        assertTrue(coord.needsRemoteResize(48, 22))

        assertEquals("\u001B[A", coord.encodeArrowKey('A'))
        coord.emulator.feed("\u001B[?1h")
        assertEquals("\u001BOA", coord.encodeArrowKey('A'))
        coord.emulator.feed("\u001B[?1l")
        assertEquals("\u001B[A", coord.encodeArrowKey('A'))
    }

    @Test
    fun `invalidateAttach resets replayed while preserving screen and rejects stale in-flight attaches`() {
        val coord = TerminalStreamCoordinator(initialCols = 40, initialRows = 10)
        val gen1 = requireNotNull(coord.tryBeginAttach())
        val first = coord.completeAttach(gen1, "\u001B[1;1HBefore-Restart")
        assertTrue(first.applied)
        assertTrue(coord.isReplayed)
        assertNull(coord.tryBeginAttach())

        // Start a second attach and simulate terminals.restarted before it finishes.
        val gen2 = coord.beginReattach()
        coord.enqueueData("dropped-early")
        coord.invalidateAttach()

        assertFalse(coord.isReplayed)
        assertEquals("Before-Restart", coord.emulator.plainLines()[0])

        // Late responses for gen2 must be ignored and must not flip replayed back to true.
        assertFalse(coord.completeAttach(gen2, "Stale-Replay").applied)
        assertFalse(coord.failAttach(gen2).applied)
        assertFalse(coord.isReplayed)

        // Next use can begin a fresh attach and resume streaming.
        val gen3 = coord.tryBeginAttach()
        assertNotNull(gen3)
        val resumed = coord.completeAttach(gen3!!, "\u001B[1;1HAfter-Restart")
        assertTrue(resumed.applied)
        assertTrue(coord.isReplayed)
        assertEquals("After-Restart", coord.emulator.plainLines()[0])
    }

    @Test
    fun `retryable failAttach leaves replayed false so next use can attach`() {
        val coord = TerminalStreamCoordinator(initialCols = 40, initialRows = 10)
        val gen1 = requireNotNull(coord.tryBeginAttach())
        coord.enqueueData("buffered-while-attaching")

        val failed = coord.failAttach(gen1, retryable = true)
        assertTrue(failed.applied)
        assertFalse(failed.publishFrame)
        assertFalse(coord.isReplayed)

        val gen2 = coord.tryBeginAttach()
        assertNotNull(gen2)
        val attached = coord.completeAttach(gen2!!, "\u001B[1;1HRecovered")
        assertTrue(attached.applied)
        assertTrue(coord.isReplayed)
        assertEquals("Recovered", coord.emulator.plainLines()[0])
    }

    @Test
    fun `TerminalSurfaceTracker marks affected terminals stale and resets coordinators on restart and reconnect`() {
        val tracker = TerminalSurfaceTracker()
        val t1 = TerminalInfo(id = "t1", projectPath = "/work", shell = "zsh", createdAt = 1.0)
        val t2 = TerminalInfo(id = "t2", projectPath = "/work", shell = "zsh", createdAt = 2.0)
        tracker.tabs.listed(listOf(t1, t2))

        val c1 = tracker.coordinatorOf("t1")
        val c2 = tracker.coordinatorOf("t2")
        c1.completeAttach(requireNotNull(c1.tryBeginAttach()), "\u001B[1;1HTerm-1")
        c2.completeAttach(requireNotNull(c2.tryBeginAttach()), "\u001B[1;1HTerm-2")
        assertTrue(c1.isReplayed)
        assertTrue(c2.isReplayed)
        assertNull(c2.tryBeginAttach())

        // Host notifies that t1 ended when the device terminal port closed.
        tracker.onTerminalsRestarted(listOf("t1", "unknown-id"))

        assertEquals(setOf("t1"), tracker.tabs.stale)
        assertTrue(tracker.portEnded)
        assertFalse(c1.isReplayed)
        assertFalse(c2.isReplayed)
        assertEquals("Term-1", c1.emulator.plainLines()[0])
        assertEquals("Term-2", c2.emulator.plainLines()[0])

        // Reopening port clears portEnded and surviving t2 can attach on next use.
        tracker.beginPortReopen()
        assertFalse(tracker.portEnded)
        val nextGen = c2.tryBeginAttach()
        assertNotNull(nextGen)
        assertTrue(c2.completeAttach(nextGen!!, "\u001B[1;1HTerm-2-Live").applied)
        assertTrue(c2.isReplayed)

        // Fresh non-resume reconnect invalidates replayed coordinators and clears portEnded.
        tracker.onPortEnded()
        assertTrue(tracker.portEnded)
        tracker.onReconnected()
        assertFalse(tracker.portEnded)
        assertFalse(c2.isReplayed)
        assertNotNull(c2.tryBeginAttach())
    }

    @Test
    fun `CSI huge parameters clamp cursor and edit counts safely without overflow`() {
        val emu = TerminalEmulator(initialCols = 40, initialRows = 10)
        // CUF / HPR overflow: 1 + Int.MAX_VALUE wraps negative if unclamped.
        emu.feed("x\u001B[2147483647Cy")
        assertTrue(emu.cursorRow in 0 until emu.rows)
        assertTrue(emu.cursorCol in 0 until emu.cols)
        assertEquals('y'.toString(), emu.snapshot().lines[0][emu.cols - 1].text)

        // CUD / VPR / CNL overflow.
        emu.reset()
        emu.feed("a\r\n\u001B[2147483647Bb")
        assertTrue(emu.cursorRow in 0 until emu.rows)
        assertTrue(emu.cursorCol in 0 until emu.cols)

        emu.reset()
        emu.feed("a\r\n\u001B[2147483647Ec")
        assertTrue(emu.cursorRow in 0 until emu.rows)
        assertTrue(emu.cursorCol in 0 until emu.cols)

        // Origin mode VPA/CUP with non-zero scrollTop + Int.MAX_VALUE must not overflow.
        emu.reset()
        emu.feed("\u001B[3;8r\u001B[?6h\u001B[2147483647;2147483647HZ")
        assertTrue(emu.cursorRow in 2..7)
        assertTrue(emu.cursorCol in 0 until emu.cols)

        // ECH with Int.MAX_VALUE must still erase through end of line rather than wrapping negative.
        emu.reset()
        emu.feed("ABCDEF\u001B[1;3H\u001B[2147483647X")
        assertEquals("AB", emu.plainLines()[0])

        // Over-long digit strings saturate to upper bound rather than failing to parse as 1.
        emu.reset()
        emu.feed("x\u001B[99999999999999999999999Cy")
        assertEquals('y'.toString(), emu.snapshot().lines[0][emu.cols - 1].text)

        // CHT / CBT huge parameters clamp to terminal width and complete immediately without hanging.
        emu.reset()
        val startNs = System.nanoTime()
        emu.feed("\u001B[2147483647I")
        assertEquals(emu.cols - 1, emu.cursorCol)
        emu.feed("\u001B[2147483647Z")
        assertEquals(0, emu.cursorCol)
        emu.feed("\u001B[99999999999999999999999I\u001B[99999999999999999999999Z")
        assertEquals(0, emu.cursorCol)
        val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L
        assertTrue(elapsedMs < 1_000L, "CHT/CBT with huge counts took ${elapsedMs}ms")

        // All remaining edit/scroll CSI commands with huge parameters stay bounded and fast.
        emu.reset()
        emu.feed(
            "Hello\u001B[2147483647@" +
                "\u001B[2147483647P" +
                "\u001B[2147483647L" +
                "\u001B[2147483647M" +
                "\u001B[2147483647S" +
                "\u001B[2147483647T" +
                "A\u001B[2147483647b" +
                "\u001B[1;2147483647r" +
                "\u001B[2147483647;2147483647f" +
                "\u001B[2147483647A" +
                "\u001B[2147483647D" +
                "\u001B[2147483647F" +
                "\u001B[2147483647G" +
                "\u001B[2147483647d" +
                "\u001B[38;2;999999999999999;999999999999;999999999999mOK",
        )
        assertTrue(emu.cursorRow in 0 until emu.rows)
        assertTrue(emu.cursorCol in 0 until emu.cols)
    }

    @Test
    fun `seeded random control sequences never throw and keep cursor strictly in bounds`() {
        val rng = java.util.Random(0x11461L)
        val emu = TerminalEmulator(initialCols = 40, initialRows = 12)
        val csiFinalChars = "ABCeCaDEFG`dHfIZgJKX@PLMSTbrsuhlmqt"
        val prefixes = arrayOf("", "?", ">", "<", "=")
        val intermediates = arrayOf("", " ", "!")
        val hugeNums = arrayOf(
            "", "0", "1", "2", "5", "40", "999", "65535",
            "2147483647", "2147483648", "9999999999999999999999999",
        )
        val sampleChars = arrayOf("a", "Z", " ", "中", "é", "😀", "\r", "\n", "\b", "\t", "\u0007", "\u0018", "\u001A")

        val sb = StringBuilder(256)
        repeat(2_000) { iter ->
            sb.setLength(0)
            repeat(12) {
                when (rng.nextInt(10)) {
                    0, 1, 2, 3 -> {
                        // Standard or private CSI with random (often huge) numeric params.
                        sb.append("\u001B[")
                        sb.append(prefixes[rng.nextInt(prefixes.size)])
                        val paramCount = rng.nextInt(5)
                        for (p in 0 until paramCount) {
                            if (p > 0) sb.append(if (rng.nextInt(6) == 0) ':' else ';')
                            if (rng.nextInt(3) == 0) {
                                sb.append(hugeNums[rng.nextInt(hugeNums.size)])
                            } else {
                                sb.append(rng.nextInt(2500))
                            }
                        }
                        if (rng.nextInt(8) == 0) {
                            sb.append(intermediates[rng.nextInt(intermediates.size)])
                        }
                        sb.append(csiFinalChars[rng.nextInt(csiFinalChars.length)])
                    }
                    4 -> {
                        // ESC single/charset/DCS/OSC fragments.
                        when (rng.nextInt(6)) {
                            0 -> sb.append("\u001B7")
                            1 -> sb.append("\u001B8")
                            2 -> sb.append("\u001BM")
                            3 -> sb.append("\u001B(0")
                            4 -> sb.append("\u001B]0;title-${rng.nextInt(100)}\u0007")
                            else -> sb.append("\u001BPignored\u001B\\")
                        }
                    }
                    5 -> {
                        // Random printable/control burst including wide chars and surrogates.
                        repeat(rng.nextInt(6) + 1) {
                            sb.append(sampleChars[rng.nextInt(sampleChars.size)])
                        }
                    }
                    else -> {
                        // Arbitrary bytes in 0x00..0x7F.
                        repeat(rng.nextInt(8) + 1) {
                            sb.append(rng.nextInt(0x80).toChar())
                        }
                    }
                }
            }
            emu.feed(sb.toString())
            if (iter % 200 == 199) {
                emu.resize(20 + rng.nextInt(80), 6 + rng.nextInt(30))
            }
            assertTrue(emu.cursorRow in 0 until emu.rows, "cursorRow=${emu.cursorRow} out of 0..${emu.rows - 1}")
            assertTrue(emu.cursorCol in 0 until emu.cols, "cursorCol=${emu.cursorCol} out of 0..${emu.cols - 1}")
            if (iter % 100 == 0) {
                val snap = emu.snapshot()
                assertEquals(emu.rows, snap.lines.size)
                assertEquals(emu.cols, snap.lines.first().size)
            }
        }
    }
}
