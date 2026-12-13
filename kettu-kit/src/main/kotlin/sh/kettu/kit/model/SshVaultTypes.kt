package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import kotlin.math.roundToInt

// Full Managed SSH vault, credentials, host-key probe, port forwards, and audit log wire types
// matching desktop `src/shared/ssh-vault.ts`. Reuses `SshServerTier`, `SshAccessLevel`, and
// `SshAccessLease` from `SshSessionTypes.kt`.

@Serializable(with = SshAuthTypeSerializer::class)
enum class SshAuthType(val rawValue: String) {
    MANAGED_KEY("managed_key"),
    MANAGED_PASSWORD("managed_password"),
    KEY_FILE("key_file"),
    SSH_AGENT("ssh_agent");

    companion object {
        fun fromRaw(raw: String?): SshAuthType =
            entries.firstOrNull { it.rawValue == raw } ?: MANAGED_KEY
    }
}

private object SshAuthTypeSerializer : KSerializer<SshAuthType> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("SshAuthType", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: SshAuthType) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): SshAuthType =
        SshAuthType.fromRaw(decoder.decodeString())
}

@Serializable(with = SshAgentProviderSerializer::class)
enum class SshAgentProvider(val rawValue: String) {
    ONE_PASSWORD("1password"),
    SYSTEM("system"),
    CUSTOM("custom");

    companion object {
        fun fromRaw(raw: String?): SshAgentProvider =
            entries.firstOrNull { it.rawValue == raw } ?: ONE_PASSWORD
    }
}

private object SshAgentProviderSerializer : KSerializer<SshAgentProvider> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("SshAgentProvider", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: SshAgentProvider) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): SshAgentProvider =
        SshAgentProvider.fromRaw(decoder.decodeString())
}

@Serializable
data class SshHostKey(
    val algorithm: String,
    val fingerprint: String,
    val verifiedAt: Double = 0.0,
)

@Serializable
data class SshCredentialMeta(
    val id: String,
    val name: String = "",
    val authType: SshAuthType = SshAuthType.MANAGED_KEY,
    val keyAlgorithm: String? = null,
    val keyFingerprint: String? = null,
    val hasPassphrase: Boolean? = null,
    val keyFilePath: String? = null,
    val agentProvider: SshAgentProvider? = null,
    val agentSocketPath: String? = null,
    val agentPublicKey: String? = null,
    val updatedAt: Double = 0.0,
    val deletedAt: Double? = null,
)

@Serializable
data class SshVaultServer(
    val id: String,
    val alias: String = "",
    val host: String = "",
    val port: Int = 22,
    val username: String = "",
    val groups: List<String> = emptyList(),
    val tier: SshServerTier = SshServerTier.STANDARD,
    val note: String = "",
    val jumpServerId: String? = null,
    val credentialId: String? = null,
    val hostKey: SshHostKey? = null,
    val updatedAt: Double = 0.0,
    val deletedAt: Double? = null,
) {
    val endpoint: String
        get() = if (port == 22) "$username@$host" else "$username@$host:$port"
}

@Serializable
data class SshVaultFullSnapshot(
    val enabled: Boolean = false,
    val servers: List<SshVaultServer> = emptyList(),
    val credentials: List<SshCredentialMeta> = emptyList(),
    val plainTextSecrets: Boolean = false,
) {
    val activeServers: List<SshVaultServer>
        get() = servers.filter { it.deletedAt == null }

    val activeCredentials: List<SshCredentialMeta>
        get() = credentials.filter { it.deletedAt == null }

    companion object {
        val EMPTY = SshVaultFullSnapshot()
    }
}

data class SshServerUpsertInput(
    val id: String? = null,
    val alias: String,
    val host: String,
    val port: Int = 22,
    val username: String,
    val groups: List<String> = emptyList(),
    val tier: SshServerTier = SshServerTier.STANDARD,
    val note: String = "",
    val jumpServerId: String? = null,
    val credentialId: String? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        id?.let { put("id", it) }
        put("alias", alias)
        put("host", host)
        put("port", port)
        put("username", username)
        put("groups", JsonArray(groups.map { JsonPrimitive(it) }))
        put("tier", tier.rawValue)
        put("note", note)
        put("jumpServerId", jumpServerId?.let { JsonPrimitive(it) } ?: JsonNull)
        put("credentialId", credentialId?.let { JsonPrimitive(it) } ?: JsonNull)
    }
}

