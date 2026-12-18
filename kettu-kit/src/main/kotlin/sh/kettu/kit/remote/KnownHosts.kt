// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import sh.kettu.kit.core.KettuJson
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Base64

/** 标准 Base64 字节数组序列化器，与 iOS `JSONEncoder`/`JSONDecoder` 的 `Data` 编码格式兼容。 */
object Base64ByteArraySerializer : KSerializer<ByteArray> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("Base64ByteArray", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ByteArray) {
        encoder.encodeString(Base64.getEncoder().encodeToString(value))
    }

    override fun deserialize(decoder: Decoder): ByteArray =
        Base64.getDecoder().decode(decoder.decodeString())
}

/**
 * Per-host relay route override controlling how this device chooses among the host's relays:
 * - [FOLLOW] (default): follow the host's advertised routing policy (or auto for legacy hosts);
 * - [AUTO]: pick the best reachable relay automatically by RTT + stability score;
 * - [PREFER_OFFICIAL]: prioritize paid Official Relay nodes (with failover to remaining tiers);
 * - [PREFER_COMMUNITY]: prioritize Community Sponsored Pool nodes (with failover);
 * - [PreferOwn]: prioritize a specific self-hosted relay origin (with failover);
 * - [OWN] / [OFFICIAL]: legacy aliases preserved cleanly for backward compatibility.
 */
@Serializable(with = HostRelayPreferenceSerializer::class)
sealed class HostRelayPreference {
    abstract val rawValue: String

    data object FOLLOW : HostRelayPreference() {
        override val rawValue: String = "follow"
    }

    data object AUTO : HostRelayPreference() {
        override val rawValue: String = "auto"
    }

    data object PREFER_OFFICIAL : HostRelayPreference() {
        override val rawValue: String = "prefer:official"
    }

    data object PREFER_COMMUNITY : HostRelayPreference() {
        override val rawValue: String = "prefer:community"
    }

    data class PreferOwn(val origin: String) : HostRelayPreference() {
        override val rawValue: String = "prefer:own:$origin"
    }

    /** Legacy preference preferring self-hosted relays over cloud relays. */
    data object OWN : HostRelayPreference() {
        override val rawValue: String = "own"
    }

    /** Legacy preference preferring cloud relays over self-hosted relays. */
    data object OFFICIAL : HostRelayPreference() {
        override val rawValue: String = "official"
    }

    /** True when this preference explicitly targets a preferred tier/origin rather than follow/auto. */
    val isPreferOverride: Boolean
        get() = this == PREFER_OFFICIAL ||
            this == PREFER_COMMUNITY ||
            this is PreferOwn ||
            this == OWN ||
            this == OFFICIAL

    companion object {
        fun fromRawValue(value: String?): HostRelayPreference {
            val trimmed = value?.trim() ?: return FOLLOW
            return when {
                trimmed == "follow" -> FOLLOW
                trimmed == "auto" -> AUTO
                trimmed == "prefer:official" -> PREFER_OFFICIAL
                trimmed == "prefer:community" -> PREFER_COMMUNITY
                trimmed == "own" -> OWN
                trimmed == "official" -> OFFICIAL
                trimmed.startsWith("prefer:own:") -> {
                    val origin = Relay.origin(trimmed.removePrefix("prefer:own:"))
                    if (origin != null) PreferOwn(origin) else FOLLOW
                }
                else -> FOLLOW
            }
        }
    }
}

object HostRelayPreferenceSerializer : KSerializer<HostRelayPreference> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("HostRelayPreference", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: HostRelayPreference) {
        encoder.encodeString(value.rawValue)
    }

    override fun deserialize(decoder: Decoder): HostRelayPreference =
        HostRelayPreference.fromRawValue(decoder.decodeString())
}

/**
 * Known Kettu host record storing identity, reachability addresses, relay routing,
 * push verification key, account scope, and per-host relay route preference.
 */
