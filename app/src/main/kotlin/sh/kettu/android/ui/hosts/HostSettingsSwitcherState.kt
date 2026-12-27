package cn.sparkon.tutti.ui.hosts

import cn.sparkon.tutti.ui.common.HostLinkVisual

/** Minimal snapshot of a paired computer used to resolve Host Settings switching state. */
internal data class HostSettingsCandidate(
    val hostId: String,
    val name: String,
    val platform: String?,
    val linkVisual: HostLinkVisual,
)

/** One computer entry rendered inside the Host Settings computer switcher sheet. */
internal data class HostSettingsChoice(
    val hostId: String,
    val name: String,
    val platform: String?,
    val linkVisual: HostLinkVisual,
    val selected: Boolean,
) {
    /** Only online computers can serve or persist remote settings RPCs. */
    val online: Boolean
        get() = linkVisual == HostLinkVisual.Online

    /** Offline or still-connecting computers stay listed for context but cannot be selected. */
    val selectable: Boolean
        get() = online

    /** Localization key explaining why this computer cannot be chosen, or null when selectable. */
    val disabledReasonKey: String?
        get() = when (linkVisual) {
            HostLinkVisual.Online -> null
            HostLinkVisual.Connecting,
            HostLinkVisual.Reconnecting,
            -> "Connecting… — wait for connection to view or change its settings"
            HostLinkVisual.Offline,
            HostLinkVisual.Failed,
            -> "Offline — connect this computer to view or change its settings"
        }
}

/** Availability state of the computer currently selected in Host Settings. */
internal enum class HostSettingsActiveStatus {
    ONLINE,
    OFFLINE,
    REMOVED,
}

/** Resolved switcher visibility, current host availability, and picker rows for Host Settings. */
internal data class HostSettingsTargetResolution(
    val activeHostId: String,
    val status: HostSettingsActiveStatus,
    val canSwitchHost: Boolean,
    val hasOtherOnlineHost: Boolean,
    val choices: List<HostSettingsChoice>,
)

/**
 * Resolves the active computer status and switcher choices for Host Settings.
 *
 * Keeps a single paired computer non-clickable (no switcher affordance), exposes the switcher
 * whenever multiple computers exist (or the active computer was removed while others remain),
 * and marks non-online computers as non-selectable with an explicit reason.
 */
internal fun resolveHostSettingsTarget(
    activeHostId: String,
    hosts: List<HostSettingsCandidate>,
): HostSettingsTargetResolution {
    val active = hosts.firstOrNull { it.hostId == activeHostId }
    val status = when {
        active == null -> HostSettingsActiveStatus.REMOVED
        active.linkVisual == HostLinkVisual.Online -> HostSettingsActiveStatus.ONLINE
        else -> HostSettingsActiveStatus.OFFLINE
    }
    val canSwitchHost = hosts.size > 1 || (active == null && hosts.isNotEmpty())
    val hasOtherOnlineHost = hosts.any { it.hostId != activeHostId && it.linkVisual == HostLinkVisual.Online }
    val choices = hosts.map { candidate ->
        HostSettingsChoice(
            hostId = candidate.hostId,
            name = candidate.name,
            platform = candidate.platform,
            linkVisual = candidate.linkVisual,
            selected = candidate.hostId == activeHostId,
        )
    }
    return HostSettingsTargetResolution(
        activeHostId = activeHostId,
        status = status,
        canSwitchHost = canSwitchHost,
        hasOtherOnlineHost = hasOtherOnlineHost,
        choices = choices,
    )
}

/**
 * Guards asynchronous reads and writes in Host Settings against stale completions after the user
 * switches computers or triggers a newer reload.
 */
internal class HostSettingsRequestGuard(initialHostId: String) {
    /** Token bound to one host epoch and one reload attempt. */
    data class LoadTicket(
        val hostId: String,
        val epoch: Long,
        val loadSeq: Long,
    )

    /** Token bound to one host epoch for a settings mutation or action. */
    data class SaveTicket(
        val hostId: String,
        val epoch: Long,
    )

    var activeHostId: String = initialHostId
        private set

    var epoch: Long = 1L
        private set

    private var latestLoadSeq: Long = 0L

    /**
     * Switches the active computer to [nextHostId], invalidating every in-flight read and write
     * started for any previous computer epoch.
     */
    fun switchTo(nextHostId: String): Boolean {
        if (nextHostId == activeHostId) return false
        activeHostId = nextHostId
        epoch += 1L
        latestLoadSeq = 0L
        return true
    }

    /** Begins a reload for the current computer, superseding earlier loads on the same epoch. */
    fun beginLoad(): LoadTicket {
        latestLoadSeq += 1L
        return LoadTicket(hostId = activeHostId, epoch = epoch, loadSeq = latestLoadSeq)
    }

    /** Returns true only while [ticket] still represents the active computer and latest reload. */
    fun isCurrentLoad(ticket: LoadTicket): Boolean =
        ticket.hostId == activeHostId &&
            ticket.epoch == epoch &&
            ticket.loadSeq == latestLoadSeq

    /** Captures the active computer epoch before launching a settings mutation RPC. */
    fun beginSave(): SaveTicket = SaveTicket(hostId = activeHostId, epoch = epoch)

    /** Returns true only while [ticket] still belongs to the currently displayed computer epoch. */
    fun isCurrentHost(ticket: SaveTicket): Boolean =
        ticket.hostId == activeHostId && ticket.epoch == epoch

    /** Returns true only while [hostId] is still the currently displayed computer. */
    fun isCurrentHost(hostId: String): Boolean = hostId == activeHostId
}
