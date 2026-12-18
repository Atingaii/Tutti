// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import sh.kettu.kit.account.DaemonClientInfo
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal

// 设备与主机在加密通道上的控制协议定义（协议版本 1~4）：
// 包含 hello、welcome、closing、ack、pace、ping/pong、standby、resync、rename、byte streams 等。

/** 本端支持的最新协议版本（v4 新增端到端加密推送通知配置）。 */
const val PROTOCOL_VERSION: Int = 4

/** 本端仍兼容的最旧协议版本。 */
const val MIN_PROTOCOL_VERSION: Int = 1

/** 支持断线会话恢复、消息确认（ack）、节流（pace）与重同步（resync）的起始协议版本。 */
const val RESUME_VERSION: Int = 2

/** 应用退入后台时请求主机合并补丁的节流间隔（毫秒）。 */
const val BACKGROUND_PACE_MS: Int = 1000

/** 支持双向心跳保活（ping/pong）的起始协议版本。 */
const val KEEPALIVE_VERSION: Int = 3

/** 主机侧设备名称最大长度（按 Unicode 标量数计算）。 */
const val MAX_DEVICE_NAME: Int = 64

/** 智能体自定义名称最大长度（按 Unicode 码点计数，与宿主 `AGENT_NAME_CHARS` 一致）。 */
const val MAX_AGENT_NAME: Int = 40

/** hello 扩展特性：通过 `sessions.blob` 按哈希拉取线程图片，避免快照携带大块图片字节。 */
const val IMAGE_REFS_FEATURE: String = "image-refs"

/** hello 扩展特性：通过 `sessions.entry` 按需读取长工具输入输出，快照仅传摘要。 */
const val TOOL_DIGESTS_FEATURE: String = "tool-digests"

/** hello 扩展特性：流式命令输出采用 `entry.appendOutput` 增量补丁，避免每次重传整段 64 KiB 输出。 */
const val TOOL_OUTPUT_APPEND_FEATURE: String = "tool-output-append"

/** hello / welcome 扩展特性：超过 64 KiB 的大 JSON 回答走 `response.stream` + `bytes` + `stream.end` 流式分块压缩传输。 */
const val RESPONSE_STREAM_FEATURE: String = "response-stream"

/** hello / welcome feature: opt into explicit `devices.watchList` / `devices.unwatchList` polling while the device list is shown. */
const val DEVICE_LIST_WATCH_FEATURE: String = "device-list-watch"

/** welcome 扩展特性：主机支持带 `since` 参数的 `sessions.list` 增量同步及实时事件 `rev` 修订号。 */
const val SESSION_LIST_DELTA_FEATURE: String = "session-list-delta"

/** welcome 扩展特性：主机支持每个会话保留一条 standby 备用连接，主路断线时瞬时切换。 */
const val STANDBY_FEATURE: String = "standby"

/** welcome 扩展特性：主机支持通道二进制字节流传输。 */
const val BYTES_FEATURE: String = "bytes"

/** welcome 扩展特性：仅 daemon 主机声明，支持经加密通道接收 `account.attach` 代签发凭证。 */
const val ACCOUNT_ATTACH_FEATURE: String = "account-attach"

/** welcome feature: host supports independent `role: "data"` multiplexed binary Data Lanes. */
const val DATA_LANE_FEATURE: String = "data-lane"

/** Role declared in `hello` (`control` by default; `data` for independent multiplexed Data Lanes). */
enum class HelloRole(val rawValue: String) {
    CONTROL("control"),
    DATA("data"),
}

/** 仅 daemon 主机在 welcome 中附带的元数据，用于判定纯自建中继豁免与账号挂载。 */
data class WelcomeDaemon(
    val ownRelayOnly: Boolean,
    val clientInfo: DaemonClientInfo,
) {
    companion object {
        fun fromJson(json: JsonElement?): WelcomeDaemon? {
            val obj = json as? JsonObject ?: return null
            val ownRelayOnly = obj.bool("ownRelayOnly") ?: return null
            val info = obj.obj("clientInfo") ?: return null
            if (info.str("kind") != "daemon") return null
            val name = info.str("name")?.takeIf { it.isNotEmpty() && it.length <= 100 } ?: return null
            val os = info.str("os")?.takeIf { it.isNotEmpty() && it.length <= 64 } ?: return null
            val arch = info.str("arch")?.takeIf { it.isNotEmpty() && it.length <= 64 } ?: return null
            val versionElem = info["version"]
            val version: String? = when (versionElem) {
                null, kotlinx.serialization.json.JsonNull -> null
                is JsonPrimitive -> if (versionElem.isString && versionElem.content.length in 1..64) versionElem.content else return null
                else -> return null
            }
            val userElem = info["user"]
            val user: String? = when (userElem) {
                null, kotlinx.serialization.json.JsonNull -> null
                is JsonPrimitive -> if (userElem.isString && userElem.content.length in 1..64) userElem.content else return null
                else -> return null
            }
            return WelcomeDaemon(
                ownRelayOnly = ownRelayOnly,
                clientInfo = DaemonClientInfo(
                    name = name,
                    os = os,
                    arch = arch,
                    version = version,
                    user = user,
                ),
            )
        }
    }
}

