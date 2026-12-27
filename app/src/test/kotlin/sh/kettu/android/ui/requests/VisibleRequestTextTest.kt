package cn.sparkon.tutti.ui.requests

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.LiveActiveNotificationStyle
import cn.sparkon.tutti.system.LiveNotificationActionsSpec
import cn.sparkon.tutti.system.LiveUpdatePhase
import cn.sparkon.tutti.system.LiveUpdateState
import cn.sparkon.tutti.system.NotificationReplySupport
import cn.sparkon.tutti.system.PermissionActionKind
import cn.sparkon.tutti.system.buildLiveUpdateContent
import cn.sparkon.tutti.system.resolveLiveActiveNotificationStyle
import cn.sparkon.tutti.system.resolveLiveNotificationActions
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.push.HostAttention

/** Nothing in a request can hide what follows it, and Allow never stands beside a cut one. */
class VisibleRequestTextTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun command(input: String) = buildPermissionRequestPresentation(
        ToolEntry(id = "t1", title = "Check", toolKind = ToolEntry.Kind.EXECUTE, rawInput = input),
    )

    private fun assertMarked(input: String, line: String) {
        val shown = command(input)
        assertEquals(line, shown.line)
        assertEquals(input, shown.targetText)
        assertFalse(shown.fitsOneLine, line)
        assertFalse(shown.offersAllowOnce, line)
        assertFalse(saysRequestWhole(input), line)
    }

    @Test
    fun `line breaks stay in a box and are marked on one line`() {
        assertEquals("ls\necho end", visibleRequestText("ls\r\necho end"))
        assertMarked("ls\necho end", "ls \u21B5 echo end")
        assertMarked("ls\r\necho end", "ls \u21B5 echo end")
        assertMarked("ls\recho end", "ls[U+000D]echo end")
        assertMarked("ls\u2028echo end", "ls[U+2028]echo end")
        assertEquals("ls\n[U+000A \u00D740]\necho end", visibleRequestText("ls" + "\n".repeat(40) + "echo end"))
        assertEquals("ls\n\necho end", visibleRequestText("ls\n\necho end"))
    }

    @Test
    fun `a long run of blanks is marked with its length`() {
        assertMarked("ls" + " ".repeat(40) + "end", "ls[U+0020 \u00D740]\u2026")
        assertMarked("ls" + "\t".repeat(20) + "end", "ls[U+0009 \u00D720]\u2026")
        assertMarked("ls" + "\u3000".repeat(20) + "end", "ls[U+3000 \u00D720]\u2026")
        assertEquals("a:\n    b", visibleRequestText("a:\n    b"))
        assertEquals("+" + " ".repeat(20) + "x", visibleRequestText("+" + " ".repeat(20) + "x", markBlanks = false))
    }

    @Test
    fun `a short command that goes on after many spaces ends in an ellipsis and shows the rest in its card`() {
        val input = "ls" + " ".repeat(48) + "&& echo end"
        val shown = command(input)
        assertTrue(shown.line.startsWith("ls") && shown.line.endsWith("\u2026"), shown.line)
        assertTrue(shown.detail.endsWith("&& echo end"), shown.detail)
        assertEquals(input, shown.targetText)
        assertFalse(shown.offersAllowOnce)
    }

    @Test
    fun `joined emoji are not broken`() {
        val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67"
        val coder = "\uD83D\uDC69\uD83C\uDFFD\u200D\uD83D\uDCBB"
        val flag = "\uD83C\uDFF3\uFE0F\u200D\uD83C\uDF08"
        val keycap = "1\uFE0F\u20E3"
        val text = "echo $family $coder $flag $keycap"
        assertEquals(text, visibleRequestText(text))
        assertTrue(command(text).offersAllowOnce)
    }

    @Test
    fun `Arabic and Hebrew text is not broken`() {
        val text = "echo \u0645\u064E\u0631\u0652\u062D\u0628\u0627 \u05E9\u05C1\u05DC\u05D5\u05DD"
        assertEquals(text, visibleRequestText(text))
        assertTrue(command(text).offersAllowOnce)
    }

    @Test
    fun `characters that draw nothing are marked`() {
        assertMarked("ls\u200Bend", "ls[U+200B]end")
        assertMarked("ls" + "\u200B".repeat(500) + "end", "ls[U+200B \u00D7500]end")
        assertMarked("ls\u00ADend", "ls[U+00AD]end")
        assertMarked("ls\uFEFFend", "ls[U+FEFF]end")
        assertMarked("ls\u3164end", "ls[U+3164]end")
        assertMarked("ls\u0008end", "ls[U+0008]end")
        assertMarked("ls\uDB40\uDC41end", "ls[U+E0041]end")
        assertEquals("ok \u26A0\uFE0F", visibleRequestText("ok \u26A0\uFE0F"))
        assertEquals("a[U+FE0F]b[U+200D]c", visibleRequestText("a\uFE0Fb\u200Dc"))
    }

    @Test
    fun `characters that reorder the text are marked`() {
        for (code in listOf(0x061C, 0x200E, 0x200F) + (0x202A..0x202E) + (0x2066..0x2069)) {
            assertMarked("ls ${code.toChar()}end", "ls [U+%04X]end".format(code))
        }
    }

    private val allow = HostAttention.AllowOnce(requestId = "r1", optionId = "allow")

    private fun live(summary: String?, title: String = "Deploy", waiting: Int = 1) = LiveUpdateState(
        phase = LiveUpdatePhase.WAITING,
        waitingRequestCount = waiting,
        leadHostId = "h1",
        leadHostName = "Test",
        leadSessionId = "s1",
        leadTitle = title,
        leadDenyRequestId = "r1",
        leadAllowOnce = allow,
        leadApprovalSummary = summary,
    )

    private fun actions(state: LiveUpdateState) =
        resolveLiveNotificationActions(state) as LiveNotificationActionsSpec.Approval

    @Test
    fun `the Live Update offers Allow once only beside the whole request`() {
        val command = "Wants to run " + "x".repeat(60)
        for (waiting in 1..2) {
            val state = live(command, title = "T".repeat(200), waiting = waiting)
            assertTrue(command in buildLiveUpdateContent(state, 0L).expandedBody)
            assertTrue(actions(state).allowOnceEnabled)
            assertFalse(actions(state).openActionEnabled)
            // ProgressStyle cuts its text after two lines.
            assertEquals(LiveActiveNotificationStyle.BIG_TEXT, resolveLiveActiveNotificationStyle(state))
        }
        for (summary in listOf(null, " ", "x".repeat(400), "ls\u2026", "a\nb", "ls\u202Eend", "ls" + " ".repeat(40) + "b")) {
            val state = live(summary)
            assertFalse(actions(state).allowOnceEnabled, "$summary")
            assertTrue(actions(state).openActionEnabled, "$summary")
            assertEquals("r1", actions(state).requestId)
        }
        assertEquals("ls[U+202E]end", buildLiveUpdateContent(live("ls\u202Eend"), 0L).expandedBody)
        assertEquals("a \u21B5 b", buildLiveUpdateContent(live("a\nb"), 0L).expandedBody)
        assertTrue(buildLiveUpdateContent(live("x".repeat(400)), 0L).expandedBody.endsWith("\u2026"))
    }

    @Test
    fun `a Live Update whose Allow once was withheld opens the session`() {
        val spec = actions(live("a \u21B5 b").copy(leadAllowOnce = null))
        assertFalse(spec.allowOnceEnabled)
        assertTrue(spec.openActionEnabled)
        assertEquals("s1", spec.sessionId)
    }

    @Test
    fun `a notification has the computer's buttons, and the live one adds Open where Allow once is withheld`() {
        fun buttons(allowOnce: HostAttention.AllowOnce?, live: Boolean) = NotificationReplySupport.resolvePermissionActions(
            allowOnce = allowOnce,
            denyRequestId = "r1",
            showsDetails = true,
            isDestructive = false,
            requireBiometricForAllow = false,
            opensWithoutAllow = live,
        ).orderedActions
        val allowed = listOf(PermissionActionKind.DENY, PermissionActionKind.ALLOW_ONCE)
        assertEquals(allowed, buttons(allow, live = false))
        assertEquals(allowed, buttons(allow, live = true))
        assertEquals(listOf(PermissionActionKind.DENY), buttons(null, live = false))
        assertEquals(listOf(PermissionActionKind.DENY, PermissionActionKind.OPEN), buttons(null, live = true))
    }

    @Test
    fun `with no command the words say so in both languages`() {
        val none = buildPermissionRequestPresentation(ToolEntry(id = "t1", title = "Check", toolKind = ToolEntry.Kind.EXECUTE))
        assertEquals("The computer didn\u2019t send the command", none.line)
        KettuStrings.currentLocale = "zh-CN"
        assertEquals("电脑没有发来命令内容", none.line)
        assertEquals("电脑没有发来命令内容。", permissionTextNotSent(none))
        assertEquals("电脑没有发来命令内容，你看不到会执行什么。", allowUnseenMessage(none))
        assertEquals("仍然允许", KettuStrings.t("Allow anyway"))
    }
}
