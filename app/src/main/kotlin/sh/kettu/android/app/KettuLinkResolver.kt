package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.ProviderImportLink

/**
 * Lightweight host abstraction used by [resolveKettuLink] so cross-host artifact and session
 * routing can be verified deterministically in unit tests without live channels.
 */
internal interface KettuLinkHostHandle {
    val id: String
    val name: String
    val isOnline: Boolean
    val sessionIds: Set<String>

    /** Returns true when this host currently holds [artifactId] (live or in trash). */
    suspend fun hasArtifact(artifactId: String): Boolean
}

internal class HostModelLinkHandle(private val host: HostModel) : KettuLinkHostHandle {
    override val id: String get() = host.id
    override val name: String get() = host.state.value.name
    override val isOnline: Boolean get() = host.isOnline
    override val sessionIds: Set<String>
        get() = host.state.value.sessions.mapTo(HashSet()) { it.id }

    override suspend fun hasArtifact(artifactId: String): Boolean {
        val live = runCatching { host.client.artifacts(deleted = false) }.getOrNull()
        if (live != null && live.any { it.id == artifactId }) return true
        val deleted = runCatching { host.client.artifacts(deleted = true) }.getOrNull()
        if (deleted != null && deleted.any { it.id == artifactId }) return true
        return false
    }
}

/** Resolution outcome for an incoming or tapped `kettu://` link. */
internal sealed class KettuLinkResolution {
    data class OpenRoute(
        val route: AppRoute,
        val noticeKey: String? = null,
        val noticeArg: String? = null,
    ) : KettuLinkResolution()

    data class Notice(
        val messageKey: String,
        val arg: String? = null,
    ) : KettuLinkResolution()

    data class OpenProviderImport(
        val hostId: String,
        val draft: ProviderImportLink,
        val noticeKey: String? = null,
        val noticeArg: String? = null,
    ) : KettuLinkResolution()
}

/**
 * Resolves a `kettu://` URI against available paired computers.
 *
 * - Prefers [preferredHostId] (for links tapped inside a host-scoped screen), then [hostFilter],
 *   then all other online hosts so artifacts created on another computer or after switching hosts
 *   still open with a clear cross-host notice rather than failing silently.
 * - Produces specific, user-readable notices for invalid paths, offline hosts, missing artifacts,
 *   and other-computer/container mismatches.
 */
internal suspend fun resolveKettuLink(
    rawUri: String,
    hosts: List<KettuLinkHostHandle>,
    preferredHostId: String? = null,
    hostFilter: String? = null,
    otherAccountHostCount: Int = 0,
): KettuLinkResolution {
    val parsed = KettuLink.parse(rawUri)
        ?: return KettuLinkResolution.Notice("Unsupported Kettu link.")

    return when (parsed) {
        is KettuLink.Invalid -> invalidNotice(parsed.reason)
        is KettuLink.Artifact -> resolveArtifactLink(
            link = parsed,
            hosts = hosts,
            preferredHostId = preferredHostId,
            hostFilter = hostFilter,
            otherAccountHostCount = otherAccountHostCount,
        )
        is KettuLink.Session -> resolveSessionLink(
            link = parsed,
            hosts = hosts,
            preferredHostId = preferredHostId,
            hostFilter = hostFilter,
            otherAccountHostCount = otherAccountHostCount,
        )
        is KettuLink.ProviderImport -> resolveProviderImportLink(
            link = parsed,
            hosts = hosts,
            preferredHostId = preferredHostId,
            hostFilter = hostFilter,
        )
    }
}

private fun invalidNotice(reason: KettuLink.InvalidReason): KettuLinkResolution.Notice = when (reason) {
    KettuLink.InvalidReason.INVALID_ARTIFACT_ID,
    KettuLink.InvalidReason.INVALID_ARTIFACT_PLACE,
    -> KettuLinkResolution.Notice("Invalid artifact link.")
    KettuLink.InvalidReason.INVALID_SESSION_ID ->
        KettuLinkResolution.Notice("Invalid session link.")
    KettuLink.InvalidReason.INVALID_PROVIDER_IMPORT ->
        KettuLinkResolution.Notice("Invalid provider import link.")
    KettuLink.InvalidReason.UNKNOWN_ROUTE ->
        KettuLinkResolution.Notice("Unsupported Kettu link.")
}

private fun resolveProviderImportLink(
    link: KettuLink.ProviderImport,
    hosts: List<KettuLinkHostHandle>,
    preferredHostId: String?,
    hostFilter: String?,
): KettuLinkResolution {
    if (hosts.isEmpty()) {
        return KettuLinkResolution.Notice("No computer connected. Pair a computer first to import this provider.")
    }
    val contextHostId = preferredHostId ?: hostFilter
    val preferred = contextHostId?.let { id -> hosts.firstOrNull { it.id == id } }
    val target = when {
        preferred != null && preferred.isOnline -> preferred
        else -> hosts.firstOrNull { it.isOnline } ?: preferred ?: hosts.first()
    }
    if (!target.isOnline) {
        return KettuLinkResolution.Notice(
            messageKey = "%@ is offline. Connect to import this provider.",
            arg = target.name,
        )
    }
    val switched = contextHostId != null && target.id != contextHostId
    return KettuLinkResolution.OpenProviderImport(
        hostId = target.id,
        draft = link.draft,
        noticeKey = if (switched) "Importing on %@" else null,
        noticeArg = if (switched) target.name else null,
    )
}