/** 单个二进制上传流的最大体积（20 MiB）。 */
const val MAX_UPLOAD_BYTES: Int = 20 * 1024 * 1024

/** 主机的一条直连 TCP 地址（主机名或 IP + 端口）。 */
@Serializable
data class DirectAddress(
    val host: String,
    val port: Int,
) {
    /** 规范化去重键（主机名小写 + 端口）。 */
    val key: String
        get() = "${host.lowercase()} $port"

    companion object {
        /** 从协议 JSON 解析直连地址，非法时返回 null。 */
        fun fromJson(json: JsonElement?): DirectAddress? {
            val host = json.str("host") ?: return null
            if (host.isEmpty() || host.length > 253) return null
            val port = json.int("port") ?: return null
            if (port !in 1..65535) return null
            return DirectAddress(host = host, port = port)
        }
    }
}

/** 校验主机名称是否合法（UTF-16 码元长度 1..256，与主机端 JS 规则一致）。 */
fun isHostName(name: String): Boolean = name.length in 1..256

/** Validates a host-accepted Kettu account ID (1..64 printable ASCII characters without spaces). */
fun isAccountId(id: String): Boolean =
    id.length in 1..64 && id.all { ch -> ch.code in 0x21..0x7e }

/** Client identity declared in `hello` (`android`, `ios`, `web`, `desktop`). */
data class ClientInfo(
    val kind: String = "android",
    val version: String,
    val platform: String = "android",
    val account: String? = null,
)

/** Host-provided termination reason sent in a `closing` control message before closing. */
enum class ClosingReason(val rawValue: String) {
    /** 本端协议版本低于主机最低要求：需要升级客户端 App。 */
    UPDATE_CLIENT("update_client"),

    /** 本端协议版本高于主机最新支持：需要升级主机端 Kettu。 */
    UPDATE_HOST("update_host"),

    /** 客户端违反协议规范（如畸形 hello）。 */
    INVALID("invalid"),

    /** 本设备已被主机端移除。 */
    REMOVED("removed"),

    /** 主机所有者拒绝了本次配对请求。 */
    REJECTED("rejected"),

    /** 主机所有者关闭了远程访问。 */
    REMOTE_OFF("remote_off"),

    /** 主机端 Kettu 正在退出或重启。 */
    STOPPING("stopping"),

    /** 主机暂时无法服务（如 Agent Host 重启中）。 */
    UNAVAILABLE("unavailable"),

    /** The host is signed in to a different Kettu account than the one declared in hello. */
    OTHER_ACCOUNT("other_account");

    /** 无需用户干预、自动重连后是否可能恢复。 */
    val reconnects: Boolean
        get() = when (this) {
            REMOTE_OFF, STOPPING, UNAVAILABLE -> true
            UPDATE_CLIENT, UPDATE_HOST, INVALID, REMOVED, REJECTED, OTHER_ACCOUNT -> false
        }

    /** 主机已永久拒绝或移除本设备，客户端应停止自动重连。 */
    val forgetsDevice: Boolean
        get() = this == REMOVED || this == REJECTED

    companion object {
        fun fromRawValue(value: String?): ClosingReason? =
            if (value == null) null else entries.firstOrNull { it.rawValue == value }
    }
}

