package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.PendingQuestion
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.push.HostAttention

class NotificationReplySupportTest {

    @Test
    fun `parses typed inline reply trimming whitespace and rejecting blanks`() {
        assertEquals(
            QuestionAnswer(question = 0, choices = emptyList(), text = "Monday, with a setting to change it"),
            NotificationReplySupport.parseQuestionTextReply("  Monday, with a setting to change it \n"),
        )
        assertNull(NotificationReplySupport.parseQuestionTextReply("   \n\t  "))
        assertNull(NotificationReplySupport.parseQuestionTextReply(null))
    }

    @Test
    fun `parses option choice index and rejects negative indices`() {
        assertEquals(
            QuestionAnswer(question = 0, choices = listOf(1), text = null),
            NotificationReplySupport.parseQuestionChoiceReply(1),
        )
        assertNull(NotificationReplySupport.parseQuestionChoiceReply(-1))
    }

    @Test
    fun `exposes concise option names alongside inline reply and hides non-concise or multi-select options`() {
        val concise = NotificationReplySupport.fromPendingQuestions(
            requestId = "q-1",
            questions = listOf(
                PendingQuestion(
                    header = "Week start",
                    question = "Should a week start on Monday or Sunday?",
                    options = listOf(
                        PendingQuestion.Choice("Monday"),
                        PendingQuestion.Choice("Sunday"),
                    ),
                    allowsText = true,
                ),
            ),
        )!!
        val conciseActions = NotificationReplySupport.resolveQuestionActions(concise, showsDetails = true)
        assertEquals(listOf("Monday", "Sunday"), conciseActions.optionActions.map { it.label })
        assertTrue(conciseActions.showTextReply)
        assertFalse(conciseActions.showOpenAction)

        // Hidden details never expose options or inline reply.
        val redacted = NotificationReplySupport.resolveQuestionActions(concise, showsDetails = false)
        assertFalse(redacted.hasAnyAction)

        // Long option labels fall back to Reply + Open rather than truncating labels.
        val verbose = NotificationReplySupport.fromPendingQuestions(
            requestId = "q-2",
            questions = listOf(
                PendingQuestion(
                    header = "Strategy",
                    question = "How should migrations run?",
                    options = listOf(
                        PendingQuestion.Choice("Run every migration inside a single transaction"),
                        PendingQuestion.Choice("Split into separate files"),
                    ),
                ),
            ),
        )!!
        val verboseActions = NotificationReplySupport.resolveQuestionActions(verbose, showsDetails = true)
        assertTrue(verboseActions.optionActions.isEmpty())
        assertTrue(verboseActions.showTextReply)
        assertTrue(verboseActions.showOpenAction)

        // Multi-select, multi-question, and secret prompts route into the app instead of inline reply.
        val multiSelect = NotificationReplySupport.fromPendingQuestions(
            requestId = "q-3",
            questions = listOf(
                PendingQuestion(
                    header = "Targets",
                    question = "Select platforms",
                    multiSelect = true,
                    options = listOf(PendingQuestion.Choice("iOS"), PendingQuestion.Choice("Android")),
                ),
            ),
        )!!
        assertFalse(NotificationReplySupport.resolveQuestionActions(multiSelect, showsDetails = true).hasAnyAction)

        val secret = NotificationReplySupport.fromPendingQuestions(
            requestId = "q-4",
            questions = listOf(
                PendingQuestion(header = "Token", question = "Enter API key", secret = true),
            ),
        )!!
        assertFalse(NotificationReplySupport.resolveQuestionActions(secret, showsDetails = true).hasAnyAction)

        val multiQuestion = NotificationReplySupport.fromPendingQuestions(
            requestId = "q-5",
            questions = listOf(
                PendingQuestion(header = "Q1", question = "First?"),
                PendingQuestion(header = "Q2", question = "Second?"),
            ),
        )!!
        assertFalse(NotificationReplySupport.resolveQuestionActions(multiQuestion, showsDetails = true).hasAnyAction)
    }

    @Test
    fun `infers question options from attention summary and ignores normal permission summaries`() {
        val inferred = NotificationReplySupport.inferQuestionFromAttentionBody(
            requestId = "req-q1",
            body = "Asks: Should a week start on Monday or Sunday?\n1. Monday  2. Sunday",
        )!!
        assertEquals("req-q1", inferred.requestId)
        assertEquals(listOf("Monday", "Sunday"), inferred.options.map { it.label })
        assertTrue(inferred.allowsTextReply)

        val freeText = NotificationReplySupport.inferQuestionFromAttentionBody(
            requestId = "req-q2",
            body = "询问：这个分支希望命名为什么？",
        )!!
        assertTrue(freeText.options.isEmpty())
        assertTrue(freeText.allowsTextReply)

        assertNull(
            NotificationReplySupport.inferQuestionFromAttentionBody(
                requestId = "req-perm",
                body = "Wants to run pnpm test",
            ),
        )
    }

