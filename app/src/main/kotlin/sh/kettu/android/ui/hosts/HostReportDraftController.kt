package cn.sparkon.tutti.ui.hosts

import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerializationException
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.failureWords
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ReportDraft
import sh.kettu.kit.model.ReportOrigin

/**
 * Result of asking a paired host to draft a problem-report description via `agents.draftReport`.
 */
internal sealed interface HostReportDraftOutcome {
    /** The host returned a non-blank draft together with localized attribution copy. */
    data class Drafted(
        val draft: String,
        val agent: String?,
        val note: String,
    ) : HostReportDraftOutcome

    /** The host answered cleanly with a null or blank draft (for example, no recent warnings/errors). */
    data class Empty(
        val message: String,
    ) : HostReportDraftOutcome

    /** The target host is disconnected, either detected locally before the RPC or reported as `offline`. */
    data class HostOffline(
        val message: String,
    ) : HostReportDraftOutcome

    /** The draft request failed with a non-blank, user-facing message. */
    data class Failed(
        val message: String,
    ) : HostReportDraftOutcome
}

/** Tone for the inline draft notice rendered beneath the "Draft with agent" action. */
internal enum class HostReportDraftNoticeTone {
    Info,
    Warning,
}

/** Pure UI-state patch produced by applying a [HostReportDraftOutcome] to the host report form. */
internal data class HostReportDraftTransition(
    val description: String,
    val invalidateBuilt: Boolean,
    val draftNotice: String?,
    val draftNoticeTone: HostReportDraftNoticeTone,
    val error: String?,
    val toastMessage: String?,
)

/**
 * Resolves the `agents.draftReport` `origin` parameter for [HostReportProblemPage].
 *
 * Passing `ReportOrigin.HOST` tells the host model that Kettu's agent host crashed and could not
 * restart; opening "Report a problem" manually from the computer menu corresponds to `null`
 * ("the Help menu or Settings"), while stopping a repro recording corresponds to `RECORDING`.
 */
internal fun hostReportDraftOrigin(hasRecordedSpan: Boolean): ReportOrigin? =
    if (hasRecordedSpan) ReportOrigin.RECORDING else null

/** BCP 47 language tag sent to `agents.draftReport` matching the active app locale. */
internal fun hostReportDraftLanguage(): String =
    if (KettuStrings.isChinese()) "zh-CN" else "en"

/** Localized message indicating that the target host is currently disconnected. */
internal fun hostReportOfflineMessage(hostName: String): String {
    val normalized = hostName.trim()
    return if (normalized.isNotEmpty()) {
        KettuStrings.tf("%@ isn't connected. Try again once it's back.", normalized)
    } else {
        KettuStrings.t("The computer isn't connected. Try again once it's back.")
    }
}

/** Localized feedback shown when the host succeeds without returning any draft text. */
internal fun hostReportEmptyDraftMessage(): String =
    KettuStrings.t("No draft was generated. Please describe the problem manually.")

/** Localized fallback error shown when drafting fails without a usable error message. */
internal fun hostReportDraftFallbackFailureMessage(): String =
    KettuStrings.t("Couldn't draft from computer")

/** Localized attribution caption shown below the description box after a draft is generated. */
internal fun formatHostReportDraftNote(hostName: String, agent: String?): String {
    val displayHost = hostName.trim().ifEmpty { KettuStrings.t("Computer") }
    val displayAgent = agent?.trim()?.takeIf { it.isNotEmpty() }
    return if (displayAgent != null) {
        KettuStrings.tf(
            "Drafted by %@ on %@ from what it saw lately. Edit it freely.",
            displayAgent,
            displayHost,
        )
    } else {
        KettuStrings.tf("Drafted on %@ from what it saw lately. Edit it freely.", displayHost)
    }
}

/** Maps a successful `agents.draftReport` payload to [HostReportDraftOutcome.Drafted] or [HostReportDraftOutcome.Empty]. */
internal fun mapHostReportDraftResult(
    result: ReportDraft,
    hostName: String,
): HostReportDraftOutcome {
    val trimmedDraft = result.draft?.trim()
    if (trimmedDraft.isNullOrEmpty()) {
        return HostReportDraftOutcome.Empty(message = hostReportEmptyDraftMessage())
    }
    val normalizedAgent = result.agent?.trim()?.takeIf { it.isNotEmpty() }
    return HostReportDraftOutcome.Drafted(
        draft = trimmedDraft,
        agent = normalizedAgent,
        note = formatHostReportDraftNote(hostName = hostName, agent = normalizedAgent),
    )
}

/**
 * Maps an exception thrown during `agents.draftReport` into a non-blank localized outcome,
 * rethrowing [CancellationException] to preserve structured concurrency.
 */