/** 主机对合法 hello 的欢迎响应（`welcome`）。 */
data class Welcome(
    val version: Int,
    val name: String,
    val platform: String,
    val hostVersion: String,
    val features: Set<String>,
    val terminal: Boolean,
    val addresses: List<DirectAddress>,
    val relay: HostRelay?,
    val deviceId: String? = null,
    val deviceName: String?,
    val resume: String?,
    val resumed: Int?,
    val account: String? = null,
    val daemon: WelcomeDaemon? = null,
) {
    companion object {
        /** 解析主机发来的 `welcome` JSON，不符合协议规范返回 null。 */
        fun fromJson(json: JsonElement?): Welcome? {
            if (json.str("type") != "welcome") return null
            val version = json.int("protocol") ?: return null
            if (version !in MIN_PROTOCOL_VERSION..PROTOCOL_VERSION) return null
            val host = json.obj("host") ?: return null
            val name = host.str("name") ?: return null
            val platform = host.str("platform") ?: return null
            val hostVersion = host.str("version") ?: return null

            val features = json.arr("features")
                ?.mapNotNull { it.strVal() }
                ?.toSet()
                ?: emptySet()
            val terminal = json.bool("terminal") ?: false
            val addresses = parseAddresses(json.obj("addresses") ?: (json as? JsonObject)?.get("addresses"))
            val relay = HostRelay.fromJson((json as? JsonObject)?.get("relay"))
            val deviceObj = json.obj("device")
            val deviceId = deviceObj?.str("id")?.takeIf { it.isNotEmpty() }
            val deviceName = deviceObj?.str("name")
            val account = json.str("account")?.takeIf { isAccountId(it) }
            val daemon = WelcomeDaemon.fromJson((json as? JsonObject)?.get("daemon"))

            val resumeToken: String?
            val resumedRequest: Int?
            if (version >= RESUME_VERSION) {
                resumeToken = json.str("resume")?.takeIf { isToken(it) }
                resumedRequest = json.obj("resumed")?.int("request")?.takeIf { it >= 0 }
            } else {
                resumeToken = null
                resumedRequest = null
            }

            return Welcome(
                version = version,
                name = name,
                platform = platform,
                hostVersion = hostVersion,
                features = features,
                terminal = terminal,
                addresses = addresses,
                relay = relay,
                deviceId = deviceId,
                deviceName = deviceName,
                resume = resumeToken,
                resumed = resumedRequest,
                account = account,
                daemon = daemon,
            )
        }

        /** 校验恢复令牌格式：1~64 字符的 base64url 字符集。 */
        fun isToken(text: String): Boolean =
            text.length in 1..64 && Base64Url.isValidChars(text)

        /** 解析并按规范化键去重直连地址列表，忽略非法项。 */
        fun parseAddresses(json: JsonElement?): List<DirectAddress> {
            val array = json as? JsonArray ?: return emptyList()
            val seen = HashSet<String>()
            val out = ArrayList<DirectAddress>(array.size)
            for (item in array) {
                val addr = DirectAddress.fromJson(item) ?: continue
                if (seen.add(addr.key)) {
                    out.add(addr)
                }
            }
            return out
        }
    }
}

/** 配对阶段客户端向主机展示的自身设备信息。 */
data class PairingDevice(
    val name: String,
    val model: String,
)

/** 断线重连或换路时 hello 携带的会话恢复请求。 */
data class ResumeRequest(
    val token: String,
    val received: Int,
)

/** 恢复会话的 hello 中携带的备用通道模式。 */
enum class StandbyRequest(val rawValue: String) {
    /** 将会话迁至本连接，并把原连接保留为 standby 备用通道。 */
    KEEP("keep"),

    /** 将本连接注册为现有会话的 standby 备用通道，会话仍留在原连接上。 */
    JOIN("join"),
}

/**
 * 构造客户端 `hello` 控制消息。
 * - [pairing] 仅在配对阶段携带设备名称与型号
 * - [resume] 仅在恢复已有会话或无缝换路时携带
 * - [regions] 为 true 时声明支持 `relay-regions` 特性
 * - [standby] 仅与 [resume] 配合发给支持 standby 的主机
 * - [toolOutputAppend] 为 true 时声明支持 `tool-output-append` 增量工具输出补丁协议
 * - [responseStream] 为 true 时声明支持 `response-stream` 超过 64 KiB 的流式分块 JSON 响应协议
 * - [deviceListWatch] when true, declares `device-list-watch` so the host polls devices only while watched
 */
