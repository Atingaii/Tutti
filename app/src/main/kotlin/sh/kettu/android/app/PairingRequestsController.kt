package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import sh.kettu.kit.client.answerDiscovery
import sh.kettu.kit.client.pendingDiscovery
import sh.kettu.kit.model.DiscoveryConfirm
import sh.kettu.kit.model.DiscoveryRequestEvent
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.JoinedDevice
import sh.kettu.kit.model.PairingRequest
import sh.kettu.kit.remote.Discovery
import sh.kettu.kit.remote.DiscoveryTranscript
import sh.kettu.kit.remote.MAX_DEVICE_NAME
import sh.kettu.kit.remote.PairGroup

/** Minimal host surface required by [PairingRequestsController], enabling pure JVM unit tests. */
interface PairingHostHandle {
    val id: String
    val displayName: String
    val platform: String?
    val relayId: String?
    val isOnline: Boolean
    suspend fun pendingDiscovery(): DiscoveryRequestEvent?
    suspend fun answerDiscovery(requestId: Int, add: Boolean, name: String): Boolean
}

/** Adapter binding a live [HostModel] to [PairingHostHandle]. */
class HostModelPairingHandle(private val host: HostModel) : PairingHostHandle {
    override val id: String get() = host.id
    override val displayName: String get() = host.state.value.name
    override val platform: String? get() = host.state.value.platform
    override val relayId: String? get() = host.relayId
    override val isOnline: Boolean get() = host.isOnline
    override suspend fun pendingDiscovery(): DiscoveryRequestEvent? = host.client.pendingDiscovery()
    override suspend fun answerDiscovery(requestId: Int, add: Boolean, name: String): Boolean =
        host.client.answerDiscovery(requestId = requestId, add = add, name = name)
}

/** One pending same-account discovery request waiting on a single host. */
data class WaitingDiscoveryRequest(
    val hostId: String,
    val requestId: Int,
    val confirm: DiscoveryConfirm,
    /** When it ends on this phone's clock, in milliseconds. */
    val endsAt: Double,
) {
    val key: String get() = "$hostId:$requestId"
}

/**
 * Approval card shown in the global pairing sheet: either a single host request or a grouped
 * multi-host batch sharing one combined 6-digit verification code.
 */
data class PairingRequestCard(
    val requests: List<WaitingDiscoveryRequest>,
    val group: PairGroup?,
    val code: String,
) {
    val id: String get() = group?.id ?: requests.first().key
    val device: PairingRequest get() = requests.first().confirm.device
    val startedAt: Double get() = requests.minOf { it.confirm.startedAt }
    /** When the first of them ends on this phone's clock. */
    val endsAt: Double get() = requests.minOf { it.endsAt }
    val confirmed: Boolean get() = requests.all { it.confirm.deviceConfirmed }
    /** Six-digit verification code grouped as `XXX XXX` for banners and sheets. */
    val formattedCode: String get() = if (code.length == 6) "${code.take(3)} ${code.takeLast(3)}" else code
}

/** Immutable UI snapshot exposed to the root app shell and Computers/Home banners. */
data class PairingRequestsUiState(
    val waiting: List<WaitingDiscoveryRequest> = emptyList(),
    val cards: List<PairingRequestCard> = emptyList(),
    val frontCard: PairingRequestCard? = null,
    val dismissedCards: List<PairingRequestCard> = emptyList(),
)

/** Outcome returned by [PairingRequestsController.answer]. */
sealed class PairingAnswerResult {
    data object Counted : PairingAnswerResult()
    data object Gone : PairingAnswerResult()
    data class Failed(val message: String) : PairingAnswerResult()
}

