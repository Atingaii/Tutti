// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.coroutineContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import java.io.ByteArrayOutputStream
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Host pairing code carried by QR codes and `https://tutti.sparkon.cn/pair#<fragment>` links:
 * - Version 1: host X25519 public key, 32-byte PSK, and up to 16 direct addresses.
 * - Version 2: adds 16-byte relay host ID and up to 4 relay origins.
 * - Version 3: adds 32-byte SPKI certificate pin for the first HTTPS self-hosted relay.
 * - Version 4: dual-relay payload carrying 0..4 official relay origins plus an owner-hosted
 *   relay origin and optional 32-byte SPKI pin.
 * - Version 5: compact multi-relay payload carrying flags (`priority` / `official` / `community`),
 *   0..4 official relay origins, 0..4 self-hosted relays with optional 32-byte SPKI pins, and
 *   0..8 priority routing order slot tokens.
 */
data class PairingCode(
    val version: Int,
    val hostKey: ByteArray,
    val secret: ByteArray,
    val addresses: List<DirectAddress>,
    val relay: HostRelay? = null,
) {
    /** True when the code has no direct addresses and must connect through a relay. */
    val needsRelay: Boolean
        get() = addresses.isEmpty() && relay != null

    /**
     * True when the device must be signed in to a Kettu account to pair with this code.
     * Dual-relay, multi-relay with own relays, and own-relay codes can pair without signing in.
     */
    fun needsAccount(main: String = Relay.MAIN): Boolean {
        val r = relay ?: return false
        return needsRelay && r.ownEndpoints(main).isEmpty() && r.hasCloudRelays(main)
    }

    /** Encodes this pairing code into an unpadded base64url fragment. */
    fun encode(): String {
        val out = ByteArrayOutputStream(192)
        out.write(version and 0xff)
        out.write(hostKey)
        out.write(secret)
        if (version != DIRECT_VERSION && relay != null) {
            val idBytes = requireNotNull(Relay.idBytes(relay.id)) { "Invalid relay host ID" }
            out.write(idBytes)
            val keptUrls = relay.urls.take(MAX_RELAYS)
            if (version == MULTI_RELAY_PAIRING_VERSION) {
                val owns = pairingOwnsOf(relay)
                val groups = relay.groups ?: if (keptUrls.isNotEmpty()) listOf(RelayGroup.COMMUNITY) else emptyList()
                var flags = 0
                if ((relay.policy?.mode ?: RelayRoutingMode.PRIORITY) == RelayRoutingMode.PRIORITY) {
                    flags = flags or V5_FLAG_PRIORITY
                }
                if (RelayGroup.OFFICIAL in groups) flags = flags or V5_FLAG_OFFICIAL
                if (RelayGroup.COMMUNITY in groups) flags = flags or V5_FLAG_COMMUNITY
                out.write(flags)
                out.write(keptUrls.size)
                for (url in keptUrls) {
                    require(Relay.origin(url) == url && isAsciiOrigin(url)) { "Invalid relay origin: $url" }
                    val urlBytes = url.toByteArray(Charsets.ISO_8859_1)
                    require(urlBytes.size in 1..MAX_RELAY_ORIGIN_BYTES) { "Relay origin length out of range" }
                    out.write(urlBytes.size)
                    out.write(urlBytes)
                }
                out.write(owns.size)
                for (own in owns) {
                    require(Relay.origin(own.url) == own.url && isAsciiOrigin(own.url)) {
                        "Invalid own relay origin: ${own.url}"
                    }
                    val ownUrlBytes = own.url.toByteArray(Charsets.ISO_8859_1)
                    require(ownUrlBytes.size in 1..MAX_RELAY_ORIGIN_BYTES) { "Own relay origin length out of range" }
                    out.write(ownUrlBytes.size)
                    out.write(ownUrlBytes)
                    val ownPin = own.pin
                    if (ownPin != null) {
                        require(own.url.startsWith("https:")) { "Own relay pin is only valid for https origins" }
                        val ownPinBytes = requireNotNull(Base64Url.decode(ownPin)?.takeIf { it.size == PIN_BYTES }) {
                            "Own relay pin must be 32 bytes"
                        }
                        out.write(1)
                        out.write(ownPinBytes)
                    } else {
                        out.write(0)
                    }
                }
                val orderTokens = ArrayList<Int>(MAX_ORDER_SLOTS)
                for (slot in relay.policy?.order.orEmpty()) {
                    if (orderTokens.size >= MAX_ORDER_SLOTS) break
                    val token: Int? = when {
                        slot == "official" -> V5_SLOT_OFFICIAL
                        slot == "community" -> V5_SLOT_COMMUNITY
                        slot.startsWith("own:") -> {
                            val origin = slot.removePrefix("own:")
                            val idx = owns.indexOfFirst { it.url == origin }
                            if (idx >= 0) V5_SLOT_OWN_BASE + idx else null
                        }
                        else -> null
                    }
                    if (token != null && token !in orderTokens) {
                        orderTokens.add(token)
                    }
                }
                out.write(orderTokens.size)
                for (token in orderTokens) {
                    out.write(token and 0xff)
                }
            } else {
                out.write(keptUrls.size)
                for (url in keptUrls) {
                    require(Relay.origin(url) == url && isAsciiOrigin(url)) { "Invalid relay origin: $url" }
                    val urlBytes = url.toByteArray(Charsets.ISO_8859_1)
                    require(urlBytes.size in 1..MAX_RELAY_ORIGIN_BYTES) { "Relay origin length out of range" }
                    out.write(urlBytes.size)
                    out.write(urlBytes)
                }
                if (version == PINNED_VERSION) {
                    require(keptUrls.firstOrNull()?.startsWith("https:") == true) { "Only an https relay can be pinned" }
                    val effectivePin = relay.pin ?: relay.own?.pin ?: relay.owns?.firstOrNull()?.pin
                    val pinBytes = requireNotNull(effectivePin?.let { Base64Url.decode(it) }?.takeIf { it.size == PIN_BYTES }) {
                        "v3 pairing code requires a 32-byte SPKI pin"
                    }
                    out.write(pinBytes)
                } else if (version == DUAL_RELAY_PAIRING_VERSION) {
                    val own = requireNotNull(relay.own ?: relay.owns?.firstOrNull()) {
                        "v4 pairing code requires an own relay endpoint"
                    }
                    require(Relay.origin(own.url) == own.url && isAsciiOrigin(own.url)) {
                        "Invalid own relay origin: ${own.url}"
                    }
                    val ownUrlBytes = own.url.toByteArray(Charsets.ISO_8859_1)
                    require(ownUrlBytes.size in 1..MAX_RELAY_ORIGIN_BYTES) { "Own relay origin length out of range" }
                    out.write(ownUrlBytes.size)
                    out.write(ownUrlBytes)
                    val ownPin = own.pin
                    if (ownPin != null) {
                        require(own.url.startsWith("https:")) { "Own relay pin is only valid for https origins" }
                        val ownPinBytes = requireNotNull(Base64Url.decode(ownPin)?.takeIf { it.size == PIN_BYTES }) {
                            "Own relay pin must be 32 bytes"
                        }
                        out.write(1)
                        out.write(ownPinBytes)
                    } else {
                        out.write(0)
                    }
                }
            }
        }
        for (addr in addresses.take(MAX_ADDRESSES)) {
            val hostBytes = addr.host.toByteArray(Charsets.US_ASCII)
            out.write(hostBytes.size)
            out.write(hostBytes)
            out.write((addr.port ushr 8) and 0xff)
            out.write(addr.port and 0xff)
        }
        return Base64Url.encode(out.toByteArray())
    }

    /** 构造完整的 `https://tutti.sparkon.cn/pair#<fragment>` 配对链接。 */
    fun toLink(): String = "$PAGE#${encode()}"

    override fun equals(other: Any?): Boolean =
        this === other || (other is PairingCode &&
            version == other.version &&
            hostKey.contentEquals(other.hostKey) &&
            secret.contentEquals(other.secret) &&
            addresses == other.addresses &&
            relay == other.relay)

    override fun hashCode(): Int {
        var r = version
        r = 31 * r + hostKey.contentHashCode()
        r = 31 * r + secret.contentHashCode()
        r = 31 * r + addresses.hashCode()
        r = 31 * r + (relay?.hashCode() ?: 0)
        return r
    }

    companion object {
        const val PAGE: String = "https://tutti.sparkon.cn/pair"
        const val DIRECT_VERSION: Int = 1
        const val RELAY_VERSION: Int = 2
        const val PINNED_VERSION: Int = 3
        const val DUAL_RELAY_PAIRING_VERSION: Int = 4
        const val MULTI_RELAY_PAIRING_VERSION: Int = 5
        const val MAX_ADDRESSES: Int = 16
        const val MAX_RELAYS: Int = 4
        const val MAX_OWN_RELAYS: Int = 4
        const val MAX_ORDER_SLOTS: Int = 8

        private const val V5_FLAG_PRIORITY = 0x01
        private const val V5_FLAG_OFFICIAL = 0x02
        private const val V5_FLAG_COMMUNITY = 0x04
        private const val V5_VALID_FLAGS_MASK = V5_FLAG_PRIORITY or V5_FLAG_OFFICIAL or V5_FLAG_COMMUNITY
        private const val V5_SLOT_OFFICIAL = 0x00
        private const val V5_SLOT_COMMUNITY = 0x01
        private const val V5_SLOT_OWN_BASE = 0x10

        private const val KEY_BYTES = 32
        private const val SECRET_BYTES = 32
        private const val HEADER_BYTES = 1 + KEY_BYTES + SECRET_BYTES
        private const val RELAY_ID_BYTES = 16
        private const val PIN_BYTES = 32
        private const val MAX_RELAY_ORIGIN_BYTES = 255
        private const val HANDSHAKE_HASH_BYTES = 32

        /** Domain separation prefix for out-of-band link/QR pairing verification codes. */
        val LINK_PAIR_CODE_CONTEXT: ByteArray = "kettu-link-pair-code/1".toByteArray(Charsets.UTF_8)

        /**
         * Derives a deterministic 6-digit out-of-band verification code from a completed
         * `Noise_IKpsk1_25519_AESGCM_SHA256` handshake hash (32 bytes):
         * `SHA-256(UTF8("kettu-link-pair-code/1") || handshakeHash)`, first 4 bytes as an
         * unsigned big-endian 32-bit integer modulo `1_000_000`, zero-padded to 6 ASCII digits.
         */
        fun verificationCode(handshakeHash: ByteArray): String {
            require(handshakeHash.size == HANDSHAKE_HASH_BYTES) {
                "Noise handshake hash must be $HANDSHAKE_HASH_BYTES bytes"
            }
            val digest = CryptoPrimitives.sha256(LINK_PAIR_CODE_CONTEXT, handshakeHash)
            val number = ((digest[0].toLong() and 0xffL) shl 24) or
                ((digest[1].toLong() and 0xffL) shl 16) or
                ((digest[2].toLong() and 0xffL) shl 8) or
                (digest[3].toLong() and 0xffL)
            return "%06d".format(Locale.US, number % 1_000_000L)
        }

        /** Formats a 6-digit verification code as `XXX XXX` for display. */
        fun formatVerificationCode(code: String): String =
            if (code.length == 6 && code.all(Char::isDigit)) "${code.substring(0, 3)} ${code.substring(3)}" else code

        /** Factory that selects pairing code version v1-v5 from the provided relay payload. */
        fun create(
            hostKey: ByteArray,
            secret: ByteArray,
            addresses: List<DirectAddress>,
            relay: HostRelay? = null,
        ): PairingCode {
            val version = when {
                relay == null -> DIRECT_VERSION
                needsMultiRelayVersion(relay) -> MULTI_RELAY_PAIRING_VERSION
                isDualRelayPayload(relay) -> DUAL_RELAY_PAIRING_VERSION
                (relay.pin ?: relay.own?.pin ?: relay.owns?.firstOrNull()?.pin) != null -> PINNED_VERSION
                else -> RELAY_VERSION
            }
            return PairingCode(
                version = version,
                hostKey = hostKey.copyOf(),
                secret = secret.copyOf(),
                addresses = addresses,
                relay = relay,
            )
        }

        private fun pairingOwnsOf(relay: HostRelay): List<OwnRelayEndpoint> {
            val out = ArrayList<OwnRelayEndpoint>(MAX_OWN_RELAYS)
            fun add(ep: OwnRelayEndpoint?) {
                if (ep == null || out.size >= MAX_OWN_RELAYS) return
                if (out.none { it.url == ep.url }) out.add(ep)
            }
            relay.owns?.forEach(::add)
            add(relay.own)
            return out
        }

        private fun needsMultiRelayVersion(relay: HostRelay): Boolean =
            pairingOwnsOf(relay).size >= 2 || relay.policy != null || relay.groups != null

        private fun isDualRelayPayload(relay: HostRelay): Boolean {
            val own = relay.own ?: relay.owns?.firstOrNull() ?: return false
            val urls = relay.urls.take(MAX_RELAYS)
            return urls.isEmpty() || urls.size > 1 || urls.firstOrNull() != own.url
        }

        /** Parses a full pairing link or bare base64url fragment, returning null when invalid. */
        fun parseLink(link: String): PairingCode? {
            val text = link.trim()
            val hashIdx = text.indexOf('#')
            if (hashIdx < 0) return parseFragment(text)
            val page = text.substring(0, hashIdx)
            if (page != PAGE && page != "https://kettu.sh/pair" && page != "https://app.kettu.sh/pair") return null
            return parseFragment(text.substring(hashIdx + 1))
        }

        /**
         * Strictly decodes a v1-v5 pairing code fragment, rejecting unknown versions, truncated
         * headers/fields, invalid relay origins, non-https pins, invalid v4/v5 pin flags,
         * unknown v5 flags, duplicate or out-of-range v5 order slots, invalid host bytes,
         * port 0, or more than 16 direct addresses.
         */
        fun parseFragment(fragment: String): PairingCode? {
            val bytes = Base64Url.decode(fragment) ?: return null
            if (bytes.size < HEADER_BYTES) return null
            val version = bytes[0].toInt() and 0xff
            if (version !in DIRECT_VERSION..MULTI_RELAY_PAIRING_VERSION) return null

            var offset = HEADER_BYTES
            var relay: HostRelay? = null
            if (version == MULTI_RELAY_PAIRING_VERSION) {
                if (offset + RELAY_ID_BYTES + 2 > bytes.size) return null
                val id = Relay.base32(bytes.copyOfRange(offset, offset + RELAY_ID_BYTES))
                offset += RELAY_ID_BYTES
                val flags = bytes[offset++].toInt() and 0xff
                if ((flags and V5_VALID_FLAGS_MASK.inv()) != 0) return null
                val officialCount = bytes[offset++].toInt() and 0xff
                if (officialCount > MAX_RELAYS) return null
                val urls = ArrayList<String>(officialCount)
                repeat(officialCount) {
                    if (offset >= bytes.size) return null
                    val length = bytes[offset].toInt() and 0xff
                    if (length == 0 || offset + 1 + length > bytes.size) return null
                    val url = String(bytes, offset + 1, length, Charsets.ISO_8859_1)
                    offset += 1 + length
                    if (Relay.origin(url) != url || !isAsciiOrigin(url)) return null
                    urls.add(url)
                }
                if (offset >= bytes.size) return null
                val ownCount = bytes[offset++].toInt() and 0xff
                if (ownCount > MAX_OWN_RELAYS) return null
                val owns = ArrayList<OwnRelayEndpoint>(ownCount)
                repeat(ownCount) {
                    if (offset >= bytes.size) return null
                    val ownLen = bytes[offset].toInt() and 0xff
                    if (ownLen == 0 || offset + 1 + ownLen + 1 > bytes.size) return null
                    val ownUrl = String(bytes, offset + 1, ownLen, Charsets.ISO_8859_1)
                    offset += 1 + ownLen
                    if (Relay.origin(ownUrl) != ownUrl || !isAsciiOrigin(ownUrl)) return null
                    val hasPin = bytes[offset++].toInt() and 0xff
                    if (hasPin != 0 && hasPin != 1) return null
                    val ownPin = if (hasPin == 1) {
                        if (offset + PIN_BYTES > bytes.size || !ownUrl.startsWith("https:")) return null
                        val encoded = Base64Url.encode(bytes.copyOfRange(offset, offset + PIN_BYTES))
                        offset += PIN_BYTES
                        encoded
                    } else {
                        null
                    }
                    owns.add(OwnRelayEndpoint(url = ownUrl, pin = ownPin))
                }
                if (offset >= bytes.size) return null
                val orderCount = bytes[offset++].toInt() and 0xff
                if (orderCount > MAX_ORDER_SLOTS || offset + orderCount > bytes.size) return null
                val order = ArrayList<String>(orderCount)
                repeat(orderCount) {
                    val token = bytes[offset++].toInt() and 0xff
                    val slot = when {
                        token == V5_SLOT_OFFICIAL -> "official"
                        token == V5_SLOT_COMMUNITY -> "community"
                        token >= V5_SLOT_OWN_BASE -> {
                            val idx = token - V5_SLOT_OWN_BASE
                            if (idx >= owns.size) return null
                            "own:${owns[idx].url}"
                        }
                        else -> return null
                    }
                    if (slot in order) return null
                    order.add(slot)
                }
                val groups = ArrayList<RelayGroup>(2)
                if ((flags and V5_FLAG_OFFICIAL) != 0) groups.add(RelayGroup.OFFICIAL)
                if ((flags and V5_FLAG_COMMUNITY) != 0) groups.add(RelayGroup.COMMUNITY)
                val mode = if ((flags and V5_FLAG_PRIORITY) != 0) {
                    RelayRoutingMode.PRIORITY
                } else {
                    RelayRoutingMode.AUTO
                }
                relay = HostRelay(
                    id = id,
                    urls = urls,
                    own = owns.firstOrNull(),
                    owns = owns.takeIf { it.isNotEmpty() },
                    groups = groups,
                    policy = RelayPolicy(mode = mode, order = order),
                )
            } else if (version != DIRECT_VERSION) {
                if (offset + RELAY_ID_BYTES + 1 > bytes.size) return null
                val id = Relay.base32(bytes.copyOfRange(offset, offset + RELAY_ID_BYTES))
                offset += RELAY_ID_BYTES
                val count = bytes[offset].toInt() and 0xff
                offset += 1
                if (count > MAX_RELAYS) return null
                val urls = ArrayList<String>(count)
                repeat(count) {
                    if (offset >= bytes.size) return null
                    val length = bytes[offset].toInt() and 0xff
                    if (length == 0 || offset + 1 + length > bytes.size) return null
                    // Read byte-for-byte as Latin-1 to match desktop and iOS parsers.
                    val url = String(bytes, offset + 1, length, Charsets.ISO_8859_1)
                    offset += 1 + length
                    if (Relay.origin(url) != url || !isAsciiOrigin(url)) return null
                    urls.add(url)
                }
                var pin: String? = null
                var own: OwnRelayEndpoint? = null
                if (version == PINNED_VERSION) {
                    if (offset + PIN_BYTES > bytes.size) return null
                    if (urls.firstOrNull()?.startsWith("https:") != true) return null
                    pin = Base64Url.encode(bytes.copyOfRange(offset, offset + PIN_BYTES))
                    offset += PIN_BYTES
                } else if (version == DUAL_RELAY_PAIRING_VERSION) {
                    if (offset >= bytes.size) return null
                    val ownLen = bytes[offset].toInt() and 0xff
                    if (ownLen == 0 || offset + 1 + ownLen > bytes.size) return null
                    val ownUrl = String(bytes, offset + 1, ownLen, Charsets.ISO_8859_1)
                    offset += 1 + ownLen
                    if (Relay.origin(ownUrl) != ownUrl || !isAsciiOrigin(ownUrl)) return null
                    if (offset >= bytes.size) return null
                    val hasOwnPin = bytes[offset].toInt() and 0xff
                    offset += 1
                    if (hasOwnPin != 0 && hasOwnPin != 1) return null
                    val ownPin = if (hasOwnPin == 1) {
                        if (offset + PIN_BYTES > bytes.size) return null
                        if (!ownUrl.startsWith("https:")) return null
                        val encoded = Base64Url.encode(bytes.copyOfRange(offset, offset + PIN_BYTES))
                        offset += PIN_BYTES
                        encoded
                    } else {
                        null
                    }
                    own = OwnRelayEndpoint(url = ownUrl, pin = ownPin)
                }
                relay = HostRelay(id = id, urls = urls, pin = pin, own = own)
            }

            val addresses = ArrayList<DirectAddress>()
            while (offset < bytes.size) {
                val length = bytes[offset].toInt() and 0xff
                if (length == 0 || offset + 1 + length + 2 > bytes.size) return null
                val hostStart = offset + 1
                val hostEnd = hostStart + length
                for (i in hostStart until hostEnd) {
                    if (!isHostByte(bytes[i].toInt() and 0xff)) return null
                }
                val host = String(bytes, hostStart, length, Charsets.US_ASCII)
                offset = hostEnd
                val port = ((bytes[offset].toInt() and 0xff) shl 8) or (bytes[offset + 1].toInt() and 0xff)
                offset += 2
                if (port < 1 || addresses.size >= MAX_ADDRESSES) return null
                addresses.add(DirectAddress(host = host, port = port))
            }

            return PairingCode(
                version = version,
                hostKey = bytes.copyOfRange(1, 1 + KEY_BYTES),
                secret = bytes.copyOfRange(1 + KEY_BYTES, HEADER_BYTES),
                addresses = addresses,
                relay = relay,
            )
        }

        private fun isAsciiOrigin(url: String): Boolean =
            url.all { ch -> ch.code in 0x21..0x7e }

        private fun isHostByte(byte: Int): Boolean =
            (byte in 'A'.code..'Z'.code) ||
                (byte in 'a'.code..'z'.code) ||
                (byte in '0'.code..'9'.code) ||
                byte == '.'.code || byte == ':'.code || byte == '_'.code || byte == '-'.code
    }
}

