// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.longOrNull
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.primOrNull
import sh.kettu.kit.core.str

// Independent binary Data Lane (`role: "data"`) wire constants, message types, relay policies,
// and strict runtime validators matching Kettu's shared Data Lane protocol.

/** Constants for Kettu's encrypted `role: "data"` multiplexed Data Lane. */
object DataLaneConstants {
    /** Idle timeout before closing a Data Lane with zero active streams (60 s). */
    const val IDLE_TIMEOUT_MS: Long = 60_000L

    /** Default per-stream receive window (512 KiB). */
    const val DEFAULT_STREAM_WINDOW_BYTES: Int = 512 * 1024

    /** Maximum per-stream receive window allowed in `lane.open` / `lane.ack` / `lane.credit` (2 MiB). */
    const val MAX_STREAM_WINDOW_BYTES: Int = 2 * 1024 * 1024

    /** Maximum concurrent active streams on a single Data Lane connection. */
    const val MAX_STREAMS: Int = 128

    /** Maximum UTF-8 byte length of JSON-encoded `lane.open.meta` (16 KiB). */
    const val MAX_META_BYTES: Int = 16 * 1024

    /** Consumed fraction of receive window that triggers a batched `lane.credit` message (25%). */
    const val CREDIT_THRESHOLD: Double = 0.25

    /** Default timeout waiting for `lane.ack` after sending `lane.open` (15 s). */
    const val DEFAULT_OPEN_TIMEOUT_MS: Long = 15_000L

    /** Default timeout waiting for `welcome` after sending `hello { role: "data" }` (15 s). */
    const val WELCOME_TIMEOUT_MS: Long = 15_000L

    /** Direct LAN head-start window before racing own-relay when both exist (300 ms). */
    const val DIRECT_HEAD_START_MS: Long = 300L

    /** Short direct probe timeout when Control Lane is on official relay and P2P is ready (1.5 s). */
    const val OFFICIAL_RELAY_DIRECT_TIMEOUT_MS: Long = 1_500L

    /** Maximum payload bytes per `NoiseChannel.Message.Bytes` frame. */
    const val BYTES_PER_FRAME: Int = NoiseChannel.MAX_PAYLOAD - 4

    /** Transport send-buffer high water mark before awaiting `drained(below)`. */
    const val TRANSPORT_HIGH_WATER: Int = BYTES_PER_FRAME * 4

    /** Maximum error message UTF-8 byte length accepted in `lane.ack` / `stream.cancel`. */
    const val MAX_ERROR_MESSAGE_LENGTH: Int = 1024
}

/** Built-in core services routable over a Data Lane. */
enum class CoreLaneService(val rawValue: String) {
    FORWARD("forward"),
    INBOX("inbox"),
    PORTS("ports"),
    SYNC("sync"),
    FILE_TRANSFER("file-transfer");

    companion object {
        fun fromRawValue(value: String?): CoreLaneService? =
            if (value == null) null else entries.firstOrNull { it.rawValue == value }
    }
}

/** Logical routing target for a multiplexed Data Lane stream. */
sealed class LaneTarget {
    data class Plugin(val pluginId: String, val channel: String) : LaneTarget()
    data class Core(val service: CoreLaneService) : LaneTarget()

    fun toJson(): JsonObject = when (this) {
        is Plugin -> JsonObject(
            mapOf(
                "kind" to JsonPrimitive("plugin"),
                "pluginId" to JsonPrimitive(pluginId),
                "channel" to JsonPrimitive(channel),
            ),
        )
        is Core -> JsonObject(
            mapOf(
                "kind" to JsonPrimitive("core"),
                "service" to JsonPrimitive(service.rawValue),
            ),
        )
    }

    companion object {
        fun fromJson(value: JsonElement?): LaneTarget? {
            val obj = value as? JsonObject ?: return null
            return when (obj.str("kind")) {
                "plugin" -> {
                    val pluginId = obj.str("pluginId")?.takeIf { DataLaneValidation.isValidPluginId(it) } ?: return null
                    val channel = obj.str("channel")?.takeIf { DataLaneValidation.isValidChannelName(it) } ?: return null
                    Plugin(pluginId = pluginId, channel = channel)
                }
                "core" -> {
                    val service = CoreLaneService.fromRawValue(obj.str("service")) ?: return null
                    Core(service = service)
                }
                else -> null
            }
        }
    }
}