data class SshCredentialUpsertInput(
    val id: String? = null,
    val name: String,
    val authType: SshAuthType = SshAuthType.MANAGED_KEY,
    val privateKey: String? = null,
    val passphrase: String? = null,
    val password: String? = null,
    val keyFilePath: String? = null,
    val agentProvider: SshAgentProvider? = null,
    val agentSocketPath: String? = null,
    val agentPublicKey: String? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        id?.let { put("id", it) }
        put("name", name)
        put("authType", authType.rawValue)
        if (!privateKey.isNullOrEmpty()) put("privateKey", privateKey)
        if (!passphrase.isNullOrEmpty()) put("passphrase", passphrase)
        if (!password.isNullOrEmpty()) put("password", password)
        if (!keyFilePath.isNullOrEmpty()) put("keyFilePath", keyFilePath)
        agentProvider?.let { put("agentProvider", it.rawValue) }
        if (!agentSocketPath.isNullOrEmpty()) put("agentSocketPath", agentSocketPath)
        if (!agentPublicKey.isNullOrEmpty()) put("agentPublicKey", agentPublicKey)
    }
}

@Serializable
data class SshTrustHostKeyEntry(
    val serverId: String,
    val algorithm: String,
    val fingerprint: String,
)

@Serializable(with = SshAuditActionSerializer::class)
enum class SshAuditAction(val rawValue: String) {
    GRANT("grant"),
    REVOKE("revoke"),
    READ_FILE("read_file"),
    EXEC("exec"),
    LIST_PORTS("list_ports"),
    PORT_FORWARD("port_forward"),
    BLOCKED("blocked");

    companion object {
        fun fromRaw(raw: String?): SshAuditAction =
            entries.firstOrNull { it.rawValue == raw } ?: EXEC
    }
}

private object SshAuditActionSerializer : KSerializer<SshAuditAction> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("SshAuditAction", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: SshAuditAction) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): SshAuditAction =
        SshAuditAction.fromRaw(decoder.decodeString())
}

@Serializable(with = SshAuditRecordSerializer::class)
data class SshAuditRecord(
    val id: String,
    val timestamp: Double = 0.0,
    val hostName: String = "",
    val sessionId: String = "",
    val agentName: String = "",
    val action: SshAuditAction = SshAuditAction.EXEC,
    val servers: List<String> = emptyList(),
    val tier: SshServerTier? = null,
    val command: String? = null,
    val path: String? = null,
    val summary: String = "",
    val exitCodes: Map<String, Int?>? = null,
    val approvedByDevice: String? = null,
    val ok: Boolean = true,
)

