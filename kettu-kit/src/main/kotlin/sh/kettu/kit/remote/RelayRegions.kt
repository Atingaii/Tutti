// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.long
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.primOrNull
import sh.kettu.kit.core.str
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor

/** 主中继返回或主机在通道转发的已签名中继区域列表信封。 */
@Serializable
data class SignedRegionList(
    /** 签名所用内置公钥 ID（如 `r1`、`r2`）。 */
    val key: String,
    /** UTF-8 JSON 负载的 base64url 编码文本。 */
    val payload: String,
    /** 对 `RelayRegions.CONTEXT + payload` 的 Ed25519 签名（base64url）。 */
    val signature: String,
) {
    /** 转为协议 JSON 对象。 */
    fun toJson(): JsonObject = jsonObj(
        "key" to key,
        "payload" to payload,
        "signature" to signature,
    )

    companion object {
        /** 仅校验三字段格式，不执行验签。 */
        fun fromJson(json: JsonElement?): SignedRegionList? {
            val key = json.str("key") ?: return null
            if (!RelayRegions.isKeyId(key)) return null
            val payload = json.str("payload") ?: return null
            if (payload.toByteArray(Charsets.UTF_8).size > RelayRegions.MAX_PAYLOAD) return null
            if (!Base64Url.isValidChars(payload)) return null
            val signature = json.str("signature") ?: return null
            if (!Base64Url.isValidChars(signature)) return null
            return SignedRegionList(key = key, payload = payload, signature = signature)
        }
    }
}

/** A verified relay region entry from a signed region list. */
data class ListedRegion(
    val id: String,
    val name: String,
    /** Optional localized display names keyed by BCP 47 tag (e.g. `en`, `zh-CN`). */
    val names: Map<String, String> = emptyMap(),
    val origin: String,
    val pin: String? = null,
    val state: State = State.ACTIVE,
    /** Optional server-reported load penalty in milliseconds (`0..60_000`, default `0`). */
    val penaltyMs: Int = 0,
    /** Optional relay tier group (`official` or `community`); omitted defaults to `community` on non-main regions. */
    val group: RelayGroup? = null,
    /** Optional bulk transfer capability flag for high-throughput Data Lane routing. */
    val bulk: Boolean = false,
) {
    enum class State(val rawValue: String) {
        /** Active and eligible for routing and connections. */
        ACTIVE("active"),

        /** Used for latency probing only, not session connections. */
        PROBE("probe");

        companion object {
            fun fromRawValue(value: String?): State? =
                entries.firstOrNull { it.rawValue == value }
        }
    }

    /**
     * Effective cloud relay tier classification:
     * - `"main"` returns null (primary fallback control relay);
     * - non-main regions default to [RelayGroup.COMMUNITY] when `group` is omitted.
     */
    val effectiveGroup: RelayGroup?
        get() = if (id == "main") null else (group ?: RelayGroup.COMMUNITY)

    /** Resolves the best localized display name for [languageTag], falling back to [name]. */
    fun localizedName(languageTag: String): String =
        RelayRegions.localizedName(fallback = name, names = names, languageTag = languageTag)

    val endpoint: RelayEndpoint
        get() = RelayEndpoint(origin = origin, pin = pin, penaltyMs = penaltyMs, group = effectiveGroup)
}

/** A verified region list (`serial` increases monotonically to prevent replay). */
data class RegionList(
    val serial: Int,
    val regions: List<ListedRegion>,
    /** Optional signed STUN server `host:port` / `[ipv6]:port` endpoints for WebRTC P2P ICE (zero TURN). */
    val stun: List<String> = emptyList(),
) {
    fun regionById(id: String): ListedRegion? = regions.firstOrNull { it.id == id }
    fun regionByOrigin(origin: String): ListedRegion? = regions.firstOrNull { it.origin == origin }
}

