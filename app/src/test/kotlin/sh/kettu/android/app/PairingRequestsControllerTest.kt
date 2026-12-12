package cn.sparkon.tutti.app

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.hosts.formatDevicePlatformLabel
import cn.sparkon.tutti.ui.hosts.formatPairingCountdown
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.DiscoveryConfirm
import sh.kettu.kit.model.DiscoveryRequestEvent
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.JoinedDevice
import sh.kettu.kit.model.JoinedVia
import sh.kettu.kit.model.PairingRequest
import sh.kettu.kit.remote.Base64Url
import sh.kettu.kit.remote.DiscoveryTranscript
import sh.kettu.kit.remote.MAX_DEVICE_NAME
import sh.kettu.kit.remote.PairGroup

@OptIn(ExperimentalCoroutinesApi::class)
class PairingRequestsControllerTest {

    private class FakePairingHost(
        override val id: String,
        override val displayName: String,
        override val platform: String? = "darwin",
        override val relayId: String? = null,
        override var isOnline: Boolean = true,
        var pending: DiscoveryRequestEvent? = null,
        var pendingError: Throwable? = null,
        var answerHandler: (requestId: Int, add: Boolean, name: String) -> Boolean = { _, _, _ -> true },
    ) : PairingHostHandle {
        val answeredCalls = mutableListOf<Triple<Int, Boolean, String>>()
        var pendingFetchCount = 0

        override suspend fun pendingDiscovery(): DiscoveryRequestEvent? {
            pendingFetchCount += 1
            pendingError?.let { throw it }
            return pending
        }

        override suspend fun answerDiscovery(requestId: Int, add: Boolean, name: String): Boolean {
            answeredCalls.add(Triple(requestId, add, name))
            return answerHandler(requestId, add, name)
        }
    }

    @BeforeEach
    fun resetLocale() {
        KettuStrings.currentLocale = "en"
    }

    private fun sampleConfirm(
        deviceName: String = "Pixel 9",
        code: String = "123456",
        startedAt: Double = 1_000_000.0,
        expiresAt: Double = 1_120_000.0,
        deviceConfirmed: Boolean = true,
        transcript: DiscoveryTranscript? = null,
        group: PairGroup? = null,
        known: Boolean = false,
    ): DiscoveryConfirm = DiscoveryConfirm(
        device = PairingRequest(
            name = deviceName,
            model = "Pixel 9 Pro",
            kind = "android",
            platform = "android 15",
            known = known,
        ),
        code = code,
        startedAt = startedAt,
        expiresAt = expiresAt,
        deviceConfirmed = deviceConfirmed,
        transcript = transcript,
        group = group,
    )

