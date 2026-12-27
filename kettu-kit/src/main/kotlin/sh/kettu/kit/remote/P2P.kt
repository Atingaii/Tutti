// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import sh.kettu.kit.core.str
import java.util.IdentityHashMap
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

// Peer-to-peer WebRTC DataChannel signaling, anti-abuse guards, multi-STUN NAT diagnostics,
// single-RTCPeerConnection dual-channel lifecycle (`kettu` + `kettu-data`), and exponential backoff.
// Pure JVM (zero Android SDK imports) and strictly zero TURN servers.

/** Shared constants for Kettu's encrypted Control Lane `p2p.*` signaling and DataChannel transport. */
object P2PConstants {
    /** Welcome feature advertised by a host that answers P2P control-channel offers. */
    const val FEATURE: String = "p2p"

    /** Welcome feature advertised by a host that accepts `kettu-data` DataChannels for Data Lanes. */
    const val DATA_FEATURE: String = "p2p-data"

    /** Ordered DataChannel label for Control Lane traffic. */
    const val CONTROL_LABEL: String = "kettu"

    /** Ordered DataChannel label for independent Data Lane (`role: "data"`) traffic. */
    const val DATA_LABEL: String = "kettu-data"

    /** Maximum SDP UTF-8 byte length accepted on signaling messages (16 KiB). */
    const val MAX_SDP_BYTES: Int = 16 * 1024

    /** Maximum ICE candidates accepted per peer attempt. */
    const val MAX_CANDIDATES: Int = 32

    /** Maximum UTF-8 byte length of a single ICE candidate string. */
    const val MAX_CANDIDATE_BYTES: Int = 512

    /** Timeout waiting for a DataChannel to open during a P2P punch (15 s). */
    const val OPEN_TIMEOUT_MS: Long = 15_000L

    /** Host per-device signaling rate limit: maximum offers accepted per rolling window. */
    const val RATE_LIMIT_MAX: Int = 6

    /** Host per-device signaling rate-limit window (60 s). */
    const val RATE_LIMIT_WINDOW_MS: Long = 60_000L

    /** Client automatic retry backoff base (15s -> 30s -> 60s -> 120s). */
    const val BACKOFF_BASE_MS: Long = 15_000L

    /** Client automatic retry backoff ceiling (120 s). */
    const val BACKOFF_MAX_MS: Long = 120_000L

    /** Maximum STUN servers selected for ICE gathering (top 2-3 distinct endpoints; ZERO TURN). */
    const val MAX_STUN_SERVERS: Int = 3

    /** Default SCTP drain low-water threshold (64 KiB). */
    const val DRAIN_LOW_WATER_BYTES: Int = 64 * 1024

    internal const val MAX_ID_LENGTH: Int = 64
    internal const val MAX_MID_LENGTH: Int = 64
}

/** Ordered DataChannel labels permitted on a Kettu P2P peer connection. */
enum class P2pChannelLabel(val rawValue: String) {
    CONTROL(P2PConstants.CONTROL_LABEL),
    DATA(P2PConstants.DATA_LABEL);

    companion object {
        fun fromRawValue(value: String?): P2pChannelLabel? =
            if (value == null) null else entries.firstOrNull { it.rawValue == value }
    }
}

/** Structured failure reason surfaced when a P2P punch fails or is rejected. */
enum class P2pFailureReason(val rawValue: String) {
    SYMMETRIC_NAT("symmetric_nat"),
    UDP_BLOCKED("udp_blocked"),
    TIMEOUT("timeout"),
    ICE_FAILED("ice_failed"),
    RATE_LIMITED("rate_limited"),
    UNSUPPORTED("unsupported"),
    CLOSED("closed");

    companion object {
        fun fromRawValue(value: String?): P2pFailureReason? =
            if (value == null) null else entries.firstOrNull { it.rawValue == value }
    }
}

/** Exception thrown when a P2P punch fails, carrying its NAT diagnosis reason and optional cooldown. */
class P2pPunchException(
    val reason: P2pFailureReason,
    message: String? = null,
    val retryAfterMs: Int? = null,
) : Exception(message ?: "Peer-to-peer connection failed (${reason.rawValue})")

/** Encrypted `p2p.*` signaling messages exchanged on the Control Lane. */
sealed class P2pMessage {
    abstract val id: String

    data class Offer(override val id: String, val sdp: String) : P2pMessage()
    data class Answer(override val id: String, val sdp: String) : P2pMessage()
    data class Candidate(override val id: String, val candidate: String, val mid: String) : P2pMessage()
    data class Close(override val id: String, val reason: P2pFailureReason? = null) : P2pMessage()

    fun toJson(): JsonObject = when (this) {
        is Offer -> JsonObject(
            mapOf(
                "type" to JsonPrimitive("p2p.offer"),
                "id" to JsonPrimitive(id),
                "sdp" to JsonPrimitive(sdp),
            ),
        )
        is Answer -> JsonObject(
            mapOf(
                "type" to JsonPrimitive("p2p.answer"),
                "id" to JsonPrimitive(id),
                "sdp" to JsonPrimitive(sdp),
            ),
        )
        is Candidate -> JsonObject(
            mapOf(
                "type" to JsonPrimitive("p2p.candidate"),
                "id" to JsonPrimitive(id),
                "candidate" to JsonPrimitive(candidate),
                "mid" to JsonPrimitive(mid),
            ),
        )
        is Close -> {
            val map = LinkedHashMap<String, JsonElement>(3)
            map["type"] = JsonPrimitive("p2p.close")
            map["id"] = JsonPrimitive(id)
            if (reason != null) map["reason"] = JsonPrimitive(reason.rawValue)
            JsonObject(map)
        }
    }

    companion object {
        /** True when [value] carries a `p2p.*` signaling type (valid or malformed). */
        fun isP2pMessage(value: JsonElement?): Boolean {
            val type = value.str("type") ?: return false
            return type.startsWith("p2p.")
        }

        /** Parses and validates a `p2p.*` signaling message; returns null for non-P2P or malformed input. */
        fun fromJson(value: JsonElement?): P2pMessage? {
            val obj = value as? JsonObject ?: return null
            val type = obj.str("type")?.takeIf { it.startsWith("p2p.") } ?: return null
            val id = obj.str("id")?.takeIf { P2PValidation.isSafeId(it) } ?: return null
            return when (type) {
                "p2p.offer" -> {
                    val sdp = obj.str("sdp")?.takeIf { P2PValidation.onlyDataSection(it) } ?: return null
                    Offer(id = id, sdp = sdp)
                }
                "p2p.answer" -> {
                    val sdp = obj.str("sdp")?.takeIf { P2PValidation.onlyDataSection(it) } ?: return null
                    Answer(id = id, sdp = sdp)
                }
                "p2p.candidate" -> {
                    val candidate = obj.str("candidate") ?: return null
                    if (candidate.toByteArray(Charsets.UTF_8).size > P2PConstants.MAX_CANDIDATE_BYTES) return null
                    val mid = obj.str("mid") ?: return null
                    if (mid.toByteArray(Charsets.UTF_8).size > P2PConstants.MAX_MID_LENGTH) return null
                    Candidate(id = id, candidate = candidate, mid = mid)
                }
                "p2p.close" -> {
                    val reason = P2pFailureReason.fromRawValue(obj.str("reason"))
                    Close(id = id, reason = reason)
                }
                else -> null
            }
        }
    }
}