/** 扫码配对失败异常（对照 iOS `PairingError`）。 */
sealed class PairingException(message: String) : Exception(message) {
    /** 超时未能完成任何一次握手（不在同网络、远程访问关闭或无网络权限）。 */
    class Unreachable : PairingException("无法连通主机")

    /** 主机直接断开握手（配对码已过期、已使用或已被新码覆盖）。 */
    class CodeNotValid : PairingException("配对码无效或已过期")

    /** 主机在发送 welcome 前发来 `closing`（例如所有者点击拒绝）。 */
    class Closing(val reason: ClosingReason) : PairingException("主机关闭连接: ${reason.rawValue}")

    /** 等待主机所有者确认期间连接意外断开。 */
    class Dropped : PairingException("等待确认期间连接断开")

    /** 该配对码仅支持官方中继，本设备需要先登录主机所有者的 Kettu 账号。 */
    class SignedOut : PairingException("需要登录 Kettu 账号才能通过中继配对")

    /** 当前登录账号与主机账号不一致。 */
    class WrongAccount : PairingException("当前登录的账号与目标主机不一致")

    /** 配对无法存到本机：已配对电脑的文件还没读出来，或写入失败。 */
    class Storage : PairingException("配对没能存到本机")

    /** 账号设备数已达套餐上限，无法接入新的 daemon。 */
    class DeviceLimit(val devices: Int? = null, val maxDevices: Int? = null) :
        PairingException("账号设备数已达上限")
}