/** Relay endpoint to dial or ping, with optional SPKI pin, token policy, load penalty, and priority tier metadata. */
data class RelayEndpoint(
    val origin: String,
    val pin: String? = null,
    val sendsToken: Boolean = true,
    val penaltyMs: Int = 0,
    /** Optional 0-based priority tier index assigned under priority routing mode. */
    val tier: Int? = null,
    /** True when this endpoint is currently in failure cooldown or draining. */
    val coolingDown: Boolean = false,
    /** Optional cloud relay group (`official` or `community`), null for main or self-hosted relays. */
    val group: RelayGroup? = null,
    val workspaceGrant: sh.kettu.kit.account.WorkspaceGrant? = null,
) {
    internal fun credential(primary: String?): String? = when {
        !sendsToken -> null
        workspaceGrant != null -> workspaceGrant.token.takeIf { workspaceGrant.url == origin }
        else -> primary
    }
}

/** Single self-hosted relay entry inside a multi-relay `relay.own` host push. */
data class RelayOwnEntry(
    val url: String,
    val pin: String? = null,
    val rtt: Int? = null,
    val id: String? = null,
    val name: String? = null,
    val connected: Boolean? = null,
) {
    fun toEndpoint(): OwnRelayEndpoint = OwnRelayEndpoint(url = url, pin = pin, id = id, name = name)
}

/** Host push notifying clients of its enabled own relay endpoint(s), cloud groups, and routing policy. */
data class RelayOwnMessage(
    val own: OwnRelayEndpoint?,
    val hostRtt: Int?,
    val owns: List<RelayOwnEntry>? = null,
    val groups: List<RelayGroup>? = null,
    val policy: RelayPolicy? = null,
) {
    /** Normalized ordered list of self-hosted relay entries from [owns] or legacy single [own]. */
    fun resolvedEntries(): List<RelayOwnEntry> {
        if (!owns.isNullOrEmpty()) return owns
        val single = own ?: return emptyList()
        return listOf(
            RelayOwnEntry(
                url = single.url,
                pin = single.pin,
                rtt = hostRtt,
                id = single.id,
                name = single.name,
            ),
        )
    }

    companion object {
        private fun parseEntry(elem: JsonElement?, main: String): RelayOwnEntry? {
            val obj = elem as? JsonObject ?: return null
            val rawUrl = obj.str("url") ?: return null
            val origin = Relay.origin(rawUrl)?.takeIf { it == rawUrl } ?: return null
            if (!Relay.isOwn(origin, main)) return null
            val pin = obj.str("pin")?.takeIf { origin.startsWith("https:") && HostRelay.isPin(it) }
            val legElem = obj["rtt"]
            val leg: Int? = if (legElem == null || legElem is JsonNull) {
                null
            } else {
                val prim = legElem.primOrNull() ?: return null
                if (prim.isString) return null
                val value = prim.intOrNull ?: return null
                if (value !in 0..RelayRegions.MAX_RTT) return null
                value
            }
            val id = obj.str("id")?.takeIf { Relay.isOwnRelayId(it) }
            val name = obj.str("name")?.trim()?.takeIf { Relay.isOwnRelayName(it) }
            val connected = obj.bool("connected")
            return RelayOwnEntry(
                url = origin,
                pin = pin,
                rtt = leg,
                id = id,
                name = name,
                connected = connected,
            )
        }

        fun fromJson(json: JsonElement?, main: String = Relay.MAIN): RelayOwnMessage? {
            if (json.str("type") != "relay.own") return null
            val obj = json as? JsonObject ?: return null
            val hasOwnField = "own" in obj
            val hasMultiFields = "owns" in obj || "groups" in obj || "policy" in obj
            if (!hasOwnField && !hasMultiFields) return null

            val singleEntry: RelayOwnEntry? = if (hasOwnField) {
                val entry = obj["own"]
                if (entry == null || entry is JsonNull) {
                    null
                } else {
                    parseEntry(entry, main) ?: return null
                }
            } else {
                null
            }

            val parsedOwns: List<RelayOwnEntry>? = if ("owns" in obj) {
                val rawOwns = obj["owns"]
                if (rawOwns is JsonNull) {
                    emptyList()
                } else {
                    val arr = rawOwns as? JsonArray ?: return null
                    val out = ArrayList<RelayOwnEntry>(minOf(arr.size, Relay.MAX_ENABLED_OWN_RELAYS))
                    for (item in arr) {
                        if (out.size >= Relay.MAX_ENABLED_OWN_RELAYS) break
                        val parsed = parseEntry(item, main) ?: continue
                        if (out.none { it.url == parsed.url }) out.add(parsed)
                    }
                    out
                }
            } else {
                null
            }

            val parsedGroups: List<RelayGroup>? = if ("groups" in obj && obj["groups"] !is JsonNull) {
                Relay.parseRelayGroups(obj["groups"])
            } else {
                null
            }

            val parsedPolicy: RelayPolicy? = if ("policy" in obj && obj["policy"] !is JsonNull) {
                RelayPolicy.fromJson(obj["policy"])
            } else {
                null
            }

            val primary = singleEntry ?: parsedOwns?.firstOrNull()
            return RelayOwnMessage(
                own = primary?.toEndpoint(),
                hostRtt = primary?.rtt,
                owns = parsedOwns,
                groups = parsedGroups,
                policy = parsedPolicy,
            )
        }
    }
}