/** Relay restriction policy enforced when dialing or reusing a Data Lane connection. */
enum class DataLaneRelayPolicy(val rawValue: String) {
    /** Allow any relay (official regional, community pool, primary, or self-hosted). */
    ANY("any"),

    /** Disallow the primary fallback main relay; allow regional cloud and self-hosted relays. */
    NO_MAIN("no-main"),

    /**
     * Disallow Community Sponsored Pool and primary main relays; allow direct LAN/VPN, P2P,
     * self-hosted relays, and paid Official Relays (used for Remote Desktop QoS routing).
     */
    NO_COMMUNITY("no-community"),

    /** Disallow ALL cloud relays (official, community, and main); only direct, own relay, or P2P allowed. */
    NO_OFFICIAL("no-official");

    /** Returns the stricter of two policies (`NO_OFFICIAL` > `NO_COMMUNITY` > `NO_MAIN` > `ANY`). */
    fun stricter(with: DataLaneRelayPolicy): DataLaneRelayPolicy = when {
        this == NO_OFFICIAL || with == NO_OFFICIAL -> NO_OFFICIAL
        this == NO_COMMUNITY || with == NO_COMMUNITY -> NO_COMMUNITY
        this == NO_MAIN || with == NO_MAIN -> NO_MAIN
        else -> ANY
    }
}

/** Effective underlying transport path carrying a Data Lane connection. */
enum class DataLaneRouteKind(val rawValue: String) {
    LAN_DIRECT("lan-direct"),
    DIRECT("direct"),
    P2P("p2p"),
    OWN_RELAY("own-relay"),
    OFFICIAL_RELAY("official-relay"),
    COMMUNITY_RELAY("community-relay"),
    MAIN_RELAY("main-relay");

    /** True for any Kettu cloud relay (paid official, community pool, or main fallback). */
    val isOfficialRelay: Boolean
        get() = this == OFFICIAL_RELAY || this == COMMUNITY_RELAY || this == MAIN_RELAY

    val isCommunityRelay: Boolean
        get() = this == COMMUNITY_RELAY

    val isMainRelay: Boolean
        get() = this == MAIN_RELAY

    /** True when blocked for Remote Desktop traffic (community pool or main fallback relay). */
    val isBlockedForRemoteDesktop: Boolean
        get() = this == COMMUNITY_RELAY || this == MAIN_RELAY

    fun satisfies(policy: DataLaneRelayPolicy): Boolean = when (policy) {
        DataLaneRelayPolicy.ANY -> true
        DataLaneRelayPolicy.NO_MAIN -> !isMainRelay
        DataLaneRelayPolicy.NO_COMMUNITY -> !isCommunityRelay && !isMainRelay
        DataLaneRelayPolicy.NO_OFFICIAL -> !isOfficialRelay
    }
}

/** Strict validators for Data Lane wire fields matching the host's runtime guards. */
object DataLaneValidation {
    fun isValidStreamId(id: UInt): Boolean = id >= 1u

    fun isInitiatorStreamId(id: UInt): Boolean = id >= 1u && (id and 1u) == 1u

    fun isResponderStreamId(id: UInt): Boolean = id >= 1u && (id and 1u) == 0u

    fun isValidWindow(value: Int): Boolean = value in 1..DataLaneConstants.MAX_STREAM_WINDOW_BYTES

    fun isValidPluginId(value: String): Boolean {
        val bytes = value.toByteArray(Charsets.UTF_8)
        if (bytes.size !in 1..64 || value.contains("..")) return false
        if (!isLowerAlnum(bytes[0])) return false
        return bytes.all { b ->
            val u = b.toInt() and 0xff
            isLowerAlnum(b) || u == 0x2e || u == 0x5f || u == 0x2d
        }
    }