/** Pure validation, STUN selection, and multi-STUN NAT classification utilities. */
object P2PValidation {
    private val BARE_STUN_REGEX = Regex("""^(?:[a-zA-Z0-9.-]{1,253}|\[[0-9a-fA-F:.]{2,45}\]):(\d{1,5})$""")
    private val IPV6_INNER_REGEX = Regex("""^[0-9a-fA-F:.]+$""")
    private val HOSTNAME_REGEX = Regex("""^[a-zA-Z0-9.-]{1,253}$""")
    private val SCHEME_REGEX = Regex("""^[a-zA-Z][a-zA-Z0-9+.-]*:.*$""")
    private val SDP_LINE_SPLIT = Regex("""\r\n|\n|\r""")
    private val WHITESPACE_SPLIT = Regex("""\s+""")

    fun isSafeId(id: String): Boolean {
        val bytes = id.toByteArray(Charsets.UTF_8)
        if (bytes.size !in 1..P2PConstants.MAX_ID_LENGTH) return false
        for (b in bytes) {
            val u = b.toInt() and 0xff
            val ok = (u in 0x30..0x39) || (u in 0x41..0x5A) || (u in 0x61..0x7A) || u == 0x5F || u == 0x2D
            if (!ok) return false
        }
        return true
    }

    /**
     * Validates that [sdp] is `<= 16_384` UTF-8 bytes and carries exactly one `m=application`
     * section with zero `m=audio`, `m=video`, or other media sections.
     */
    fun onlyDataSection(sdp: String): Boolean {
        val byteCount = sdp.toByteArray(Charsets.UTF_8).size
        if (byteCount <= 0 || byteCount > P2PConstants.MAX_SDP_BYTES) return false
        var mediaSections = 0
        var hasApplication = false
        for (line in SDP_LINE_SPLIT.split(sdp)) {
            if (!line.startsWith("m=")) continue
            mediaSections += 1
            val rest = line.substring(2)
            val prefix = rest.take(12).lowercase(Locale.US)
            if (prefix.startsWith("application ") || prefix.startsWith("application\t")) {
                hasApplication = true
            } else {
                return false
            }
        }
        return mediaSections == 1 && hasApplication
    }

    /**
     * Normalizes a bare `host:port` / `[ipv6]:port` entry or `stun:` / `stuns:` URL into a
     * WebRTC STUN URL. Strictly rejects `turn:`, `turns:`, and all non-STUN schemes.
     */
    fun normalizeStunUrl(value: String): String? {
        val trimmed = value.trim()
        if (trimmed.isEmpty() || trimmed.toByteArray(Charsets.UTF_8).size > 256) return null
        if (trimmed.any { it.isWhitespace() } || '@' in trimmed) return null

        val lowered = trimmed.lowercase(Locale.US)
        if (lowered.startsWith("stun:") || lowered.startsWith("stuns:")) {
            val colonIdx = trimmed.indexOf(':')
            val scheme = trimmed.substring(0, colonIdx + 1).lowercase(Locale.US)
            val afterScheme = trimmed.substring(colonIdx + 1)
            val body = afterScheme.takeWhile { it != '/' && it != '?' && it != '#' }
            if (body.isEmpty() || !isValidStunBody(body)) return null
            return "$scheme$body"
        }

        // Reject any other explicit URI scheme (such as `turn:`, `turns:`, `http:`, `ws:`).
        if (SCHEME_REGEX.matches(trimmed) && !isBareStunHostPort(trimmed)) {
            return null
        }
        if (!isBareStunHostPort(trimmed)) return null
        return "stun:$trimmed"
    }

    /** True when [url] is a valid STUN server entry (`host:port` or `stun:` / `stuns:`). Strictly rejects TURN. */
    fun isStunUrl(url: String): Boolean = normalizeStunUrl(url) != null

    /** Validates a bare `host:port` or `[ipv6]:port` entry as signed in `RegionList.stun`. */
    fun isBareStunHostPort(value: String): Boolean {
        val match = BARE_STUN_REGEX.matchEntire(value) ?: return false
        val port = match.groupValues[1].toIntOrNull() ?: return false
        if (port !in 1..65535) return false
        val colon = value.lastIndexOf(':')
        if (colon <= 0) return false
        val hostPart = value.substring(0, colon)
        if (hostPart.startsWith("[")) {
            return hostPart.endsWith("]") && hostPart.length >= 4
        }
        return hostPart.isNotEmpty() && !hostPart.startsWith(".") && !hostPart.endsWith(".")
    }

    private fun isValidStunBody(body: String): Boolean {
        if (isBareStunHostPort(body)) return true
        // Allow `stun:host` without explicit port (defaults to 3478).
        if (body.startsWith("[") && body.endsWith("]")) {
            val inner = body.substring(1, body.length - 1)
            return inner.length in 2..45 && IPV6_INNER_REGEX.matches(inner)
        }
        return HOSTNAME_REGEX.matches(body) && !body.startsWith(".") && !body.endsWith(".")
    }

    private data class StunHostKey(val host: String, val key: String, val ipv6: Boolean)

    private fun stunHostKey(url: String): StunHostKey {
        val trimmed = url.trim()
        val lowered = trimmed.lowercase(Locale.US)
        val stripped = when {
            lowered.startsWith("stuns:") -> trimmed.substring(6)
            lowered.startsWith("stun:") -> trimmed.substring(5)
            else -> trimmed
        }
        val body = stripped.takeWhile { it != '/' && it != '?' && it != '#' }.lowercase(Locale.US)
        if (body.startsWith("[")) {
            val close = body.indexOf(']')
            val host = if (close > 1) body.substring(1, close) else body
            return StunHostKey(host = host, key = body, ipv6 = true)
        }
        val colon = body.lastIndexOf(':')
        return if (colon > 0) {
            StunHostKey(host = body.substring(0, colon), key = body, ipv6 = false)
        } else {
            StunHostKey(host = body, key = body, ipv6 = false)
        }
    }

    /**
     * Selects up to [max] (default 3) distinct STUN servers from a signed region list.
     * Strictly strips TURN and non-STUN URLs, normalizes bare `host:port` entries to
     * `stun:host:port`, ranks by optional [rtt], and favors distinct hosts (mixing IPv4/hostname
     * and IPv6 endpoints when available) to enable multi-STUN NAT diagnostics.
     */
    fun selectStunServers(
        urls: List<String>,
        max: Int = P2PConstants.MAX_STUN_SERVERS,
        rtt: ((String) -> Double?)? = null,
    ): List<String> {
        val limit = max.coerceIn(1, 4)
        val seenKeys = HashSet<String>()
        data class Candidate(
            val url: String,
            val host: String,
            val ipv6: Boolean,
            val rtt: Double?,
            val order: Int,
        )
        val candidates = ArrayList<Candidate>()
        urls.forEachIndexed { index, raw ->
            val normalized = normalizeStunUrl(raw) ?: return@forEachIndexed
            val parsed = stunHostKey(normalized)
            if (!seenKeys.add(parsed.key)) return@forEachIndexed
            val rawRtt = rtt?.invoke(normalized) ?: rtt?.invoke(raw)
            val validRtt = rawRtt?.takeIf { it.isFinite() && it >= 0.0 }
            candidates.add(Candidate(normalized, parsed.host, parsed.ipv6, validRtt, index))
        }

        candidates.sortWith { a, b ->
            when {
                a.rtt != null && b.rtt != null && a.rtt != b.rtt -> a.rtt.compareTo(b.rtt)
                a.rtt != null && b.rtt == null -> -1
                a.rtt == null && b.rtt != null -> 1
                else -> a.order.compareTo(b.order)
            }
        }

        if (candidates.size <= limit) {
            return candidates.map { it.url }
        }

        val picked = ArrayList<Candidate>(limit)
        val usedHosts = HashSet<String>()
        val firstIpv6 = candidates.firstOrNull { it.ipv6 }

        for (item in candidates) {
            if (picked.size >= limit) break
            if (item.host in usedHosts) continue
            if (picked.size == limit - 1 &&
                firstIpv6 != null &&
                picked.none { it.ipv6 } &&
                !item.ipv6 &&
                firstIpv6.host !in usedHosts
            ) {
                picked.add(firstIpv6)
                usedHosts.add(firstIpv6.host)
                break
            }
            picked.add(item)
            usedHosts.add(item.host)
        }

        for (item in candidates) {
            if (picked.size >= limit) break
            if (picked.any { it.url == item.url }) continue
            picked.add(item)
        }

        return picked.map { it.url }
    }

