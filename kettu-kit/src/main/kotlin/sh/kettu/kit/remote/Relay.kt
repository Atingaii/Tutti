// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import java.net.URI
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/**
 * Kettu 中继协议工具集（对照 iOS `Remote/Relay.swift` 与主机端 `relay.ts`）。
 * 设备通过 WebSocket 连接 `/v1/hosts/<id>/connect` 并发送 `connect` 消息，
 * 中继返回 `joined` 后双方直接透传二进制 Noise 加密帧。
 */
object Relay {
    /** 官方主中继地址（负责提供签名区域列表）。 */
    const val MAIN: String = "https://relay.kettu.sh"

    /** 多中继错峰拨号间隔（2 秒）。 */
    const val STAGGER_MS: Long = 2_000L

    /** 中继允许透传的单条最大消息字节数（64 KiB）。 */
    const val MAX_MESSAGE: Int = 64 * 1024

    /** 单次列表最多保留的中继数。 */
    const val MAX_REGIONS: Int = 8

    /** Maximum saved self-hosted relays on a host (at most [MAX_ENABLED_OWN_RELAYS] enabled simultaneously). */
    const val MAX_SAVED_OWN_RELAYS: Int = 8

    /** Maximum simultaneously enabled self-hosted relays per host. */
    const val MAX_ENABLED_OWN_RELAYS: Int = 5

    /** Maximum routing order slots carried in a [RelayPolicy]. */
    const val MAX_POLICY_ORDER: Int = 16

    /** Stagger delay before spilling into the next priority tier on silent/blackholed endpoints (1.8 s). */
    const val PRIORITY_TIER_STAGGER_MS: Long = 1_800L

    /** Minimum dwell time before priority-mode auto-failback promotes to a higher-priority tier (60 s). */
    const val FAILBACK_COOLDOWN_MS: Long = 60_000L

    private const val RELAY_TOKEN_PREFIX: String = "kr1."
    private const val MAX_RELAY_TOKEN_PAYLOAD: Int = 1024
    private val ownRelayIdRegex = Regex("^[a-z0-9][a-z0-9_-]{0,31}$")

    /** 扩展特性：主中继提供 `GET /v1/regions` 签名区域列表。 */
    const val REGIONS_FEATURE: String = "regions"

    /** 扩展特性：中继接受账号服务签发的专用 relay token。 */
    const val RELAY_TOKENS_FEATURE: String = "relay-tokens"

    /** 扩展特性：节点排空（drain）时向已连接设备发送文本通知。 */
    const val DRAIN_FEATURE: String = "drain"

    /** 扩展特性：主中继接收 `POST /v1/reports` 每日测速统计上报。 */
    const val REPORTS_FEATURE: String = "reports"

    /** 扩展特性：自建中继（主机凭 access-key 登录，设备无需令牌连接）。 */
    const val ACCESS_KEY_FEATURE: String = "access-key"

    /** 扩展特性：中继同时托管 Web 客户端。 */
    const val WEB_FEATURE: String = "web"

    const val INFO_PATH: String = "/v1"
    const val REGIONS_PATH: String = "/v1/regions"
    const val PING_PATH: String = "/v1/ping"
    const val REPORTS_PATH: String = "/v1/reports"

    /** 协议允许的最大令牌字节长度。 */
    const val MAX_ACCESS_TOKEN: Int = 4096

    private const val BASE32_ALPHABET = "abcdefghijklmnopqrstuvwxyz234567"
    private val jsonParser = Json { ignoreUnknownKeys = true; isLenient = false }

    /** 校验字符串是否为合法中继主机 ID（26 字符小写 base32）。 */
    fun isHostId(text: String): Boolean {
        if (text.length != 26) return false
        for (ch in text) {
            if (base32Index(ch) < 0) return false
        }
        return true
    }

    /** 从主机 Ed25519 公钥推导中继主机 ID（SHA-256 前 16 字节的小写无填充 base32）。 */
    fun hostId(publicKey: ByteArray): String =
        base32(CryptoPrimitives.sha256(publicKey).copyOfRange(0, 16))

