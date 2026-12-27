package sh.kettu.kit.core

import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import sh.kettu.kit.remote.P2pFailureReason

/** Internal placeholder key marking a binary upload slot inside RPC params. */
const val BINARY_UPLOAD_REF_KEY: String = "\$kettu_upload_ref"

/**
 * Builds a placeholder object for a binary payload carried in `binaryUploads` under [key].
 * Channels replace this object with `{"$stream": id}` after streaming the bytes to the host.
 */
fun binaryUploadRef(key: String): JsonObject =
    JsonObject(mapOf(BINARY_UPLOAD_REF_KEY to JsonPrimitive(key)))

/** Extracts the upload key if [element] is a placeholder created by [binaryUploadRef]. */
fun binaryUploadRefKey(element: JsonElement): String? {
    val obj = element as? JsonObject ?: return null
    if (obj.size != 1) return null
    val prim = obj[BINARY_UPLOAD_REF_KEY] as? JsonPrimitive ?: return null
    return if (prim.isString) prim.content else null
}

/** 主机端推送来的单条协议事件。 */
data class HostEvent(
    val name: String,
    val payload: JsonElement?,
    /** Its place among what this channel read, counted here and never sent; 0 when not counted. */
    val order: Long = 0L,
)

/** The answer to a request, and its place among the channel's events. */
class PlacedAnswer(
    val result: JsonElement?,
    /**
     * Events up to this [HostEvent.order] came before the answer started, later ones after it. Null
     * when the channel does not count.
     */
    val place: Long?,
)

/** Protocol-level error returned by a host RPC or Data Lane stream. */
class HostRpcException(
    val code: String,
    override val message: String,
    /** Fine-grained reason code carried in `error.data.reason`, if present. */
    val reason: String? = null,
    /** Optional localization/error key (`remoteDesktop.officialRelayRestricted`, `remoteDesktop.mainRelayRestricted`). */
    val key: String? = null,
    /** True when the operation was blocked by the official relay restriction policy. */
    officialRelayRestricted: Boolean = false,
    /** Structured NAT failure reason when an automatic P2P punch failed. */
    val p2pReason: P2pFailureReason? = null,
    /** Optional cooldown wait in milliseconds before the next automatic P2P attempt. */
    val retryAfterMs: Int? = null,
) : Exception(message) {
    val officialRelayRestricted: Boolean =
        officialRelayRestricted ||
            key == OFFICIAL_RELAY_RESTRICTED_KEY ||
            key == LEGACY_MAIN_RELAY_RESTRICTED_KEY

    /** True when Remote Desktop was blocked over an official relay (primary or regional) or P2P failed closed. */
    val isOfficialRelayRestricted: Boolean
        get() = officialRelayRestricted ||
            code == "restricted" ||
            key == OFFICIAL_RELAY_RESTRICTED_KEY ||
            key == LEGACY_MAIN_RELAY_RESTRICTED_KEY

    companion object {
        const val OFFICIAL_RELAY_RESTRICTED_KEY: String = "remoteDesktop.officialRelayRestricted"
        const val LEGACY_MAIN_RELAY_RESTRICTED_KEY: String = "remoteDesktop.mainRelayRestricted"

        /** Parses a host JSON error payload (`{ code, message, key?, data? }`) into [HostRpcException]. */
        fun fromHostError(error: JsonElement?, fallbackMessage: String): HostRpcException {
            val code = error.str("code")
            val message = error.str("message")
            if (code == null || message == null) {
                return HostRpcException("internal", fallbackMessage)
            }
            val data = error.obj("data")
            val key = error.str("key") ?: data.str("key")
            val officialFlag = data.bool("officialRelayRestricted")
                ?: data.bool("mainRelayRestricted")
                ?: false
            val p2pReason = P2pFailureReason.fromRawValue(data.str("p2pReason"))
            val retryAfterMs = data.int("retryAfterMs")
            return HostRpcException(
                code = code,
                message = message,
                reason = data.str("reason"),
                key = key,
                officialRelayRestricted = officialFlag,
                p2pReason = p2pReason,
                retryAfterMs = retryAfterMs,
            )
        }
    }
}

/**
 * 客户端与 Kettu 主机之间的统一通道抽象。
 * 真实连接由 `RemoteChannel` 实现，单元测试与离线预览可由 `FixtureChannel` 替换。
 */
interface HostChannel {
    /** 向主机发送一次 RPC 请求并等待结果。 */
    suspend fun request(method: String, params: JsonObject = JsonObject(emptyMap())): JsonElement?

    /** Sends one request as [request] does, and tells the place of its answer among [events]. */
    suspend fun requestPlaced(method: String, params: JsonObject = JsonObject(emptyMap())): PlacedAnswer =
        PlacedAnswer(request(method, params), null)

    /** Sends an RPC request with an explicit JSON `null` params payload when supported. */
    suspend fun requestNull(method: String): JsonElement? = request(method)

    /**
     * Sends an RPC request whose [params] contain binary upload placeholders created with
     * [binaryUploadRef], mapped to their raw byte payloads in [binaryUploads].
     *
     * Real channels stream each payload via `stream.open` -> chunked binary frames -> `stream.end`
     * and substitute `{"$stream": id}` before sending the JSON-RPC request.
     */
    suspend fun request(
        method: String,
        params: JsonObject,
        binaryUploads: Map<String, ByteArray>,
    ): JsonElement? = request(method, params)

    /** 持续接收主机推送的异步事件流。 */
    val events: Flow<HostEvent>

    /** 通知通道当前是否支持某项扩展能力（来自 welcome.features）。 */
    fun hasFeature(feature: String): Boolean = true

    /** 上传二进制块（用于附件图片/文件传输），返回上传后的标识或元数据。 */
    suspend fun sendBinary(streamId: String, data: ByteArray): JsonElement? =
        request(
            "attachments.upload",
            jsonObj("streamId" to streamId, "size" to data.size),
        )
}