@Serializable
data class KnownHost(
    val name: String,
    /** Host X25519 static public key (32 bytes). */
    @Serializable(with = Base64ByteArraySerializer::class)
    val publicKey: ByteArray,
    /** Direct LAN/VPN addresses announced by the latest welcome. */
    val addresses: List<DirectAddress> = emptyList(),
    /** Host OS platform identifier (e.g. darwin, linux, win32). */
    val platform: String? = null,
    /** Host Kettu version string. */
    val version: String? = null,
    /** Name assigned by the host to this device. */
    val deviceName: String? = null,
    /** True when the host removed this device; stops automatic reconnects until re-paired. */
    val wasRemoved: Boolean = false,
    /** Host relay routing metadata; null for direct-only hosts. */
    val relay: HostRelay? = null,
    /** Most recent relay origin that successfully connected. */
    val lastRelay: String? = null,
    /** Host Ed25519 signing public key used to verify end-to-end push notices. */
    @Serializable(with = Base64ByteArraySerializer::class)
    val signingKey: ByteArray? = null,
    /** Associated Kettu account ID; null for local/own-relay hosts not bound to an account. */
    val accountId: String? = null,
    /** Per-host relay route override (`follow`, `auto`, `prefer:*`, or legacy `own`/`official`); defaults to `follow`. */
    val relayRoutePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
) {
    /** 主机唯一标识：公钥 SHA-256 前 16 字节小写十六进制（与主机端设备 ID 算法一致）。 */
    val id: String
        get() = deviceId(publicKey)

    /** 推送通知中标识该主机的 ID（Ed25519 签名公钥的 Relay hostId）。 */
    val signingId: String?
        get() = signingKey?.let { Relay.hostId(it) }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is KnownHost) return false
        return name == other.name &&
            publicKey.contentEquals(other.publicKey) &&
            addresses == other.addresses &&
            platform == other.platform &&
            version == other.version &&
            deviceName == other.deviceName &&
            wasRemoved == other.wasRemoved &&
            relay == other.relay &&
            lastRelay == other.lastRelay &&
            ((signingKey == null && other.signingKey == null) ||
                (signingKey != null && other.signingKey != null && signingKey.contentEquals(other.signingKey))) &&
            accountId == other.accountId &&
            relayRoutePreference == other.relayRoutePreference
    }

    override fun hashCode(): Int {
        var result = name.hashCode()
        result = 31 * result + publicKey.contentHashCode()
        result = 31 * result + addresses.hashCode()
        result = 31 * result + (platform?.hashCode() ?: 0)
        result = 31 * result + (version?.hashCode() ?: 0)
        result = 31 * result + (deviceName?.hashCode() ?: 0)
        result = 31 * result + wasRemoved.hashCode()
        result = 31 * result + (relay?.hashCode() ?: 0)
        result = 31 * result + (lastRelay?.hashCode() ?: 0)
        result = 31 * result + (signingKey?.contentHashCode() ?: 0)
        result = 31 * result + (accountId?.hashCode() ?: 0)
        result = 31 * result + relayRoutePreference.hashCode()
        return result
    }

    companion object {
        /** 派生密钥对应的主机/设备 ID（SHA-256 前 16 字节小写 hex）。 */
        fun deviceId(publicKey: ByteArray): String =
            HexCodec.encode(CryptoPrimitives.sha256(publicKey).copyOfRange(0, 16))
    }
}

/** 按当前账号折叠隔离后的主机分组视图。 */
data class AccountHostGroups(
    /** 当前登录账号可见的主机列表（含属于当前账号的主机及未绑定账号的本地/自建中继主机）。 */
    val current: List<KnownHost>,
    /** 其他账号下的主机（按账号 ID 折叠隔离，切换回对应账号前默认收起且不混入当前视图）。 */
    val otherAccounts: Map<String, List<KnownHost>>,
)

/**
 * 已知主机持久化仓库：线程安全、原子落盘、支持 [StateFlow] 观察以及按账号折叠隔离。
 */
class KnownHostStore(val file: File) {
    @Serializable
    private data class StoredFile(
        val version: Int = 1,
        val hosts: List<KnownHost> = emptyList(),
    )

    private val lock = Any()
    private val _hostsFlow: MutableStateFlow<List<KnownHost>>

