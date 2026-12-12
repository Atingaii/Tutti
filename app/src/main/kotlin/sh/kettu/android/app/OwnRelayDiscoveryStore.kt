package cn.sparkon.tutti.app

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import sh.kettu.kit.remote.HostRelay
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.SecretStore

/** 本机加密保存的自建中继发现配置非敏感摘要（供 UI 展示，永不包含完整访问密钥）。 */
data class OwnRelayDiscoverySummary(
    val url: String,
    val pinned: Boolean,
    val keyEnd: String,
) {
    /** 用于界面展示的自建中继主机名（host 或 host:port）。 */
    val displayName: String
        get() = OwnRelay.name(url)
}

/** 保存自建中继发现链接时的校验或存储错误类型。 */
enum class OwnRelayDiscoveryInputError {
    /** 输入为空或不是合法的自建中继分享链接。 */
    INVALID_LINK,

    /** 链接缺少访问密钥（`#key=...`）。 */
    MISSING_KEY,

    /** 地址属于 Kettu 官方域名，不能作为自建中继使用。 */
    KETTU_DOMAIN,

    /** 非本机回环地址不允许使用明文 HTTP。 */
    INSECURE_HTTP,

    /** 非 HTTPS 地址不允许附带证书 SPKI Pin。 */
    INVALID_PIN,

    /** 硬件安全存储写入失败。 */
    STORAGE_FAILED,
}

/** 解析并加密保存自建中继发现链接的执行结果。 */
sealed class SaveOwnRelayDiscoveryResult {
    data class Saved(val summary: OwnRelayDiscoverySummary) : SaveOwnRelayDiscoveryResult()
    data class Failed(val error: OwnRelayDiscoveryInputError) : SaveOwnRelayDiscoveryResult()
}

/**
 * 自建中继免账号发现配置的安全持久化仓库：
 * - 所有凭据（`url`、`key`、`pin`）仅经 [SecretStore]（AndroidKeyStore AES-256-GCM）加密存储；
 * - 严禁落明文 SharedPreferences，也绝不在摘要或日志中暴露完整访问密钥；
 * - 读写两端均执行严格的地址、密钥与证书 Pin 校验。
 */
class OwnRelayDiscoveryStore(
    private val secrets: SecretStore,
) {
    @Serializable
    private data class StoredConfig(
        val url: String,
        val key: String,
        val pin: String? = null,
    )

    private val lock = Any()
    private val json = Json { ignoreUnknownKeys = true; isLenient = false }

    /** 解析、校验并加密持久化自建中继分享链接，返回非敏感摘要或结构化错误。 */
    fun save(rawLink: String): SaveOwnRelayDiscoveryResult = synchronized(lock) {
        val trimmed = rawLink.trim()
        if (trimmed.isEmpty()) {
            return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INVALID_LINK)
        }
        val parsed = OwnRelay.parse(trimmed)
        if (parsed == null) {
            // 对 URL 合法但片段有问题或地址属于官方域名/明文 HTTP 的情况给出更准确的错误归因。
            val addressPart = trimmed.substringBefore('#')
            val origin = Relay.origin(addressPart)
            if (origin != null) {
                when (OwnRelay.problem(origin)) {
                    OwnRelay.AddressProblem.KETTU ->
                        return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.KETTU_DOMAIN)
                    OwnRelay.AddressProblem.HTTP ->
                        return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INSECURE_HTTP)
                    else -> Unit
                }
            }
            return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INVALID_LINK)
        }
        when (OwnRelay.problem(parsed.url)) {
            OwnRelay.AddressProblem.KETTU ->
                return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.KETTU_DOMAIN)
            OwnRelay.AddressProblem.HTTP ->
                return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INSECURE_HTTP)
            OwnRelay.AddressProblem.ADDRESS ->
                return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INVALID_LINK)
            null -> Unit
        }
        val key = parsed.key?.takeIf { OwnRelay.isAccessKey(it) }
            ?: return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.MISSING_KEY)
        val pin = parsed.pin
        if (pin != null && (!parsed.url.startsWith("https:") || !HostRelay.isPin(pin))) {
            return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.INVALID_PIN)
        }
        val payload = json.encodeToString(StoredConfig(url = parsed.url, key = key, pin = pin))
            .toByteArray(Charsets.UTF_8)
        val writeOk = runCatching {
            secrets.write(payload, SECRET_ACCOUNT)
        }.isSuccess
        if (!writeOk) {
            return@synchronized SaveOwnRelayDiscoveryResult.Failed(OwnRelayDiscoveryInputError.STORAGE_FAILED)
        }
        SaveOwnRelayDiscoveryResult.Saved(toSummary(parsed.url, pin, key))
    }

    /** 解密并读取本机保存的完整自建中继发现链接（供协议层发起 `GET /v1/hosts` 使用）。 */
    fun read(): OwnRelay.Link? = synchronized(lock) {
        val rawBytes = runCatching { secrets.read(SECRET_ACCOUNT) }.getOrNull() ?: return@synchronized null
        val stored = runCatching {
            json.decodeFromString(StoredConfig.serializer(), rawBytes.toString(Charsets.UTF_8))
        }.getOrNull() ?: return@synchronized null
        val origin = Relay.origin(stored.url) ?: return@synchronized null
        if (OwnRelay.problem(origin) != null) return@synchronized null
        if (!OwnRelay.isAccessKey(stored.key)) return@synchronized null
        val pin = stored.pin
        if (pin != null && (!origin.startsWith("https:") || !HostRelay.isPin(pin))) {
            return@synchronized null
        }
        OwnRelay.Link(url = origin, key = stored.key, pin = pin)
    }

    /** 读取不含完整访问密钥的非敏感摘要，供 UI 状态展示。 */
    fun summary(): OwnRelayDiscoverySummary? {
        val link = read() ?: return null
        val key = link.key ?: return null
        return toSummary(link.url, link.pin, key)
    }

    /** 清除安全存储中保存的自建中继发现配置。 */
    fun clear() = synchronized(lock) {
        runCatching { secrets.delete(SECRET_ACCOUNT) }
        Unit
    }

    private fun toSummary(url: String, pin: String?, key: String): OwnRelayDiscoverySummary =
        OwnRelayDiscoverySummary(
            url = url,
            pinned = !pin.isNullOrBlank(),
            keyEnd = key.takeLast(KEY_END_LENGTH),
        )

    companion object {
        internal const val SECRET_ACCOUNT: String = "own-relay-discovery"
        private const val KEY_END_LENGTH: Int = 4
    }
}