fun helloMessage(
    client: ClientInfo,
    pairing: PairingDevice? = null,
    resume: ResumeRequest? = null,
    regions: Boolean = false,
    standby: StandbyRequest? = null,
    toolOutputAppend: Boolean = false,
    responseStream: Boolean = false,
    deviceListWatch: Boolean = false,
    role: HelloRole = HelloRole.CONTROL,
    p2p: Boolean = false,
): JsonObject {
    val features = mutableListOf<String>(IMAGE_REFS_FEATURE, TOOL_DIGESTS_FEATURE)
    if (toolOutputAppend) features.add(TOOL_OUTPUT_APPEND_FEATURE)
    if (responseStream) features.add(RESPONSE_STREAM_FEATURE)
    if (deviceListWatch) features.add(DEVICE_LIST_WATCH_FEATURE)
    if (regions) features.add(RelayRegions.CHANNEL_FEATURE)
    if (p2p) {
        features.add(P2PConstants.FEATURE)
        features.add(P2PConstants.DATA_FEATURE)
    }

    val map = LinkedHashMap<String, JsonElement>()
    map["type"] = JsonPrimitive("hello")
    map["protocol"] = jsonObj("min" to MIN_PROTOCOL_VERSION, "max" to PROTOCOL_VERSION)
    map["client"] = jsonObj("kind" to client.kind, "version" to client.version, "platform" to client.platform)
    map["features"] = JsonArray(features.map { JsonPrimitive(it) })
    if (role != HelloRole.CONTROL) {
        map["role"] = JsonPrimitive(role.rawValue)
    }
    val account = client.account?.takeIf { isAccountId(it) }
    if (account != null) {
        map["account"] = JsonPrimitive(account)
    }
    if (pairing != null) {
        map["device"] = jsonObj("name" to pairing.name, "model" to pairing.model)
    }
    if (resume != null) {
        map["resume"] = jsonObj("token" to resume.token, "received" to resume.received)
        if (standby != null) {
            map["standby"] = JsonPrimitive(standby.rawValue)
        }
    }
    return JsonObject(map)
}

/** 构造 `ping` 心跳消息。 */
fun pingMessage(): JsonObject = jsonObj("type" to "ping")

/** 构造 `pong` 心跳响应消息。 */
fun pongMessage(): JsonObject = jsonObj("type" to "pong")

/** 构造 `ack` 接收确认消息。 */
fun ackMessage(received: Int): JsonObject = jsonObj("type" to "ack", "received" to received)

/** 构造 `pace` 补丁合并节流消息。 */
fun paceMessage(ms: Int): JsonObject = jsonObj("type" to "pace", "ms" to ms)

/** 构造 `standby.promote` 备用通道提权接管消息。 */
fun standbyPromoteMessage(received: Int): JsonObject = jsonObj("type" to "standby.promote", "received" to received)

/** 构造 `rename` 设备改名消息。 */
fun renameMessage(name: String): JsonObject = jsonObj("type" to "rename", "name" to name)

/** 构造 `stream.open` 上传流打开消息。 */
fun streamOpenMessage(stream: UInt, size: Int): JsonObject =
    jsonObj("type" to "stream.open", "stream" to stream.toLong(), "size" to size)

/** 构造 `stream.end` 流结束消息。 */
fun streamEndMessage(stream: UInt): JsonObject =
    jsonObj("type" to "stream.end", "stream" to stream.toLong())

/** 构造 `stream.cancel` 流取消消息。 */
fun streamCancelMessage(stream: UInt): JsonObject =
    jsonObj("type" to "stream.cancel", "stream" to stream.toLong())

/**
 * 规范化用户输入的设备名（完全对齐主机端 JS 与 iOS 校验规则）：
 * 1. 输入 UTF-16 长度超过 1024 直接拒绝返回 null；
 * 2. 按 Unicode 标量过滤控制字符（`< 0x20` 或 `== 0x7f`）；
 * 3. 按 JavaScript `String.prototype.trim()` 空白集合裁剪首尾；
 * 4. 截断前 64 个 Unicode 标量后再裁剪一次首尾；
 * 5. 结果为空返回 null。
 */
fun normalizedDeviceName(text: String): String? {
    if (text.length > 1024) return null
    val kept = ArrayList<Int>(text.length)
    var i = 0
    while (i < text.length) {
        val cp = text.codePointAt(i)
        i += Character.charCount(cp)
        if (cp >= 0x20 && cp != 0x7f) {
            kept.add(cp)
        }
    }
    val trimmed = trimJsSpace(kept)
    val prefix = if (trimmed.size > MAX_DEVICE_NAME) trimmed.subList(0, MAX_DEVICE_NAME) else trimmed
    val cut = trimJsSpace(prefix)
    if (cut.isEmpty()) return null
    val sb = StringBuilder(cut.size)
    for (cp in cut) {
        sb.appendCodePoint(cp)
    }
    return sb.toString()
}

/**
 * 校验并规整智能体名称（与宿主 `agentName` 规则 1:1 对齐）：
 * 剔除控制字符并去除首尾 JS 空白；为空或超过最大码点数时返回 null（不静默截断）。
 */