/** User-selected relay preference across automatic selection, official regions, and own relays. */
sealed class RelayPreference {
    data object Automatic : RelayPreference() {
        override val rawValue: String = "auto"
    }

    data class Official(val id: String) : RelayPreference() {
        override val rawValue: String = "official:$id"
    }

    data class Own(val origin: String) : RelayPreference() {
        override val rawValue: String = "own:$origin"
    }

    abstract val rawValue: String

    /**
     * Normalizes global relay preferences so Settings › Connection stays strictly official-only
     * (converting any legacy [Own] preference back to [Automatic]).
     */
    fun normalizeOfficialOnly(): RelayPreference = when (this) {
        is Own -> Automatic
        Automatic, is Official -> this
    }

    companion object {
        fun fromRawValue(rawValue: String?): RelayPreference {
            val raw = rawValue?.trim()?.takeIf { it.isNotEmpty() && it != "auto" } ?: return Automatic
            if (raw.startsWith("own:")) {
                val origin = Relay.origin(raw.removePrefix("own:"))
                if (origin != null) return Own(origin)
                return Automatic
            }
            if (raw.startsWith("official:")) {
                val id = raw.removePrefix("official:")
                if (id.isNotEmpty()) return Official(id)
                return Automatic
            }
            return Official(raw)
        }
    }
}

/** A region a host is signed in to alongside the host-to-region leg RTT (ms, or null if unknown). */
data class HostLegRegion(
    val region: ListedRegion,
    val hostRtt: Int?,
) {
    val penaltyMs: Int
        get() = region.penaltyMs
}

/** 通道内主机发来的 `relay.regions` 消息。 */
data class RelayRegionsMessage(
    val list: SignedRegionList,
    val regions: List<RegionEntry>,
) {
    data class RegionEntry(
        val id: String,
        val rtt: Int?,
    )

    companion object {
        fun fromJson(json: JsonElement?): RelayRegionsMessage? {
            if (json.str("type") != "relay.regions") return null
            val entries = (json as? JsonObject)?.get("regions") as? JsonArray ?: return null
            if (entries.size > Relay.MAX_REGIONS) return null
            val list = SignedRegionList.fromJson((json as? JsonObject)?.get("list")) ?: return null
            val parsed = ArrayList<RegionEntry>(entries.size)
            val seen = HashSet<String>()
            for (entry in entries) {
                val obj = entry as? JsonObject ?: return null
                val id = obj.str("id") ?: return null
                if (!RelayRegions.isRegionId(id)) return null
                val rttElem = obj["rtt"] ?: return null
                val leg: Int? = if (rttElem is JsonNull) {
                    null
                } else {
                    val prim = rttElem.primOrNull() ?: return null
                    if (prim.isString) return null
                    val value = prim.intOrNull ?: return null
                    if (value !in 0..RelayRegions.MAX_RTT) return null
                    value
                }
                if (seen.add(id)) {
                    parsed.add(RegionEntry(id = id, rtt = leg))
                }
            }
            return RelayRegionsMessage(list = list, regions = parsed)
        }
    }
}

/**
 * 签名中继区域列表验签、规则过滤、全路径 RTT 排序及分位数计算工具（对照 iOS `RelayRegions.swift`）。
 */
object RelayRegions {
    /** 区域列表签名域分离前缀。 */
    const val CONTEXT: String = "kettu-regions/1\n"