    /** RFC 4648 小写无填充 Base32 编码。 */
    fun base32(bytes: ByteArray): String {
        val sb = StringBuilder((bytes.size * 8 + 4) / 5)
        var bits = 0
        var value = 0
        for (b in bytes) {
            value = ((value shl 8) or (b.toInt() and 0xff)) and 0xffff
            bits += 8
            while (bits >= 5) {
                sb.append(BASE32_ALPHABET[(value ushr (bits - 5)) and 31])
                bits -= 5
            }
        }
        if (bits > 0) {
            sb.append(BASE32_ALPHABET[(value shl (5 - bits)) and 31])
        }
        return sb.toString()
    }

    /** 将 26 字符中继主机 ID 解码为原始 16 字节；若包含非零余位或格式非法返回 null。 */
    fun idBytes(id: String): ByteArray? {
        if (!isHostId(id)) return null
        val out = ByteArray(16)
        var outIndex = 0
        var bits = 0
        var value = 0
        for (ch in id) {
            val idx = base32Index(ch)
            if (idx < 0) return null
            value = ((value shl 5) or idx) and 0xffff
            bits += 5
            if (bits >= 8) {
                out[outIndex++] = ((value ushr (bits - 8)) and 0xff).toByte()
                bits -= 8
            }
        }
        // 合法主机 ID 最后一个字符多余的低位必须为 0。
        if ((value and ((1 shl bits) - 1)) != 0) return null
        return if (outIndex == 16) out else null
    }

    private fun base32Index(ch: Char): Int = when (ch) {
        in 'a'..'z' -> ch - 'a'
        in '2'..'7' -> ch - '2' + 26
        else -> -1
    }

    /**
     * 提取 URL 的规范化源地址（`http://` 或 `https://`，主机名小写，省略默认端口 80/443，拒绝含凭据）。
     * 与主机端 `relayOrigin` 及 iOS `Relay.origin(of:)` 保持一致。
     */
    fun origin(url: String): String? {
        val parsed = parseHttpOrigin(url) ?: return null
        val named = if (parsed.host.contains(':') && !parsed.host.startsWith('[')) "[${parsed.host}]" else parsed.host
        val portSuffix = parsed.nonDefaultPort?.let { ":$it" } ?: ""
        return "${parsed.scheme}://$named$portSuffix"
    }

    /**
     * 判断 [origin] 是否可信任接收当前账号的令牌（在 [main] 主中继体系下）：
     * 允许主中继自身（同 scheme、同 host、同端口），或同 scheme 下同父域名的子域名；
     * 主中继为 localhost 或 IP 地址时仅信任自身，不信任其他主机。
     */
    fun isTrusted(origin: String, main: String): Boolean {
        val relay = parseHttpOrigin(origin) ?: return false
        val ours = parseHttpOrigin(main) ?: return false
        if (relay.scheme != ours.scheme) return false
        if (relay.host == ours.host && relay.nonDefaultPort == ours.nonDefaultPort) return true
        val ourHost = ours.host
        if (ourHost.startsWith('[')) return false
        val labels = ourHost.split('.')
        if (labels.size < 3 || ourHost.all { it.isDigit() || it == '.' }) return false
        val parentDomain = "." + labels.drop(1).joinToString(".")
        return relay.host.endsWith(parentDomain)
    }

    /**
     * Extracts the region subdomain prefix from a trusted regional relay origin
     * (for example `https://hk.relay.kettu.sh` -> `"hk"`). Returns null for the main relay,
     * bare IP origins, or untrusted/self-hosted origins.
     */
    fun region(origin: String, main: String): String? {
        if (!isTrusted(origin, main)) return null
        val relayHost = parseHttpOrigin(origin)?.host ?: return null
        val mainHost = parseHttpOrigin(main)?.host ?: return null
        if (relayHost == mainHost || RelayRegions.isIpHost(relayHost)) return null
        return relayHost.split('.').firstOrNull()?.takeIf { it.isNotEmpty() }
    }

    /**
     * 按拨号优先级整理某主机可尝试的官方中继列表：
     * 上次成功连通的中继优先，其次主机宣告列表，最后兜底主中继；去重且只保留受 [isTrusted] 信任的地址。
     */
    fun relays(host: HostRelay, main: String, last: String?): List<String> {
        val list = ArrayList<String>()
        for (url in host.urls + main) {
            if (url !in list && isTrusted(url, main)) {
                list.add(url)
            }
        }
        if (last != null) {
            val idx = list.indexOf(last)
            if (idx > 0) {
                list.removeAt(idx)
                list.add(0, last)
            }
        }
        return list
    }