fun normalizedAgentName(text: String, maxLength: Int = MAX_AGENT_NAME): String? {
    val trimmed = trimmedNonControlCodePoints(text)
    if (trimmed.isEmpty() || trimmed.size > maxLength) return null
    val sb = StringBuilder(trimmed.size)
    for (cp in trimmed) {
        sb.appendCodePoint(cp)
    }
    return sb.toString()
}

/** 判断智能体名称去除控制字符和首尾空白后是否超出最大字符数上限。 */
fun isAgentNameTooLong(text: String, maxLength: Int = MAX_AGENT_NAME): Boolean =
    trimmedNonControlCodePoints(text).size > maxLength

private fun trimmedNonControlCodePoints(text: String): List<Int> {
    val kept = ArrayList<Int>(text.length)
    var i = 0
    while (i < text.length) {
        val cp = text.codePointAt(i)
        i += Character.charCount(cp)
        if (cp >= 0x20 && cp != 0x7f) {
            kept.add(cp)
        }
    }
    return trimJsSpace(kept)
}

private fun trimJsSpace(codePoints: List<Int>): List<Int> {
    var start = 0
    var end = codePoints.size - 1
    while (start <= end && isJsSpace(codePoints[start])) start++
    while (end >= start && isJsSpace(codePoints[end])) end--
    return if (start > end) emptyList() else codePoints.subList(start, end + 1)
}

private fun isJsSpace(cp: Int): Boolean = when (cp) {
    in 0x09..0x0d,
    0x20,
    0xa0,
    0x1680,
    in 0x2000..0x200a,
    0x2028,
    0x2029,
    0x202f,
    0x205f,
    0x3000,
    0xfeff,
    -> true
    else -> false
}

private val IPV4_HOST_REGEX = Regex("""^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$""")

/**
 * 判断直连主机地址是否属于私网或局域网地址（不触发任何 DNS 解析）：
 * - RFC1918 私有 IPv4（`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16`）
 * - CGNAT / Tailscale 网段（`100.64.0.0/10`）
 * - 链路本地 IPv4（`169.254.0.0/16`）与回环地址（`127.0.0.0/8`）
 * - IPv6 唯一本地地址（`fc00::/7`）、链路本地（`fe80::/10`）、回环（`::1`）及 IPv4 映射地址
 * - `localhost` 与 `.local` 局域网域名
 */
fun isPrivateDirectHost(host: String): Boolean {
    val cleaned = host.trim()
        .removePrefix("[")
        .removeSuffix("]")
        .substringBefore('%')
        .lowercase()
    if (cleaned.isEmpty()) return false
    if (cleaned == "localhost" || cleaned.endsWith(".local")) return true

    val v4 = IPV4_HOST_REGEX.matchEntire(cleaned)
    if (v4 != null) {
        val a = v4.groupValues[1].toIntOrNull() ?: return false
        val b = v4.groupValues[2].toIntOrNull() ?: return false
        val c = v4.groupValues[3].toIntOrNull() ?: return false
        val d = v4.groupValues[4].toIntOrNull() ?: return false
        if (a !in 0..255 || b !in 0..255 || c !in 0..255 || d !in 0..255) return false
        return a == 10 ||
            (a == 172 && b in 16..31) ||
            (a == 192 && b == 168) ||
            (a == 100 && b in 64..127) ||
            a == 127 ||
            (a == 169 && b == 254)
    }

    if (':' in cleaned) {
        if (cleaned == "::1" || cleaned == "0:0:0:0:0:0:0:1") return true
        // IPv4 映射的 IPv6 地址（如 ::ffff:192.168.1.10）递归按 IPv4 判定
        if (cleaned.startsWith("::ffff:")) {
            val mapped = cleaned.removePrefix("::ffff:")
            if ('.' in mapped) return isPrivateDirectHost(mapped)
        }
        val firstGroup = cleaned.substringBefore(':')
        val firstWord = firstGroup.toIntOrNull(16) ?: return false
        // fc00::/7 (0xFC00..0xFDFF) 或 fe80::/10 (0xFE80..0xFEBF)
        return firstWord in 0xFC00..0xFDFF || firstWord in 0xFE80..0xFEBF
    }

    return false
}

/**
 * 按网络环境过滤候选直连地址：
 * 在仅蜂窝移动网络（无 Wi-Fi / 以太网 / VPN）下跳过私网与局域网直连地址，
 * 保留用户主动配置的公网转发地址（如 frp 公网 IP 或公网域名）。
 */
fun filterDirectAddresses(addresses: List<DirectAddress>, cellularOnly: Boolean): List<DirectAddress> {
    if (!cellularOnly || addresses.isEmpty()) return addresses
    return addresses.filterNot { isPrivateDirectHost(it.host) }
}
