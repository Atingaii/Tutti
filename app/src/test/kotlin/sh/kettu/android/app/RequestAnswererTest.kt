package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PendingQuestion
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.ProblemReportEntry
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.RoutineChangeEntry
import sh.kettu.kit.model.SettingsChangeEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.remote.KnownHost

class RequestAnswererTest {

    private val options = listOf(
        PendingPermission.Option(id = "allow-once", name = "Allow", kind = PermissionKind.ALLOW_ONCE),
        PendingPermission.Option(id = "reject-once", name = "Deny", kind = PermissionKind.REJECT_ONCE),
    )
    private val permission = PendingPermission(requestId = "p1-7", options = options)
    private val request = ThreadRequest.Permission(ToolEntry(id = "tool-1", title = "Run tests", permission = permission), permission)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private lateinit var locale: String

    @BeforeEach
    fun english() {
        locale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun restore() {
        KettuStrings.currentLocale = locale
        scope.cancel()
    }

    private fun answerer(
        channel: FixtureChannel,
        mayAllow: suspend () -> Boolean = { true },
        answered: MutableList<String> = mutableListOf(),
        changed: MutableList<SessionAnswers> = mutableListOf(),
        gone: MutableList<String> = mutableListOf(),
    ) = RequestAnswerer(
        client = HostClient(channel),
        scope = scope,
        mayAllow = mayAllow,
        computerName = { "Studio" },
        answered = { answered += it },
        changed = { _, answers -> changed += answers },
        gone = { gone += it },
    )

    @Test
    fun `an answer hides its request at once and sends the request's own option`() = runBlocking {
        val taken = CompletableDeferred<Unit>()
        val channel = FixtureChannel().handle("permissions.respond") {
            taken.await()
            JsonNull
        }
        val answered = mutableListOf<String>()
        var succeeded = 0
        val answers = answerer(channel, answered = answered)

        assertTrue(answers.answer("s1", request, "allow_once", onAnswered = { succeeded += 1 }))

        assertTrue(answers.of("s1").hides(request))
        assertEquals(0, succeeded)
        val sent = channel.lastRequest!!.params
        assertEquals("p1-7", sent["requestId"]!!.jsonPrimitive.content)
        assertEquals("allow-once", sent["optionId"]!!.jsonPrimitive.content)

        taken.complete(Unit)
        assertEquals(1, succeeded)
        assertEquals(listOf("s1"), answered)
        assertTrue(answers.of("s1").hides(request))
        assertEquals(emptyList<ThreadRequest>(), answers.of("s1").showing(listOf(request)))
    }

    @Test
    fun `a second tap while the answer is on its way sends nothing`() = runBlocking {
        val taken = CompletableDeferred<Unit>()
        val channel = FixtureChannel().handle("permissions.respond") {
            taken.await()
            JsonNull
        }
        val answers = answerer(channel)

        assertTrue(answers.answer("s1", request, "reject_once"))
        assertFalse(answers.answer("s1", request, "reject_once"))
        taken.complete(Unit)

        assertEquals(1, channel.recorded.count { it.method == "permissions.respond" })
        assertEquals("reject-once", channel.lastRequest!!.params["optionId"]!!.jsonPrimitive.content)
    }

    @Test
    fun `a failed answer puts the request back with why on its card`() = runBlocking {
        val channel = FixtureChannel().fail("permissions.respond", "offline", "主机当前离线")
        val failed = mutableListOf<String>()
        var succeeded = 0
        val changed = mutableListOf<SessionAnswers>()
        val answers = answerer(channel, changed = changed)

        answers.answer("s1", request, "allow_once", onFailed = { failed += it }, onAnswered = { succeeded += 1 })

        val now = answers.of("s1")
        assertFalse(now.hides(request))
        assertEquals("Studio isn't connected. Try again once it's back.", now.failure(request))
        assertEquals(listOf("Studio isn't connected. Try again once it's back."), failed)
        assertEquals(0, succeeded)
        assertEquals(listOf(true, false), changed.map { it.hides(request) })
    }

    @Test
    fun `answering again clears the earlier failure`() = runBlocking {
        var fails = true
        val channel = FixtureChannel().handle("permissions.respond") {
            if (fails) throw HostRpcException("host_restarted", "与主机的连接已断开")
            JsonNull
        }
        val answers = answerer(channel)

        answers.answer("s1", request, "allow_once")
        assertEquals("The connection to Studio dropped. Try again once it's back.", answers.of("s1").failure(request))

        fails = false
        answers.answer("s1", request, "allow_once")
        assertNull(answers.of("s1").failure(request))
        assertTrue(answers.of("s1").hides(request))
    }

    @Test
    fun `a request another device answered first stays hidden, and is said to be gone`() = runBlocking {
        val channel = FixtureChannel().fail("permissions.respond", "not_found", "This request was answered already.")
        val failed = mutableListOf<String>()
        val answered = mutableListOf<String>()
        val gone = mutableListOf<String>()
        val answers = answerer(channel, answered = answered, gone = gone)

        answers.answer("s1", request, "allow_once", onFailed = { failed += it })

        assertEquals(listOf("s1"), gone)
        assertTrue(answers.of("s1").hides(request))
        assertNull(answers.of("s1").failure(request))
        assertEquals(emptyList<String>(), failed)
        assertEquals(emptyList<String>(), answered)
    }

    @Test
    fun `allowing waits for verification, and an answer not verified neither goes nor hides`() = runBlocking {
        val channel = FixtureChannel().respondOk("permissions.respond")
        var verified = false
        var asked = 0
        val answers = answerer(channel, mayAllow = {
            asked += 1
            verified
        })

        answers.answer("s1", request, "allow_once")
        assertEquals(1, asked)
        assertFalse(answers.of("s1").hides(request))
        assertTrue(channel.recorded.isEmpty())

        verified = true
        assertTrue(answers.answer("s1", request, "allow_once"))
        assertEquals(1, channel.recorded.size)
    }

    @Test
    fun `denying never waits for verification`() = runBlocking {
        val channel = FixtureChannel().respondOk("permissions.respond")
        var asked = 0
        val answers = answerer(channel, mayAllow = {
            asked += 1
            false
        })

        answers.answer("s1", request, "reject_once")

        assertEquals(0, asked)
        assertEquals("reject-once", channel.lastRequest!!.params["optionId"]!!.jsonPrimitive.content)
    }

    @Test
    fun `an answer that names nothing the request offers sends nothing`() = runBlocking {
        val allowOnly = PendingPermission(requestId = "p1-8", options = options.filter { it.kind.allows })
        val denyLess = ThreadRequest.Permission(ToolEntry(id = "tool-2", title = "Edit", permission = allowOnly), allowOnly)
        val channel = FixtureChannel().respondOk("permissions.respond")
        val answers = answerer(channel)

        assertFalse(answers.answer("s1", denyLess, "reject_once"))
        assertTrue(channel.recorded.isEmpty())
        assertFalse(answers.of("s1").hides(denyLess))
    }

    @Test
    fun `a new ask on the same tool call is not hidden by the answer to the last one`() = runBlocking {
        val channel = FixtureChannel().respondOk("permissions.respond")
        val answers = answerer(channel)
        answers.answer("s1", request, "allow_once")

        val again = PendingPermission(requestId = "p1-9", options = options)
        val reasked = ThreadRequest.Permission(ToolEntry(id = "tool-1", title = "Run tests", permission = again), again)

        assertEquals(listOf<ThreadRequest>(reasked), answers.of("s1").showing(listOf(reasked)))
    }

    @Test
    fun `entry requests are answered through their own calls`() = runBlocking {
        val channel = FixtureChannel().respondOk("settings.answerChange")
        val answers = answerer(channel)
        val change = ThreadRequest.SettingsChange(SettingsChangeEntry(id = "e4", items = emptyList(), asked = true))

        answers.answer("s1", change, "keep")

        val sent = channel.recorded.single()
        assertEquals("e4", sent.params["entryId"]!!.jsonPrimitive.content)
        assertTrue(answers.of("s1").hides(change))
    }

    @Test
    fun `answering an option-only question omits text from permissions respond payload`() = runBlocking {
        val channel = FixtureChannel().respondOk("permissions.respond")
        val answers = answerer(channel)
        val question = PendingQuestion(
            header = "Choice",
            question = "Pick an option",
            options = listOf(PendingQuestion.Choice("A"), PendingQuestion.Choice("B")),
        )
        val ask = ThreadRequest.Questions(
            tool = ToolEntry(id = "tool-q1", title = "Ask", permission = permission),
            permission = permission,
            questions = listOf(question),
        )

        assertTrue(
            answers.answer(
                sessionId = "s1",
                request = ask,
                decision = "questions",
                payload = mapOf("answers" to listOf(QuestionAnswer(question = 0, choices = listOf(0), text = null))),
            ),
        )

        val sent = channel.recorded.single()
        assertEquals("permissions.respond", sent.method)
        val answerObj = sent.params["answers"]!!.jsonArray.single().jsonObject
        assertEquals("0", answerObj["question"]!!.jsonPrimitive.content)
        assertFalse("text" in answerObj)
        assertTrue(answers.of("s1").hides(ask))
    }

    @Test
    fun `a notification's Deny reads the request's own options before it answers`() = runBlocking {
        val channel = FixtureChannel()
            .respondJson(
                "sessions.requests",
                """
                {
                  "entries": [
                    {
                      "kind": "tool",
                      "id": "tool-1",
                      "title": "Run tests",
                      "permission": {
                        "requestId": "p1-7",
                        "options": [
                          { "id": "allow-once", "name": "Allow", "kind": "allow_once" },
                          { "id": "reject-once", "name": "Deny", "kind": "reject_once" }
                        ]
                      }
                    }
                  ]
                }
                """.trimIndent(),
            )
            .respondOk("permissions.respond")
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 1 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            host.answerFromNotification("s1", "p1-7", allowOptionId = null, allow = false)

            val sent = channel.recorded.last { it.method == "permissions.respond" }.params
            assertEquals("p1-7", sent["requestId"]!!.jsonPrimitive.content)
            assertEquals("reject-once", sent["optionId"]!!.jsonPrimitive.content)
            assertTrue(host.answers.of("s1").hidden.contains("p1-7"))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `a problem report is answered as sent only with the id Kettu gave it`() = runBlocking {
        val channel = FixtureChannel().respondOk("sessions.answerReport")
        val answers = answerer(channel)
        val report = ThreadRequest.ProblemReport(
            ProblemReportEntry(id = "report-1", title = "Sessions stop loading", details = "Opening any session fails."),
        )

        assertFalse(answers.answer("s1", report, "sent"))
        assertFalse(answers.answer("s1", report, "sent", mapOf("reportId" to "")))
        assertTrue(channel.recorded.none { it.method == "sessions.answerReport" })

        assertTrue(answers.answer("s1", report, "sent", mapOf("reportId" to "KR-7Q2M4X")))
        val outcome = channel.lastRequest!!.params["outcome"]!!.jsonObject
        assertEquals("sent", outcome["kind"]!!.jsonPrimitive.content)
        assertEquals("KR-7Q2M4X", outcome["reportId"]!!.jsonPrimitive.content)
    }

    @Test
    fun `a notification's Deny for a request answered meanwhile sends nothing`() = runBlocking {
        val channel = FixtureChannel()
            .respondJson("sessions.requests", """{ "entries": [] }""")
            .respondOk("permissions.respond")
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 1 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            host.answerFromNotification("s1", "p1-7", allowOptionId = null, allow = false)

            assertTrue(channel.recorded.none { it.method == "permissions.respond" })
        } finally {
            host.stop()
        }
    }

    @Test
    fun `routine change requests send routines answerChange and enforce verification on confirm`() = runBlocking {
        val channel = FixtureChannel().respondOk("routines.answerChange")
        var verifyCalls = 0
        var allowVerify = false
        val answers = answerer(channel, mayAllow = {
            verifyCalls += 1
            allowVerify
        })
        val change = ThreadRequest.RoutineChange(
            RoutineChangeEntry(
                id = "e:rc-1",
                action = RoutineChangeEntry.Action.CREATE,
                routine = RoutineChangeEntry.CardFields(name = "Morning triage"),
            ),
        )

        // Declining sends immediately without biometric verification.
        assertTrue(answers.answer("s1", change, "decline"))
        assertEquals(0, verifyCalls)
        assertEquals("routines.answerChange", channel.lastRequest!!.method)
        assertEquals("s1", channel.lastRequest!!.params["sessionId"]!!.jsonPrimitive.content)
        assertEquals("e:rc-1", channel.lastRequest!!.params["entryId"]!!.jsonPrimitive.content)
        assertEquals("decline", channel.lastRequest!!.params["decision"]!!.jsonPrimitive.content)
        assertTrue(answers.of("s1").hides(change))

        // Confirming checks biometric verification first.
        val change2 = ThreadRequest.RoutineChange(
            RoutineChangeEntry(
                id = "e:rc-2",
                action = RoutineChangeEntry.Action.RUN,
                routineId = "r-1",
                routine = RoutineChangeEntry.CardFields(name = "Nightly sweep"),
            ),
        )
        answers.answer("s1", change2, "confirm")
        assertEquals(1, verifyCalls)
        assertFalse(answers.of("s1").hides(change2))

        allowVerify = true
        assertTrue(answers.answer("s1", change2, "confirm"))
        assertEquals(2, verifyCalls)
        assertEquals("routines.answerChange", channel.lastRequest!!.method)
        assertEquals("e:rc-2", channel.lastRequest!!.params["entryId"]!!.jsonPrimitive.content)
        assertEquals("confirm", channel.lastRequest!!.params["decision"]!!.jsonPrimitive.content)
        assertTrue(answers.of("s1").hides(change2))
    }

    @Test
    fun `batch permission allow runs biometric verification once across items and preserves failures`() = runBlocking {
        val channelA = FixtureChannel().respondOk("permissions.respond")
        val channelB = FixtureChannel().fail("permissions.respond", "offline", "Computer offline")
        var perItemMayAllowCalls = 0
        val answererA = answerer(channelA, mayAllow = {
            perItemMayAllowCalls += 1
            true
        })
        val answererB = answerer(channelB, mayAllow = {
            perItemMayAllowCalls += 1
            true
        })

        val permA = ThreadRequest.Permission(
            tool = ToolEntry(id = "t-a", title = "Edit A", toolKind = ToolEntry.Kind.EDIT),
            permission = PendingPermission(requestId = "req-a", options = options),
        )
        val permB = ThreadRequest.Permission(
            tool = ToolEntry(id = "t-b", title = "Edit B", toolKind = ToolEntry.Kind.EDIT),
            permission = PendingPermission(requestId = "req-b", options = options),
        )
        val targets = listOf(
            BatchPermissionTarget("e-a", "s-a", permA, answererA),
            BatchPermissionTarget("e-b", "s-b", permB, answererB),
        )

        // Cancelled batch verification sends nothing.
        var batchVerifyCalls = 0
        val cancelled = executeBatchPermissionAnswers(
            targets = targets,
            allow = true,
            verifyBatchAllow = {
                batchVerifyCalls += 1
                false
            },
        )
        assertFalse(cancelled.verified)
        assertEquals(1, batchVerifyCalls)
        assertEquals(0, channelA.recorded.size)
        assertEquals(0, channelB.recorded.size)

        // Approved batch verification runs once, skips per-item prompts, hides succeeded, and keeps failed with reason.
        val approved = executeBatchPermissionAnswers(
            targets = targets,
            allow = true,
            verifyBatchAllow = {
                batchVerifyCalls += 1
                true
            },
        )
        assertTrue(approved.verified)
        assertEquals(2, batchVerifyCalls)
        assertEquals(0, perItemMayAllowCalls)
        assertEquals(listOf("e-a", "e-b"), approved.dispatchedIds)
        assertTrue(answererA.of("s-a").hides(permA))
        assertFalse(answererB.of("s-b").hides(permB))
        assertTrue(approved.failedIds.containsKey("e-b"))
        assertTrue(answererB.of("s-b").failure(permB)!!.isNotBlank())
        assertEquals("allow-once", channelA.lastRequest!!.params["optionId"]!!.jsonPrimitive.content)

        // Batch deny never prompts for biometric verification.
        val channelC = FixtureChannel().respondOk("permissions.respond")
        val answererC = answerer(channelC, mayAllow = {
            perItemMayAllowCalls += 1
            false
        })
        val permC = ThreadRequest.Permission(
            tool = ToolEntry(id = "t-c", title = "Edit C", toolKind = ToolEntry.Kind.EDIT),
            permission = PendingPermission(requestId = "req-c", options = options),
        )
        val denied = executeBatchPermissionAnswers(
            targets = listOf(BatchPermissionTarget("e-c", "s-c", permC, answererC)),
            allow = false,
            verifyBatchAllow = {
                batchVerifyCalls += 1
                false
            },
        )
        assertTrue(denied.verified)
        assertEquals(2, batchVerifyCalls)
        assertEquals(0, perItemMayAllowCalls)
        assertEquals("reject-once", channelC.lastRequest!!.params["optionId"]!!.jsonPrimitive.content)
        assertTrue(answererC.of("s-c").hides(permC))
    }

    @Test
    fun `notification quick answers only dismiss after acceptance and notify on in-flight conflicts`() = runBlocking<Unit> {
        val inFlight = CompletableDeferred<Unit>()
        val channel = FixtureChannel().handle("permissions.respond") {
            inFlight.await()
            JsonNull
        }
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 1 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            // Start an in-flight answer for (s1, p1-7).
            assertTrue(host.answers.answer("s1", request, "allow_once"))

            // Concurrent Allow from notification must not trigger onAccepted and must surface onNotSent.
            var allowAccepted = 0
            val allowNotSent = mutableListOf<String>()
            host.answerFromNotification(
                sessionId = "s1",
                requestId = "p1-7",
                allowOptionId = "allow-once",
                allow = true,
                onAccepted = { allowAccepted += 1 },
                onNotSent = { allowNotSent += it },
            )
            assertEquals(0, allowAccepted)
            assertEquals(1, allowNotSent.size)

            // Concurrent Deny from notification must not trigger onAccepted or fetch sessions.requests.
            var denyAccepted = 0
            val denyNotSent = mutableListOf<String>()
            host.answerFromNotification(
                sessionId = "s1",
                requestId = "p1-7",
                allowOptionId = null,
                allow = false,
                onAccepted = { denyAccepted += 1 },
                onNotSent = { denyNotSent += it },
            )
            assertEquals(0, denyAccepted)
            assertEquals(1, denyNotSent.size)
            assertTrue(channel.recorded.none { it.method == "sessions.requests" })

            // Concurrent question reply from notification returns false, does not trigger onAccepted, and calls onNotSent.
            var questionAccepted = 0
            val questionNotSent = mutableListOf<String>()
            val acceptedQuestion = host.answerQuestionFromNotification(
                sessionId = "s1",
                requestId = "p1-7",
                answer = QuestionAnswer(question = 0, choices = listOf(0), text = null),
                onAccepted = { questionAccepted += 1 },
                onNotSent = { questionNotSent += it },
            )
            assertFalse(acceptedQuestion)
            assertEquals(0, questionAccepted)
            assertEquals(1, questionNotSent.size)
            assertEquals(1, channel.recorded.count { it.method == "permissions.respond" })

            inFlight.complete(Unit)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `notification acceptance runs before synchronous failure notice and handles Deny race after fetch`() = runBlocking<Unit> {
        // 1. Synchronous offline failure must run onAccepted BEFORE onNotSent so dismissal cannot clobber the error notice.
        val offlineChannel = FixtureChannel().fail("permissions.respond", "offline", "Computer offline")
        val offlineHost = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 2 }),
            channel = offlineChannel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            val events = mutableListOf<String>()
            offlineHost.answerFromNotification(
                sessionId = "s1",
                requestId = "p1-7",
                allowOptionId = "allow-once",
                allow = true,
                onAccepted = { events += "accepted" },
                onNotSent = { events += "not_sent" },
            )
            assertEquals(listOf("accepted", "not_sent"), events)
        } finally {
            offlineHost.stop()
        }