    @Test
    fun `fetches pendingDiscovery on connect, ignores legacy errors, and drops on disconnect`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        var now = 1_005_000L
        val toasts = mutableListOf<String>()
        val hostA = FakePairingHost(
            id = "host-a",
            displayName = "Mac Studio",
            pending = DiscoveryRequestEvent(1, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceConfirmed = false))),
        )
        val legacyHost = FakePairingHost(
            id = "host-legacy",
            displayName = "Old Mac",
            pendingError = HostRpcException("unknown_method", "unsupported"),
        )
        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(hostA, legacyHost) },
            onToast = { toasts.add(it) },
            nowMs = { now },
        )

        controller.onHostConnected(hostA)
        controller.onHostConnected(legacyHost)
        advanceUntilIdle()

        assertEquals(1, controller.state.value.cards.size)
        val card = controller.state.value.frontCard!!
        assertEquals("123456", card.code)
        assertFalse(card.confirmed)
        assertTrue(toasts.isEmpty())

        // Device confirms the code -> card updates in place.
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(1, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceConfirmed = true))),
            ),
            hostA,
        )
        assertTrue(controller.state.value.frontCard!!.confirmed)

        // Disconnect clears pending requests for that host.
        controller.onHostDropped("host-a")
        assertNull(controller.state.value.frontCard)
        assertFalse(controller.waitsOn("host-a"))
    }

    @Test
    fun `expires stale requests past expiresAt and notifies user`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        var now = 1_005_000L
        val toasts = mutableListOf<String>()
        val cancelled = mutableListOf<Pair<String, Int>>()
        val host = FakePairingHost(id = "host-a", displayName = "MacBook")
        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(host) },
            onToast = { toasts.add(it) },
            onCancelDiscoveryNotice = { h, r -> cancelled.add(h to r) },
            nowMs = { now },
        )

        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(3, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "iPad", expiresAt = 1_010_000.0))),
            ),
            host,
        )
        assertNotNull(controller.state.value.frontCard)

        now = 1_010_001L
        controller.expire(now)
        assertNull(controller.state.value.frontCard)
        assertEquals(listOf("host-a" to 3), cancelled)
        assertEquals(listOf("The request from iPad expired"), toasts)
    }

    @Test
    fun `groups multi-host PairGroup requests with matching groupCode and supports bringForward`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        val now = 1_005_000L
        val relayA = "hylpivr464gluj5jwr4j6axvdd"
        val relayB = "jq2agnvu3wbvci2zadjsfe5mmv"
        val groupId = Base64Url.encode(ByteArray(16) { 0x5a })
        val group = PairGroup(groupId, listOf(relayA, relayB))

        val transcriptA = DiscoveryTranscript(
            handshakeHash = Base64Url.decode("bmTJkXXGFUOyg9mR_f9KHtOr2FBwaWqPF9kz2kg2g2g")!!,
            hostNonce = Base64Url.decode("AxkU7s25JcV5SGyYx-79tUAySE49-GlD2n_GxR5D0Eg")!!,
            deviceNonce = Base64Url.decode("8HZ2RsELbrYAh8fiMSbrQ-pZv4eRQIvBzkJWJ-LOwlc")!!,
        )
        val transcriptB = DiscoveryTranscript(
            handshakeHash = Base64Url.decode("VxflBq38JQGuM5xfb5QpMxhlNIq1oQEpvkn7DDsUg4c")!!,
            hostNonce = Base64Url.decode("nCU1N9gru8a1cIJimWTE_DV7wv5qFJTejIBK1ZozkkU")!!,
            deviceNonce = Base64Url.decode("yLtILc_-eL9P7Gv2PpUgSpIXKZ9S0IzOYfw7koyGMxo")!!,
        )

        val hostA = FakePairingHost(id = "host-a", displayName = "Studio", relayId = relayA)
        val hostB = FakePairingHost(id = "host-b", displayName = "Mini", relayId = relayB)
        val hostC = FakePairingHost(id = "host-c", displayName = "Air", relayId = "oc5cdhsnrg7ijahqbc5bczs2wy")

        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(hostA, hostB, hostC) },
            onToast = {},
            nowMs = { now },
        )

        // Independent request on hostC arrives first, so it is front by default.
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(1, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "Other Phone", code = "111222"))),
            ),
            hostC,
        )
        // First half of group on hostA stays ungrouped until hostB arrives too.
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(
                    2,
                    DiscoveryRequestEvent.State.Confirm(
                        sampleConfirm(deviceName = "iPhone 17", code = "000001", transcript = transcriptA, group = group),
                    ),
                ),
            ),
            hostA,
        )
        assertEquals(2, controller.state.value.cards.size)
        assertEquals("000001", controller.state.value.cards[1].code)
        assertNull(controller.state.value.cards[1].group)

        // Second half of group on hostB completes the group with cross-platform code "764749".
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(
                    5,
                    DiscoveryRequestEvent.State.Confirm(
                        sampleConfirm(deviceName = "iPhone 17", code = "000002", transcript = transcriptB, group = group),
                    ),
                ),
            ),
            hostB,
        )
        assertEquals(2, controller.state.value.cards.size)
        val groupCard = controller.state.value.cards[1]
        assertEquals(group, groupCard.group)
        assertEquals("764749", groupCard.code)
        assertEquals(listOf("host-a", "host-b"), groupCard.requests.map { it.hostId })

        // bringForward(hostB) promotes the grouped card to the front.
        assertEquals("host-c:1", controller.state.value.frontCard?.id)
        controller.bringForward("host-b")
        assertEquals(groupId, controller.state.value.frontCard?.id)
    }

    @Test
    fun `answer allow suppresses duplicate deviceJoined toast and handles gone and failures cleanly`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        val now = 1_005_000L
        val toasts = mutableListOf<String>()
        val host = FakePairingHost(id = "host-a", displayName = "MacBook Pro")
        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(host) },
            onToast = { toasts.add(it) },
            nowMs = { now },
        )

        // 1. Successful approval suppresses subsequent deviceJoined toast for the same host & name.
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(10, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "Pixel 9"))),
            ),
            host,
        )
        val card1 = controller.state.value.frontCard!!
        val res1 = controller.answer(card1, add = true, name = "  Work Pixel  ")
        assertEquals(PairingAnswerResult.Counted, res1)
        assertEquals(listOf(Triple(10, true, "Work Pixel")), host.answeredCalls)
        assertNull(controller.state.value.frontCard)
        assertEquals(listOf("“Work Pixel” is added"), toasts)

        // Subsequent deviceJoined from the host for the approved device must be suppressed.
        controller.receive(
            HostAdminEvent.DeviceJoined(JoinedDevice(id = "dev-1", name = "Work Pixel", via = JoinedVia.ACCOUNT)),
            host,
        )
        assertEquals(1, toasts.size)

        // 2. Host returning "gone" shows clear toast and removes card.
        toasts.clear()
        host.answerHandler = { _, _, _ -> false }
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(11, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "iPad Air"))),
            ),
            host,
        )
        val res2 = controller.answer(controller.state.value.frontCard!!, add = true, name = "iPad Air")
        assertEquals(PairingAnswerResult.Gone, res2)
        assertNull(controller.state.value.frontCard)
        assertEquals(listOf("The request from iPad Air was already answered somewhere else, or it ended"), toasts)

        // 3. RPC error on Allow keeps card open and returns Failed so sheet can display inline error.
        toasts.clear()
        host.answerHandler = { _, _, _ -> throw HostRpcException("forbidden", "Denied by host") }
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(12, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "Galaxy"))),
            ),
            host,
        )
        val res3 = controller.answer(controller.state.value.frontCard!!, add = true, name = "Galaxy")
        assertEquals(PairingAnswerResult.Failed("Denied by host"), res3)
        assertNotNull(controller.state.value.frontCard)

        // 4. Declining succeeds without name and dismisses card quietly.
        host.answerHandler = { _, _, _ -> true }
        val res4 = controller.answer(controller.state.value.frontCard!!, add = false, name = "")
        assertEquals(PairingAnswerResult.Counted, res4)
        assertNull(controller.state.value.frontCard)
        assertTrue(toasts.isEmpty())
    }

    @Test
    fun `closed elsewhere emits single toast and suppresses follow-up deviceJoined`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        val now = 1_005_000L
        val toasts = mutableListOf<String>()
        val host = FakePairingHost(id = "host-a", displayName = "Mac Studio")
        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(host) },
            onToast = { toasts.add(it) },
            nowMs = { now },
        )

        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(1, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "iPad"))),
            ),
            host,
        )
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(1, DiscoveryRequestEvent.State.Closed(reason = "added", answeredOn = "iPhone")),
            ),
            host,
        )
        assertEquals(listOf("iPad was added on iPhone"), toasts)

        // Follow-up deviceJoined within dedup window does not emit a second toast.
        controller.receive(
            HostAdminEvent.DeviceJoined(JoinedDevice(id = "dev-2", name = "iPad", via = JoinedVia.ACCOUNT)),
            host,
        )
        assertEquals(1, toasts.size)
    }

    @Test
    fun `formatting and Unicode code-point truncation helpers handle edge cases`() {
        assertEquals("0:00", formatPairingCountdown(0L))
        assertEquals("0:01", formatPairingCountdown(1L))
        assertEquals("1:42", formatPairingCountdown(102_000L))
        assertEquals("2:00", formatPairingCountdown(120_000L))

        assertEquals("iOS 26.1", formatDevicePlatformLabel("ios 26.1", "ios"))
        assertEquals("Android 15", formatDevicePlatformLabel("android 15", "android"))
        assertEquals("macOS", formatDevicePlatformLabel("darwin", "desktop"))
        assertEquals("HarmonyOS 6", formatDevicePlatformLabel("harmonyos 6", "harmonyos"))
        assertEquals("Android", formatDevicePlatformLabel("", "android"))

        val foxes = "🦊".repeat(70)
        val trimmed = PairingRequestsController.trimToMaxCodePoints(foxes, MAX_DEVICE_NAME)
        assertEquals(MAX_DEVICE_NAME, PairingRequestsController.codePointCount(trimmed))
        assertEquals("🦊".repeat(MAX_DEVICE_NAME), trimmed)
    }

    @Test
    fun `dismiss hides sheet locally while retaining pending request and re-surfacing on deviceConfirmed or reopen`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        val now = 1_005_000L
        val toasts = mutableListOf<String>()
        val cancelled = mutableListOf<Pair<String, Int>>()
        val host = FakePairingHost(id = "host-a", displayName = "Mac Studio")
        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(host) },
            onToast = { toasts.add(it) },
            onCancelDiscoveryNotice = { h, r -> cancelled.add(h to r) },
            nowMs = { now },
        )

        // 1. Incoming unconfirmed request shows on frontCard.
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(7, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "Mate 70", deviceConfirmed = false))),
            ),
            host,
        )
        val initialCard = controller.state.value.frontCard!!
        assertFalse(initialCard.confirmed)

        // 2. Dismissing hides frontCard locally but keeps the request in waiting/cards and waitsOn(host).
        controller.dismiss(initialCard)
        assertNull(controller.state.value.frontCard)
        assertEquals(1, controller.state.value.waiting.size)
        assertEquals(1, controller.state.value.cards.size)
        assertTrue(controller.waitsOn("host-a"))
        assertEquals(listOf("host-a" to 7), cancelled)

        // 3. Reopening via bringForward re-surfaces the retained card immediately.
        controller.bringForward("host-a")
        assertNotNull(controller.state.value.frontCard)
        assertEquals(initialCard.id, controller.state.value.frontCard?.id)

        // 4. Dismiss again, then when the asking device confirms the code (false -> true), card re-surfaces!
        controller.dismiss(controller.state.value.frontCard!!)
        assertNull(controller.state.value.frontCard)
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(7, DiscoveryRequestEvent.State.Confirm(sampleConfirm(deviceName = "Mate 70", deviceConfirmed = true))),
            ),
            host,
        )
        val resurfaced = controller.state.value.frontCard
        assertNotNull(resurfaced)
        assertTrue(resurfaced!!.confirmed)

        // 5. Dismiss again, then reopen() re-surfaces it too.
        controller.dismiss(resurfaced)
        assertNull(controller.state.value.frontCard)
        controller.reopen()
        assertNotNull(controller.state.value.frontCard)

        // 6. Dismiss once more and receive Closed(added) from another device: must still clean up & toast once.
        controller.dismiss(controller.state.value.frontCard!!)
        assertNull(controller.state.value.frontCard)
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(7, DiscoveryRequestEvent.State.Closed(reason = "added", answeredOn = "iPad")),
            ),
            host,
        )
        assertTrue(controller.state.value.waiting.isEmpty())
        assertTrue(controller.state.value.cards.isEmpty())
        assertFalse(controller.waitsOn("host-a"))
        assertEquals(listOf("Mate 70 was added on iPad"), toasts)

        // Follow-up deviceJoined within dedup window is still suppressed even though sheet was dismissed.
        controller.receive(
            HostAdminEvent.DeviceJoined(JoinedDevice(id = "dev-7", name = "Mate 70", via = JoinedVia.ACCOUNT)),
            host,
        )
        assertEquals(1, toasts.size)
    }

    @Test
    fun `dismissedCards tracks collapsed requests, reopen by cardId promotes target, and auto-expiry clears stale cards`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val controllerScope = TestScope(dispatcher)
        val startMs = 2_000_000L
        val toasts = mutableListOf<String>()
        val cancelled = mutableListOf<Pair<String, Int>>()
        val hostA = FakePairingHost(id = "host-a", displayName = "Mac Studio")
        val hostB = FakePairingHost(id = "host-b", displayName = "Mac Mini")
        val controller = PairingRequestsController(
            scope = controllerScope,
            hostsProvider = { listOf(hostA, hostB) },
            onToast = { toasts.add(it) },
            onCancelDiscoveryNotice = { h, r -> cancelled.add(h to r) },
            nowMs = { startMs + testScheduler.currentTime },
        )

        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(
                    1,
                    DiscoveryRequestEvent.State.Confirm(
                        sampleConfirm(
                            deviceName = "iPhone 17",
                            code = "482913",
                            startedAt = startMs.toDouble(),
                            expiresAt = (startMs + 30_000L).toDouble(),
                        ),
                    ),
                ),
            ),
            hostA,
        )
        controller.receive(
            HostAdminEvent.Discovery(
                DiscoveryRequestEvent(
                    2,
                    DiscoveryRequestEvent.State.Confirm(
                        sampleConfirm(
                            deviceName = "iPad Pro",
                            code = "901234",
                            startedAt = startMs.toDouble(),
                            expiresAt = (startMs + 60_000L).toDouble(),
                        ),
                    ),
                ),
            ),
            hostB,
        )

        val cardA = controller.state.value.frontCard!!
        assertEquals("482 913", cardA.formattedCode)
        assertTrue(controller.state.value.dismissedCards.isEmpty())

        // Dismiss both cards without declining them.
        controller.dismiss(cardA)
        val cardB = controller.state.value.frontCard!!
        controller.dismiss(cardB)
        assertNull(controller.state.value.frontCard)
        assertEquals(listOf(cardA.id, cardB.id), controller.state.value.dismissedCards.map { it.id })
        assertTrue(hostA.answeredCalls.isEmpty())
        assertTrue(hostB.answeredCalls.isEmpty())

        // Reopen specifically targets cardB and brings it to frontCard.
        controller.reopen(cardB.id)
        assertEquals(cardB.id, controller.state.value.frontCard?.id)
        assertEquals(listOf(cardA.id), controller.state.value.dismissedCards.map { it.id })

        // Dismiss cardB again and advance virtual clock past cardA's expiry.
        controller.dismiss(cardB)
        advanceTimeBy(31_000L)
        runCurrent()
        assertEquals(listOf(cardB.id), controller.state.value.dismissedCards.map { it.id })
        assertTrue(cancelled.contains("host-a" to 1))
        assertTrue(toasts.any { it.contains("iPhone 17") })

        // Advance past cardB's expiry so queue becomes completely empty.
        advanceTimeBy(31_000L)
        runCurrent()
        assertTrue(controller.state.value.waiting.isEmpty())
        assertTrue(controller.state.value.dismissedCards.isEmpty())
        assertNull(controller.state.value.frontCard)
    }
}