/**
 * Coordinates incoming same-account discovery pairing requests across all connected hosts,
 * matching iOS `PairingRequests` and desktop host-admin discovery semantics:
 * - Fetches `remote.pendingDiscovery` whenever a host connects and listens to `remote.discovery` events;
 * - Drops pending requests on disconnect and expires requests once they end on this phone's clock;
 * - Groups multi-host `PairGroup` batches when every host in the group is connected and waiting;
 * - Prioritizes a host's card when brought forward from a push notification;
 * - Submits `remote.answerDiscovery`, suppresses duplicate joined toasts for local approvals, and surfaces errors.
 */
class PairingRequestsController(
    private val scope: CoroutineScope,
    private val hostsProvider: () -> List<PairingHostHandle>,
    private val onToast: (String) -> Unit,
    private val onNotifyDiscovery: ((host: PairingHostHandle, requestId: Int, deviceName: String) -> Unit)? = null,
    private val onCancelDiscoveryNotice: ((hostId: String, requestId: Int) -> Unit)? = null,
    private val nowMs: () -> Long = System::currentTimeMillis,
) {
    private data class AddedRecord(val hostId: String, val name: String, val atMs: Long)
    private data class JoinRecord(val hostId: String, val hostName: String, val device: JoinedDevice, val atMs: Long)
    private data class AddedElsewhereRecord(val hostIds: Set<String>, val message: String, val atMs: Long)

    private val waitingList = ArrayList<WaitingDiscoveryRequest>()
    private val dismissed = HashSet<String>()
    private val answered = HashMap<String, Boolean>()
    private val finished = HashMap<String, Long>()
    private val hostGenerations = HashMap<String, Long>()
    private val pendingFetchJobs = HashMap<String, Job>()
    private val notifiedAddedKeys = HashSet<String>()
    private val added = ArrayList<AddedRecord>()
    private val joins = ArrayList<JoinRecord>()
    private var addedElsewhere: AddedElsewhereRecord? = null
    private var forwardHostId: String? = null
    private var expirationJob: Job? = null

    private val _state = MutableStateFlow(PairingRequestsUiState())
    val state: StateFlow<PairingRequestsUiState> = _state.asStateFlow()

    /** Handles `remote.discovery` and `remote.deviceJoined` events from a host. */
    fun receive(event: HostAdminEvent, host: PairingHostHandle) {
        when (event) {
            is HostAdminEvent.Discovery -> receiveDiscovery(event.event, host)
            is HostAdminEvent.DeviceJoined -> onDeviceJoined(event.device, host)
            else -> Unit
        }
    }

    /** Fetches any currently pending discovery request as soon as a host comes online. */
    fun onHostConnected(host: PairingHostHandle) {
        val generation = nextHostGeneration(host.id)
        pendingFetchJobs.remove(host.id)?.cancel()
        val job = scope.launch {
            try {
                val pending = try {
                    host.pendingDiscovery()
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Throwable) {
                    null
                } ?: return@launch
                if (hostGenerations[host.id] != generation || !host.isOnline) return@launch
                receiveDiscovery(pending, host)
            } finally {
                val self = coroutineContext[Job]
                if (self != null && pendingFetchJobs[host.id] === self) {
                    pendingFetchJobs.remove(host.id)
                }
            }
        }
        if (job.isActive) {
            pendingFetchJobs[host.id] = job
        }
    }

    /** Clears pending discovery requests belonging to a disconnected or removed host. */
    fun onHostDropped(hostId: String) {
        nextHostGeneration(hostId)
        pendingFetchJobs.remove(hostId)?.cancel()
        val prefix = "$hostId:"
        val removedDismissed = dismissed.removeAll { it.startsWith(prefix) }
        val removed = waitingList.filter { it.hostId == hostId }
        if (removed.isEmpty()) {
            if (removedDismissed) publishState()
            return
        }
        waitingList.removeAll { it.hostId == hostId }
        for (req in removed) {
            answered.remove(req.key)
            notifiedAddedKeys.remove(req.key)
            dismissed.remove(req.key)
            onCancelDiscoveryNotice?.invoke(req.hostId, req.requestId)
        }
        if (forwardHostId == hostId) {
            forwardHostId = null
        }
        scheduleExpiration()
        publishState()
    }

    /** Expires waiting requests whose end on this phone's clock has passed. */
    fun expire(now: Long = nowMs()) {
        pruneFinished(now)
        val expired = waitingList.filter { it.endsAt <= now.toDouble() }
        if (expired.isEmpty()) {
            scheduleExpiration()
            return
        }
        waitingList.removeAll { it.endsAt <= now.toDouble() }
        for (req in expired) {
            answered.remove(req.key)
            notifiedAddedKeys.remove(req.key)
            dismissed.remove(req.key)
            markFinished(req.key, endsAtMs = req.endsAt.toLong(), now = now)
            onCancelDiscoveryNotice?.invoke(req.hostId, req.requestId)
        }
        if (forwardHostId != null && waitingList.none { it.hostId == forwardHostId }) {
            forwardHostId = null
        }
        scheduleExpiration()
        publishState()
        endedNote(reason = "expired", name = expired.first().confirm.device.name)?.let(onToast)
    }

    /** Prioritizes any waiting discovery request for [hostId], un-dismisses it, and refreshes if online. */
    fun bringForward(hostId: String) {
        forwardHostId = hostId
        val prefix = "$hostId:"
        dismissed.removeAll { it.startsWith(prefix) }
        for (card in buildCards()) {
            if (card.requests.any { it.hostId == hostId }) {
                card.requests.forEach { dismissed.remove(it.key) }
            }
        }
        publishState()
        val host = hostsProvider().firstOrNull { it.id == hostId }
        if (host != null && host.isOnline && waitingList.none { it.hostId == hostId }) {
            onHostConnected(host)
        }
    }

    /**
     * Hides a waiting request sheet locally on this device while keeping the request in the
     * pending queue so it can re-surface on `deviceConfirmed` or when reopened.
     */
    fun dismiss(card: PairingRequestCard) {
        for (req in card.requests) {
            dismissed.add(req.key)
            onCancelDiscoveryNotice?.invoke(req.hostId, req.requestId)
        }
        if (forwardHostId != null && card.requests.any { it.hostId == forwardHostId }) {
            forwardHostId = null
        }
        scheduleExpiration()
        publishState()
    }

    /** Re-surfaces dismissed pending request sheets (all pending cards when [cardId] is null). */
    fun reopen(cardId: String? = null) {
        if (cardId == null) {
            if (dismissed.isEmpty()) return
            dismissed.clear()
        } else {
            val card = buildCards().firstOrNull { it.id == cardId } ?: return
            var changed = false
            for (req in card.requests) {
                if (dismissed.remove(req.key)) changed = true
            }
            if (!changed && forwardHostId == card.requests.firstOrNull()?.hostId) return
            forwardHostId = card.requests.firstOrNull()?.hostId
        }
        publishState()
    }

    /** Schedules automatic expiry for the earliest pending request, even while collapsed to the banner. */
    private fun scheduleExpiration() {
        expirationJob?.cancel()
        expirationJob = null
        val soonest = waitingList.minOfOrNull { it.endsAt } ?: return
        val startNow = nowMs()
        val delayMs = (soonest.toLong() - startNow).coerceAtLeast(0L) + 200L
        expirationJob = scope.launch {
            delay(delayMs)
            val afterNow = nowMs()
            if (afterNow.toDouble() >= soonest) {
                expire(afterNow)
            }
        }
    }

    private fun isDismissed(card: PairingRequestCard): Boolean =
        card.requests.all { it.key in dismissed }

    /** Returns true when at least one discovery request is waiting on [hostId]. */
    fun waitsOn(hostId: String): Boolean = waitingList.any { it.hostId == hostId }

    /**
     * Submits the user's approval or rejection for every request in [card].
     * Callers must run biometric/device credential authentication before invoking with `add = true`.
     */
    suspend fun answer(card: PairingRequestCard, add: Boolean, name: String): PairingAnswerResult {
        val trimmedName = if (add) trimToMaxCodePoints(name.trim(), MAX_DEVICE_NAME) else ""
        if (add && trimmedName.isEmpty()) {
            return PairingAnswerResult.Failed(KettuStrings.t("Enter a name for this device"))
        }

        val hostsById = hostsProvider().associateBy { it.id }
        var goneCount = 0
        var failureMessage: String? = null
        var alreadyNotifiedAdded = false
        val now = nowMs()

        for (req in card.requests) {
            val host = hostsById[req.hostId]
            if (host == null) {
                if (add) {
                    failureMessage = KettuStrings.t("Computer is offline")
                } else {
                    removeWaitingKey(req.key, req.hostId, req.requestId)
                }
                continue
            }

            answered[req.key] = add
            val addedEntry = if (add) AddedRecord(hostId = host.id, name = trimmedName, atMs = now) else null
            if (addedEntry != null) {
                added.add(addedEntry)
            }

            try {
                val counted = host.answerDiscovery(
                    requestId = req.requestId,
                    add = add,
                    name = if (add) trimmedName else "",
                )
                if (!counted) {
                    goneCount += 1
                    answered.remove(req.key)
                    if (addedEntry != null) added.remove(addedEntry)
                }
                markFinished(req.key, endsAtMs = req.endsAt.toLong())
                if (notifiedAddedKeys.remove(req.key)) {
                    alreadyNotifiedAdded = true
                }
                removeWaitingKey(req.key, req.hostId, req.requestId)
            } catch (e: Throwable) {
                answered.remove(req.key)
                if (addedEntry != null) added.remove(addedEntry)
                notifiedAddedKeys.remove(req.key)
                if (add) {
                    failureMessage = e.message?.takeIf { it.isNotBlank() }
                        ?: KettuStrings.t("Couldn't send your answer")
                } else {
                    removeWaitingKey(req.key, req.hostId, req.requestId)
                    failureMessage = e.message?.takeIf { it.isNotBlank() }
                }
            }
        }

        if (forwardHostId != null && waitingList.none { it.hostId == forwardHostId }) {
            forwardHostId = null
        }
        scheduleExpiration()
        publishState()

        return when {
            failureMessage != null -> PairingAnswerResult.Failed(failureMessage)
            goneCount > 0 -> {
                onToast(
                    KettuStrings.tf(
                        "The request from %@ was already answered somewhere else, or it ended",
                        card.device.name,
                    ),
                )
                PairingAnswerResult.Gone
            }
            else -> {
                if (add && !alreadyNotifiedAdded) {
                    onToast(KettuStrings.tf("“%@” is added", trimmedName))
                }
                PairingAnswerResult.Counted
            }
        }
    }

    private fun receiveDiscovery(event: DiscoveryRequestEvent, host: PairingHostHandle) {
        val key = "${host.id}:${event.requestId}"
        when (val state = event.state) {
            is DiscoveryRequestEvent.State.Confirm -> {
                val now = nowMs()
                pruneFinished(now)
                val confirm = state.confirm
                val endsAt = confirm.endsAt(arrivedMs = now)
                if (endsAt <= now.toDouble()) return
                val finishedUntil = finished[key]
                if (finishedUntil != null && finishedUntil > now) return
                val next = WaitingDiscoveryRequest(
                    hostId = host.id,
                    requestId = event.requestId,
                    confirm = confirm,
                    endsAt = endsAt,
                )
                val idx = waitingList.indexOfFirst { it.key == key }
                val isNew = idx < 0
                if (isNew) {
                    dismissed.remove(key)
                    waitingList.add(next)
                } else {
                    val becameConfirmed = !waitingList[idx].confirm.deviceConfirmed && confirm.deviceConfirmed
                    waitingList[idx] = next
                    if (becameConfirmed || forwardHostId == host.id) {
                        dismissed.remove(key)
                    }
                }
                scheduleExpiration()
                publishState()
                if (isNew) {
                    onNotifyDiscovery?.invoke(host, event.requestId, confirm.device.name)
                }
            }
            is DiscoveryRequestEvent.State.Closed -> {
                dismissed.remove(key)
                val idx = waitingList.indexOfFirst { it.key == key }
                val closed = if (idx >= 0) waitingList.removeAt(idx) else null
                markFinished(key, endsAtMs = closed?.endsAt?.toLong())
                if (closed == null) return
                onCancelDiscoveryNotice?.invoke(closed.hostId, closed.requestId)
                val mine = answered.remove(key)
                if (forwardHostId == closed.hostId && waitingList.none { it.hostId == closed.hostId }) {
                    forwardHostId = null
                }
                scheduleExpiration()
                publishState()

                // For a multi-host group, emit only one closing toast once the last request closes.
                val group = closed.confirm.group
                if (group != null && waitingList.any { it.confirm.group?.id == group.id }) {
                    return
                }

                val name = closed.confirm.device.name
                if (mine != null) {
                    if (mine && state.reason == "added") {
                        notifiedAddedKeys.add(key)
                        onToast(KettuStrings.tf("“%@” is added", name))
                    } else if (state.reason != "added" && state.reason != "rejected") {
                        endedNote(reason = state.reason, name = name)?.let(onToast)
                    }
                    return
                }

                val place = state.answeredOn ?: host.displayName
                val said = closedNote(reason = state.reason, name = name, place = place) ?: return
                if (state.reason == "added") {
                    val now = nowMs()
                    val affectedHostIds = if (group != null) {
                        val matched = hostsProvider()
                            .filter { it.relayId != null && it.relayId in group.hosts }
                            .map { it.id }
                            .toSet()
                        matched.ifEmpty { setOf(host.id) }
                    } else {
                        setOf(host.id)
                    }
                    addedElsewhere = AddedElsewhereRecord(hostIds = affectedHostIds, message = said, atMs = now)
                }
                onToast(said)
            }
        }
    }

    private fun onDeviceJoined(device: JoinedDevice, host: PairingHostHandle) {
        val now = nowMs()
        added.removeAll { now - it.atMs > JOIN_DEDUP_WINDOW_MS }
        joins.removeAll { now - it.atMs > JOIN_DEDUP_WINDOW_MS }

        // Suppress duplicate joined toast when this phone just approved the device.
        val localIdx = added.indexOfFirst { it.hostId == host.id && it.name == device.name }
        if (localIdx >= 0) {
            added.removeAt(localIdx)
            return
        }

        joins.add(JoinRecord(hostId = host.id, hostName = host.displayName, device = device, atMs = now))

        // If a discovery card is still open for this host, its Closed event will display the toast.
        if (waitingList.any { it.hostId == host.id }) return

        // Avoid a second toast if another device's approval just closed the request for this host.
        val elsewhere = addedElsewhere
        if (elsewhere != null && host.id in elsewhere.hostIds && now - elsewhere.atMs <= JOIN_DEDUP_WINDOW_MS) {
            return
        }

        val matching = joins.filter { it.device.id == device.id }
        val message = if (matching.size <= 1) {
            KettuStrings.tf("%@ joined %@", device.name, host.displayName)
        } else {
            KettuStrings.tf("%@ joined ^[%lld computer](inflect: true)", device.name, matching.size)
        }
        onToast(message)
    }

    private fun nextHostGeneration(hostId: String): Long {
        val next = (hostGenerations[hostId] ?: 0L) + 1L
        hostGenerations[hostId] = next
        return next
    }

    private fun pruneFinished(now: Long = nowMs()) {
        finished.entries.removeAll { it.value <= now }
    }

    private fun markFinished(key: String, endsAtMs: Long? = null, now: Long = nowMs()) {
        pruneFinished(now)
        val deadline = maxOf(endsAtMs ?: 0L, now + FINISHED_TOMBSTONE_TTL_MS)
        val existing = finished[key] ?: 0L
        if (deadline > existing) {
            finished[key] = deadline
        }
    }

    private fun removeWaitingKey(key: String, hostId: String, requestId: Int) {
        waitingList.removeAll { it.key == key }
        dismissed.remove(key)
        onCancelDiscoveryNotice?.invoke(hostId, requestId)
    }

    private fun publishState() {
        val cards = buildCards()
        val visible = cards.filter { !isDismissed(it) }
        val hidden = cards.filter { isDismissed(it) }
        val front = forwardHostId?.let { target ->
            visible.firstOrNull { card -> card.requests.any { it.hostId == target } }
        } ?: visible.firstOrNull()
        _state.value = PairingRequestsUiState(
            waiting = waitingList.toList(),
            cards = cards,
            frontCard = front,
            dismissedCards = hidden,
        )
    }

    private fun buildCards(): List<PairingRequestCard> {
        val hosts = hostsProvider()
        val cards = ArrayList<PairingRequestCard>()
        val done = HashSet<String>()
        for (req in waitingList) {
            if (req.key in done) continue
            val group = req.confirm.group
            val grouped = if (group != null) buildGroupCard(group, hosts) else null
            if (grouped != null) {
                grouped.requests.forEach { done.add(it.key) }
                cards.add(grouped)
            } else {
                done.add(req.key)
                cards.add(
                    PairingRequestCard(
                        requests = listOf(req),
                        group = null,
                        code = req.confirm.code,
                    ),
                )
            }
        }
        return cards
    }

    private fun buildGroupCard(group: PairGroup, hosts: List<PairingHostHandle>): PairingRequestCard? {
        val groupedRequests = ArrayList<WaitingDiscoveryRequest>(group.hosts.size)
        val parts = ArrayList<Pair<String, DiscoveryTranscript>>(group.hosts.size)
        for (relayId in group.hosts) {
            val host = hosts.firstOrNull { it.relayId == relayId && it.isOnline } ?: return null
            val request = waitingList.firstOrNull { it.hostId == host.id && it.confirm.group?.id == group.id }
                ?: return null
            val transcript = request.confirm.transcript ?: return null
            groupedRequests.add(request)
            parts.add(relayId to transcript)
        }
        val code = Discovery.groupCode(parts) ?: return null
        return PairingRequestCard(requests = groupedRequests, group = group, code = code)
    }

    companion object {
        private const val JOIN_DEDUP_WINDOW_MS: Long = 30_000L
        private const val FINISHED_TOMBSTONE_TTL_MS: Long = 180_000L

        /** User-facing message when a request was closed elsewhere or ended unanswered. */
        fun closedNote(reason: String, name: String, place: String): String? = when (reason) {
            "added" -> KettuStrings.tf("%@ was added on %@", name, place)
            "rejected" -> KettuStrings.tf("%@ was turned down on %@", name, place)
            else -> endedNote(reason = reason, name = name)
        }

        /** User-facing message explaining why a request ended without an answer. */
        fun endedNote(reason: String, name: String): String? = when (reason) {
            "cancelled" -> KettuStrings.tf("%@ stopped asking to connect", name)
            "expired" -> KettuStrings.tf("The request from %@ expired", name)
            "stopped" -> KettuStrings.tf("The request from %@ ended because remote access stopped", name)
            else -> null
        }

        /** Counts Unicode code points to match desktop/host 64-character device name limits. */
        fun codePointCount(text: String): Int = text.codePointCount(0, text.length)

        /** Truncates [text] to at most [maxCodePoints] Unicode code points without splitting surrogate pairs. */
        fun trimToMaxCodePoints(text: String, maxCodePoints: Int): String {
            if (codePointCount(text) <= maxCodePoints) return text
            val endIndex = text.offsetByCodePoints(0, maxCodePoints)
            return text.substring(0, endIndex)
        }
    }
}