    /** 内置区域列表验签 Ed25519 公钥（base64url）：当前密钥与轮换备用密钥。 */
    val KEYS: Map<String, String> = mapOf(
        "r1" to "KzQciiotgrhYBuE9ORd809wCrytrmi_fp-zqZkpjS90",
        "r2" to "IhKnOcq-e_NDb-mUBQywPg89-eHA5YXBAjwo4M06kIA",
    )

    /** 加密通道内协商 `relay.regions` / `relay.prefer` 的特性标识。 */
    const val CHANNEL_FEATURE: String = "relay-regions"

    /** Maximum regions accepted from a single signed region list. */
    const val MAX_LISTED: Int = 48

    /** 客户端向主机汇报的最快区域偏好上限。 */
    const val PREFERRED: Int = 2

    const val MAX_RTT: Int = 60_000
    const val MAX_PAYLOAD: Int = 16 * 1024
    const val MAX_NAME: Int = 64
    const val MAX_LOCALIZED_NAMES: Int = 16
    /** Maximum signed STUN endpoints retained from a region list. */
    const val MAX_STUN: Int = 8

    private val keyIdRegex = Regex("^[a-z0-9][a-z0-9-]{0,15}$")
    private val regionIdRegex = Regex("^[a-z0-9][a-z0-9-]{0,31}$")
    private val localeKeyRegex = Regex("^[a-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,2}$")
    private val countryRegex = Regex("^[A-Z]{2}$")
    private val ipv4Regex = Regex("^(25[0-5]|2[0-4]\\d|1?\\d?\\d)(\\.(25[0-5]|2[0-4]\\d|1?\\d?\\d)){3}$")
    private val strictJson = Json { ignoreUnknownKeys = true; isLenient = false }

    fun isKeyId(text: String): Boolean = keyIdRegex.matches(text)
    fun isRegionId(text: String): Boolean = regionIdRegex.matches(text)
    fun isPin(text: String): Boolean = Base64Url.decode(text)?.size == 32

    /** 按当前界面语言标签从多语言名称映射中选择最匹配的区域展示名，未命中时回退 [fallback]。 */
    fun localizedName(
        fallback: String,
        names: Map<String, String>,
        languageTag: String,
    ): String {
        if (names.isEmpty()) return fallback
        val lookup = LinkedHashMap<String, String>(names.size)
        for ((locale, label) in names) {
            lookup[locale.lowercase(Locale.US)] = label
        }
        val normalized = languageTag.trim().replace('_', '-').lowercase(Locale.US)
        val candidates = ArrayList<String>()
        if (normalized.isNotEmpty()) {
            candidates.add(normalized)
            when {
                normalized == "zh-tw" || normalized == "zh-hk" || normalized == "zh-mo" ||
                    normalized.startsWith("zh-hant") -> {
                    candidates.addAll(listOf("zh-tw", "zh-hk", "zh-hant", "zh-cn", "zh-hans", "zh"))
                }
                normalized == "zh" || normalized.startsWith("zh-") -> {
                    candidates.addAll(listOf("zh-cn", "zh-hans", "zh"))
                }
                else -> {
                    val base = normalized.substringBefore('-')
                    if (base.isNotEmpty() && base != normalized) candidates.add(base)
                }
            }
        }
        for (candidate in candidates) {
            val matched = lookup[candidate]
            if (!matched.isNullOrEmpty()) return matched
        }
        return fallback
    }

    /**
     * 获取指定主中继可接受的验签公钥集合。
     * 官方主中继（`relay.kettu.sh`）绝不允许通过 [extra] 覆盖或追加密钥；开发环境中继可追加 `id=key` 对。
     */
    fun keys(main: String, extra: String?): Map<String, String> {
        val result = LinkedHashMap(KEYS)
        val mainHost = Relay.parseHttpOrigin(main)?.host ?: return result
        val officialHost = Relay.parseHttpOrigin(Relay.MAIN)?.host
        if (mainHost.removeSuffix(".") == officialHost) return result
        for (pair in (extra ?: "").split(',')) {
            val parts = pair.trim().split('=')
            if (parts.size != 2) continue
            val id = parts[0]
            val key = parts[1]
            if (!isKeyId(id) || Base64Url.decode(key)?.size != 32) continue
            result[id] = key
        }
        return result
    }