    /** 当前全部已知主机列表（实时响应变更）。 */
    val hostsFlow: StateFlow<List<KnownHost>>
        get() = _hostsFlow.asStateFlow()

    /** 当前全部已知主机快照。 */
    val hosts: List<KnownHost>
        get() = synchronized(lock) { _hostsFlow.value }

    init {
        val loaded = loadFromDisk()
        _hostsFlow = MutableStateFlow(loaded)
    }

    /** 新增或按公钥 ID 覆盖已有主机。 */
    fun syncWorkspace(owner: String, roster: List<KnownHost>) {
        val current = hosts.filter { it.accountId == owner }.associateBy { it.id }
        val desired = roster.map { machine ->
            val known = current[machine.id]
            known?.copy(name = machine.name, relay = machine.relay, wasRemoved = false)
                ?: machine
        }
        if (current.keys.toList() == desired.map { it.id } && desired.all { row ->
                current[row.id]?.let { it.name == row.name && it.relay == row.relay && !it.wasRemoved } == true
            }) return
        update { list ->
            val ids = desired.map { it.id }.toSet()
            list.removeAll { it.accountId == owner || it.id in ids }
            list.addAll(desired)
        }
    }

    fun save(host: KnownHost) {
        update { list ->
            val index = list.indexOfFirst { it.id == host.id }
            if (index >= 0) {
                list[index] = host
            } else {
                list.add(host)
            }
        }
    }

    /** 按主机 ID 删除已知主机。 */
    fun remove(id: String) {
        update { list ->
            list.removeAll { it.id == id }
        }
    }

    /** 移除某个账号下的全部主机（例如清除旧账号本地缓存时使用）。 */
    fun removeAccount(accountId: String) {
        update { list ->
            list.removeAll { it.accountId == accountId }
        }
    }

    /** 返回属于指定账号（或无账号绑定）的可见主机列表。 */
    fun hostsForAccount(accountId: String?): List<KnownHost> = hosts.filter { host ->
        host.accountId == null || (accountId != null && host.accountId == accountId)
    }

    /** 将全部主机按 `accountId` 分组（`null` 键表示本地/无账号绑定主机）。 */
    fun groupedByAccount(): Map<String?, List<KnownHost>> = hosts.groupBy { it.accountId }

    /**
     * 按当前登录账号生成折叠隔离分组：
     * - [AccountHostGroups.current]：当前账号主机 + 本地直连/自建中继主机（`accountId == null`）
     * - [AccountHostGroups.otherAccounts]：其他非当前账号的主机，按账号 ID 折叠隔离
     */
    fun accountGroups(currentAccountId: String?): AccountHostGroups {
        val current = ArrayList<KnownHost>()
        val others = LinkedHashMap<String, MutableList<KnownHost>>()
        for (host in hosts) {
            val owner = host.accountId
            if (owner == null || owner == currentAccountId) {
                current.add(host)
            } else {
                others.getOrPut(owner) { ArrayList() }.add(host)
            }
        }
        return AccountHostGroups(current = current, otherAccounts = others)
    }

    private fun update(change: (MutableList<KnownHost>) -> Unit) {
        synchronized(lock) {
            val next = _hostsFlow.value.toMutableList()
            change(next)
            writeToDisk(next)
            _hostsFlow.value = next.toList()
        }
    }

    private fun loadFromDisk(): List<KnownHost> {
        if (!file.exists()) return emptyList()
        return try {
            val text = file.readText(Charsets.UTF_8)
            KettuJson.decodeFromString(StoredFile.serializer(), text).hosts
        } catch (_: Exception) {
            // 文件损坏时退回空列表，不阻塞应用启动（与 iOS 行为一致）。
            emptyList()
        }
    }

    private fun writeToDisk(list: List<KnownHost>) {
        file.parentFile?.mkdirs()
        val encoded = KettuJson.encodeToString(StoredFile.serializer(), StoredFile(version = 1, hosts = list))
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(encoded, Charsets.UTF_8)
        try {
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (_: Exception) {
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }
    }
}