    /**
     * Strips an optional leading `"a="` attribute prefix emitted by some ICE stacks so candidate
     * lines follow W3C WebRTC `candidate:...` syntax consistently across peers.
     */
    fun normalizeCandidateLine(raw: String): String {
        val trimmed = raw.trim()
        return if (trimmed.startsWith("a=candidate:")) trimmed.substring(2) else trimmed
    }

    private data class ParsedSrflx(
        val ip: String,
        val port: Int,
        val raddr: String,
        val rport: Int,
    )

    private fun parseSrflxCandidate(line: String): ParsedSrflx? {
        val normalized = normalizeCandidateLine(line)
        if (normalized.isEmpty()) return null
        val tokens = WHITESPACE_SPLIT.split(normalized).filter { it.isNotEmpty() }
        if (tokens.size < 8) return null
        if (!tokens[0].lowercase(Locale.US).startsWith("candidate:")) return null
        if (tokens[2].lowercase(Locale.US) != "udp") return null
        if (tokens[6].lowercase(Locale.US) != "typ") return null
        if (tokens[7].lowercase(Locale.US) != "srflx") return null
        val port = tokens[5].toIntOrNull()?.takeIf { it > 0 } ?: return null

        val ip = tokens[4].lowercase(Locale.US)
        var raddr = ""
        var rport = 0
        var idx = 8
        while (idx + 1 < tokens.size) {
            when (tokens[idx].lowercase(Locale.US)) {
                "raddr" -> {
                    raddr = tokens[idx + 1].lowercase(Locale.US)
                    idx += 2
                }
                "rport" -> {
                    rport = tokens[idx + 1].toIntOrNull() ?: 0
                    idx += 2
                }
                else -> idx += 1
            }
        }
        return ParsedSrflx(ip = ip, port = port, raddr = raddr, rport = rport)
    }

    /**
     * Classifies a failed P2P attempt from local ICE candidates gathered across multiple STUN servers:
     * - Multiple distinct external `(ip, port)` mappings for the same local `(raddr, rport)` base
     *   indicate Endpoint-Dependent Mapping ([P2pFailureReason.SYMMETRIC_NAT]).
     * - Zero `srflx` candidates when STUN servers were configured indicates UDP egress is blocked
     *   ([P2pFailureReason.UDP_BLOCKED]).
     * - Otherwise returns [fallback] ([P2pFailureReason.TIMEOUT] or [P2pFailureReason.ICE_FAILED]).
     */
    fun diagnoseNatFromCandidates(
        localCandidates: List<String>,
        hadStunServers: Boolean,
        fallback: P2pFailureReason,
    ): P2pFailureReason {
        val srflx = localCandidates.mapNotNull(::parseSrflxCandidate)
        if (srflx.isEmpty()) {
            return if (hadStunServers) P2pFailureReason.UDP_BLOCKED else fallback
        }
        val mappedByBase = HashMap<String, MutableSet<String>>()
        for (cand in srflx) {
            val baseKey = "${cand.raddr}:${cand.rport}"
            val endpoints = mappedByBase.getOrPut(baseKey) { HashSet() }
            endpoints.add("${cand.ip}:${cand.port}")
            if (endpoints.size >= 2) {
                return P2pFailureReason.SYMMETRIC_NAT
            }
        }
        return fallback
    }
}

/** Exponential backoff tracker for client-side automatic P2P punch attempts (`15s -> 30s -> 60s -> 120s`). */
class P2pBackoff(
    val baseMs: Long = P2PConstants.BACKOFF_BASE_MS,
    val maxMs: Long = P2PConstants.BACKOFF_MAX_MS,
    private val clockMs: () -> Long = System::currentTimeMillis,
) {
    private val effectiveBaseMs: Long = baseMs.coerceAtLeast(1L)
    private val effectiveMaxMs: Long = maxMs.coerceAtLeast(effectiveBaseMs)
    private val lock = Any()
    private var failures: Int = 0
    private var nextAllowedAtMs: Long = 0L

    /** Remaining wait milliseconds before the next automatic P2P punch is allowed (0 if ready). */
    fun retryAfterMs(nowMs: Long = clockMs()): Int = synchronized(lock) {
        val remaining = nextAllowedAtMs - nowMs
        if (remaining > 0L) remaining.coerceAtMost(Int.MAX_VALUE.toLong()).toInt() else 0
    }

    fun canAttempt(nowMs: Long = clockMs()): Boolean = retryAfterMs(nowMs) == 0

    fun recordSuccess() = synchronized(lock) {
        failures = 0
        nextAllowedAtMs = 0L
    }

    fun recordFailure(reason: P2pFailureReason? = null, nowMs: Long = clockMs()): Int = synchronized(lock) {
        failures = minOf(failures + 1, 10)
        val multiplier = if (reason == P2pFailureReason.RATE_LIMITED) 2L else 1L
        val shift = maxOf(0, failures - 1)
        val scaled = effectiveBaseMs * (1L shl shift) * multiplier
        val delayMs = scaled.coerceIn(effectiveBaseMs, effectiveMaxMs)
        nextAllowedAtMs = nowMs + delayMs
        delayMs.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
    }

    fun reset() = synchronized(lock) {
        failures = 0
        nextAllowedAtMs = 0L
    }
}

// ==================== Pure-JVM WebRTC PeerConnection & DataChannel Abstractions ====================

enum class PeerConnectionState(val rawValue: String) {
    NEW("new"),
    CONNECTING("connecting"),
    CONNECTED("connected"),
    DISCONNECTED("disconnected"),
    FAILED("failed"),
    CLOSED("closed");

    val isTerminalFailure: Boolean
        get() = this == FAILED || this == CLOSED
}

enum class PeerIceState(val rawValue: String) {
    NEW("new"),
    CHECKING("checking"),
    CONNECTED("connected"),
    COMPLETED("completed"),
    FAILED("failed"),
    DISCONNECTED("disconnected"),
    CLOSED("closed");

    val isTerminalFailure: Boolean
        get() = this == FAILED || this == CLOSED
}

data class PeerSessionDescription(
    val type: Kind,
    val sdp: String,
) {
    enum class Kind(val rawValue: String) {
        OFFER("offer"),
        ANSWER("answer"),
    }
}

data class PeerIceCandidate(
    val candidate: String,
    val sdpMid: String,
)