        // 2. Deny racing with another answer that starts while sessions.requests is in flight must not dismiss.
        val fetchGate = CompletableDeferred<Unit>()
        val respondGate = CompletableDeferred<Unit>()
        val racingChannel = FixtureChannel()
            .handle("sessions.requests") {
                fetchGate.await()
                sh.kettu.kit.core.KettuJson.parseToJsonElement(
                    """
                    {
                      "entries": [
                        {
                          "kind": "tool",
                          "id": "tool-1",
                          "title": "Run tests",
                          "permission": {
                            "requestId": "p1-7",
                            "options": [
                              { "id": "allow-once", "name": "Allow", "kind": "allow_once" },
                              { "id": "reject-once", "name": "Deny", "kind": "reject_once" }
                            ]
                          }
                        }
                      ]
                    }
                    """.trimIndent(),
                )
            }
            .handle("permissions.respond") {
                respondGate.await()
                JsonNull
            }
        val racingHost = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 3 }),
            channel = racingChannel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            var denyAccepted = 0
            val denyNotSent = mutableListOf<String>()
            racingHost.answerFromNotification(
                sessionId = "s1",
                requestId = "p1-7",
                allowOptionId = null,
                allow = false,
                onAccepted = { denyAccepted += 1 },
                onNotSent = { denyNotSent += it },
            )
            // Another answer starts while Deny is awaiting sessions.requests.
            assertTrue(racingHost.answers.answer("s1", request, "allow_once"))

            // Now sessions.requests resolves and Deny attempts answers.answer -> conflict.
            fetchGate.complete(Unit)
            assertEquals(0, denyAccepted)
            assertEquals(1, denyNotSent.size)
            assertEquals(1, racingChannel.recorded.count { it.method == "permissions.respond" })

            respondGate.complete(Unit)
        } finally {
            racingHost.stop()
        }
    }

    @Test
    fun `only an answer that went from here counts as given here`() = runBlocking {
        var time = 0L
        val answerer = RequestAnswerer(
            client = HostClient(FixtureChannel().handle("permissions.respond") { JsonNull }),
            scope = scope,
            mayAllow = { true },
            computerName = { "Studio" },
            now = { time },
        )
        assertFalse(answerer.answeredHere("s", request))
        answerer.answer("s", request, "allow_once", mapOf("optionId" to "allow-once"))
        assertTrue(answerer.answeredHere("s", request))
        assertFalse(answerer.answeredHere("other", request))

        assertFalse(answerer.wasGivenHere("delivery"))
        answerer.givenHere("delivery") {
            assertTrue(answerer.wasGivenHere("delivery"))
            Result.failure<Unit>(IllegalStateException("refused"))
        }
        assertFalse(answerer.wasGivenHere("delivery"))
        answerer.givenHere("delivery") { Result.success(Unit) }
        assertTrue(answerer.wasGivenHere("delivery"))
        time += 60_000
        assertFalse(answerer.wasGivenHere("delivery"))
    }
}
