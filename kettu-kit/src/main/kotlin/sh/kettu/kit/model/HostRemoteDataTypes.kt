package sh.kettu.kit.model

import kotlinx.serialization.Serializable

// Remote raw file download, archive packaging, host-wide file browsing, port tunnels (`forwards.*`),
// host file inbox (`inbox.status`), and E2EE Cloud Sync (`sync.*`) wire models aligned 1:1 with
// desktop `src/shared/config-sync.ts` and iOS `HostRemoteDataTypes.swift`.

@Serializable
data class RemoteInboxSettings(
    val dir: String? = null,
    val requireConfirm: Boolean = false,
    val minFreeBytes: Long = 512L * 1024L * 1024L,
)

@Serializable
data class ActiveUserForwardTunnel(
    val tunnelId: String,
    val deviceId: String = "",
    val deviceName: String = "",
    val targetHost: String,
    val targetPort: Int,
    val openedAt: Double = 0.0,
    val bytesIn: Long = 0L,
    val bytesOut: Long = 0L,
)

@Serializable
data class DiscoveredLoopbackPort(
    val port: Int,
    val address: String = "127.0.0.1",
    val process: String? = null,
    val label: String? = null,
) {
    val id: String get() = "$address:$port"
}

@Serializable
data class UserForwardsStatus(
    val allowed: Boolean = true,
    val allowLan: Boolean? = null,
    val activeTunnels: List<ActiveUserForwardTunnel> = emptyList(),
)

@Serializable
data class InboxRecentItem(
    val transferId: String = "",
    val fileName: String = "",
    val sizeBytes: Long = 0L,
    val savedPath: String = "",
    val fromDeviceId: String = "",
    val fromDeviceName: String = "",
    val completedAt: Double = 0.0,
)

@Serializable
data class HostInboxStatus(
    val dir: String = "",
    val isDefaultDir: Boolean = true,
    val requireConfirm: Boolean = false,
    val minFreeBytes: Long = 512L * 1024L * 1024L,
    val availableBytes: Long? = null,
    val activeTransfers: Int = 0,
    val recent: List<InboxRecentItem> = emptyList(),
)

// ----------------------------------------------------------------------------
// Host E2EE Cloud Sync (`sync.*`)
// ----------------------------------------------------------------------------

@Serializable
data class HostSyncBackendOption(
    val id: String,
    val name: String = "",
    val kind: String = "",
    val pluginId: String? = null,
    val description: String? = null,
    val requiresPro: Boolean = false,
)

@Serializable
data class HostSyncOnlinePeer(
    val hostId: String,
    val name: String = "",
    val platform: String = "",
)

@Serializable
data class HostSyncPendingApproval(
    val id: String,
    /** `mcp_server`, `mcp_stdio`, `native_plugin`, `workflow`, or a future kind string. */
    val kind: String,
    val domain: String,
    val itemId: String,
    val sourceDevice: String? = null,
    val summary: String = "",
    val command: String? = null,
    val args: List<String>? = null,
    val permissions: List<String>? = null,
    val checksum: String = "",
    val status: String = "pending",
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val decidedAt: Double? = null,
) {
    val fullCommandLine: String?
        get() {
            val cmd = command?.takeIf { it.isNotEmpty() } ?: return null
            return if (!args.isNullOrEmpty()) (listOf(cmd) + args).joinToString(" ") else cmd
        }
}

@Serializable
data class HostSyncConflict(
    val id: String,
    val domain: String,
    val itemId: String,
    val title: String,
    val detectedAt: Double = 0.0,
    val localUpdatedAt: Double = 0.0,
    val remoteUpdatedAt: Double = 0.0,
    val localDeviceName: String = "",
    val remoteDeviceName: String = "",
    val localPreview: String = "",
    val remotePreview: String = "",
)

@Serializable
data class HostSyncKeyHandoffRequest(
    val requestId: String,
    /** `incoming` or `outgoing`. */
    val direction: String,
    val peerDeviceId: String,
    val peerDeviceName: String,
    val viaLabel: String = "",
    val sasCode: String,
    val createdAt: Double = 0.0,
    val expiresAt: Double = 0.0,
    /** `pending`, `approved`, `rejected`, `expired`, `completed`, or `failed`. */
    val status: String = "pending",
    val error: String? = null,
) {
    /** True when another device requested the sync key from this host. */
    val isIncoming: Boolean get() = direction == "incoming"

    /** True when this host requested the sync key from a paired peer computer. */
    val isOutgoing: Boolean get() = direction == "outgoing"
}