/**
 * 同账号发现与免扫码配对协议原语（对照 iOS `Remote/AccountPairing.swift` 中的 `Discovery`）：
 * - 使用独立 prologue `kettu-channel/1 discover` 运行 Noise IK 握手；
 * - 双方执行 commit-then-reveal 随机 nonce 交换，派生 6 位防中间人比对码；
 * - 支持多主机并发发现场景下的合并 6 位比对码派生；
 * - 解析中继 `GET /v1/hosts` 返回的同账号在线电脑列表。
 */
object Discovery {
    /** 发现配对专用 Noise prologue，与已配对连接和扫码配对完全隔离。 */
    val PROLOGUE: ByteArray = "kettu-channel/1 discover".toByteArray(Charsets.UTF_8)

    /** 双方交换的随机 nonce 长度（32 字节）。 */
    const val NONCE_BYTES: Int = 32

    /** 中继支持同账号主机列表查询的特性名与接口路径。 */
    const val HOSTS_FEATURE: String = "hosts"
    const val HOSTS_PATH: String = "/v1/hosts"

    /** 单次查询最多接受的主机条目数。 */
    const val MAX_LISTED: Int = 64

    /** Overall timeout cap (ms) for fan-out `GET /v1/hosts` queries so one black-holed node never stalls discovery. */
    const val ACCOUNT_HOSTS_TIMEOUT_MS: Long = 5_000L

    /** Maximum length of a relay-verified account client id (`token_family.id`). */
    private const val MAX_CLIENT_ID: Int = 64

    /** Minimum and maximum number of computers in a single multi-host pairing group. */
    const val GROUP_HOSTS_MIN: Int = 2
    const val GROUP_HOSTS_MAX: Int = 16
    val GROUP_HOSTS_RANGE: IntRange = GROUP_HOSTS_MIN..GROUP_HOSTS_MAX