    @Test
    fun `orders permission notification buttons Deny first then Allow once or Open`() {
        val allowOnce = HostAttention.AllowOnce(requestId = "req-1", optionId = "allow")

        val standard = NotificationReplySupport.resolvePermissionActions(
            allowOnce = allowOnce,
            denyRequestId = "req-1",
            showsDetails = true,
            isDestructive = false,
            requireBiometricForAllow = false,
        )
        assertEquals(listOf(PermissionActionKind.DENY, PermissionActionKind.ALLOW_ONCE), standard.orderedActions)
        assertEquals(allowOnce, standard.allowOnce)

        val destructive = NotificationReplySupport.resolvePermissionActions(
            allowOnce = allowOnce,
            denyRequestId = "req-1",
            showsDetails = true,
            isDestructive = true,
            requireBiometricForAllow = false,
        )
        assertEquals(listOf(PermissionActionKind.DENY, PermissionActionKind.OPEN), destructive.orderedActions)
        assertNull(destructive.allowOnce)

        val biometric = NotificationReplySupport.resolvePermissionActions(
            allowOnce = allowOnce,
            denyRequestId = "req-1",
            showsDetails = true,
            isDestructive = false,
            requireBiometricForAllow = true,
        )
        assertEquals(listOf(PermissionActionKind.DENY, PermissionActionKind.OPEN), biometric.orderedActions)
        assertNull(biometric.allowOnce)

        val hidden = NotificationReplySupport.resolvePermissionActions(
            allowOnce = allowOnce,
            denyRequestId = "req-1",
            showsDetails = false,
            isDestructive = false,
            requireBiometricForAllow = false,
        )
        assertEquals(listOf(PermissionActionKind.DENY), hidden.orderedActions)
        assertNull(hidden.allowOnce)
    }

    @Test
    fun `live update multi-waiting card preserves Deny and Allow once for lead request alongside View all requests`() {
        val reducer = LiveUpdateReducer()
        val now = 1_700_000_000_000L
        val leadAllow = HostAttention.AllowOnce(requestId = "req-lead", optionId = "allow")
        val state = reducer.reduce(
            sessions = listOf(
                LiveSessionSnapshot(
                    hostId = "mac",
                    hostName = "MacBook Pro",
                    sessionId = "s1",
                    agentId = "claude-code",
                    agentName = "Claude Code",
                    title = "Fix midnight streak reset",
                    status = SessionStatus.AWAITING_PERMISSION,
                    permissionCount = 2,
                    turnStartedAtMs = now - 60_000L,
                    pendingApproval = LivePendingApproval(
                        allowOnce = leadAllow,
                        summary = "pnpm test",
                    ),
                ),
                LiveSessionSnapshot(
                    hostId = "box",
                    hostName = "build-box",
                    sessionId = "s2",
                    agentId = "claude-code",
                    agentName = "Claude Code",
                    title = "Apply the D1 migration",
                    status = SessionStatus.AWAITING_PERMISSION,
                    permissionCount = 1,
                    turnStartedAtMs = now - 30_000L,
                ),
            ),
            appInForeground = false,
            showLockScreenDetails = true,
            nowMs = now,
        )

        assertEquals(LiveUpdatePhase.WAITING, state.phase)
        assertEquals(3, state.waitingRequestCount)
        assertEquals(leadAllow, state.leadAllowOnce)

        val actions = resolveLiveNotificationActions(state) as LiveNotificationActionsSpec.Approval
        assertEquals("req-lead", actions.requestId)
        assertEquals("allow", actions.optionId)
        assertTrue(actions.allowOnceEnabled)
        assertFalse(actions.openActionEnabled)
        assertTrue(actions.openOverviewEnabled)

        val biometricActions = resolveLiveNotificationActions(state.copy(requireBiometricForAllow = true))
            as LiveNotificationActionsSpec.Approval
        assertFalse(biometricActions.allowOnceEnabled)
        assertTrue(biometricActions.openActionEnabled)
        assertTrue(biometricActions.openOverviewEnabled)

        assertEquals(LiveNotificationActionsSpec.None, resolveLiveNotificationActions(state.copy(redacted = true)))
    }
}