/** Minimal ordered binary DataChannel surface shared by Android WebRTC and in-memory test peers. */
interface PeerDataChannel {
    val label: String
    val isOpen: Boolean
    val isClosed: Boolean
    val bufferedAmount: Int

    fun setBufferedAmountLowThreshold(bytes: Int)

    fun setCallbacks(
        onOpen: (() -> Unit)?,
        onMessage: ((ByteArray) -> Unit)?,
        onClose: (() -> Unit)?,
        onError: ((String) -> Unit)?,
        onBufferedAmountLow: (() -> Unit)?,
    )

    fun send(data: ByteArray)

    fun close()
}

/** Minimal WebRTC `RTCPeerConnection` surface shared by Android WebRTC and in-memory test peers. */
interface PeerConnection {
    val connectionState: PeerConnectionState
    val iceConnectionState: PeerIceState
    val localDescription: PeerSessionDescription?

    fun setCallbacks(
        onLocalDescription: ((PeerSessionDescription) -> Unit)?,
        onIceCandidate: ((PeerIceCandidate) -> Unit)?,
        onDataChannel: ((PeerDataChannel) -> Unit)?,
        onConnectionStateChange: ((PeerConnectionState) -> Unit)?,
        onIceStateChange: ((PeerIceState) -> Unit)?,
    )

    fun createDataChannel(label: String, ordered: Boolean = true): PeerDataChannel

    fun setLocalDescription(type: PeerSessionDescription.Kind)

    fun setRemoteDescription(description: PeerSessionDescription)

    fun addIceCandidate(candidate: PeerIceCandidate)

    fun close()
}

/** Pluggable WebRTC P2P runtime factory and STUN server source (implemented in `:app` by `WebRtcPeerSystem`). */
interface P2PPeerSystem {
    /** Returns candidate STUN server entries from the signed region list (NEVER TURN). */
    suspend fun stunServers(): List<String>

    /** Creates a new peer connection configured exclusively with the given STUN-only servers. */
    fun createPeerConnection(iceServers: List<String>): PeerConnection
}

// ==================== DataChannelTransport ====================

/**
 * Wraps an open ordered binary [PeerDataChannel] as a Kettu [Transport] with ordered delivery
 * and SCTP `bufferedAmount` backpressure visibility.
 */
class DataChannelTransport(
    private val channel: PeerDataChannel,
    lowWaterBytes: Int = P2PConstants.DRAIN_LOW_WATER_BYTES,
    private val onCloseRelease: ((DataChannelTransport) -> Unit)? = null,
) : Transport {
    private val lock = Any()
    private val queue = ArrayDeque<ByteArray>()
    private var reader: Continuation<ByteArray>? = null
    private val drainWaiters = ArrayList<Pair<Int, Continuation<Unit>>>()
    private var pollJob: Job? = null
    private var closed: Boolean = channel.isClosed

    init {
        channel.setBufferedAmountLowThreshold(lowWaterBytes)
        if (!closed) {
            channel.setCallbacks(
                onOpen = null,
                onMessage = { bytes -> deliver(bytes) },
                onClose = { end() },
                onError = { _ -> end() },
                onBufferedAmountLow = { releaseDrained() },
            )
            if (channel.isClosed) {
                end()
            }
        }
    }

    val isClosed: Boolean
        get() = synchronized(lock) { closed }

    val bufferedBytes: Int
        get() = if (synchronized(lock) { closed }) 0 else maxOf(0, channel.bufferedAmount)

    override fun send(message: ByteArray) {
        if (message.size > MAX_NOISE_MESSAGE) {
            throw TransportException(TransportException.Reason.TOO_LONG, "Noise message exceeds 65535 bytes")
        }
        val isClosedNow = synchronized(lock) { closed }
        if (isClosedNow || !channel.isOpen) {
            throw TransportException(TransportException.Reason.CLOSED, "DataChannel is closed")
        }
        try {
            channel.send(message)
        } catch (e: Throwable) {
            end()
            throw TransportException(TransportException.Reason.CLOSED, "DataChannel send failed", e)
        }
    }

    override suspend fun receive(): ByteArray = suspendCancellableCoroutine { cont ->
        val immediate: Result<ByteArray>? = synchronized(lock) {
            if (queue.isNotEmpty()) {
                Result.success(queue.removeFirst())
            } else if (closed) {
                Result.failure(TransportException(TransportException.Reason.CLOSED, "DataChannel closed"))
            } else {
                reader = cont
                null
            }
        }
        if (immediate != null) {
            immediate.fold(
                onSuccess = { cont.resume(it) },
                onFailure = { cont.resumeWithException(it) },
            )
            return@suspendCancellableCoroutine
        }
        cont.invokeOnCancellation {
            close()
        }
    }

    override suspend fun drained(below: Int) {
        val effectiveLimit = maxOf(1, below)
        if (bufferedBytes < effectiveLimit) return
        suspendCancellableCoroutine<Unit> { cont ->
            val (immediate, shouldStartPoll) = synchronized(lock) {
                if (closed || channel.bufferedAmount < effectiveLimit) {
                    true to false
                } else {
                    drainWaiters.add(effectiveLimit to cont)
                    false to (pollJob == null)
                }
            }
            if (immediate) {
                cont.resume(Unit)
                return@suspendCancellableCoroutine
            }
            cont.invokeOnCancellation {
                val jobToCancel = synchronized(lock) {
                    drainWaiters.removeAll { it.second === cont }
                    if (drainWaiters.isEmpty()) {
                        val j = pollJob
                        pollJob = null
                        j
                    } else {
                        null
                    }
                }
                jobToCancel?.cancel()
            }
            if (shouldStartPoll) {
                startDrainPoller()
            }
        }
    }

    override fun close() {
        val shouldClose = synchronized(lock) { !closed }
        if (shouldClose) {
            runCatching { channel.close() }
        }
        end()
    }

    private fun deliver(data: ByteArray) {
        val waiting: Continuation<ByteArray>? = synchronized(lock) {
            if (closed) return@synchronized null
            val r = reader
            if (r != null) {
                reader = null
                r
            } else {
                queue.addLast(data)
                null
            }
        }
        waiting?.resume(data)
    }

    private fun releaseDrained() {
        val currentBuffered = maxOf(0, channel.bufferedAmount)
        val (released, stopPoll) = synchronized(lock) {
            val done = ArrayList<Continuation<Unit>>()
            val it = drainWaiters.iterator()
            while (it.hasNext()) {
                val (limit, cont) = it.next()
                if (closed || currentBuffered < limit) {
                    done.add(cont)
                    it.remove()
                }
            }
            val poll = if (drainWaiters.isEmpty()) {
                val j = pollJob
                pollJob = null
                j
            } else {
                null
            }
            done to poll
        }
        stopPoll?.cancel()
        for (waiter in released) {
            waiter.resume(Unit)
        }
    }

    private fun startDrainPoller() {
        val job = p2pScope.launch {
            while (true) {
                delay(16L)
                releaseDrained()
                val keepPolling = synchronized(lock) { !closed && drainWaiters.isNotEmpty() }
                if (!keepPolling) return@launch
            }
        }
        val old = synchronized(lock) {
            if (closed || drainWaiters.isEmpty()) {
                job
            } else {
                val prev = pollJob
                pollJob = job
                prev
            }
        }
        old?.cancel()
    }

    private fun end() {
        val (wasOpen, waitingReader, waitingDrains, job) = synchronized(lock) {
            if (closed) return@synchronized Quad(false, null, emptyList<Continuation<Unit>>(), null)
            closed = true
            queue.clear()
            val r = reader
            reader = null
            val w = drainWaiters.map { it.second }
            drainWaiters.clear()
            val p = pollJob
            pollJob = null
            Quad(true, r, w, p)
        }
        if (!wasOpen) return
        job?.cancel()
        runCatching { channel.setCallbacks(null, null, null, null, null) }
        waitingReader?.resumeWithException(TransportException(TransportException.Reason.CLOSED, "DataChannel closed"))
        for (waiter in waitingDrains) {
            waiter.resume(Unit)
        }
        runCatching { onCloseRelease?.invoke(this) }
    }

    private data class Quad<A, B, C, D>(val first: A, val second: B, val third: C, val fourth: D)
}