    fun isValidChannelName(value: String): Boolean {
        val bytes = value.toByteArray(Charsets.UTF_8)
        if (bytes.size !in 1..64 || value.contains("..") || value.endsWith("/")) return false
        if (!isAlnum(bytes[0])) return false
        return bytes.all { b ->
            val u = b.toInt() and 0xff
            isAlnum(b) || u == 0x2e || u == 0x5f || u == 0x2f || u == 0x2d
        }
    }

    /** Validates that [meta] serializes to UTF-8 JSON no larger than [DataLaneConstants.MAX_META_BYTES] (16 KiB). */
    fun isValidMeta(meta: JsonObject?): Boolean {
        if (meta == null) return true
        val encoded = runCatching {
            KettuJson.encodeToString(JsonObject.serializer(), meta).toByteArray(Charsets.UTF_8)
        }.getOrNull() ?: return false
        return encoded.size <= DataLaneConstants.MAX_META_BYTES
    }

    private fun isLowerAlnum(b: Byte): Boolean {
        val u = b.toInt() and 0xff
        return u in 0x30..0x39 || u in 0x61..0x7a
    }

    private fun isAlnum(b: Byte): Boolean {
        val u = b.toInt() and 0xff
        return isLowerAlnum(b) || u in 0x41..0x5a
    }
}

/** JSON control messages exchanged over an encrypted Data Lane (`role: "data"`). */
sealed class DataLaneControlMessage {
    data class Open(
        val stream: UInt,
        val target: LaneTarget,
        val initWindow: Int,
        val meta: JsonObject? = null,
    ) : DataLaneControlMessage()

    data class AckOk(
        val stream: UInt,
        val initWindow: Int,
    ) : DataLaneControlMessage()

    data class AckReject(
        val stream: UInt,
        val error: HostRpcException? = null,
    ) : DataLaneControlMessage()

    data class Credit(
        val stream: UInt,
        val addBytes: Int,
    ) : DataLaneControlMessage()

    data class End(
        val stream: UInt,
    ) : DataLaneControlMessage()

    data class Cancel(
        val stream: UInt,
        val error: HostRpcException? = null,
    ) : DataLaneControlMessage()

    fun toJson(): JsonObject = when (this) {
        is Open -> {
            val map = LinkedHashMap<String, JsonElement>(5)
            map["type"] = JsonPrimitive("lane.open")
            map["stream"] = JsonPrimitive(stream.toLong())
            map["target"] = target.toJson()
            map["initWindow"] = JsonPrimitive(initWindow)
            if (meta != null) map["meta"] = meta
            JsonObject(map)
        }
        is AckOk -> JsonObject(
            mapOf(
                "type" to JsonPrimitive("lane.ack"),
                "stream" to JsonPrimitive(stream.toLong()),
                "ok" to JsonPrimitive(true),
                "initWindow" to JsonPrimitive(initWindow),
            ),
        )
        is AckReject -> {
            val map = LinkedHashMap<String, JsonElement>(4)
            map["type"] = JsonPrimitive("lane.ack")
            map["stream"] = JsonPrimitive(stream.toLong())
            map["ok"] = JsonPrimitive(false)
            if (error != null) map["error"] = encodeError(error)
            JsonObject(map)
        }
        is Credit -> JsonObject(
            mapOf(
                "type" to JsonPrimitive("lane.credit"),
                "stream" to JsonPrimitive(stream.toLong()),
                "addBytes" to JsonPrimitive(addBytes),
            ),
        )
        is End -> JsonObject(
            mapOf(
                "type" to JsonPrimitive("stream.end"),
                "stream" to JsonPrimitive(stream.toLong()),
            ),
        )
        is Cancel -> {
            val map = LinkedHashMap<String, JsonElement>(3)
            map["type"] = JsonPrimitive("stream.cancel")
            map["stream"] = JsonPrimitive(stream.toLong())
            if (error != null) map["error"] = encodeError(error)
            JsonObject(map)
        }
    }