    /** 校验签名区域列表信封并解析其内容；密钥未知、验签失败或结构非法均返回 null。 */
    fun verify(
        signed: SignedRegionList,
        main: String,
        keys: Map<String, String> = KEYS,
    ): RegionList? {
        val publicKey = keys[signed.key]?.let { Base64Url.decode(it) } ?: return null
        val signature = Base64Url.decode(signed.signature) ?: return null
        val payloadBytes = Base64Url.decode(signed.payload) ?: return null
        val signedMessage = (CONTEXT + signed.payload).toByteArray(Charsets.UTF_8)
        if (!CryptoPrimitives.ed25519Verify(publicKey, signedMessage, signature)) return null

        val payloadText = try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(payloadBytes))
                .toString()
        } catch (_: CharacterCodingException) {
            return null
        }
        val json = try {
            strictJson.parseToJsonElement(payloadText)
        } catch (_: Exception) {
            return null
        }
        return parseList(json, main)
    }

    /** 解析已验签负载中的区域列表，丢弃单条非法区域但保留合法区域。 */
    internal fun parseList(json: JsonElement, main: String): RegionList? {
        if (json.int("v") != 1) return null
        val serialLong = nonNegativeLong((json as? JsonObject)?.get("serial")) ?: return null
        if (serialLong > Int.MAX_VALUE) return null
        nonNegativeLong((json as? JsonObject)?.get("issuedAt")) ?: return null
        val entries = json.arr("regions") ?: return null
        val kept = ArrayList<ListedRegion>()
        for (entry in entries.take(MAX_LISTED)) {
            val region = parseRegion(entry, main) ?: continue
            if (kept.any { it.id == region.id || it.origin == region.origin }) continue
            kept.add(region)
        }
        val stunServers = ArrayList<String>()
        val seenStun = HashSet<String>()
        val rawStun = json.arr("stun")
        if (rawStun != null) {
            for (item in rawStun) {
                if (stunServers.size >= MAX_STUN) break
                val value = item.primOrNull()?.takeIf { it.isString }?.content?.trim() ?: continue
                if (!P2PValidation.isBareStunHostPort(value)) continue
                val key = value.lowercase(Locale.US)
                if (seenStun.add(key)) {
                    stunServers.add(value)
                }
            }
        }
        return RegionList(serial = serialLong.toInt(), regions = kept, stun = stunServers)
    }

    private fun parseRegion(json: JsonElement, main: String): ListedRegion? {
        val obj = json as? JsonObject ?: return null
        val id = obj.str("id") ?: return null
        if (!isRegionId(id)) return null
        val name = obj.str("name") ?: return null
        if (name.length !in 1..MAX_NAME) return null
        if (hasControlChar(name)) return null

        val localizedNames = LinkedHashMap<String, String>()
        val namesElem = obj["names"]
        if (namesElem != null && namesElem !is JsonNull) {
            val namesObj = namesElem as? JsonObject ?: return null
            if (namesObj.size > MAX_LOCALIZED_NAMES) return null
            for ((locale, value) in namesObj) {
                if (!localeKeyRegex.matches(locale)) return null
                val label = value.primOrNull()?.takeIf { it.isString }?.content ?: return null
                if (label.length !in 1..MAX_NAME || hasControlChar(label)) return null
                localizedNames[locale] = label
            }
        }

        val state = ListedRegion.State.fromRawValue(obj.str("state")) ?: return null
        val url = obj.str("url") ?: return null

        val countryElem = obj["country"]
        if (countryElem != null && countryElem !is JsonNull) {
            val country = countryElem.primOrNull()?.takeIf { it.isString }?.content ?: return null
            if (!countryRegex.matches(country)) return null
        }

        var pin: String? = null
        val pinElem = obj["pin"]
        if (pinElem != null && pinElem !is JsonNull) {
            val pinText = pinElem.primOrNull()?.takeIf { it.isString }?.content ?: return null
            if (!isPin(pinText)) return null
            pin = pinText
        }

        var penaltyMs = 0
        if ("penaltyMs" in obj) {
            penaltyMs = parseRttInt(obj["penaltyMs"]) ?: return null
        }

        val groupElem = obj["group"]
        val group: RelayGroup? = if (groupElem == null || groupElem is JsonNull) {
            null
        } else {
            val rawGroup = groupElem.primOrNull()?.takeIf { it.isString }?.content ?: return null
            RelayGroup.fromRawValue(rawGroup) ?: return null
        }
        val bulk = obj.bool("bulk") == true

        val origin = validateOrigin(url, pin, main) ?: return null
        return ListedRegion(
            id = id,
            name = name,
            names = localizedNames,
            origin = origin,
            pin = pin,
            state = state,
            penaltyMs = penaltyMs,
            group = group,
            bulk = bulk,
        )
    }

    /**
     * 校验区域源地址规则：
     * - 有 pin 时：必须为 `https`、裸 IPv4 或方括号 IPv6、且显式指定非默认端口；
     * - 无 pin 时：必须属于主中继信任域（[Relay.isTrusted]）。
     */
    fun validateOrigin(url: String, pin: String?, main: String): String? {
        val origin = Relay.origin(url) ?: return null
        if (pin == null) {
            return if (Relay.isTrusted(origin, main)) origin else null
        }
        val parsed = Relay.parseHttpOrigin(origin) ?: return null
        if (parsed.scheme != "https" || parsed.explicitPort == null) return null
        if (!isIpHost(parsed.host)) return null
        return origin
    }

    /**
     * Normalizes a relay URL or host:port into its canonical http/https origin for lookup and comparison.
     * Accepts `https://`, `http://`, `wss://`, `ws://`, trailing slashes, uppercase hostnames,
     * default ports (`:443` / `:80`), and bare `host:port` or domain/IP strings.
     * Returns null for plain region IDs (such as `"main"`, `"sh-1"`, `"node-..."`) or invalid inputs.
     */
    fun normalizeOrigin(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return null
        val candidate = when {
            trimmed.startsWith("wss://", ignoreCase = true) -> "https://" + trimmed.substring(6)
            trimmed.startsWith("ws://", ignoreCase = true) -> "http://" + trimmed.substring(5)
            trimmed.contains("://") -> trimmed
            trimmed.contains('@') -> return null
            trimmed.contains(':') || trimmed.contains('.') -> "https://$trimmed"
            else -> return null
        }
        return Relay.origin(candidate)
    }

    /** 判断主机名是否为 IPv4 地址或方括号包裹的 IPv6 地址。 */
    fun isIpHost(host: String): Boolean =
        ipv4Regex.matches(host) || (host.startsWith('[') && host.endsWith(']'))

    /**
     * Orders a host's regions by composite stability score (sweet-spot compressed whole-path RTT +
     * load penalty + failure penalty), falling back to device-leg composite score when the host leg
     * is unknown, then penalty, then the host's original order.
     */
    fun rank(regions: List<HostLegRegion>, deviceRtt: (ListedRegion) -> Int?): List<ListedRegion> =
        rank(regions = regions, deviceRtt = deviceRtt, failures = { 0 })

    /**
     * Orders a host's regions by composite stability score incorporating [failures] per region.
     */
    fun rank(
        regions: List<HostLegRegion>,
        deviceRtt: (ListedRegion) -> Int?,
        failures: (ListedRegion) -> Int,
    ): List<ListedRegion> {
        data class Item(
            val region: ListedRegion,
            val fullScore: Double?,
            val deviceScore: Double?,
            val unknownPenalty: Double,
            val order: Int,
        )
        return regions.mapIndexed { order, leg ->
            val device = deviceRtt(leg.region)
            val total = if (device != null && leg.hostRtt != null) device + leg.hostRtt else null
            val penalty = maxOf(0, leg.region.penaltyMs).toDouble()
            val failPenalty = PathTimes.failurePenalty(failures(leg.region))
            val fullScore = total?.let { PathTimes.effectiveRtt(it.toDouble()) + penalty + failPenalty }
            val deviceScore = device?.let { PathTimes.effectiveRtt(it.toDouble()) + penalty + failPenalty }
            Item(
                region = leg.region,
                fullScore = fullScore,
                deviceScore = deviceScore,
                unknownPenalty = penalty + failPenalty,
                order = order,
            )
        }.sortedWith { a, b ->
            when {
                a.fullScore != null && b.fullScore != null && a.fullScore != b.fullScore ->
                    a.fullScore.compareTo(b.fullScore)
                a.fullScore == null && b.fullScore != null -> 1
                a.fullScore != null && b.fullScore == null -> -1
                a.deviceScore != null && b.deviceScore != null && a.deviceScore != b.deviceScore ->
                    a.deviceScore.compareTo(b.deviceScore)
                a.deviceScore == null && b.deviceScore != null -> 1
                a.deviceScore != null && b.deviceScore == null -> -1
                a.unknownPenalty != b.unknownPenalty -> a.unknownPenalty.compareTo(b.unknownPenalty)
                else -> a.order.compareTo(b.order)
            }
        }.map { it.region }
    }

    /**
     * Picks up to [PREFERRED] active regions ranked by `effectiveRtt(deviceRtt) + penaltyMs`.
     */
    fun fastest(list: RegionList, deviceRtt: (ListedRegion) -> Int?): List<String> =
        fastest(list = list, deviceRtt = deviceRtt, isCoolingDown = { false })

    /**
     * Picks up to [PREFERRED] active regions ranked by `effectiveRtt(deviceRtt) + penaltyMs`,
     * excluding regions in repeated-failure cooldown unless all measured active regions are cooling down.
     */
    fun fastest(
        list: RegionList,
        deviceRtt: (ListedRegion) -> Int?,
        isCoolingDown: (ListedRegion) -> Boolean,
    ): List<String> {
        data class Timed(val id: String, val score: Double, val coolingDown: Boolean, val order: Int)
        val measured = list.regions.mapIndexedNotNull { order, region ->
            if (region.state != ListedRegion.State.ACTIVE) return@mapIndexedNotNull null
            val rtt = deviceRtt(region) ?: return@mapIndexedNotNull null
            val score = PathTimes.effectiveRtt(rtt.toDouble()) + maxOf(0, region.penaltyMs).toDouble()
            Timed(
                id = region.id,
                score = score,
                coolingDown = isCoolingDown(region),
                order = order,
            )
        }
        val healthy = measured.filter { !it.coolingDown }
        val pool = if (healthy.isNotEmpty()) healthy else measured
        return pool
            .sortedWith(compareBy<Timed> { it.score }.thenBy { it.order })
            .take(PREFERRED)
            .map { it.id }
    }

    /** 构造发送给主机的 `relay.prefer` 消息。 */
    fun preferMessage(regions: List<String>, list: SignedRegionList): JsonObject = jsonObj(
        "type" to "relay.prefer",
        "regions" to JsonArray(regions.map { JsonPrimitive(it) }),
        "list" to list.toJson(),
    )

    /** 使用最近秩法计算样本的中位数（p50）与 90 分位（p90）；空列表返回 null。 */
    fun percentiles(samples: List<Int>): Pair<Int, Int>? {
        if (samples.isEmpty()) return null
        val sorted = samples.sorted()
        fun rank(p: Double): Int {
            val idx = maxOf(0, ceil(p * sorted.size).toInt() - 1)
            return sorted[idx]
        }
        return rank(0.5) to rank(0.9)
    }

    private fun parseRttInt(element: JsonElement?): Int? {
        val prim = element.primOrNull() ?: return null
        if (prim.isString) return null
        prim.intOrNull?.let { return if (it in 0..MAX_RTT) it else null }
        val number = prim.content.toDoubleOrNull() ?: return null
        if (!number.isFinite() || floor(number) != number) return null
        if (number < 0.0 || number > MAX_RTT.toDouble()) return null
        return number.toInt()
    }

    private fun nonNegativeLong(element: JsonElement?): Long? {
        val prim = element.primOrNull() ?: return null
        if (prim.isString) return null
        val value = prim.longOrNull ?: return null
        return if (value >= 0L) value else null
    }

    private fun hasControlChar(text: String): Boolean {
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            if (cp < 0x20 || cp in 0x7f..0x9f) return true
        }
        return false
    }
}