    /** 设备连接指定主机 ID 的中继路径。 */
    fun route(origin: String, path: String): String =
        if (origin == sh.kettu.kit.account.TuttiWorkspace.ORIGIN) "/workspace/relay$path" else path

    fun connectPath(id: String): String = "/v1/hosts/$id/connect"

    /** 将中继 http(s) 源地址与路径拼接为 ws(s) URL。 */
    fun socketUrl(origin: String, path: String): String? {
        if (!origin.startsWith("http://") && !origin.startsWith("https://")) return null
        return "ws" + origin.drop(4) + route(origin, path)
    }

    /** Whether a host relay address is run by the owner rather than trusted under `main`. */
    fun isOwn(origin: String, main: String = MAIN): Boolean = !isTrusted(origin, main)

    /** Whether a connected `HostReach.Relay` goes through an owner-run relay rather than Kettu's. */
    fun isOwnReach(origin: String, region: String?, main: String = MAIN): Boolean {
        if (!region.isNullOrEmpty()) return false
        return isOwn(origin, main)
    }

    /** Validates a host-assigned self-hosted relay identifier (`^[a-z0-9][a-z0-9_-]{0,31}$`). */
    fun isOwnRelayId(text: String): Boolean = ownRelayIdRegex.matches(text)

    /** Validates a human-readable self-hosted relay display name (1..64 non-control chars). */
    fun isOwnRelayName(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.isEmpty() || trimmed.length > 64) return false
        var i = 0
        while (i < trimmed.length) {
            val cp = trimmed.codePointAt(i)
            i += Character.charCount(cp)
            if (cp < 0x20 || cp in 0x7f..0x9f) return false
        }
        return true
    }

    /** Validates a [RelayPolicy] slot token (`"official"`, `"community"`, or `"own:<canonicalOrigin>"`). */
    fun isPolicySlot(slot: String): Boolean {
        if (slot == "official" || slot == "community") return true
        if (!slot.startsWith("own:")) return false
        val raw = slot.removePrefix("own:")
        return raw.isNotEmpty() && origin(raw) == raw
    }

    /** Parses a JSON array of [RelayGroup] tokens, deduplicating while preserving order. */
    fun parseRelayGroups(json: JsonElement?): List<RelayGroup>? {
        val arr = json as? JsonArray ?: return null
        val out = ArrayList<RelayGroup>(arr.size)
        for (item in arr) {
            val group = RelayGroup.fromRawValue(item.strVal()) ?: continue
            if (group !in out) out.add(group)
        }
        return out
    }

    /**
     * Extracts the optional `g` relay-group scope list from a `kr1.<payload>.<sig>` relay token.
     * Returns null when the token is not a valid `kr1.` token or omits `g` (in which case callers
     * treat the token as entitled to `[RelayGroup.COMMUNITY]` only).
     */
    fun relayTokenGroups(token: String?): List<RelayGroup>? {
        if (token.isNullOrEmpty() || !token.startsWith(RELAY_TOKEN_PREFIX)) return null
        val rest = token.removePrefix(RELAY_TOKEN_PREFIX)
        val dot = rest.indexOf('.')
        if (dot <= 0 || dot >= rest.length - 1 || rest.indexOf('.', dot + 1) >= 0) return null
        val payload = rest.substring(0, dot)
        if (payload.length > MAX_RELAY_TOKEN_PAYLOAD) return null
        val decoded = Base64Url.decode(payload) ?: return null
        val text = try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(decoded))
                .toString()
        } catch (_: CharacterCodingException) {
            return null
        }
        val obj = try {
            jsonParser.parseToJsonElement(text) as? JsonObject
        } catch (_: Exception) {
            null
        } ?: return null
        val gField = obj["g"]
        if (gField == null) return listOf(RelayGroup.COMMUNITY)
        val groups = parseRelayGroups(gField)
        return groups?.takeIf { it.isNotEmpty() } ?: listOf(RelayGroup.COMMUNITY)
    }

    /**
     * 构造设备在中继 WebSocket 上发送的首条 `connect` 控制消息。
     * 自建中继传 `token = null`，绝不发送账号令牌。
     */
    fun connectMessage(token: String?): String {
        if (token == null) {
            return """{"type":"connect","features":["$DRAIN_FEATURE"]}"""
        }
        val quoted = Json.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(token))
        return """{"type":"connect","token":$quoted,"features":["$DRAIN_FEATURE"]}"""
    }

    /** 判断中继文本消息是否为 `joined`。 */
    fun isJoined(text: String): Boolean = messageType(text) == "joined"

    /** 判断中继文本消息是否为节点排空通知 `drain`。 */
    fun isDrain(text: String): Boolean = messageType(text) == "drain"

    private fun messageType(text: String): String? {
        if (text.toByteArray(Charsets.UTF_8).size > MAX_MESSAGE) return null
        val element = try {
            jsonParser.parseToJsonElement(text)
        } catch (_: Exception) {
            return null
        }
        return (element as? JsonObject)?.str("type")
    }

    internal data class ParsedOrigin(
        val scheme: String,
        val host: String,
        val explicitPort: Int?,
        val nonDefaultPort: Int?,
        val path: String,
        val query: String?,
        val fragment: String?,
    )

    internal fun parseHttpOrigin(url: String): ParsedOrigin? {
        val uri = try {
            URI(url)
        } catch (_: Exception) {
            return null
        }
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        if (uri.rawUserInfo != null) return null
        val rawHost = uri.host?.lowercase() ?: return null
        if (rawHost.isEmpty()) return null
        val port = uri.port
        if (port != -1 && port !in 1..65535) return null
        val defaultPort = if (scheme == "https") 443 else 80
        val explicitPort = if (port == -1) null else port
        val nonDefaultPort = explicitPort?.takeIf { it != defaultPort }
        return ParsedOrigin(
            scheme = scheme,
            host = rawHost,
            explicitPort = explicitPort,
            nonDefaultPort = nonDefaultPort,
            path = uri.rawPath ?: "",
            query = uri.rawQuery,
            fragment = uri.rawFragment,
        )
    }
}