// ==================== Single-PC Multi-DataChannel Wrapper ====================

/**
 * Ref-counted wrapper around an established [PeerConnection] allowing `kettu` and `kettu-data`
 * DataChannels to share one ICE/DTLS/SCTP association cleanly.
 */
internal class SharedPeerConnection(
    val pc: PeerConnection,
    private val onDataChannel: ((PeerDataChannel) -> Unit)? = null,
    private val onAllClosed: (() -> Unit)? = null,
) {
    private val lock = Any()
    private var closed: Boolean = false
    private val transports = IdentityHashMap<DataChannelTransport, Boolean>()

    init {
        pc.setCallbacks(
            onLocalDescription = null,
            onIceCandidate = null,
            onDataChannel = onDataChannel,
            onConnectionStateChange = { next ->
                if (next.isTerminalFailure) closeAll()
            },
            onIceStateChange = { next ->
                if (next.isTerminalFailure) closeAll()
            },
        )
    }

    val isClosed: Boolean
        get() = synchronized(lock) { closed } ||
            pc.connectionState.isTerminalFailure ||
            pc.iceConnectionState.isTerminalFailure

    val activeTransportCount: Int
        get() = synchronized(lock) { transports.size }

    fun attach(channel: PeerDataChannel): DataChannelTransport {
        val transport = DataChannelTransport(
            channel = channel,
            onCloseRelease = { closedTransport ->
                val shouldClosePeer = synchronized(lock) {
                    if (transports.remove(closedTransport) != null && transports.isEmpty() && !closed) {
                        closed = true
                        true
                    } else {
                        false
                    }
                }
                if (shouldClosePeer) {
                    closePeer(alreadyMarkedClosed = true)
                }
            },
        )
        val (shouldCloseTransport, shouldClosePeer) = synchronized(lock) {
            if (closed) {
                true to false
            } else if (transport.isClosed) {
                if (transports.isEmpty()) {
                    closed = true
                    false to true
                } else {
                    false to false
                }
            } else {
                transports[transport] = true
                false to false
            }
        }
        if (shouldCloseTransport) {
            transport.close()
        } else if (shouldClosePeer) {
            closePeer(alreadyMarkedClosed = true)
        }
        return transport
    }

    fun closeAll() {
        val list = synchronized(lock) {
            if (closed) return@synchronized null
            closed = true
            val copy = transports.keys.toList()
            transports.clear()
            copy
        } ?: return
        for (transport in list) {
            transport.close()
        }
        closePeer(alreadyMarkedClosed = true)
    }

    private fun closePeer(alreadyMarkedClosed: Boolean = false) {
        val first = if (alreadyMarkedClosed) {
            true
        } else {
            synchronized(lock) {
                val wasOpen = !closed
                closed = true
                wasOpen
            }
        }
        runCatching { pc.setCallbacks(null, null, null, null, null) }
        runCatching { pc.close() }
        if (first) {
            runCatching { onAllClosed?.invoke() }
        }
    }
}

// ==================== PeerOffer (Client Initiator) ====================

/**
 * Initiator side of a WebRTC DataChannel punch (`kettu-data` or `kettu`).
 * Creates one [PeerConnection] with STUN-only ICE servers, negotiates via `p2p.*` signaling,
 * classifies NAT failures when the punch fails, and supports opening an additional channel
 * over the established peer connection without re-running ICE.
 */