    private val CODE_CONTEXT: ByteArray = "kettu-pair-code/1".toByteArray(Charsets.UTF_8)
    private val GROUP_CODE_CONTEXT: ByteArray = "kettu-pair-code-group/1".toByteArray(Charsets.UTF_8)
    private val MULTI_CODE_CONTEXT: ByteArray = "kettu-pair-code-multi/1".toByteArray(Charsets.UTF_8)
    private val strictJson = Json { ignoreUnknownKeys = true; isLenient = false }

    /** A single host entry returned by the relay's `GET /v1/hosts` endpoint. */
    data class ListedHost(
        val id: String,
        val publicKey: ByteArray,
        val name: String,
        val platform: String,
        val clientId: String? = null,
    ) {
        override fun equals(other: Any?): Boolean =
            this === other || (other is ListedHost &&
                id == other.id &&
                publicKey.contentEquals(other.publicKey) &&
                name == other.name &&
                platform == other.platform &&
                clientId == other.clientId)

        override fun hashCode(): Int {
            var r = id.hashCode()
            r = 31 * r + publicKey.contentHashCode()
            r = 31 * r + name.hashCode()
            r = 31 * r + platform.hashCode()
            r = 31 * r + (clientId?.hashCode() ?: 0)
            return r
        }
    }

    /** 生成 32 字节安全随机 nonce。 */
    fun nonce(): ByteArray = CryptoPrimitives.randomBytes(NONCE_BYTES)

    /** 计算设备端对 nonce 的承诺值：SHA-256 的无填充 base64url。 */
    fun commit(nonce: ByteArray): String =
        Base64Url.encode(CryptoPrimitives.sha256(nonce))

    /**
     * 派生 6 位十进制防中间人比对码：
     * `SHA-256("kettu-pair-code/1" || handshakeHash || hostNonce || deviceNonce)` 前 4 字节大端无符号整数 `% 1_000_000`，左补零至 6 位。
     */
    fun code(handshakeHash: ByteArray, hostNonce: ByteArray, deviceNonce: ByteArray): String {
        val digest = CryptoPrimitives.sha256(CODE_CONTEXT, handshakeHash, hostNonce, deviceNonce)
        val number = ((digest[0].toLong() and 0xffL) shl 24) or
            ((digest[1].toLong() and 0xffL) shl 16) or
            ((digest[2].toLong() and 0xffL) shl 8) or
            (digest[3].toLong() and 0xffL)
        return (number % 1_000_000L).toString().padStart(6, '0')
    }

    /**
     * 多主机合并 6 位防中间人比对码：
     * - 单台主机直接返回该主机 6 位比对码；
     * - 多台主机按字典序规范排序后以 `"kettu-pair-code-multi/1"` 域分离前缀哈希派生统一 6 位校验码，
     *   确保任意一台主机发生中间人替换都会导致整体比对码变化。
     */
    fun combinedCode(codes: List<String>): String {
        require(codes.isNotEmpty()) { "比对码列表不能为空" }
        if (codes.size == 1) return codes.first()
        val sorted = codes.sorted()
        val parts = ArrayList<ByteArray>(sorted.size * 2 + 1)
        parts.add(MULTI_CODE_CONTEXT)
        for (c in sorted) {
            parts.add("\n".toByteArray(Charsets.UTF_8))
            parts.add(c.toByteArray(Charsets.UTF_8))
        }
        val digest = CryptoPrimitives.sha256(*parts.toTypedArray())
        val number = ((digest[0].toLong() and 0xffL) shl 24) or
            ((digest[1].toLong() and 0xffL) shl 16) or
            ((digest[2].toLong() and 0xffL) shl 8) or
            (digest[3].toLong() and 0xffL)
        return (number % 1_000_000L).toString().padStart(6, '0')
    }

    /**
     * Derives the 6-digit verification code for a multi-host pairing batch in group order:
     * `SHA-256("kettu-pair-code-group/1" || (relayId_ascii || handshakeHash || hostNonce || deviceNonce)*)`
     * taking the first 4 bytes as an unsigned big-endian 32-bit integer modulo `1_000_000`,
     * zero-padded to 6 ASCII digits. Returns null if [parts] is empty or any transcript part is not 32 bytes.
     */
    fun groupCode(parts: List<Pair<String, DiscoveryTranscript>>): String? {
        if (parts.isEmpty()) return null
        val chunks = ArrayList<ByteArray>(1 + parts.size * 4)
        chunks.add(GROUP_CODE_CONTEXT)
        for ((relayId, transcript) in parts) {
            if (!transcript.isWhole) return null
            chunks.add(relayId.toByteArray(Charsets.UTF_8))
            chunks.add(transcript.handshakeHash)
            chunks.add(transcript.hostNonce)
            chunks.add(transcript.deviceNonce)
        }
        val digest = CryptoPrimitives.sha256(*chunks.toTypedArray())
        val number = ((digest[0].toLong() and 0xffL) shl 24) or
            ((digest[1].toLong() and 0xffL) shl 16) or
            ((digest[2].toLong() and 0xffL) shl 8) or
            (digest[3].toLong() and 0xffL)
        return (number % 1_000_000L).toString().padStart(6, '0')
    }

    /** 构造设备端发送的首条承诺消息 `pair-commit`。 */
    fun commitMessage(nonce: ByteArray, group: PairGroup? = null): JsonObject =
        if (group == null) {
            jsonObj("type" to "pair-commit", "commit" to commit(nonce))
        } else {
            jsonObj("type" to "pair-commit", "commit" to commit(nonce), "group" to group.toJson())
        }

    /** 构造设备端揭示随机数的 `pair-reveal` 消息。 */
    fun revealMessage(nonce: ByteArray): JsonObject =
        jsonObj("type" to "pair-reveal", "nonce" to Base64Url.encode(nonce))

    /** 设备用户确认双端比对码一致后发送的 `pair-confirm` 消息。 */
    val CONFIRM_MESSAGE: JsonObject = jsonObj("type" to "pair-confirm")

    /** 严格解析主机发来的 `pair-nonce` 消息（仅允许 `type` 与 `nonce` 两个字段且 nonce 为 32 字节 base64url）。 */
    fun hostNonce(value: JsonElement?): ByteArray? {
        val obj = value as? JsonObject ?: return null
        if (obj.size != 2 || obj.str("type") != "pair-nonce") return null
        val text = obj.str("nonce") ?: return null
        val decoded = Base64Url.decode(text) ?: return null
        return if (decoded.size == NONCE_BYTES) decoded else null
    }

    /** 解析并严格校验 `GET /v1/hosts` 的 JSON 响应体；任何条目不合法即整体返回 null。 */
    fun listed(data: ByteArray): List<ListedHost>? {
        val root = try {
            strictJson.parseToJsonElement(data.toString(Charsets.UTF_8)) as? JsonObject
        } catch (_: Exception) {
            null
        } ?: return null
        val hosts = root["hosts"] as? JsonArray ?: return null
        if (hosts.size > MAX_LISTED) return null
        val out = ArrayList<ListedHost>(hosts.size)
        for (entry in hosts) {
            val obj = entry as? JsonObject ?: return null
            val id = obj.str("id")?.takeIf { Relay.isHostId(it) } ?: return null
            val keyText = obj.str("key") ?: return null
            val key = Base64Url.decode(keyText)?.takeIf { it.size == 32 } ?: return null
            val name = obj.str("name")?.takeIf { isProfileName(it) } ?: return null
            val platform = obj.str("platform")?.takeIf { isPlatform(it) } ?: return null
            val clientId = parseClientId(obj.str("clientId"))
            out.add(ListedHost(id = id, publicKey = key, name = name, platform = platform, clientId = clientId))
        }
        return out
    }