/** 中继关闭 WebSocket 时使用的协议拒绝码枚举。 */
enum class RelayRefusal(val rawValue: String, val closeCode: Int) {
    MALFORMED("malformed", 4400),
    UNAUTHORIZED("unauthorized", 4401),
    FORBIDDEN("forbidden", 4403),
    OFFLINE("offline", 4404),
    TIMEOUT("timeout", 4408),
    REPLACED("replaced", 4409),
    TOO_BIG("too_big", 1009),
    TOO_MANY("too_many", 4429);

    companion object {
        fun fromCloseCode(code: Int?): RelayRefusal? =
            if (code == null) null else entries.firstOrNull { it.closeCode == code }
    }
}

/** 中继在 `GET /v1` 返回的服务端能力与版本信息。 */
data class RelayInfo(
    val features: Set<String>,
    val version: String? = null,
) {
    companion object {
        private val jsonParser = Json { ignoreUnknownKeys = true; isLenient = false }

        /** 解析 `GET /v1` JSON 字节，非 Kettu 中继返回 null。 */
        fun fromJsonBytes(data: ByteArray): RelayInfo? {
            val element = try {
                jsonParser.parseToJsonElement(data.toString(Charsets.UTF_8))
            } catch (_: Exception) {
                return null
            }
            return fromJson(element)
        }

        fun fromJson(element: JsonElement?): RelayInfo? {
            if (element.str("relay") != "kettu") return null
            val features = element.arr("features")
                ?.mapNotNull { it.strVal() }
                ?.toSet()
                ?: emptySet()
            val version = element.str("version")?.takeIf { text ->
                text.isNotEmpty() &&
                    text.toByteArray(Charsets.UTF_8).size <= 32 &&
                    text.all { ch ->
                        (ch in 'a'..'z') || (ch in 'A'..'Z') || (ch in '0'..'9') || ch == '.' || ch == '+' || ch == '-'
                    }
            }
            return RelayInfo(features = features, version = version)
        }
    }
}

/** Cloud relay node group classifying paid Official relays vs free Community Sponsored Pool nodes. */
@Serializable
enum class RelayGroup(val rawValue: String) {
    @SerialName("official")
    OFFICIAL("official"),

    @SerialName("community")
    COMMUNITY("community");

    companion object {
        fun fromRawValue(value: String?): RelayGroup? =
            entries.firstOrNull { it.rawValue == value }
    }
}

/** Host relay routing policy mode: ordered priority failover or automatic RTT/stability selection. */
@Serializable
enum class RelayRoutingMode(val rawValue: String) {
    @SerialName("priority")
    PRIORITY("priority"),

