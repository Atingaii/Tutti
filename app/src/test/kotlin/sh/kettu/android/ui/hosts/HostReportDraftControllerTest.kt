package cn.sparkon.tutti.ui.hosts

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.SerializationException
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ReportDraft
import sh.kettu.kit.model.ReportOrigin

class HostReportDraftControllerTest {

    private val previousLocale = KettuStrings.currentLocale

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = previousLocale
    }

    @Test
    fun `non-empty draft trims text, attributes agent and host, and invalidates previously built package`() = runTest {
        KettuStrings.currentLocale = "en"
        val receivedArgs = mutableListOf<Pair<ReportOrigin?, String>>()
        val outcome = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = hostReportDraftOrigin(hasRecordedSpan = false),
        ) { origin, lang ->
            receivedArgs += origin to lang
            ReportDraft(draft = "  Relay failed to reconnect after sleep.  \n", agent = "Claude Code")
        }

        assertEquals(listOf<Pair<ReportOrigin?, String>>(null to "en"), receivedArgs)
        val drafted = outcome as HostReportDraftOutcome.Drafted
        assertEquals("Relay failed to reconnect after sleep.", drafted.draft)
        assertEquals("Claude Code", drafted.agent)
        assertEquals(
            "Drafted by Claude Code on Mac Studio from what it saw lately. Edit it freely.",
            drafted.note,
        )

        val transition = applyHostReportDraftOutcome(
            currentDescription = "Old manual text",
            outcome = drafted,
        )
        assertEquals("Relay failed to reconnect after sleep.", transition.description)
        assertTrue(transition.invalidateBuilt)
        assertEquals(drafted.note, transition.draftNotice)
        assertEquals(HostReportDraftNoticeTone.Info, transition.draftNoticeTone)
        assertNull(transition.error)
        assertNull(transition.toastMessage)

        // When agent is absent, note falls back to host-only attribution in Simplified Chinese too.
        KettuStrings.currentLocale = "zh-CN"
        val zhOutcome = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = hostReportDraftOrigin(hasRecordedSpan = true),
        ) { origin, lang ->
            assertEquals(ReportOrigin.RECORDING, origin)
            assertEquals("zh-CN", lang)
            ReportDraft(draft = "休眠后无法重连。", agent = "  ")
        } as HostReportDraftOutcome.Drafted
        assertNull(zhOutcome.agent)
        assertEquals("由 Mac Studio 根据最近的情况起草，可以随意修改。", zhOutcome.note)
    }

    @Test
    fun `null and blank drafts map to Empty with clear localized feedback and preserve user text`() = runTest {
        for (payload in listOf(
            ReportDraft(draft = null, agent = null),
            ReportDraft(draft = "", agent = "Claude Code"),
            ReportDraft(draft = "   \n\t  ", agent = "Claude Code"),
        )) {
            KettuStrings.currentLocale = "en"
            val enOutcome = requestHostReportDraft(
                isHostOnline = true,
                hostName = "Mac Studio",
                origin = null,
            ) { _, _ -> payload } as HostReportDraftOutcome.Empty
            assertEquals("No draft was generated. Please describe the problem manually.", enOutcome.message)

            val transition = applyHostReportDraftOutcome(
                currentDescription = "My existing notes",
                outcome = enOutcome,
            )
            assertEquals("My existing notes", transition.description)
            assertFalse(transition.invalidateBuilt)
            assertEquals(enOutcome.message, transition.draftNotice)
            assertEquals(HostReportDraftNoticeTone.Warning, transition.draftNoticeTone)
            assertNull(transition.error)
            assertEquals(enOutcome.message, transition.toastMessage)

            KettuStrings.currentLocale = "zh-CN"
            val zhOutcome = requestHostReportDraft(
                isHostOnline = true,
                hostName = "Mac Studio",
                origin = null,
            ) { _, _ -> payload } as HostReportDraftOutcome.Empty
            assertEquals("电脑暂未生成草稿，请手动描述问题", zhOutcome.message)
        }
    }

    @Test
    fun `blank-message and null-message exceptions map to localized fallback error`() = runTest {
        val blankErrors: List<Throwable> = listOf(
            RuntimeException(),
            IllegalStateException("   \n\t "),
            HostRpcException("agent_error", ""),
            HostRpcException("agent_error", "   "),
        )

        for (err in blankErrors) {
            KettuStrings.currentLocale = "en"
            val enOutcome = requestHostReportDraft(
                isHostOnline = true,
                hostName = "Mac Studio",
                origin = null,
            ) { _, _ -> throw err } as HostReportDraftOutcome.Failed
            assertEquals("Couldn't draft from computer", enOutcome.message)

            val transition = applyHostReportDraftOutcome("Keep this text", enOutcome)
            assertEquals("Keep this text", transition.description)
            assertFalse(transition.invalidateBuilt)
            assertEquals("Couldn't draft from computer", transition.error)
            assertEquals("Couldn't draft from computer", transition.toastMessage)

            KettuStrings.currentLocale = "zh-CN"
            val zhOutcome = requestHostReportDraft(
                isHostOnline = true,
                hostName = "Mac Studio",
                origin = null,
            ) { _, _ -> throw err } as HostReportDraftOutcome.Failed
            assertEquals("无法从电脑起草描述", zhOutcome.message)
        }
    }

    @Test
    fun `non-blank exceptions and structured RPC errors preserve actionable messages`() = runTest {
        KettuStrings.currentLocale = "en"

        val plainFailure = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw IllegalStateException("  Light model timed out after 45s  ")
        } as HostReportDraftOutcome.Failed
        assertEquals("Light model timed out after 45s", plainFailure.message)

        val agentRpcFailure = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw HostRpcException("agent_error", "Claude Code: could not draft a problem report")
        } as HostReportDraftOutcome.Failed
        assertEquals("Claude Code: could not draft a problem report", agentRpcFailure.message)

        val unsupportedMethod = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw HostRpcException("unknown_method", "Unknown method")
        } as HostReportDraftOutcome.Failed
        assertEquals("Mac Studio can't do this yet. Update Kettu on it, then try again.", unsupportedMethod.message)

        val restarted = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw HostRpcException("host_restarted", "")
        } as HostReportDraftOutcome.Failed
        assertEquals("The connection to Mac Studio dropped. Try again once it's back.", restarted.message)

        val busy = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw HostRpcException("busy", "busy")
        } as HostReportDraftOutcome.Failed
        assertEquals("Mac Studio is busy with this right now. Try again in a moment.", busy.message)

        val badJson = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw SerializationException("Unexpected token")
        } as HostReportDraftOutcome.Failed
        assertEquals(
            "Mac Studio sent an answer this phone can't read. Updating Kettu on both may fix it.",
            badJson.message,
        )
    }

    @Test
    fun `offline host short-circuits without invoking RPC and offline RPC errors map to localized HostOffline`() = runTest {
        KettuStrings.currentLocale = "en"
        var rpcCalls = 0
        val offlineEn = requestHostReportDraft(
            isHostOnline = false,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            rpcCalls++
            ReportDraft(draft = "should not run")
        } as HostReportDraftOutcome.HostOffline
        assertEquals(0, rpcCalls)
        assertEquals("Mac Studio isn't connected. Try again once it's back.", offlineEn.message)

        // Blank host name falls back to generic computer copy without leading whitespace.
        val unnamedOfflineEn = requestHostReportDraft(
            isHostOnline = false,
            hostName = "   ",
            origin = null,
        ) { _, _ -> error("should not run") } as HostReportDraftOutcome.HostOffline
        assertEquals("The computer isn't connected. Try again once it's back.", unnamedOfflineEn.message)

        // Mid-flight offline RPC error never leaks hardcoded Chinese channel message in English locale.
        val midFlightOfflineEn = requestHostReportDraft(
            isHostOnline = true,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ ->
            throw HostRpcException("offline", "主机当前离线")
        } as HostReportDraftOutcome.HostOffline
        assertEquals("Mac Studio isn't connected. Try again once it's back.", midFlightOfflineEn.message)

        // Duplicate error banner is suppressed when offline warning banner already shows the same message.
        assertNull(
            visibleHostReportErrorBanner(
                error = midFlightOfflineEn.message,
                hostOnline = false,
                hostName = "Mac Studio",
            ),
        )
        assertEquals(
            midFlightOfflineEn.message,
            visibleHostReportErrorBanner(
                error = midFlightOfflineEn.message,
                hostOnline = true,
                hostName = "Mac Studio",
            ),
        )
        assertEquals(
            "Different error",
            visibleHostReportErrorBanner(
                error = "Different error",
                hostOnline = false,
                hostName = "Mac Studio",
            ),
        )

        KettuStrings.currentLocale = "zh-CN"
        val offlineZh = requestHostReportDraft(
            isHostOnline = false,
            hostName = "Mac Studio",
            origin = null,
        ) { _, _ -> error("should not run") } as HostReportDraftOutcome.HostOffline
        assertEquals("Mac Studio 没有连上，连上后再试。", offlineZh.message)
    }

    @Test
    fun `cancellation exception is rethrown rather than swallowed as a failure`() {
        assertThrows(CancellationException::class.java) {
            kotlinx.coroutines.runBlocking {
                requestHostReportDraft(
                    isHostOnline = true,
                    hostName = "Mac Studio",
                    origin = null,
                ) { _, _ ->
                    throw CancellationException("caller left screen")
                }
            }
        }
    }

    @Test
    fun `draft localization strings resolve cleanly in English and Simplified Chinese`() {
        val keys = listOf(
            "Draft with agent",
            "Drafting…",
            "Draft from computer",
            "Couldn't draft from computer",
            "No draft was generated. Please describe the problem manually.",
        )
        for (key in keys) {
            KettuStrings.currentLocale = "en"
            val en = KettuStrings.t(key)
            KettuStrings.currentLocale = "zh-CN"
            val zh = KettuStrings.t(key)
            assertTrue(en.isNotBlank(), "EN string blank for $key")
            assertTrue(zh.isNotBlank(), "ZH string blank for $key")
            assertNotEquals(en, zh, "Missing Simplified Chinese translation for $key")
            assertFalse(en.contains("%"), "EN string leaked format specifier: $en")
            assertFalse(zh.contains("%"), "ZH string leaked format specifier: $zh")
        }

        KettuStrings.currentLocale = "zh-CN"
        val zhNote = formatHostReportDraftNote("Mac Studio", "Claude Code")
        assertTrue(zhNote.contains("Mac Studio"))
        assertTrue(zhNote.contains("Claude Code"))
        assertFalse(zhNote.contains("%"))
    }
}