private object SshAuditRecordSerializer : KSerializer<SshAuditRecord> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SshAuditRecord")

    override fun serialize(encoder: Encoder, value: SshAuditRecord) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SshAuditRecord only supports JSON encoding")
        val obj = buildJsonObject {
            put("id", value.id)
            put("timestamp", value.timestamp)
            put("hostName", value.hostName)
            put("sessionId", value.sessionId)
            put("agentName", value.agentName)
            put("action", value.action.rawValue)
            put("servers", JsonArray(value.servers.map { JsonPrimitive(it) }))
            value.tier?.let { put("tier", it.rawValue) }
            value.command?.let { put("command", it) }
            value.path?.let { put("path", it) }
            put("summary", value.summary)
            value.exitCodes?.let { codes ->
                put(
                    "exitCodes",
                    buildJsonObject {
                        codes.forEach { (k, v) -> put(k, v?.let { JsonPrimitive(it) } ?: JsonNull) }
                    },
                )
            }
            value.approvedByDevice?.let { put("approvedByDevice", it) }
            put("ok", value.ok)
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SshAuditRecord {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SshAuditRecord only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SshAuditRecord must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("SshAuditRecord missing id")
        val servers = (obj["servers"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            ?: emptyList()
        val exitCodes = (obj["exitCodes"] as? JsonObject)?.mapValues { (_, v) ->
            val p = v as? JsonPrimitive
            if (p == null || p is JsonNull) null else p.content.toIntOrNull()
        }
        return SshAuditRecord(
            id = id,
            timestamp = obj.double("timestamp") ?: 0.0,
            hostName = obj.str("hostName") ?: "",
            sessionId = obj.str("sessionId") ?: "",
            agentName = obj.str("agentName") ?: "",
            action = SshAuditAction.fromRaw(obj.str("action")),
            servers = servers,
            tier = obj.str("tier")?.let { SshServerTier.fromRaw(it) },
            command = obj.str("command"),
            path = obj.str("path"),
            summary = obj.str("summary") ?: "",
            exitCodes = exitCodes,
            approvedByDevice = obj.str("approvedByDevice"),
            ok = obj.bool("ok") ?: true,
        )
    }
}

data class SshAuditQuery(
    val action: SshAuditAction? = null,
    val query: String? = null,
    val limit: Int? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        action?.let { put("action", it.rawValue) }
        if (!query.isNullOrEmpty()) put("query", query)
        limit?.let { put("limit", it) }
    }
}

@Serializable(with = SshProbeStatusSerializer::class)
enum class SshProbeStatus(val rawValue: String) {
    VERIFIED("verified"),
    NEW_FINGERPRINT("new_fingerprint"),
    MISMATCH("mismatch"),
    ERROR("error");

    companion object {
        fun fromRaw(raw: String?): SshProbeStatus =
            entries.firstOrNull { it.rawValue == raw } ?: ERROR
    }
}

private object SshProbeStatusSerializer : KSerializer<SshProbeStatus> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("SshProbeStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: SshProbeStatus) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): SshProbeStatus =
        SshProbeStatus.fromRaw(decoder.decodeString())
}

@Serializable(with = SshProbeResultSerializer::class)
data class SshProbeResult(
    val serverId: String,
    val alias: String = "",
    val host: String = "",
    val port: Int = 22,
    val username: String = "",
    val jumpAlias: String? = null,
    val status: SshProbeStatus = SshProbeStatus.ERROR,
    val algorithm: String? = null,
    val fingerprint: String? = null,
    val expectedAlgorithm: String? = null,
    val expectedFingerprint: String? = null,
    val latencyMs: Int? = null,
    val error: String? = null,
)

private object SshProbeResultSerializer : KSerializer<SshProbeResult> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SshProbeResult")

    override fun serialize(encoder: Encoder, value: SshProbeResult) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SshProbeResult only supports JSON encoding")
        val obj = buildJsonObject {
            put("serverId", value.serverId)
            put("alias", value.alias)
            put("host", value.host)
            put("port", value.port)
            put("username", value.username)
            value.jumpAlias?.let { put("jumpAlias", it) }
            put("status", value.status.rawValue)
            value.algorithm?.let { put("algorithm", it) }
            value.fingerprint?.let { put("fingerprint", it) }
            value.expectedAlgorithm?.let { put("expectedAlgorithm", it) }
            value.expectedFingerprint?.let { put("expectedFingerprint", it) }
            value.latencyMs?.let { put("latencyMs", it) }
            value.error?.let { put("error", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SshProbeResult {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SshProbeResult only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SshProbeResult must be a JSON object")
        val serverId = obj.str("serverId") ?: throw SerializationException("SshProbeResult missing serverId")
        val latency = obj.int("latencyMs") ?: obj.double("latencyMs")?.roundToInt()
        return SshProbeResult(
            serverId = serverId,
            alias = obj.str("alias") ?: "",
            host = obj.str("host") ?: "",
            port = obj.int("port") ?: 22,
            username = obj.str("username") ?: "",
            jumpAlias = obj.str("jumpAlias"),
            status = SshProbeStatus.fromRaw(obj.str("status")),
            algorithm = obj.str("algorithm"),
            fingerprint = obj.str("fingerprint"),
            expectedAlgorithm = obj.str("expectedAlgorithm"),
            expectedFingerprint = obj.str("expectedFingerprint"),
            latencyMs = latency,
            error = obj.str("error"),
        )
    }
}

@Serializable
data class SshPortForward(
    val id: String,
    val sessionId: String = "",
    val serverId: String = "",
    val serverAlias: String = "",
    val remoteHost: String = "127.0.0.1",
    val remotePort: Int = 0,
    val localHost: String = "127.0.0.1",
    val localPort: Int = 0,
    val previewUrl: String = "",
    val createdAt: Double = 0.0,
)