    /**
     * Queries `GET /v1/hosts` across all available relays concurrently (honoring per-endpoint SPKI
     * certificate pins for bare-IP official regions), filters out paired hosts, and merges relay
     * origins, verified pins, and optional relay-verified client ids per host id.
     * Enforces an overall [timeoutMs] deadline so a single slow or black-holed node cannot stall
     * the batch once faster relays have replied.
     */
    @JvmName("accountHostsEndpoints")
    suspend fun accountHosts(
        endpoints: List<RelayEndpoint>,
        token: String?,
        pairedPublicKeys: Set<String>,
        timeoutMs: Long = ACCOUNT_HOSTS_TIMEOUT_MS,
        fetch: suspend (endpoint: RelayEndpoint, url: String, token: String) -> Pair<Int, ByteArray> = ::defaultPinnedFetch,
    ): AccountHosts {
        if (token == null) return AccountHosts.SignedOut
        if (endpoints.isEmpty()) return AccountHosts.Unavailable
        data class Answer(val index: Int, val list: List<ListedHost>?, val unauthorized: Boolean)
        val completed = ConcurrentHashMap<Int, Answer>()
        val batchJob = SupervisorJob(coroutineContext[Job])
        val batchScope = CoroutineScope(coroutineContext + batchJob)
        try {
            val jobs = endpoints.mapIndexed { index, endpoint ->
                batchScope.launch {
                    val answer = try {
                        val (status, body) = fetch(endpoint, endpoint.origin + Relay.route(endpoint.origin, HOSTS_PATH), token)
                        Answer(index, if (status == 200) listed(body) else null, status == 401)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Throwable) {
                        Answer(index, null, false)
                    }
                    completed[index] = answer
                }
            }
            if (timeoutMs > 0L) {
                withTimeoutOrNull(timeoutMs) {
                    jobs.joinAll()
                }
            } else {
                jobs.joinAll()
            }
        } finally {
            batchJob.cancel()
        }
        val answers = completed.values.sortedBy { it.index }
        if (answers.none { it.list != null }) {
            return if (answers.any { it.unauthorized }) AccountHosts.SignedOut else AccountHosts.Unavailable
        }
        val byId = LinkedHashMap<String, AccountHost>()
        for (ans in answers) {
            val endpoint = endpoints[ans.index]
            val origin = endpoint.origin
            val pin = endpoint.pin
            for (host in ans.list.orEmpty()) {
                val keyHex = HexCodec.encode(host.publicKey)
                if (keyHex in pairedPublicKeys) continue
                val existing = byId[host.id]
                if (existing != null) {
                    val nextRelays = if (origin !in existing.relays) existing.relays + origin else existing.relays
                    val nextPins = if (pin != null && existing.relayPins[origin] != pin) {
                        existing.relayPins + (origin to pin)
                    } else {
                        existing.relayPins
                    }
                    val nextClientId = existing.clientId ?: host.clientId
                    if (nextRelays !== existing.relays ||
                        nextPins !== existing.relayPins ||
                        nextClientId != existing.clientId
                    ) {
                        byId[host.id] = existing.copy(
                            relays = nextRelays,
                            clientId = nextClientId,
                            relayPins = nextPins,
                        )
                    }
                } else {
                    byId[host.id] = AccountHost(
                        relayId = host.id,
                        publicKey = host.publicKey,
                        name = host.name,
                        platform = host.platform,
                        relays = listOf(origin),
                        clientId = host.clientId,
                        relayPins = if (pin != null) mapOf(origin to pin) else emptyMap(),
                    )
                }
            }
        }
        return AccountHosts.Listed(byId.values.toList())
    }

    /**
     * Queries `GET /v1/hosts` across plain relay origin strings concurrently, delegating to the
     * endpoint-based implementation.
     */
    suspend fun accountHosts(
        relays: List<String>,
        token: String?,
        pairedPublicKeys: Set<String>,
        fetch: suspend (url: String, token: String) -> Pair<Int, ByteArray> = ::defaultFetch,
    ): AccountHosts = accountHosts(
        endpoints = relays.map { RelayEndpoint(origin = it) },
        token = token,
        pairedPublicKeys = pairedPublicKeys,
        fetch = { _, url, tok -> fetch(url, tok) },
    )

    /** 便捷重载：直接传入已配对主机的 32 字节公钥集合。 */
    suspend fun accountHostsByKeys(
        relays: List<String>,
        token: String?,
        paired: Collection<ByteArray>,
        fetch: suspend (url: String, token: String) -> Pair<Int, ByteArray> = ::defaultFetch,
    ): AccountHosts = accountHosts(
        relays = relays,
        token = token,
        pairedPublicKeys = paired.map { HexCodec.encode(it) }.toSet(),
        fetch = fetch,
    )

    /**
     * 通过自建中继的 `GET /v1/hosts` 免账号发现同一自建中继下的在线电脑：
     * - 严格校验 `OwnRelay.problem(url) == null`（拦截官方域名与非回环明文 HTTP）且 `key` 合法；
     * - 禁用自动重定向并强制应用 `RelayPin.applyPin`，防止访问密钥经 3xx 重定向或错误证书泄露；
     * - 映射 401/403 -> [OwnRelayHosts.KeyRefused]、404/501 -> [OwnRelayHosts.Unsupported]、
     *   其他状态/非法载荷/网络或证书异常 -> [OwnRelayHosts.Unreachable]；
     * - 过滤已配对主机公钥，并在每条 [AccountHost] 上标记 `ownRelay`。
     */
    suspend fun ownRelayHosts(
        link: OwnRelay.Link,
        pairedPublicKeys: Set<String> = emptySet(),
        fetch: suspend (endpoint: RelayEndpoint, url: String, accessKey: String) -> Pair<Int, ByteArray> = ::defaultPinnedFetch,
    ): OwnRelayHosts {
        val origin = Relay.origin(link.url) ?: return OwnRelayHosts.Unreachable
        if (OwnRelay.problem(origin) != null) return OwnRelayHosts.Unreachable
        val accessKey = link.key?.takeIf { OwnRelay.isAccessKey(it) } ?: return OwnRelayHosts.Unreachable
        val pin = link.pin
        if (pin != null && (!origin.startsWith("https:") || !HostRelay.isPin(pin))) {
            return OwnRelayHosts.Unreachable
        }
        val endpoint = RelayEndpoint(origin = origin, pin = pin, sendsToken = false)
        val (status, body) = try {
            fetch(endpoint, origin + HOSTS_PATH, accessKey)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            return OwnRelayHosts.Unreachable
        }
        return when (status) {
            200 -> {
                val parsed = listed(body) ?: return OwnRelayHosts.Unreachable
                val ownEndpoint = OwnRelayEndpoint(url = origin, pin = pin)
                val byId = LinkedHashMap<String, AccountHost>()
                for (host in parsed) {
                    val keyHex = HexCodec.encode(host.publicKey)
                    if (keyHex in pairedPublicKeys) continue
                    if (byId.containsKey(host.id)) continue
                    byId[host.id] = AccountHost(
                        relayId = host.id,
                        publicKey = host.publicKey,
                        name = host.name,
                        platform = host.platform,
                        relays = listOf(origin),
                        clientId = host.clientId,
                        relayPins = if (pin != null) mapOf(origin to pin) else emptyMap(),
                        ownRelay = ownEndpoint,
                    )
                }
                OwnRelayHosts.Listed(byId.values.toList())
            }
            401, 403 -> OwnRelayHosts.KeyRefused
            404, 501 -> OwnRelayHosts.Unsupported
            else -> OwnRelayHosts.Unreachable
        }
    }

    /**
     * Queries `GET /v1/hosts` across 0..N independent self-hosted relays concurrently using each
     * relay's own isolated access key and optional SPKI pin (never cross-sending keys across relays),
     * deduplicates discovered computers by `relayId`, and merges relay origins & pins safely.
     */
    suspend fun ownRelayHostsMany(
        links: List<OwnRelay.Link>,
        pairedPublicKeys: Set<String> = emptySet(),
        fetch: suspend (endpoint: RelayEndpoint, url: String, accessKey: String) -> Pair<Int, ByteArray> = ::defaultPinnedFetch,
    ): OwnRelayHosts {
        if (links.isEmpty()) return OwnRelayHosts.Listed(emptyList())
        val results = coroutineScope {
            links.mapIndexed { index, link ->
                async {
                    index to ownRelayHosts(link = link, pairedPublicKeys = pairedPublicKeys, fetch = fetch)
                }
            }.awaitAll().sortedBy { it.first }.map { it.second }
        }
        val listedLists = results.filterIsInstance<OwnRelayHosts.Listed>()
        if (listedLists.isEmpty()) {
            return when {
                results.any { it is OwnRelayHosts.KeyRefused } -> OwnRelayHosts.KeyRefused
                results.any { it is OwnRelayHosts.Unsupported } -> OwnRelayHosts.Unsupported
                else -> OwnRelayHosts.Unreachable
            }
        }
        val byId = LinkedHashMap<String, AccountHost>()
        for (listed in listedLists) {
            for (host in listed.hosts) {
                val existing = byId[host.relayId]
                if (existing == null) {
                    byId[host.relayId] = host
                } else {
                    val mergedRelays = (existing.relays + host.relays).distinct()
                    val mergedPins = LinkedHashMap<String, String>(existing.relayPins).apply {
                        for ((k, v) in host.relayPins) {
                            putIfAbsent(k, v)
                        }
                    }
                    byId[host.relayId] = existing.copy(
                        relays = mergedRelays,
                        relayPins = mergedPins,
                        clientId = existing.clientId ?: host.clientId,
                        ownRelay = existing.ownRelay ?: host.ownRelay,
                    )
                }
            }
        }
        return OwnRelayHosts.Listed(byId.values.toList())
    }