    companion object {
        /** Parses a Data Lane JSON control message, returning null for unknown or malformed messages. */
        fun fromJson(value: JsonElement?): DataLaneControlMessage? {
            val obj = value as? JsonObject ?: return null
            return when (obj.str("type")) {
                "lane.open" -> {
                    val stream = parseStreamId(obj["stream"]) ?: return null
                    val target = LaneTarget.fromJson(obj["target"]) ?: return null
                    val initWindow = obj.int("initWindow")?.takeIf { DataLaneValidation.isValidWindow(it) }
                        ?: return null
                    val rawMeta = obj["meta"]
                    val meta: JsonObject? = if (rawMeta != null) {
                        val m = rawMeta as? JsonObject ?: return null
                        if (!DataLaneValidation.isValidMeta(m)) return null
                        m
                    } else {
                        null
                    }
                    Open(stream = stream, target = target, initWindow = initWindow, meta = meta)
                }
                "lane.ack" -> {
                    val stream = parseStreamId(obj["stream"]) ?: return null
                    val ok = obj.bool("ok") ?: return null
                    if (ok) {
                        val initWindow = obj.int("initWindow")?.takeIf { DataLaneValidation.isValidWindow(it) }
                            ?: return null
                        if (obj["error"] != null) return null
                        AckOk(stream = stream, initWindow = initWindow)
                    } else {
                        if (obj["initWindow"] != null) return null
                        val rawError = obj["error"]
                        val error = if (rawError != null) {
                            parseError(rawError) ?: return null
                        } else {
                            null
                        }
                        AckReject(stream = stream, error = error)
                    }
                }
                "lane.credit" -> {
                    val stream = parseStreamId(obj["stream"]) ?: return null
                    val addBytes = obj.int("addBytes")?.takeIf { DataLaneValidation.isValidWindow(it) } ?: return null
                    Credit(stream = stream, addBytes = addBytes)
                }
                "stream.end" -> {
                    val stream = parseStreamId(obj["stream"]) ?: return null
                    End(stream = stream)
                }
                "stream.cancel" -> {
                    val stream = parseStreamId(obj["stream"]) ?: return null
                    val rawError = obj["error"]
                    val error = if (rawError != null) {
                        parseError(rawError) ?: return null
                    } else {
                        null
                    }
                    Cancel(stream = stream, error = error)
                }
                else -> null
            }
        }

        /**
         * Extracts a valid stream ID from an invalid `lane.open` (e.g. unknown target kind) so a
         * responder can still reject it cleanly with `lane.ack { ok: false, error: unsupported }`.
         */
        fun invalidLaneOpenStreamId(value: JsonElement?): UInt? {
            val obj = value as? JsonObject ?: return null
            if (obj.str("type") != "lane.open") return null
            return parseStreamId(obj["stream"])
        }

        private fun parseStreamId(value: JsonElement?): UInt? {
            val prim = value.primOrNull()?.takeIf { !it.isString } ?: return null
            val raw = prim.longOrNull ?: return null
            if (raw < 1L || raw > UInt.MAX_VALUE.toLong()) return null
            return raw.toUInt()
        }

        private fun parseError(value: JsonElement): HostRpcException? {
            val obj = value as? JsonObject ?: return null
            val code = obj.str("code")?.takeIf { it.isNotEmpty() } ?: return null
            val message = obj.str("message") ?: return null
            if (message.toByteArray(Charsets.UTF_8).size > DataLaneConstants.MAX_ERROR_MESSAGE_LENGTH) return null
            return HostRpcException.fromHostError(obj, fallbackMessage = message)
        }

        private fun encodeError(error: HostRpcException): JsonObject {
            val map = LinkedHashMap<String, JsonElement>(4)
            map["code"] = JsonPrimitive(error.code)
            map["message"] = JsonPrimitive(error.message.take(DataLaneConstants.MAX_ERROR_MESSAGE_LENGTH))
            val data = LinkedHashMap<String, JsonElement>()
            error.reason?.let { data["reason"] = JsonPrimitive(it) }
            error.key?.let { data["key"] = JsonPrimitive(it) }
            if (error.officialRelayRestricted) data["officialRelayRestricted"] = JsonPrimitive(true)
            error.p2pReason?.let { data["p2pReason"] = JsonPrimitive(it.rawValue) }
            error.retryAfterMs?.let { data["retryAfterMs"] = JsonPrimitive(it) }
            if (data.isNotEmpty()) map["data"] = JsonObject(data)
            return JsonObject(map)
        }
    }
}