@Serializable
data class HostConfigSyncState(
    val enabled: Boolean = false,
    val status: String = "disabled",
    val plan: String = "free",
    val cloudOff: Boolean = false,
    val keyInitialized: Boolean = false,
    val keyFingerprint: String? = null,
    val lastSyncAt: Double? = null,
    val vaultGeneration: Int = 0,
    val objectCount: Int = 0,
    val syncedDomainCount: Int = 0,
    val usedBytes: Long = 0L,
    val quotaBytes: Long? = null,
    val coreDomains: Map<String, Boolean> = emptyMap(),
    val optionalDomains: Map<String, Boolean> = emptyMap(),
    val backendId: String = "kettu-cloud",
    val availableBackends: List<HostSyncBackendOption> = emptyList(),
    val relayPushEnabled: Boolean = false,
    val autoTrustPairedKeyHandoff: Boolean? = null,
    val requireExecutableGate: Boolean? = null,
    val pendingApprovals: List<HostSyncPendingApproval> = emptyList(),
    val conflicts: List<HostSyncConflict> = emptyList(),
    val handoff: HostSyncKeyHandoffRequest? = null,
    val onlinePeers: List<HostSyncOnlinePeer> = emptyList(),
    val error: String? = null,
) {
    val effectiveAutoTrustHandoff: Boolean get() = autoTrustPairedKeyHandoff ?: true
    val effectiveRequireExecutableGate: Boolean get() = requireExecutableGate ?: false

    /** Pending approval items still awaiting a decision. */
    val activePendingApprovals: List<HostSyncPendingApproval>
        get() = pendingApprovals.filter { it.status == "pending" }

    /** Active pending key handoff waiting for user confirmation. */
    val activeHandoff: HostSyncKeyHandoffRequest?
        get() = handoff?.takeIf { it.status == "pending" }

    /** Total items waiting for local review on this computer. */
    val pendingAttentionCount: Int
        get() = activePendingApprovals.size + conflicts.size + if (activeHandoff != null) 1 else 0
}

/** `file.read` chunk response. */
data class RawFileRead(
    val name: String,
    val size: Long,
    val mimeType: String,
    val offset: Long,
    val length: Int,
    val bytes: ByteArray,
    val mtimeMs: Double? = null,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is RawFileRead) return false
        return name == other.name &&
            size == other.size &&
            mimeType == other.mimeType &&
            offset == other.offset &&
            length == other.length &&
            mtimeMs == other.mtimeMs &&
            bytes.contentEquals(other.bytes)
    }

    override fun hashCode(): Int {
        var result = name.hashCode()
        result = 31 * result + size.hashCode()
        result = 31 * result + mimeType.hashCode()
        result = 31 * result + offset.hashCode()
        result = 31 * result + length
        result = 31 * result + bytes.contentHashCode()
        result = 31 * result + (mtimeMs?.hashCode() ?: 0)
        return result
    }
}

/** `file.archive` streamed ZIP response. */
data class FileArchiveResult(
    val filename: String,
    val bytes: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is FileArchiveResult) return false
        return filename == other.filename && bytes.contentEquals(other.bytes)
    }

    override fun hashCode(): Int = 31 * filename.hashCode() + bytes.contentHashCode()
}

@Serializable
data class HostFsRoot(
    val id: String? = null,
    val label: String,
    val path: String,
    val kind: String = "folder",
) {
    /** Stable identity key for UI selection and lists; falls back to [path] when hosts omit `id`. */
    val stableId: String get() = id?.takeIf { it.isNotBlank() } ?: path
}

@Serializable
data class HostFsRootsResult(
    val roots: List<HostFsRoot> = emptyList(),
    val home: String = "",
    val sep: String = "",
    val platform: String = "",
    val separator: String = "/",
) {
    /** Path separator reported by the host (`sep`, falling back to legacy `separator`). */
    val effectiveSeparator: String get() = sep.ifBlank { separator.ifBlank { "/" } }
}

@Serializable
data class HostFsEntry(
    val name: String,
    val path: String,
    val kind: String = "file",
    val targetKind: String? = null,
    val size: Long = 0L,
    val mtimeMs: Double = 0.0,
    val hidden: Boolean = false,
) {
    val isDirectory: Boolean get() = kind == "dir" || (kind == "symlink" && targetKind == "dir")
}

@Serializable
data class HostFsListDirResult(
    val path: String,
    val parent: String? = null,
    val entries: List<HostFsEntry> = emptyList(),
    val truncated: Boolean = false,
)

/** Result of `fs.write` (`FileWritten`): the saved file's new SHA-256 [version] and byte [size]. */
@Serializable
data class HostFsWriteResult(
    val version: String,
    val size: Long,
    val path: String? = null,
)