    private fun isProfileName(name: String): Boolean {
        if (name.isEmpty() || name.length > 64) return false
        if (name != name.trim { it == ' ' || it == '\t' }) return false
        var i = 0
        while (i < name.length) {
            val cp = name.codePointAt(i)
            i += Character.charCount(cp)
            if (cp < 0x20 || cp in 0x7f..0x9f) return false
        }
        return true
    }

    private fun isPlatform(text: String): Boolean =
        text.isNotEmpty() && text.length <= 32 && text.all { ch ->
            (ch in 'a'..'z') || (ch in '0'..'9') || ch == '_' || ch == '-'
        }

    /** Accepts trimmed non-empty token-family-safe client ids and ignores empty or malformed values. */
    private fun parseClientId(raw: String?): String? {
        val trimmed = raw?.trim() ?: return null
        if (trimmed.isEmpty() || trimmed.length > MAX_CLIENT_ID) return null
        return trimmed.takeIf { id ->
            id.all { ch ->
                (ch in 'A'..'Z') || (ch in 'a'..'z') || (ch in '0'..'9') || ch == '_' || ch == '-'
            }
        }
    }

    @Volatile
    private var defaultHttpClientInitialized: Boolean = false

    private val defaultHttpClient: OkHttpClient by lazy {
        defaultHttpClientInitialized = true
        // 严格禁用自动重定向，防止 Authorization: Bearer 令牌或自建中继 accessKey 经 3xx 泄露。
        OkHttpClient.Builder()
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    /** 构造用于主机列表发现请求的 OkHttpClient（禁重定向并按需强制启用 SPKI 证书 Pin）。 */
    internal fun buildHttpClient(pin: String?): OkHttpClient = RelayPin.applyPin(defaultHttpClient, pin)

    /** Evicts idle pooled discovery connections after a network transition. */
    fun evictConnections() {
        if (defaultHttpClientInitialized) {
            defaultHttpClient.connectionPool.evictAll()
        }
    }

    private suspend fun defaultFetch(url: String, token: String): Pair<Int, ByteArray> =
        defaultPinnedFetch(RelayEndpoint(origin = url), url, token)

    private suspend fun defaultPinnedFetch(
        endpoint: RelayEndpoint,
        url: String,
        token: String,
    ): Pair<Int, ByteArray> {
        val client = buildHttpClient(endpoint.pin)
        val req = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $token")
            .get()
            .build()
        return client.executeCancellable(req) { resp ->
            resp.code to (resp.body?.bytes() ?: ByteArray(0))
        }
    }
}

/**
 * Cryptographic transcript settled by one discovery exchange: handshake hash and both nonces.
 * Used to derive the single-host code or combine transcripts into a multi-host group code.
 */
data class DiscoveryTranscript(
    val handshakeHash: ByteArray,
    val hostNonce: ByteArray,
    val deviceNonce: ByteArray,
) {
    /** True when all three transcript components are exact 32-byte values. */
    val isWhole: Boolean
        get() = handshakeHash.size == HASH_BYTES &&
            hostNonce.size == Discovery.NONCE_BYTES &&
            deviceNonce.size == Discovery.NONCE_BYTES

    /** Six-digit verification code derived from this exchange alone. */
    val code: String
        get() = Discovery.code(handshakeHash = handshakeHash, hostNonce = hostNonce, deviceNonce = deviceNonce)

    override fun equals(other: Any?): Boolean =
        this === other || (other is DiscoveryTranscript &&
            handshakeHash.contentEquals(other.handshakeHash) &&
            hostNonce.contentEquals(other.hostNonce) &&
            deviceNonce.contentEquals(other.deviceNonce))

    override fun hashCode(): Int {
        var result = handshakeHash.contentHashCode()
        result = 31 * result + hostNonce.contentHashCode()
        result = 31 * result + deviceNonce.contentHashCode()
        return result
    }

    companion object {
        private const val HASH_BYTES: Int = 32

        /** Parses a transcript object carrying base64url `hash`, `hostNonce`, and `deviceNonce`. */
        fun fromJson(json: JsonElement?): DiscoveryTranscript? {
            val obj = json as? JsonObject ?: return null
            val hash = obj.str("hash")?.let(Base64Url::decode) ?: return null
            val hostNonce = obj.str("hostNonce")?.let(Base64Url::decode) ?: return null
            val deviceNonce = obj.str("deviceNonce")?.let(Base64Url::decode) ?: return null
            val transcript = DiscoveryTranscript(
                handshakeHash = hash,
                hostNonce = hostNonce,
                deviceNonce = deviceNonce,
            )
            return transcript.takeIf { it.isWhole }
        }
    }
}

/**
 * Multi-host pairing group shared across computers paired together with one verification code:
 * a 16-byte random base64url [id] and 2..16 sorted unique relay host IDs in [hosts].
 */
data class PairGroup(
    val id: String,
    val hosts: List<String>,
) {
    /** Serializes this group to the wire JSON shape `{ "id": ..., "hosts": [...] }`. */
    fun toJson(): JsonObject = JsonObject(
        mapOf(
            "id" to JsonPrimitive(id),
            "hosts" to JsonArray(hosts.map { JsonPrimitive(it) }),
        ),
    )

    companion object {
        private const val GROUP_ID_BYTES: Int = 16

        /** Creates a new group with a random 16-byte base64url id for the given relay host IDs. */
        fun create(hosts: List<String>): PairGroup? {
            val id = Base64Url.encode(CryptoPrimitives.randomBytes(GROUP_ID_BYTES))
            val sorted = hosts.distinct().sorted()
            return validate(id, sorted)
        }

        /** Validates a wire [id] and strictly sorted unique [hosts] list. */
        fun validate(id: String, hosts: List<String>): PairGroup? {
            val idBytes = Base64Url.decode(id) ?: return null
            if (idBytes.size != GROUP_ID_BYTES) return null
            if (hosts.size !in Discovery.GROUP_HOSTS_RANGE) return null
            if (!hosts.all(Relay::isHostId)) return null
            for (i in 1 until hosts.size) {
                if (hosts[i - 1] >= hosts[i]) return null
            }
            return PairGroup(id = id, hosts = hosts.toList())
        }

        /** Parses a wire group object `{ "id": ..., "hosts": [...] }`, returning null if invalid. */
        fun fromJson(json: JsonElement?): PairGroup? {
            val obj = json as? JsonObject ?: return null
            val id = obj.str("id") ?: return null
            val items = obj["hosts"] as? JsonArray ?: return null
            val hosts = items.mapNotNull { it.strVal() }
            if (hosts.size != items.size) return null
            return validate(id, hosts)
        }
    }
}

/** An online computer available for discovery pairing (from the official account relay or an owner-hosted relay). */
data class AccountHost(
    val relayId: String,
    val publicKey: ByteArray,
    val name: String,
    val platform: String,
    val relays: List<String>,
    /** Optional relay-verified account client id (`token_family.id`) for deduplicating renamed hosts. */
    val clientId: String? = null,
    /** Verified SPKI certificate pins keyed by relay origin for bare-IP regional nodes. */
    val relayPins: Map<String, String> = emptyMap(),
    /** 当该主机通过自建中继发现时携带其端点与可选证书 Pin；官方账号发现时为 null。 */
    val ownRelay: OwnRelayEndpoint? = null,
) {
    val id: String
        get() = relayId

    override fun equals(other: Any?): Boolean =
        this === other || (other is AccountHost &&
            relayId == other.relayId &&
            publicKey.contentEquals(other.publicKey) &&
            name == other.name &&
            platform == other.platform &&
            relays == other.relays &&
            clientId == other.clientId &&
            relayPins == other.relayPins &&
            ownRelay == other.ownRelay)

    override fun hashCode(): Int {
        var r = relayId.hashCode()
        r = 31 * r + publicKey.contentHashCode()
        r = 31 * r + name.hashCode()
        r = 31 * r + platform.hashCode()
        r = 31 * r + relays.hashCode()
        r = 31 * r + (clientId?.hashCode() ?: 0)
        r = 31 * r + relayPins.hashCode()
        r = 31 * r + (ownRelay?.hashCode() ?: 0)
        return r
    }
}

/** 查询同账号在线电脑列表的结果。 */
sealed class AccountHosts {
    data class Listed(val hosts: List<AccountHost>) : AccountHosts()
    data object SignedOut : AccountHosts()
    data object Unavailable : AccountHosts()
}

/** 查询自建中继在线电脑列表（`GET /v1/hosts`）的结果。 */
sealed class OwnRelayHosts {
    /** 成功拉取并过滤已配对主机后的在线电脑列表。 */
    data class Listed(val hosts: List<AccountHost>) : OwnRelayHosts()