class PeerOffer(
    system: P2PPeerSystem,
    val label: P2pChannelLabel = P2pChannelLabel.DATA,
    timeoutMs: Long = P2PConstants.OPEN_TIMEOUT_MS,
    private val sendMessage: (P2pMessage) -> Unit,
) {
    val id: String = randomAttemptId()

    private val lock = Any()
    private var pc: PeerConnection? = null
    private var initialChannel: PeerDataChannel? = null
    private var shared: SharedPeerConnection? = null
    private var hadStunServers: Boolean = false
    private val localCandidates = ArrayList<String>()
    private val pendingRemoteCandidates = ArrayList<PeerIceCandidate>()
    private val queuedLocalCandidates = ArrayList<P2pMessage>()
    private var offerSent: Boolean = false
    private var remoteSet: Boolean = false
    private var remoteCandidateCount: Int = 0
    private var localCandidateCount: Int = 0
    private var settled: Boolean = false
    private var timerJob: Job? = null
    private val openResult = CompletableDeferred<DataChannelTransport>()

    init {
        p2pScope.launch {
            start(system = system, timeoutMs = timeoutMs)
        }
    }

    /** Suspends until the initial DataChannel opens or the punch fails with [P2pPunchException]. */
    suspend fun waitForOpen(): DataChannelTransport {
        return try {
            openResult.await()
        } catch (e: CancellationException) {
            close()
            throw e
        }
    }

    /** True while an established [PeerConnection] is open and ready to open secondary channels. */
    val isReusable: Boolean
        get() = synchronized(lock) {
            val s = shared
            s != null && !s.isClosed
        }

    /** Handles an incoming `p2p.*` signaling message from the remote host. */
    fun signal(message: P2pMessage) {
        if (message.id != id) return
        when (message) {
            is P2pMessage.Answer -> applyAnswer(message.sdp)
            is P2pMessage.Candidate -> {
                val immediatePc: PeerConnection? = synchronized(lock) {
                    if (settled || remoteCandidateCount >= P2PConstants.MAX_CANDIDATES) return@synchronized null
                    remoteCandidateCount += 1
                    val item = PeerIceCandidate(candidate = message.candidate, sdpMid = message.mid)
                    if (remoteSet && pc != null) {
                        pc
                    } else {
                        pendingRemoteCandidates.add(item)
                        null
                    }
                }
                if (immediatePc != null) {
                    runCatching {
                        immediatePc.addIceCandidate(PeerIceCandidate(message.candidate, message.mid))
                    }
                }
            }
            is P2pMessage.Close -> fail(message.reason ?: P2pFailureReason.CLOSED, notifyPeer = false)
            is P2pMessage.Offer -> Unit
        }
    }

    internal val activeTransportCount: Int
        get() = synchronized(lock) { shared?.activeTransportCount ?: 0 }

    /** Opens an additional ordered DataChannel over this already-connected [PeerConnection]. */
    suspend fun openChannel(
        channelLabel: P2pChannelLabel,
        timeoutMs: Long = P2PConstants.OPEN_TIMEOUT_MS,
    ): DataChannelTransport {
        val activeShared = synchronized(lock) { shared }
        if (activeShared == null || activeShared.isClosed) {
            throw P2pPunchException(P2pFailureReason.CLOSED, "Peer connection is not open")
        }
        val channel = try {
            activeShared.pc.createDataChannel(label = channelLabel.rawValue, ordered = true)
        } catch (e: Throwable) {
            throw P2pPunchException(P2pFailureReason.ICE_FAILED, "Failed to create secondary DataChannel")
        }
        if (channel.isOpen) {
            if (activeShared.isClosed) {
                runCatching { channel.close() }
                throw P2pPunchException(P2pFailureReason.CLOSED, "Peer connection is not open")
            }
            val transport = activeShared.attach(channel)
            if (transport.isClosed) {
                throw P2pPunchException(
                    P2pFailureReason.CLOSED,
                    "Secondary ${channelLabel.rawValue} DataChannel closed",
                )
            }
            return transport
        }
        if (channel.isClosed) {
            runCatching { channel.close() }
            throw P2pPunchException(
                P2pFailureReason.CLOSED,
                "Secondary ${channelLabel.rawValue} DataChannel closed",
            )
        }
        val done = AtomicBoolean(false)
        val opened = withTimeoutOrNull(timeoutMs) {
            suspendCancellableCoroutine<DataChannelTransport> { cont ->
                fun finish(result: Result<Unit>) {
                    if (!done.compareAndSet(false, true)) return
                    runCatching { channel.setCallbacks(null, null, null, null, null) }
                    if (result.isFailure) {
                        runCatching { channel.close() }
                        if (cont.isActive) {
                            cont.resumeWithException(result.exceptionOrNull()!!)
                        }
                        return
                    }
                    if (!cont.isActive) {
                        runCatching { channel.close() }
                        return
                    }
                    if (activeShared.isClosed) {
                        runCatching { channel.close() }
                        if (cont.isActive) {
                            cont.resumeWithException(
                                P2pPunchException(P2pFailureReason.CLOSED, "Peer connection is not open"),
                            )
                        }
                        return
                    }
                    val transport = activeShared.attach(channel)
                    if (transport.isClosed) {
                        if (cont.isActive) {
                            cont.resumeWithException(
                                P2pPunchException(
                                    P2pFailureReason.CLOSED,
                                    "Secondary ${channelLabel.rawValue} DataChannel closed",
                                ),
                            )
                        }
                        return
                    }
                    cont.resume(transport) { _, value, _ ->
                        value.close()
                    }
                }
                cont.invokeOnCancellation {
                    if (done.compareAndSet(false, true)) {
                        runCatching { channel.setCallbacks(null, null, null, null, null) }
                        runCatching { channel.close() }
                    }
                }
                channel.setCallbacks(
                    onOpen = { finish(Result.success(Unit)) },
                    onMessage = null,
                    onClose = {
                        finish(
                            Result.failure(
                                P2pPunchException(
                                    P2pFailureReason.CLOSED,
                                    "Secondary ${channelLabel.rawValue} DataChannel closed",
                                ),
                            ),
                        )
                    },
                    onError = { _ ->
                        finish(
                            Result.failure(
                                P2pPunchException(
                                    P2pFailureReason.ICE_FAILED,
                                    "Secondary ${channelLabel.rawValue} DataChannel failed",
                                ),
                            ),
                        )
                    },
                    onBufferedAmountLow = null,
                )
                if (channel.isOpen) {
                    finish(Result.success(Unit))
                } else if (channel.isClosed) {
                    finish(
                        Result.failure(
                            P2pPunchException(
                                P2pFailureReason.CLOSED,
                                "Secondary ${channelLabel.rawValue} DataChannel closed",
                            ),
                        ),
                    )
                }
            }
        }
        if (opened == null) {
            if (done.compareAndSet(false, true)) {
                runCatching { channel.setCallbacks(null, null, null, null, null) }
                runCatching { channel.close() }
            }
            throw P2pPunchException(P2pFailureReason.TIMEOUT, "Timed out opening ${channelLabel.rawValue} DataChannel")
        }
        return opened
    }

    /** Cancels an in-flight offer, or closes the established peer connection and all its channels. */
    fun close() {
        val activeShared = synchronized(lock) { if (settled) shared else null }
        if (activeShared != null) {
            activeShared.closeAll()
        } else {
            fail(P2pFailureReason.CLOSED, notifyPeer = true)
        }
    }

    private suspend fun start(system: P2PPeerSystem, timeoutMs: Long) {
        val stunUrls = try {
            P2PValidation.selectStunServers(system.stunServers())
        } catch (_: Throwable) {
            emptyList()
        }
        if (synchronized(lock) { settled }) return

        val createdPc = try {
            system.createPeerConnection(iceServers = stunUrls)
        } catch (_: Throwable) {
            fail(P2pFailureReason.UNSUPPORTED, notifyPeer = false)
            return
        }

        val timer = p2pScope.launch {
            delay(timeoutMs)
            val (cands, hadStun) = synchronized(lock) { localCandidates.toList() to hadStunServers }
            val reason = P2PValidation.diagnoseNatFromCandidates(
                localCandidates = cands,
                hadStunServers = hadStun,
                fallback = P2pFailureReason.TIMEOUT,
            )
            fail(reason, notifyPeer = true)
        }

        val aborted = synchronized(lock) {
            if (settled) {
                true
            } else {
                pc = createdPc
                hadStunServers = stunUrls.isNotEmpty()
                timerJob = timer
                false
            }
        }
        if (aborted) {
            timer.cancel()
            runCatching { createdPc.close() }
            return
        }

        createdPc.setCallbacks(
            onLocalDescription = { desc ->
                if (desc.type == PeerSessionDescription.Kind.OFFER) {
                    handleLocalOffer(desc.sdp)
                }
            },
            onIceCandidate = { cand ->
                handleLocalCandidate(cand)
            },
            onDataChannel = null,
            onConnectionStateChange = { next ->
                if (next.isTerminalFailure) handleTransportFailure()
            },
            onIceStateChange = { next ->
                if (next.isTerminalFailure) handleTransportFailure()
            },
        )

        val channel = try {
            createdPc.createDataChannel(label = label.rawValue, ordered = true)
        } catch (_: Throwable) {
            fail(P2pFailureReason.ICE_FAILED, notifyPeer = false)
            return
        }

        val channelAborted = synchronized(lock) {
            if (settled) {
                true
            } else {
                initialChannel = channel
                false
            }
        }
        if (channelAborted) {
            runCatching { channel.setCallbacks(null, null, null, null, null) }
            runCatching { channel.close() }
            return
        }

        channel.setCallbacks(
            onOpen = { handleChannelOpen() },
            onMessage = null,
            onClose = { fail(P2pFailureReason.CLOSED, notifyPeer = true) },
            onError = { _ -> handleTransportFailure() },
            onBufferedAmountLow = null,
        )
        val (isSettled, isFailed) = synchronized(lock) { settled to (settled && shared == null) }
        if (isSettled) {
            if (isFailed) {
                runCatching { channel.setCallbacks(null, null, null, null, null) }
            }
            return
        }

        val local = createdPc.localDescription
        if (local != null && local.type == PeerSessionDescription.Kind.OFFER) {
            handleLocalOffer(local.sdp)
        } else {
            try {
                createdPc.setLocalDescription(PeerSessionDescription.Kind.OFFER)
            } catch (_: Throwable) {
                fail(P2pFailureReason.ICE_FAILED, notifyPeer = false)
            }
        }
    }

    private fun handleLocalOffer(sdp: String) {
        if (!P2PValidation.onlyDataSection(sdp)) {
            fail(P2pFailureReason.ICE_FAILED, notifyPeer = false)
            return
        }
        val queued: List<P2pMessage>? = synchronized(lock) {
            if (settled || offerSent) return@synchronized null
            offerSent = true
            val list = queuedLocalCandidates.toList()
            queuedLocalCandidates.clear()
            list
        }
        if (queued == null) return
        sendMessage(P2pMessage.Offer(id = id, sdp = sdp))
        for (cand in queued) {
            if (synchronized(lock) { settled }) break
            sendMessage(cand)
        }
    }

    private fun handleLocalCandidate(candidate: PeerIceCandidate) {
        val line = P2PValidation.normalizeCandidateLine(candidate.candidate)
        if (line.isEmpty() || line.toByteArray(Charsets.UTF_8).size > P2PConstants.MAX_CANDIDATE_BYTES) return
        val mid = if (candidate.sdpMid.toByteArray(Charsets.UTF_8).size <= P2PConstants.MAX_MID_LENGTH) {
            candidate.sdpMid
        } else {
            "0"
        }
        val msg = P2pMessage.Candidate(id = id, candidate = line, mid = mid)
        val sendNow = synchronized(lock) {
            if (settled || localCandidateCount >= P2PConstants.MAX_CANDIDATES) return@synchronized false
            localCandidateCount += 1
            localCandidates.add(line)
            if (offerSent) {
                true
            } else {
                queuedLocalCandidates.add(msg)
                false
            }
        }
        if (sendNow) sendMessage(msg)
    }

    private fun applyAnswer(sdp: String) {
        if (!P2PValidation.onlyDataSection(sdp)) {
            fail(P2pFailureReason.CLOSED, notifyPeer = true)
            return
        }
        val currentPc = synchronized(lock) {
            if (settled || remoteSet) null else pc
        } ?: return
        try {
            currentPc.setRemoteDescription(PeerSessionDescription(PeerSessionDescription.Kind.ANSWER, sdp))
        } catch (_: Throwable) {
            fail(P2pFailureReason.ICE_FAILED, notifyPeer = true)
            return
        }
        val pending = synchronized(lock) {
            if (settled) return@synchronized emptyList<PeerIceCandidate>()
            remoteSet = true
            val list = pendingRemoteCandidates.toList()
            pendingRemoteCandidates.clear()
            list
        }
        for (cand in pending) {
            if (synchronized(lock) { settled }) break
            runCatching { currentPc.addIceCandidate(cand) }
        }
    }

    private fun handleChannelOpen() {
        val resolved = synchronized(lock) {
            val currentPc = pc
            val channel = initialChannel
            if (settled || currentPc == null || channel == null) return@synchronized null
            settled = true
            val timer = timerJob
            timerJob = null
            val wrapper = SharedPeerConnection(pc = currentPc)
            shared = wrapper
            Triple(wrapper, channel, timer)
        } ?: return
        val (wrapper, channel, timer) = resolved
        timer?.cancel()
        val transport = wrapper.attach(channel)
        openResult.complete(transport)
    }

    private fun handleTransportFailure() {
        val info = synchronized(lock) {
            if (settled) null else (localCandidates.toList() to hadStunServers)
        } ?: return
        val reason = P2PValidation.diagnoseNatFromCandidates(
            localCandidates = info.first,
            hadStunServers = info.second,
            fallback = P2pFailureReason.ICE_FAILED,
        )
        fail(reason, notifyPeer = true)
    }

    private fun fail(reason: P2pFailureReason, notifyPeer: Boolean) {
        val error = P2pPunchException(reason = reason)
        val teardown = synchronized(lock) {
            if (settled) return@synchronized null
            settled = true
            val currentPc = pc
            val ch = initialChannel
            val timer = timerJob
            timerJob = null
            val shouldNotify = notifyPeer && offerSent
            Teardown(currentPc, ch, timer, shouldNotify)
        } ?: return
        teardown.timer?.cancel()
        runCatching { teardown.pc?.setCallbacks(null, null, null, null, null) }
        runCatching { teardown.channel?.setCallbacks(null, null, null, null, null) }
        if (teardown.shouldNotify) {
            sendMessage(P2pMessage.Close(id = id, reason = reason))
        }
        runCatching { teardown.channel?.close() }
        runCatching { teardown.pc?.close() }
        openResult.completeExceptionally(error)
    }

    private data class Teardown(
        val pc: PeerConnection?,
        val channel: PeerDataChannel?,
        val timer: Job?,
        val shouldNotify: Boolean,
    )

    companion object {
        private fun randomAttemptId(): String = HexCodec.encode(CryptoPrimitives.randomBytes(16))
    }
}