    @SerialName("auto")
    AUTO("auto");

    companion object {
        fun fromRawValue(value: String?): RelayRoutingMode? =
            entries.firstOrNull { it.rawValue == value }
    }
}

/** Host-advertised relay routing policy combining mode and ordered slot tokens. */
@Serializable
data class RelayPolicy(
    val mode: RelayRoutingMode,
    val order: List<String> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonElement?): RelayPolicy? {
            val obj = json as? JsonObject ?: return null
            val mode = RelayRoutingMode.fromRawValue(obj.str("mode")) ?: return null
            val rawOrder = obj["order"] as? JsonArray ?: return null
            val normalized = ArrayList<String>(minOf(rawOrder.size, Relay.MAX_POLICY_ORDER))
            for (slotElem in rawOrder.take(Relay.MAX_POLICY_ORDER)) {
                val slot = slotElem.strVal() ?: continue
                if (Relay.isPolicySlot(slot) && slot !in normalized) {
                    normalized.add(slot)
                }
            }
            return RelayPolicy(mode = mode, order = normalized)
        }
    }
}

/** Owner-hosted relay endpoint advertised alongside or instead of cloud Kettu relays. */
@Serializable
data class OwnRelayEndpoint(
    val url: String,
    val pin: String? = null,
    val id: String? = null,
    val name: String? = null,
) {
    companion object {
        fun fromJson(json: JsonElement?): OwnRelayEndpoint? {
            val obj = json as? JsonObject ?: return null
            val rawUrl = obj.str("url") ?: return null
            val origin = Relay.origin(rawUrl)?.takeIf { it == rawUrl } ?: return null
            val pin = obj.str("pin")?.takeIf { origin.startsWith("https:") && HostRelay.isPin(it) }
            val id = obj.str("id")?.takeIf { Relay.isOwnRelayId(it) }
            val name = obj.str("name")?.trim()?.takeIf { Relay.isOwnRelayName(it) }
            return OwnRelayEndpoint(url = origin, pin = pin, id = id, name = name)
        }
    }
}