    /** 中继拒绝密钥（HTTP 401/403），表示访问密钥无效或已被重置。 */
    data object KeyRefused : OwnRelayHosts()

    /** 旧版中继不支持发现接口（HTTP 404/501）。 */
    data object Unsupported : OwnRelayHosts()

    /** 地址/密钥非法、网络不可达、证书 Pin 校验失败、发生重定向或返回体无效。 */
    data object Unreachable : OwnRelayHosts()
}

/** 同账号发现配对失败原因枚举。 */
enum class AccountPairingFailure(val rawValue: String) {
    SIGNED_OUT("signed_out"),
    WRONG_ACCOUNT("wrong_account"),
    HOST_OFFLINE("host_offline"),
    UNREACHABLE("unreachable"),
    REJECTED("rejected"),
    BUSY("busy"),
    COOLING_DOWN("cooling_down"),
    UPDATE_CLIENT("update_client"),
    UPDATE_HOST("update_host"),
    VOID("void"),

    /** The pairing could not be stored on this device. */
    STORAGE("storage");

    companion object {
        /** Maps a host `closing.reason` string to a structured discovery pairing failure. */
        fun fromClosingReason(reason: String?): AccountPairingFailure = when (reason) {
            "rejected" -> REJECTED
            "busy" -> BUSY
            "cooling_down" -> COOLING_DOWN
            "update_client" -> UPDATE_CLIENT
            "update_host" -> UPDATE_HOST
            "other_account" -> WRONG_ACCOUNT
            "remote_off", "stopping", "unavailable" -> HOST_OFFLINE
            else -> VOID
        }
    }
}

/**
 * 同账号发现配对流程状态机（对照 iOS `Remote/AccountPairing.swift`）：
 * 1. 通过中继连接目标主机并执行 `Discovery.PROLOGUE` 的 Noise IK 握手；
 * 2. 执行 `pair-commit` -> `pair-nonce` -> `pair-reveal` 交换并计算 6 位比对码；
 * 3. 发送配对 `hello` 并向 UI 发射 [Step.Compare]；
 * 4. 用户确认比对码一致后调用 [match] 发送 `pair-confirm`；
 * 5. 收到主机 `welcome` 后保存主机到 [KnownHostStore] 并结束本次临时配对连接。
 */
class AccountPairing(
    private val host: AccountHost,
    private val device: PairingDevice,
    private val client: ClientInfo,
    private val deviceKey: () -> NoiseKeyPair,
    private val store: KnownHostStore? = null,
    private val accountId: String? = null,
    private val group: PairGroup? = null,
    private val main: String = Relay.MAIN,
    private val connect: suspend () -> Pair<Transport, String>,
) {
    /** 同账号发现配对交互步骤。 */
    sealed class Step {
        data object Connecting : Step()
        data class Compare(val code: String, val matched: Boolean) : Step()
        data class Added(val host: KnownHost) : Step()
        data class Failed(val failure: AccountPairingFailure) : Step()
    }

    /** 建立传输层阶段即可确定归因的错误封装。 */
    class UnreachedException(val failure: AccountPairingFailure) : Exception(failure.rawValue)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val mutex = Mutex()
    private val _steps = MutableSharedFlow<Step>(replay = 16, extraBufferCapacity = 16)

    private var runJob: Job? = null
    private var transport: Transport? = null
    private var channel: NoiseChannel? = null
    private var code: String? = null
    @Volatile
    private var latestTranscript: DiscoveryTranscript? = null
    private var matched: Boolean = false
    private var done: Boolean = false
    private var lastClosing: String? = null

    /** Returns the verified transcript once the commit/reveal exchange completes, for multi-host group codes. */
    val transcript: DiscoveryTranscript?
        get() = latestTranscript

    /** 启动配对流程并返回步骤事件流（重复调用返回同一流程流）。 */
    fun steps(): Flow<Step> {
        scope.launch { start() }
        return _steps.asSharedFlow()
    }

    /** 用户确认双端 6 位比对码是否一致；传 false 将立即终止本次配对。 */
    suspend fun match(isMatch: Boolean) {
        if (!isMatch) {
            fail(AccountPairingFailure.VOID)
            return
        }
        val toEmit: Step? = mutex.withLock {
            if (done) return
            val currentCode = code ?: return
            if (matched) return
            val ch = channel ?: return
            val tr = transport ?: return
            matched = true
            try {
                for (frame in ch.seal(NoiseChannel.Message.Json(Discovery.CONFIRM_MESSAGE))) {
                    tr.send(frame)
                }
                Step.Compare(code = currentCode, matched = true)
            } catch (_: Throwable) {
                null
            }
        }
        if (toEmit != null) {
            _steps.emit(toEmit)
        } else {
            fail(AccountPairingFailure.UNREACHABLE)
        }
    }

    /** 取消配对并关闭底层连接。 */
    fun cancel() {
        scope.launch {
            val tr = mutex.withLock {
                if (done) return@withLock null
                done = true
                runJob?.cancel()
                transport
            }
            tr?.close()
            scope.cancel()
        }
    }

    private suspend fun start() {
        val shouldStart = mutex.withLock {
            if (runJob != null || done) false else {
                _steps.tryEmit(Step.Connecting)
                runJob = scope.launch { run() }
                true
            }
        }
        if (!shouldStart) return
    }

    private suspend fun run() {
        // A pairing this device cannot store would only leave the computer with a device too many.
        if (store != null && !store.open()) {
            fail(AccountPairingFailure.STORAGE)
            return
        }
        val (tr, origin) = try {
            connect()
        } catch (e: UnreachedException) {
            fail(e.failure)
            return
        } catch (e: CancellationException) {
            return
        } catch (_: Throwable) {
            fail(AccountPairingFailure.UNREACHABLE)
            return
        }

        val aborted = mutex.withLock {
            if (done) {
                true
            } else {
                transport = tr
                false
            }
        }
        if (aborted) {
            tr.close()
            return
        }

        try {
            val handshake = NoiseHandshake(
                pattern = NoisePattern.IK,
                role = NoiseHandshake.Role.Initiator(host.publicKey),
                staticKey = deviceKey(),
                prologue = Discovery.PROLOGUE,
            )
            tr.send(handshake.writeMessage())
            val reply = try {
                tr.receive()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                fail(AccountPairingFailure.HOST_OFFLINE)
                return
            }
            handshake.readMessage(reply)
            val hash = handshake.handshakeHash()
            val ch = NoiseChannel(handshake.split())

            val deviceNonce = Discovery.nonce()
            for (frame in ch.seal(NoiseChannel.Message.Json(Discovery.commitMessage(deviceNonce, group)))) {
                tr.send(frame)
            }

            var hostNonce: ByteArray? = null
            while (hostNonce == null) {
                val frame = tr.receive()
                val msg = ch.open(frame) as? NoiseChannel.Message.Json ?: continue
                if (msg.value.str("type") == "closing") {
                    lastClosing = msg.value.str("reason")
                    continue
                }
                val parsed = Discovery.hostNonce(msg.value)
                if (parsed == null) {
                    fail(AccountPairingFailure.VOID)
                    return
                }
                hostNonce = parsed
            }

            for (frame in ch.seal(NoiseChannel.Message.Json(Discovery.revealMessage(deviceNonce)))) {
                tr.send(frame)
            }
            val derivedCode = Discovery.code(handshakeHash = hash, hostNonce = hostNonce, deviceNonce = deviceNonce)
            latestTranscript = DiscoveryTranscript(
                handshakeHash = hash,
                hostNonce = hostNonce,
                deviceNonce = deviceNonce,
            )
            for (frame in ch.seal(NoiseChannel.Message.Json(helloMessage(client, pairing = device)))) {
                tr.send(frame)
            }

            val shouldProceed = mutex.withLock {
                if (done) {
                    false
                } else {
                    channel = ch
                    code = derivedCode
                    true
                }
            }
            if (!shouldProceed) return
            _steps.emit(Step.Compare(code = derivedCode, matched = false))
            waitForWelcome(tr, origin)
        } catch (e: CancellationException) {
            tr.close()
        } catch (_: Throwable) {
            val reason = lastClosing
            fail(if (reason != null) AccountPairingFailure.fromClosingReason(reason) else AccountPairingFailure.VOID)
        }
    }

    private suspend fun waitForWelcome(tr: Transport, origin: String) {
        while (true) {
            val isDone = mutex.withLock { done }
            if (isDone) return
            val frame = tr.receive()
            val msg = mutex.withLock {
                val ch = channel ?: return
                ch.open(frame)
            } as? NoiseChannel.Message.Json ?: continue
            if (msg.value.str("type") == "closing") {
                lastClosing = msg.value.str("reason")
                continue
            }
            val welcome = Welcome.fromJson(msg.value) ?: continue
            added(welcome, origin)
            return
        }
    }

    private suspend fun added(welcome: Welcome, origin: String) {
        val own = host.ownRelay
        // 自建中继发现配对在 welcome.relay 缺失时必须保留自建端点与证书 Pin，且不混入官方中继 URL、不绑定官方 accountId。
        val fallbackRelay = if (own != null) {
            HostRelay(
                id = host.relayId,
                urls = emptyList(),
                own = OwnRelayEndpoint(url = own.url, pin = own.pin),
            )
        } else {
            val normalizedMain = Relay.origin(main) ?: main
            val fallbackUrls = (
                host.relays
                    .mapNotNull { Relay.origin(it) }
                    .filter { Relay.isTrusted(it, normalizedMain) } + normalizedMain
                )
                .distinct()
                .take(Relay.MAX_REGIONS)
            HostRelay(id = host.relayId, urls = fallbackUrls)
        }
        val incoming = KnownHost(
            name = welcome.name,
            publicKey = host.publicKey,
            addresses = welcome.addresses,
            platform = welcome.platform,
            version = welcome.hostVersion,
            deviceName = welcome.deviceName,
            relay = welcome.relay ?: fallbackRelay,
            lastRelay = origin,
            accountId = if (own != null) null else accountId,
        )
        val existing = store?.find(incoming.id)
        val known = if (existing != null) {
            incoming.preservingLocalStateFrom(
                existing = existing,
                preserveExistingOwnRelays = welcome.relay == null,
                mainOrigin = main,
            )
        } else {
            incoming
        }
        try {
            store?.save(known)
        } catch (_: Throwable) {
            fail(AccountPairingFailure.STORAGE)
            return
        }
        val tr = mutex.withLock {
            if (done) return
            done = true
            transport
        }
        tr?.close()
        _steps.emit(Step.Added(known))
    }

    private suspend fun fail(failure: AccountPairingFailure) {
        val tr = mutex.withLock {
            if (done) return
            done = true
            runJob?.cancel()
            transport
        }
        tr?.close()
        _steps.emit(Step.Failed(failure))
    }

    companion object {
        /**
         * 通过自建中继进行免账号发现配对：
         * - 跳过官方中继策略检查、官方账号令牌与官方区域过滤；
         * - 使用 `sendsToken = false` 且保留 `pin` 的 [RelayEndpoint] 拨号（`token = null`）；
         * - 强制 `accountId = null`，确保免账号主机不受官方账号切换或登出影响。
         */
        fun viaOwnRelay(
            host: AccountHost,
            device: PairingDevice,
            client: ClientInfo,
            deviceKey: () -> NoiseKeyPair,
            store: KnownHostStore? = null,
            group: PairGroup? = null,
            timeoutMs: Long = 15_000L,
            staggerMs: Long = Relay.STAGGER_MS,
            open: (url: String, pin: String?) -> RelaySocket = { url, pin -> OkHttpRelaySocket(url, pin) },
        ): AccountPairing {
            val id = host.relayId
            return AccountPairing(
                host = host,
                device = device,
                client = client,
                deviceKey = deviceKey,
                store = store,
                accountId = null,
                group = group,
            ) {
                val own = host.ownRelay ?: throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                val origin = Relay.origin(own.url) ?: throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                if (OwnRelay.problem(origin) != null) {
                    throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                }
                val pin = own.pin
                if (pin != null && (!origin.startsWith("https:") || !HostRelay.isPin(pin))) {
                    throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                }
                val endpoint = RelayEndpoint(origin = origin, pin = pin, sendsToken = false)
                val result = RelayDial.dial(
                    relays = listOf(endpoint),
                    id = id,
                    token = null,
                    timeoutMs = timeoutMs,
                    staggerMs = staggerMs,
                    open = open,
                )
                when (result) {
                    is RelayDialResult.Joined -> RelayTransport(result.socket) to result.relay
                    RelayDialResult.Offline -> throw UnreachedException(AccountPairingFailure.HOST_OFFLINE)
                    RelayDialResult.Forbidden,
                    is RelayDialResult.Refused,
                    RelayDialResult.PinMismatch,
                    RelayDialResult.Unreachable,
                    -> throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                }
            }
        }

        /** Factory that dials the discovered host's relays through [RemoteChannel.RelayAccess], honoring verified SPKI pins. */
        fun viaRelay(
            host: AccountHost,
            device: PairingDevice,
            client: ClientInfo,
            deviceKey: () -> NoiseKeyPair,
            store: KnownHostStore? = null,
            accountId: String? = null,
            group: PairGroup? = null,
            relayAccess: RemoteChannel.RelayAccess,
            timeoutMs: Long = 15_000L,
        ): AccountPairing {
            // 若发现来源为自建中继，强制走免账号自建中继路径，严禁向自建中继发送官方账号令牌。
            if (host.ownRelay != null) {
                return viaOwnRelay(
                    host = host,
                    device = device,
                    client = client,
                    deviceKey = deviceKey,
                    store = store,
                    group = group,
                    timeoutMs = timeoutMs,
                    staggerMs = relayAccess.staggerMs,
                    open = relayAccess.open,
                )
            }
            val id = host.relayId
            return AccountPairing(
                host = host,
                device = device,
                client = client,
                deviceKey = deviceKey,
                store = store,
                accountId = accountId,
                group = group,
                main = relayAccess.main,
            ) {
                if (!relayAccess.allowed()) throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                val firstToken = relayAccess.token(null) ?: throw UnreachedException(AccountPairingFailure.SIGNED_OUT)
                suspend fun resolveEndpoints(): List<RelayEndpoint> {
                    val regionSvc = relayAccess.regions
                    val allowedOrigins = regionSvc?.allowed(host.relays) ?: host.relays
                    val snap = regionSvc?.snapshot()
                    return allowedOrigins.map { rawOrigin ->
                        val origin = Relay.origin(rawOrigin) ?: rawOrigin
                        val pin = snap?.findRegionByOrigin(origin)?.pin
                            ?: regionSvc?.pinForOrigin(origin)
                            ?: host.relayPins[origin]
                            ?: host.relayPins[rawOrigin]
                        RelayEndpoint(origin = origin, pin = pin, sendsToken = true)
                    }
                }
                var endpoints = resolveEndpoints()
                if (endpoints.isEmpty()) throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                suspend fun dialWith(relays: List<RelayEndpoint>, token: String) = RelayDial.dial(
                    relays = relays,
                    id = id,
                    token = token,
                    timeoutMs = timeoutMs,
                    staggerMs = relayAccess.staggerMs,
                    open = relayAccess.open,
                )
                var result = dialWith(endpoints, firstToken)
                if (result is RelayDialResult.Forbidden ||
                    (result is RelayDialResult.Refused && result.refusal == RelayRefusal.UNAUTHORIZED)
                ) {
                    val fresh = relayAccess.token(firstToken)
                    if (fresh != null && fresh != firstToken) {
                        endpoints = resolveEndpoints()
                        result = dialWith(endpoints, fresh)
                    }
                }
                when (result) {
                    is RelayDialResult.Joined -> RelayTransport(result.socket) to result.relay
                    RelayDialResult.Offline -> throw UnreachedException(AccountPairingFailure.HOST_OFFLINE)
                    RelayDialResult.Forbidden -> throw UnreachedException(AccountPairingFailure.WRONG_ACCOUNT)
                    is RelayDialResult.Refused -> {
                        if (result.refusal == RelayRefusal.UNAUTHORIZED) {
                            throw UnreachedException(AccountPairingFailure.WRONG_ACCOUNT)
                        }
                        throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                    }
                    RelayDialResult.PinMismatch, RelayDialResult.Unreachable ->
                        throw UnreachedException(AccountPairingFailure.UNREACHABLE)
                }
            }
        }
    }
}