private suspend fun resolveArtifactLink(
    link: KettuLink.Artifact,
    hosts: List<KettuLinkHostHandle>,
    preferredHostId: String?,
    hostFilter: String?,
    otherAccountHostCount: Int,
): KettuLinkResolution {
    if (hosts.isEmpty()) {
        return KettuLinkResolution.Notice("No computer connected. Pair a computer first to open this artifact.")
    }

    val placePath = link.place?.toPathString()
    val contextHostId = preferredHostId ?: hostFilter
    val preferredHost = contextHostId?.let { target -> hosts.firstOrNull { it.id == target } }

    // Probe the active context host first so same-host links open with zero extra fan-out.
    if (preferredHost != null && preferredHost.isOnline) {
        if (probeArtifactSafely(preferredHost, link.artifactId)) {
            return KettuLinkResolution.OpenRoute(
                route = AppRoute.Artifact(
                    hostId = preferredHost.id,
                    artifactId = link.artifactId,
                    initialPlace = placePath,
                ),
            )
        }
    }

    val otherOnline = hosts.filter { it.isOnline && it.id != preferredHost?.id }
    val matchedOther = if (otherOnline.isNotEmpty()) {
        coroutineScope {
            otherOnline.map { candidate ->
                async {
                    if (probeArtifactSafely(candidate, link.artifactId)) candidate else null
                }
            }.awaitAll().firstOrNull { it != null }
        }
    } else {
        null
    }

    if (matchedOther != null) {
        val showSwitchNotice = contextHostId != null && matchedOther.id != contextHostId
        return KettuLinkResolution.OpenRoute(
            route = AppRoute.Artifact(
                hostId = matchedOther.id,
                artifactId = link.artifactId,
                initialPlace = placePath,
            ),
            noticeKey = if (showSwitchNotice) "Opened artifact from %@" else null,
            noticeArg = if (showSwitchNotice) matchedOther.name else null,
        )
    }

    val anyOnline = hosts.any { it.isOnline }
    val anyOffline = hosts.any { !it.isOnline }

    if (preferredHost != null && !preferredHost.isOnline) {
        return KettuLinkResolution.Notice(
            messageKey = "%@ is offline. Connect to open this artifact.",
            arg = preferredHost.name,
        )
    }
    if (!anyOnline) {
        return KettuLinkResolution.Notice("All computers are offline. Connect a computer to open this artifact.")
    }
    if (anyOffline) {
        return KettuLinkResolution.Notice("Artifact not found on connected computers. Some computers are offline.")
    }
    if (otherAccountHostCount > 0) {
        return KettuLinkResolution.Notice(
            "Artifact not found on connected computers. It may belong to another computer or have been deleted.",
        )
    }
    if (hosts.size == 1) {
        return KettuLinkResolution.Notice(
            messageKey = "Artifact not found on %@. It may have been deleted or created on another computer.",
            arg = hosts.first().name,
        )
    }
    return KettuLinkResolution.Notice(
        "Artifact not found. It may have been deleted or created on another computer.",
    )
}

private fun resolveSessionLink(
    link: KettuLink.Session,
    hosts: List<KettuLinkHostHandle>,
    preferredHostId: String?,
    hostFilter: String?,
    otherAccountHostCount: Int,
): KettuLinkResolution {
    if (hosts.isEmpty()) {
        return KettuLinkResolution.Notice("No computer connected. Pair a computer first to open this session.")
    }

    val explicitHost = link.hostId?.let { id -> hosts.firstOrNull { it.id == id } }
    if (link.hostId != null && explicitHost == null) {
        return KettuLinkResolution.Notice(
            "Session not found. Its computer is not paired on this device.",
        )
    }

    val contextHostId = link.hostId ?: preferredHostId ?: hostFilter
    val ordered = buildList {
        if (explicitHost != null) {
            add(explicitHost)
        } else {
            contextHostId?.let { id -> hosts.firstOrNull { it.id == id }?.let(::add) }
            hosts.filter { it.id != contextHostId }.forEach(::add)
        }
    }

    val matched = ordered.firstOrNull { link.sessionId in it.sessionIds }
    if (matched != null) {
        val showSwitchNotice = contextHostId != null && matched.id != contextHostId
        return KettuLinkResolution.OpenRoute(
            route = AppRoute.Session(SessionRef(matched.id, link.sessionId)),
            noticeKey = if (showSwitchNotice) "Opened session from %@" else null,
            noticeArg = if (showSwitchNotice) matched.name else null,
        )
    }

    if (explicitHost != null && !explicitHost.isOnline) {
        return KettuLinkResolution.Notice(
            messageKey = "%@ is offline. Connect to open this session.",
            arg = explicitHost.name,
        )
    }
    val preferredHost = contextHostId?.let { id -> hosts.firstOrNull { it.id == id } }
    if (preferredHost != null && !preferredHost.isOnline) {
        return KettuLinkResolution.Notice(
            messageKey = "%@ is offline. Connect to open this session.",
            arg = preferredHost.name,
        )
    }
    if (hosts.none { it.isOnline }) {
        return KettuLinkResolution.Notice("All computers are offline. Connect a computer to open this session.")
    }
    if (hosts.any { !it.isOnline } || otherAccountHostCount > 0) {
        return KettuLinkResolution.Notice(
            "Session not found on connected computers. It may belong to another computer or have been deleted.",
        )
    }
    return KettuLinkResolution.Notice("Session not found. It may have been deleted or created on another computer.")
}

private suspend fun probeArtifactSafely(host: KettuLinkHostHandle, artifactId: String): Boolean =
    try {
        host.hasArtifact(artifactId)
    } catch (e: CancellationException) {
        throw e
    } catch (_: Throwable) {
        false
    }