// ==================== PeerAnswers (Host / Loopback Responder) ====================

/**
 * Responder side of WebRTC DataChannel signaling. Enforces SDP/candidate limits, per-device
 * sliding-window rate limiting, and single-PC dual-channel (`kettu` + `kettu-data`) acceptance.
 */
class PeerAnswers(
    private val system: P2PPeerSystem,
    private val timeoutMs: Long = P2PConstants.OPEN_TIMEOUT_MS,
    private val maxOffersPerWindow: Int = P2PConstants.RATE_LIMIT_MAX,
    private val rateLimitWindowMs: Long = P2PConstants.RATE_LIMIT_WINDOW_MS,
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val sendMessage: (P2pMessage) -> Unit,
    private val acceptChannel: (DataChannelTransport, P2pChannelLabel) -> Unit,
) {
    private class PendingAttempt(val id: String, val pc: PeerConnection) {
        val lock = Any()
        val pendingCandidates = ArrayList<PeerIceCandidate>()
        val queuedLocalCandidates = ArrayList<P2pMessage>()
        var remoteSet: Boolean = false
        var answerSent: Boolean = false
        var remoteCandidateCount: Int = 0
        var localCandidateCount: Int = 0
        var opened: Boolean = false
        var closed: Boolean = false
        var shared: SharedPeerConnection? = null
        var timer: Job? = null
    }

    private val lock = Any()
    private var pending: PendingAttempt? = null
    private val offerTimestampsMs = ArrayList<Long>()
    private var closed: Boolean = false

    fun signal(message: P2pMessage) {
        if (synchronized(lock) { closed }) return
        when (message) {
            is P2pMessage.Offer -> handleOffer(message.id, message.sdp)
            is P2pMessage.Candidate -> {
                val current = synchronized(lock) { pending }?.takeIf { it.id == message.id } ?: return
                val addNow = synchronized(current.lock) {
                    if (current.closed || current.opened || current.remoteCandidateCount >= P2PConstants.MAX_CANDIDATES) {
                        return@synchronized false
                    }
                    current.remoteCandidateCount += 1
                    if (current.remoteSet) {
                        true
                    } else {
                        current.pendingCandidates.add(PeerIceCandidate(message.candidate, message.mid))
                        false
                    }
                }
                if (addNow) {
                    runCatching {
                        current.pc.addIceCandidate(PeerIceCandidate(message.candidate, message.mid))
                    }
                }
            }
            is P2pMessage.Close -> {
                val current = synchronized(lock) { pending }?.takeIf { it.id == message.id } ?: return
                dropPending(current, notify = false)
            }
            is P2pMessage.Answer -> Unit
        }
    }

    fun close() {
        val prev = synchronized(lock) {
            if (closed) return@synchronized null
            closed = true
            val p = pending
            pending = null
            p
        }
        if (prev != null) dropPending(prev, notify = false)
    }

    private fun allowOfferNow(): Boolean {
        val now = nowMs()
        val cutoff = now - rateLimitWindowMs
        return synchronized(lock) {
            offerTimestampsMs.removeAll { it <= cutoff }
            if (offerTimestampsMs.size >= maxOffersPerWindow) return@synchronized false
            offerTimestampsMs.add(now)
            true
        }
    }

    private fun handleOffer(id: String, sdp: String) {
        if (!P2PValidation.onlyDataSection(sdp)) {
            sendMessage(P2pMessage.Close(id = id, reason = P2pFailureReason.CLOSED))
            return
        }
        if (!allowOfferNow()) {
            sendMessage(P2pMessage.Close(id = id, reason = P2pFailureReason.RATE_LIMITED))
            return
        }
        p2pScope.launch {
            startAnswer(id = id, sdp = sdp)
        }
    }

    private suspend fun startAnswer(id: String, sdp: String) {
        val stunUrls = try {
            P2PValidation.selectStunServers(system.stunServers())
        } catch (_: Throwable) {
            emptyList()
        }
        if (synchronized(lock) { closed }) return

        val pc = try {
            system.createPeerConnection(iceServers = stunUrls)
        } catch (_: Throwable) {
            sendMessage(P2pMessage.Close(id = id, reason = P2pFailureReason.UNSUPPORTED))
            return
        }

        val attempt = PendingAttempt(id = id, pc = pc)
        val previous = synchronized(lock) {
            if (closed) return@synchronized null
            val prev = pending
            pending = attempt
            prev
        }
        if (previous != null) dropPending(previous, notify = false)
        if (synchronized(lock) { closed }) {
            runCatching { pc.close() }
            return
        }

        val timer = p2pScope.launch {
            delay(timeoutMs)
            dropPending(attempt, notify = true)
        }
        synchronized(attempt.lock) { attempt.timer = timer }

        pc.setCallbacks(
            onLocalDescription = { desc ->
                if (desc.type == PeerSessionDescription.Kind.ANSWER) {
                    handleLocalAnswer(attempt, desc.sdp)
                }
            },
            onIceCandidate = { cand ->
                handleLocalCandidate(attempt, cand)
            },
            onDataChannel = { channel ->
                handleIncomingChannel(attempt, channel)
            },
            onConnectionStateChange = { next ->
                if (next.isTerminalFailure) dropPending(attempt, notify = true)
            },
            onIceStateChange = { next ->
                if (next.isTerminalFailure) dropPending(attempt, notify = true)
            },
        )

        try {
            pc.setRemoteDescription(PeerSessionDescription(PeerSessionDescription.Kind.OFFER, sdp))
            val queued = synchronized(attempt.lock) {
                if (attempt.closed) return@synchronized emptyList<PeerIceCandidate>()
                attempt.remoteSet = true
                val list = attempt.pendingCandidates.toList()
                attempt.pendingCandidates.clear()
                list
            }
            for (cand in queued) {
                if (synchronized(attempt.lock) { attempt.closed }) return
                runCatching { pc.addIceCandidate(cand) }
            }
            val local = pc.localDescription
            if (local != null && local.type == PeerSessionDescription.Kind.ANSWER) {
                handleLocalAnswer(attempt, local.sdp)
            } else {
                pc.setLocalDescription(PeerSessionDescription.Kind.ANSWER)
            }
        } catch (_: Throwable) {
            dropPending(attempt, notify = true)
        }
    }

    private fun handleLocalAnswer(attempt: PendingAttempt, sdp: String) {
        if (!P2PValidation.onlyDataSection(sdp)) {
            dropPending(attempt, notify = true)
            return
        }
        val queued = synchronized(attempt.lock) {
            if (attempt.closed || attempt.answerSent) return@synchronized null
            attempt.answerSent = true
            val list = attempt.queuedLocalCandidates.toList()
            attempt.queuedLocalCandidates.clear()
            list
        } ?: return
        sendMessage(P2pMessage.Answer(id = attempt.id, sdp = sdp))
        for (cand in queued) {
            if (synchronized(attempt.lock) { attempt.closed || attempt.opened }) break
            sendMessage(cand)
        }
    }

    private fun handleLocalCandidate(attempt: PendingAttempt, cand: PeerIceCandidate) {
        val line = P2PValidation.normalizeCandidateLine(cand.candidate)
        if (line.isEmpty() || line.toByteArray(Charsets.UTF_8).size > P2PConstants.MAX_CANDIDATE_BYTES) return
        val mid = if (cand.sdpMid.toByteArray(Charsets.UTF_8).size <= P2PConstants.MAX_MID_LENGTH) cand.sdpMid else "0"
        val msg = P2pMessage.Candidate(id = attempt.id, candidate = line, mid = mid)
        val sendNow = synchronized(attempt.lock) {
            if (attempt.closed || attempt.opened || attempt.localCandidateCount >= P2PConstants.MAX_CANDIDATES) {
                return@synchronized false
            }
            attempt.localCandidateCount += 1
            if (attempt.answerSent) {
                true
            } else {
                attempt.queuedLocalCandidates.add(msg)
                false
            }
        }
        if (sendNow) sendMessage(msg)
    }

    private fun handleIncomingChannel(attempt: PendingAttempt, channel: PeerDataChannel) {
        val label = P2pChannelLabel.fromRawValue(channel.label)
        if (label == null) {
            runCatching { channel.close() }
            return
        }
        val delivered = AtomicBoolean(false)
        fun deliver() {
            if (!delivered.compareAndSet(false, true)) return
            val (shared, timer, clearedPending) = synchronized(attempt.lock) {
                if (attempt.closed) return@synchronized Triple(null, null, false)
                var t: Job? = null
                var firstOpen = false
                if (!attempt.opened) {
                    attempt.opened = true
                    t = attempt.timer
                    attempt.timer = null
                    attempt.shared = SharedPeerConnection(
                        pc = attempt.pc,
                        onDataChannel = { incoming -> handleIncomingChannel(attempt, incoming) },
                    )
                    firstOpen = true
                }
                Triple(attempt.shared, t, firstOpen)
            }
            timer?.cancel()
            if (clearedPending) {
                synchronized(lock) {
                    if (pending === attempt) pending = null
                }
            }
            if (shared == null || shared.isClosed) {
                runCatching { channel.close() }
                return
            }
            val transport = shared.attach(channel)
            acceptChannel(transport, label)
        }

        if (channel.isOpen) {
            deliver()
            return
        }
        channel.setCallbacks(
            onOpen = { deliver() },
            onMessage = null,
            onClose = { runCatching { channel.setCallbacks(null, null, null, null, null) } },
            onError = { _ -> runCatching { channel.setCallbacks(null, null, null, null, null) } },
            onBufferedAmountLow = null,
        )
        if (channel.isOpen) deliver()
    }

    private fun dropPending(attempt: PendingAttempt, notify: Boolean) {
        val (shouldDrop, timer) = synchronized(attempt.lock) {
            if (attempt.closed || attempt.opened) {
                false to null
            } else {
                attempt.closed = true
                val t = attempt.timer
                attempt.timer = null
                true to t
            }
        }
        if (!shouldDrop) return
        timer?.cancel()
        synchronized(lock) {
            if (pending === attempt) pending = null
        }
        runCatching { attempt.pc.setCallbacks(null, null, null, null, null) }
        if (notify) {
            sendMessage(P2pMessage.Close(id = attempt.id, reason = null))
        }
        runCatching { attempt.pc.close() }
    }
}

private val p2pScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