internal fun mapHostReportDraftFailure(
    error: Throwable,
    hostName: String,
    appName: String,
): HostReportDraftOutcome {
    if (error is CancellationException) throw error
    val displayHost = hostName.trim().ifEmpty { KettuStrings.t("Computer") }
    if (error is HostRpcException && error.code == "offline") {
        return HostReportDraftOutcome.HostOffline(message = hostReportOfflineMessage(hostName))
    }
    if (error is SerializationException) {
        return HostReportDraftOutcome.Failed(message = failureWords(error, displayHost, appName))
    }
    if (error is HostRpcException) {
        val mapped = when {
            error.code == "host_restarted" -> failureWords(error, displayHost, appName)
            error.code == "unknown_method" || error.code == "method_not_found" ->
                failureWords(error, displayHost, appName)
            error.code == "busy" &&
                (error.message.isBlank() || error.message.equals("busy", ignoreCase = true)) ->
                failureWords(error, displayHost, appName)
            else -> error.message.trim().takeIf { it.isNotEmpty() }
                ?: hostReportDraftFallbackFailureMessage()
        }
        return HostReportDraftOutcome.Failed(message = mapped)
    }
    val message = error.message?.trim()?.takeIf { it.isNotEmpty() }
        ?: hostReportDraftFallbackFailureMessage()
    return HostReportDraftOutcome.Failed(message = message)
}

/**
 * Runs a single `agents.draftReport` attempt with an offline pre-check and full outcome mapping.
 *
 * When [isHostOnline] is `false`, this short-circuits to [HostReportDraftOutcome.HostOffline]
 * without invoking [fetchDraft], preventing queued RPC hangs while reconnecting and avoiding
 * unlocalized channel-level offline exceptions.
 */
internal suspend fun requestHostReportDraft(
    isHostOnline: Boolean,
    hostName: String,
    origin: ReportOrigin?,
    language: String = hostReportDraftLanguage(),
    appName: String = "Kettu",
    fetchDraft: suspend (origin: ReportOrigin?, language: String) -> ReportDraft,
): HostReportDraftOutcome {
    if (!isHostOnline) {
        return HostReportDraftOutcome.HostOffline(message = hostReportOfflineMessage(hostName))
    }
    return try {
        mapHostReportDraftResult(fetchDraft(origin, language), hostName)
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (error: Throwable) {
        mapHostReportDraftFailure(error, hostName, appName)
    }
}

/** Applies a [HostReportDraftOutcome] onto the current description field without losing user text on failure/empty. */
internal fun applyHostReportDraftOutcome(
    currentDescription: String,
    outcome: HostReportDraftOutcome,
): HostReportDraftTransition = when (outcome) {
    is HostReportDraftOutcome.Drafted -> HostReportDraftTransition(
        description = outcome.draft,
        invalidateBuilt = true,
        draftNotice = outcome.note,
        draftNoticeTone = HostReportDraftNoticeTone.Info,
        error = null,
        toastMessage = null,
    )
    is HostReportDraftOutcome.Empty -> HostReportDraftTransition(
        description = currentDescription,
        invalidateBuilt = false,
        draftNotice = outcome.message,
        draftNoticeTone = HostReportDraftNoticeTone.Warning,
        error = null,
        toastMessage = outcome.message,
    )
    is HostReportDraftOutcome.HostOffline -> HostReportDraftTransition(
        description = currentDescription,
        invalidateBuilt = false,
        draftNotice = null,
        draftNoticeTone = HostReportDraftNoticeTone.Info,
        error = outcome.message,
        toastMessage = outcome.message,
    )
    is HostReportDraftOutcome.Failed -> HostReportDraftTransition(
        description = currentDescription,
        invalidateBuilt = false,
        draftNotice = null,
        draftNoticeTone = HostReportDraftNoticeTone.Info,
        error = outcome.message,
        toastMessage = outcome.message,
    )
}

/**
 * Returns the error banner text to render in [HostReportProblemPage], suppressing a redundant
 * danger banner when the dedicated offline warning banner already displays the same offline text.
 */
internal fun visibleHostReportErrorBanner(
    error: String?,
    hostOnline: Boolean,
    hostName: String,
): String? {
    val trimmed = error?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    if (!hostOnline && trimmed == hostReportOfflineMessage(hostName)) {
        return null
    }
    return trimmed
}

/** Returns a non-blank failure message for local save/share actions on [HostReportProblemPage]. */
internal fun formatLocalReportActionError(error: Throwable, fallback: String): String =
    error.message?.trim()?.takeIf { it.isNotEmpty() } ?: fallback