/** Relay routing information advertised by a host in pairing codes or welcomes. */
@Serializable
data class HostRelay(
    val id: String,
    val urls: List<String>,
    val pin: String? = null,
    val own: OwnRelayEndpoint? = null,
    val owns: List<OwnRelayEndpoint>? = null,
    val groups: List<RelayGroup>? = null,
    val policy: RelayPolicy? = null,
) {
    /** Whether this host exclusively uses self-hosted relays (no cloud Kettu relay URLs or groups). */
    fun isOwn(
        main: String,
        isOfficial: (String) -> Boolean = { Relay.isTrusted(it, main) },
    ): Boolean {
        val g = groups
        if (g != null && g.isNotEmpty()) return false
        if (urls.isEmpty()) return own != null || !owns.isNullOrEmpty()
        return urls.none { isOfficial(it) }
    }

    /** Whether this host has any cloud relay tier enabled (official or community). */
    fun hasCloudRelays(
        main: String,
        isOfficial: (String) -> Boolean = { Relay.isTrusted(it, main) },
    ): Boolean {
        val g = groups
        if (g != null) return g.isNotEmpty()
        return urls.any { isOfficial(it) }
    }

    /**
     * Returns all distinct owner-hosted relay endpoints declared by this host (up to
     * [Relay.MAX_ENABLED_OWN_RELAYS]), preserving host order and excluding official origins.
     */
    fun ownEndpoints(
        main: String,
        isOfficial: (String) -> Boolean = { Relay.isTrusted(it, main) },
    ): List<OwnRelayEndpoint> {
        val out = ArrayList<OwnRelayEndpoint>()
        fun add(ep: OwnRelayEndpoint?) {
            if (ep == null || out.size >= Relay.MAX_ENABLED_OWN_RELAYS) return
            val origin = Relay.origin(ep.url) ?: return
            if (isOfficial(origin)) return
            if (out.any { (Relay.origin(it.url) ?: it.url) == origin }) return
            val validPin = ep.pin?.takeIf { origin.startsWith("https:") && isPin(it) }
            out.add(ep.copy(url = origin, pin = validPin))
        }
        owns?.forEach(::add)
        add(own)
        if (out.isEmpty() && isOwn(main, isOfficial)) {
            val first = urls.firstOrNull()
            if (first != null) {
                add(OwnRelayEndpoint(url = first, pin = pin))
            }
        }
        return out
    }

    /** Returns the primary owner-hosted relay endpoint from `owns`, `own`, or legacy own-only `urls`. */
    fun ownEndpoint(
        main: String,
        isOfficial: (String) -> Boolean = { Relay.isTrusted(it, main) },
    ): OwnRelayEndpoint? = ownEndpoints(main, isOfficial).firstOrNull()

    /** Official/cloud Kettu relay origins advertised by this host. */
    fun officialUrls(
        main: String,
        isOfficial: (String) -> Boolean = { Relay.isTrusted(it, main) },
    ): List<String> =
        urls.filter { isOfficial(it) }

    companion object {
        /** Parses a `relay` object from welcome/pairing payloads, including multi-relay fields. */
        fun fromJson(json: JsonElement?): HostRelay? {
            val obj = json as? JsonObject ?: return null
            val id = obj.str("id") ?: return null
            if (!Relay.isHostId(id)) return null
            val rawUrls = obj["urls"] as? JsonArray ?: return null
            val urls = rawUrls.take(Relay.MAX_REGIONS)
                .mapNotNull { it.strVal() }
                .filter { Relay.origin(it) == it }
            val rawPin = obj.str("pin")
            val validPin = if (rawPin != null && isPin(rawPin) && urls.firstOrNull()?.startsWith("https:") == true) {
                rawPin
            } else {
                null
            }
            val parsedOwn = OwnRelayEndpoint.fromJson(obj["own"])
            val parsedOwns = (obj["owns"] as? JsonArray)?.let { arr ->
                val list = ArrayList<OwnRelayEndpoint>(minOf(arr.size, Relay.MAX_ENABLED_OWN_RELAYS))
                for (item in arr) {
                    if (list.size >= Relay.MAX_ENABLED_OWN_RELAYS) break
                    val ep = OwnRelayEndpoint.fromJson(item) ?: continue
                    if (list.none { it.url == ep.url }) list.add(ep)
                }
                list.takeIf { it.isNotEmpty() }
            }
            val effectiveOwn = parsedOwn ?: parsedOwns?.firstOrNull()
            val parsedGroups = Relay.parseRelayGroups(obj["groups"])
            val parsedPolicy = RelayPolicy.fromJson(obj["policy"])
            return HostRelay(
                id = id,
                urls = urls,
                pin = validPin,
                own = effectiveOwn,
                owns = parsedOwns,
                groups = parsedGroups,
                policy = parsedPolicy,
            )
        }

        /** Validates whether `text` is a 32-byte unpadded base64url SPKI fingerprint. */
        fun isPin(text: String): Boolean = Base64Url.decode(text)?.size == 32
    }
}

/** 通过中继未能触达主机的归因分类。 */
enum class RelayProblem(val rawValue: String) {
    /** 所有响应的中继均表明主机当前未登录。 */
    HOST_OFFLINE("host_offline"),

    /** 没有任何中继响应，或被限流等原因拒绝。 */
    UNREACHABLE("unreachable"),

    /** 当前设备登录的账号与主机不同，或登录态失效。 */
    WRONG_ACCOUNT("wrong_account"),

    /** 当前设备未登录 Kettu 账号，无法使用官方中继。 */
    SIGNED_OUT("signed_out"),
}

/** 通道触达主机的实际路径或失败状态。 */
sealed class HostReach {
    /** 通过局域网或 VPN 直连地址连通。 */
    data class Direct(val address: DirectAddress) : HostReach()

    /**
     * Connected through a relay; [region] holds the fallback region label, [regionNames] holds
     * localized labels from the verified region list, and [own] explicitly distinguishes
     * owner-hosted (`true`) from official Kettu (`false`) relays.
     */
    data class Relay(
        val origin: String,
        val region: String?,
        val regionNames: Map<String, String> = emptyMap(),
        val own: Boolean? = null,
    ) : HostReach()

    /** 本轮所有路径均未能触达主机。 */
    data class Missed(val relay: RelayProblem?) : HostReach()

    /** 路径测速排名使用的唯一键。 */
    val pathKey: String
        get() = when (this) {
            is Direct -> "direct ${address.key}"
            is Relay -> "relay $origin"
            is Missed -> "missed"
        }

    /** 当前路径是否经由中继。 */
    val isRelay: Boolean
        get() = this is Relay
}
