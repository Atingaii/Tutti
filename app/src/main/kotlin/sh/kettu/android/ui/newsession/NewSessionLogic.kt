package cn.sparkon.tutti.ui.newsession

import androidx.compose.ui.text.input.TextFieldValue
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.composer.programmaticDraftValue
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.harnessOf
import java.util.Calendar

/**
 * Pure greeting moment logic matching iOS `NewSessionGreeting` & Desktop's moment-aware lines.
 */
internal object NewSessionGreetingLogic {
    enum class Moment {
        FIRST,
        BACK,
        MORNING,
        AFTERNOON,
        EVENING,
        LATE,
        MONDAY,
        FRIDAY,
        WEEKEND,
    }

    data class ResolvedMoment(
        val period: Moment,
        val moment: Moment,
    )

    fun resolveMoment(
        hourOfDay: Int,
        dayOfWeek: Int,
        nowMs: Long,
        lastStartedMs: Double?,
    ): ResolvedMoment {
        val period = when (hourOfDay) {
            in 5 until 12 -> Moment.MORNING
            in 12 until 18 -> Moment.AFTERNOON
            in 18 until 23 -> Moment.EVENING
            else -> Moment.LATE
        }
        if (lastStartedMs == null) return ResolvedMoment(period = period, moment = Moment.FIRST)
        if (lastStartedMs > 0.0 && nowMs.toDouble() - lastStartedMs >= 7.0 * 86_400_000.0) {
            return ResolvedMoment(period = period, moment = Moment.BACK)
        }
        if (period == Moment.LATE) return ResolvedMoment(period = period, moment = period)
        if (dayOfWeek == Calendar.MONDAY && period == Moment.MORNING) {
            return ResolvedMoment(period = period, moment = Moment.MONDAY)
        }
        if (dayOfWeek == Calendar.FRIDAY && period == Moment.AFTERNOON) {
            return ResolvedMoment(period = period, moment = Moment.FRIDAY)
        }
        if (dayOfWeek == Calendar.SUNDAY || dayOfWeek == Calendar.SATURDAY) {
            return ResolvedMoment(period = period, moment = Moment.WEEKEND)
        }
        return ResolvedMoment(period = period, moment = period)
    }

    fun greetingLine(
        nowMs: Long,
        lastStartedMs: Double?,
        profileName: String?,
        seed: Int,
    ): String {
        val cal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val resolved = resolveMoment(
            hourOfDay = cal.get(Calendar.HOUR_OF_DAY),
            dayOfWeek = cal.get(Calendar.DAY_OF_WEEK),
            nowMs = nowMs,
            lastStartedMs = lastStartedMs,
        )
        if (resolved.moment == Moment.FIRST) {
            return KettuStrings.t("Hi, I’m Kettu")
        }
        val hello = helloFor(if (resolved.moment == Moment.BACK) Moment.BACK else resolved.period)
        val trimmedName = profileName?.trim().orEmpty()
        val greeting = if (trimmedName.isEmpty()) hello else KettuStrings.tf("%@, %@", hello, trimmedName)
        val own = linesFor(resolved.moment)
        val all = if (resolved.moment == resolved.period || resolved.moment == Moment.BACK) {
            listOf(greeting) + own
        } else {
            own
        }
        if (all.isEmpty()) return greeting
        val idx = ((seed % all.size) + all.size) % all.size
        return all[idx]
    }

    private fun helloFor(moment: Moment): String = when (moment) {
        Moment.MORNING -> KettuStrings.t("Good morning")
        Moment.AFTERNOON -> KettuStrings.t("Good afternoon")
        Moment.EVENING -> KettuStrings.t("Good evening")
        Moment.BACK -> KettuStrings.t("Welcome back")
        else -> KettuStrings.t("Up late")
    }

    private fun linesFor(moment: Moment): List<String> = when (moment) {
        Moment.MORNING -> listOf(KettuStrings.t("Where shall we start?"), KettuStrings.t("What’s first?"))
        Moment.AFTERNOON -> listOf(KettuStrings.t("What’s next?"), KettuStrings.t("Time for the hard part"))
        Moment.EVENING -> listOf(KettuStrings.t("Anything to wrap up?"), KettuStrings.t("Long day?"))
        Moment.LATE -> listOf(KettuStrings.t("Take it slow"), KettuStrings.t("One more, then rest"))
        Moment.MONDAY -> listOf(KettuStrings.t("New week. What’s first?"), KettuStrings.t("Easing into Monday"))
        Moment.FRIDAY -> listOf(KettuStrings.t("Friday. Wrap it up"), KettuStrings.t("Good week?"))
        Moment.WEEKEND -> listOf(KettuStrings.t("Busy weekend?"), KettuStrings.t("Something light today?"))
        Moment.FIRST, Moment.BACK -> emptyList()
    }
}

private fun effectiveUsableAgents(
    usableAgents: List<AgentStatus>,
    disabledAgentIds: Set<String>,
): List<AgentStatus> =
    if (disabledAgentIds.isEmpty()) usableAgents
    else usableAgents.filterNot { it.id in disabledAgentIds }

/**
 * Returns the host's configured `general.defaultAgent` when it is present in [usableAgents]
 * and not disabled by [disabledAgentIds]; otherwise null.
 */
internal fun resolveConfiguredDefaultAgentId(
    usableAgents: List<AgentStatus>,
    configuredDefaultAgentId: String?,
    disabledAgentIds: Set<String> = emptySet(),
): String? {
    val configured = configuredDefaultAgentId?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    if (configured in disabledAgentIds) return null
    return usableAgents.firstOrNull { it.id == configured }?.id
}

/**
 * Resolves the active agent id for New Session in priority order:
 * 1. Explicit caller target ([explicitAgentId]) when usable and not disabled.
 * 2. Host's configured `general.defaultAgent` ([configuredDefaultAgentId]) when usable and not disabled.
 * 3. First usable non-disabled agent in [usableAgents] (ordered with installed agents first).
 */
internal fun resolveNewSessionAgentId(
    usableAgents: List<AgentStatus>,
    configuredDefaultAgentId: String? = null,
    explicitAgentId: String? = null,
    disabledAgentIds: Set<String> = emptySet(),
): String? {
    val candidates = effectiveUsableAgents(usableAgents, disabledAgentIds)
    if (candidates.isEmpty()) return null
    val explicit = explicitAgentId?.trim()?.takeIf { it.isNotEmpty() }
    if (explicit != null) {
        candidates.firstOrNull { it.id == explicit }?.let { return it.id }
    }
    resolveConfiguredDefaultAgentId(candidates, configuredDefaultAgentId, disabledAgentIds)?.let { return it }
    return candidates.first().id
}

/** Result of reconciling New Session's selected agent against updated host agents or settings. */
internal data class NewSessionAgentReconciliation(
    val agentId: String?,
    val agentUserSelected: Boolean,
    val agentChanged: Boolean,
)

/**
 * Reconciles the currently selected New Session agent when host agents or `general.defaultAgent`
 * arrive asynchronously or change live:
 * - While [agentNeedsChoice] is true (waiting for user choice after a host switch), keeps null.
 * - When [agentUserSelected] is true and [currentAgentId] is still usable and not disabled,
 *   preserves the user's explicit selection.
 * - Otherwise resolves using [explicitTargetAgentId] (when still pending), the host's configured
 *   default agent ([configuredDefaultAgentId]), and finally a safe fallback to the first usable agent.
 */
internal fun reconcileNewSessionAgent(
    currentAgentId: String?,
    agentNeedsChoice: Boolean,
    agentUserSelected: Boolean,
    usableAgents: List<AgentStatus>,
    configuredDefaultAgentId: String?,
    disabledAgentIds: Set<String> = emptySet(),
    explicitTargetAgentId: String? = null,
): NewSessionAgentReconciliation {
    if (agentNeedsChoice) {
        return NewSessionAgentReconciliation(
            agentId = currentAgentId,
            agentUserSelected = agentUserSelected,
            agentChanged = false,
        )
    }
    val candidates = effectiveUsableAgents(usableAgents, disabledAgentIds)
    if (candidates.isEmpty()) {
        return NewSessionAgentReconciliation(
            agentId = null,
            agentUserSelected = false,
            agentChanged = currentAgentId != null,
        )
    }
    if (agentUserSelected && currentAgentId != null && candidates.any { it.id == currentAgentId }) {
        return NewSessionAgentReconciliation(
            agentId = currentAgentId,
            agentUserSelected = true,
            agentChanged = false,
        )
    }
    val pendingExplicit = if (agentUserSelected) null else explicitTargetAgentId?.trim()?.takeIf { it.isNotEmpty() }
    val resolved = resolveNewSessionAgentId(
        usableAgents = candidates,
        configuredDefaultAgentId = configuredDefaultAgentId,
        explicitAgentId = pendingExplicit,
        disabledAgentIds = disabledAgentIds,
    )
    val matchedExplicit = pendingExplicit != null && resolved == pendingExplicit
    return NewSessionAgentReconciliation(
        agentId = resolved,
        agentUserSelected = matchedExplicit,
        agentChanged = resolved != currentAgentId,
    )
}

/**
 * Outcome of switching target computer in New Session (1:1 parity with iOS `NewSessionView.switchHost`).
 */
internal data class CrossComputerSwitchResolution(
    val projectPath: String?,
    val noProject: Boolean,
    val projectNeedsChoice: Boolean,
    val projectSwitchNote: String?,
    val agentId: String?,
    val agentNeedsChoice: Boolean,
    val agentSwitchNote: String?,
    val agentUserSelected: Boolean = false,
)

/**
 * Resolves how project and agent selections carry over when switching to another computer:
 * - Preserves `No project` directly.
 * - Matches projects by exact path, then by display name or folder basename; if missing on the
 *   target computer, clears selection and flags [CrossComputerSwitchResolution.projectNeedsChoice]
 *   with an explanatory note.
 * - When [prevAgentExplicit] is true and [prevAgentId] is set, matches agents by exact id, then
 *   by target host's configured default within the same harness, then by harness family (`harnessOf`);
 *   if missing on the target computer (and the target has usable agents), clears selection and flags
 *   [CrossComputerSwitchResolution.agentNeedsChoice] with an explanatory note.
 * - When [prevAgentExplicit] is false or [prevAgentId] is unset, applies the target host's own
 *   configured `general.defaultAgent` with safe fallback to its first usable agent.
 */
internal fun resolveCrossComputerSwitch(
    prevNoProject: Boolean,
    prevProjectPath: String?,
    prevProjectName: String?,
    prevAgentId: String?,
    prevAgentName: String?,
    targetHostName: String,
    targetProjects: List<Project>,
    targetUsableAgents: List<AgentStatus>,
    prevAgentExplicit: Boolean = true,
    targetDefaultAgentId: String? = null,
    targetDisabledAgentIds: Set<String> = emptySet(),
    formatProjectMissing: (project: String, host: String) -> String = { proj, host ->
        KettuStrings.tf("%@ isn't on %@. Choose a project, or pick No project, to start.", proj, host)
    },
    formatAgentMissing: (agent: String, host: String) -> String = { ag, host ->
        KettuStrings.tf("%@ isn't on %@. Choose an agent to start.", ag, host)
    },
): CrossComputerSwitchResolution {
    val activeProjects = targetProjects.filterNot { it.missing || it.archivedAt != null }
    val nextProjectPath: String?
    val nextNoProject: Boolean
    val projectNeedsChoice: Boolean
    val projectSwitchNote: String?

    if (prevNoProject) {
        nextProjectPath = null
        nextNoProject = true
        projectNeedsChoice = false
        projectSwitchNote = null
    } else if (!prevProjectPath.isNullOrBlank()) {
        val displayPrevName = prevProjectName?.takeIf { it.isNotBlank() }
            ?: ProjectRpcActions.folderName(prevProjectPath)
        val prevFolder = ProjectRpcActions.folderName(prevProjectPath)
        val matched = activeProjects.firstOrNull { ProjectRpcActions.samePath(it.path, prevProjectPath) }
            ?: activeProjects.firstOrNull {
                it.name.equals(displayPrevName, ignoreCase = true) ||
                    ProjectRpcActions.folderName(it.path).equals(prevFolder, ignoreCase = true)
            }
        if (matched != null) {
            nextProjectPath = matched.path
            nextNoProject = false
            projectNeedsChoice = false
            projectSwitchNote = null
        } else {
            nextProjectPath = null
            nextNoProject = false
            projectNeedsChoice = true
            projectSwitchNote = formatProjectMissing(displayPrevName, targetHostName)
        }
    } else {
        nextProjectPath = activeProjects.maxByOrNull { it.lastOpenedAt }?.path
        nextNoProject = nextProjectPath == null
        projectNeedsChoice = false
        projectSwitchNote = null
    }

    val availableTargetAgents = effectiveUsableAgents(targetUsableAgents, targetDisabledAgentIds)
    val nextAgentId: String?
    val agentNeedsChoice: Boolean
    val agentSwitchNote: String?
    val nextAgentUserSelected: Boolean

    if (availableTargetAgents.isEmpty()) {
        nextAgentId = null
        agentNeedsChoice = false
        agentSwitchNote = null
        nextAgentUserSelected = false
    } else if (prevAgentExplicit && !prevAgentId.isNullOrBlank()) {
        val prevHarness = harnessOf(prevAgentId)
        val targetConfiguredDefault = resolveConfiguredDefaultAgentId(
            usableAgents = availableTargetAgents,
            configuredDefaultAgentId = targetDefaultAgentId,
            disabledAgentIds = targetDisabledAgentIds,
        )
        val matched = availableTargetAgents.firstOrNull { it.id == prevAgentId }
            ?: targetConfiguredDefault
                ?.takeIf { harnessOf(it).equals(prevHarness, ignoreCase = true) }
                ?.let { id -> availableTargetAgents.firstOrNull { it.id == id } }
            ?: availableTargetAgents.firstOrNull { harnessOf(it.id).equals(prevHarness, ignoreCase = true) }
        if (matched != null) {
            nextAgentId = matched.id
            agentNeedsChoice = false
            agentSwitchNote = null
            nextAgentUserSelected = true
        } else {
            nextAgentId = null
            agentNeedsChoice = true
            agentSwitchNote = formatAgentMissing(prevAgentName?.ifBlank { prevAgentId } ?: prevAgentId, targetHostName)
            nextAgentUserSelected = false
        }
    } else {
        nextAgentId = resolveNewSessionAgentId(
            usableAgents = availableTargetAgents,
            configuredDefaultAgentId = targetDefaultAgentId,
            disabledAgentIds = targetDisabledAgentIds,
        )
        agentNeedsChoice = false
        agentSwitchNote = null
        nextAgentUserSelected = false
    }

    return CrossComputerSwitchResolution(
        projectPath = nextProjectPath,
        noProject = nextNoProject,
        projectNeedsChoice = projectNeedsChoice,
        projectSwitchNote = projectSwitchNote,
        agentId = nextAgentId,
        agentNeedsChoice = agentNeedsChoice,
        agentSwitchNote = agentSwitchNote,
        agentUserSelected = nextAgentUserSelected,
    )
}

/**
 * Active `@` mention token around the caret in the New Session composer.
 */
internal data class AtMentionTrigger(
    val start: Int,
    val end: Int,
    val query: String,
)

/**
 * Detects whether the collapsed caret is currently inside an `@query` (or full-width `＠query`)
 * mention word starting at beginning of text, after whitespace, or after a non-ASCII character.
 */
internal fun findActiveAtTrigger(value: TextFieldValue): AtMentionTrigger? {
    if (!value.selection.collapsed) return null
    val text = value.text
    val caret = value.selection.end.coerceIn(0, text.length)
    var at = caret - 1
    while (at >= 0 && !text[at].isWhitespace()) {
        val ch = text[at]
        if (ch == '@' || ch == '\uFF20') {
            val validBoundary = at == 0 || text[at - 1].isWhitespace() || text[at - 1].code > 0x7F
            if (!validBoundary) return null
            var end = caret
            while (end < text.length && !text[end].isWhitespace()) {
                end += 1
            }
            val query = text.substring(at + 1, end)
            return AtMentionTrigger(start = at, end = end, query = query)
        }
        at -= 1
    }
    return null
}

/**
 * Replaces the active `@query` span (or inserts at caret) with `@token ` while preserving
 * surrounding text and placing the cursor directly after the trailing space.
 */
internal fun applyAtMentionSelection(
    current: TextFieldValue,
    token: String,
    trigger: AtMentionTrigger? = findActiveAtTrigger(current),
): TextFieldValue {
    val cleanToken = token.removePrefix("@").removePrefix("\uFF20")
    val text = current.text
    if (trigger != null) {
        val prefix = text.substring(0, trigger.start) + "@$cleanToken"
        val after = text.substring(trigger.end)
        val nextText = if (after.startsWith(' ')) prefix + after else "$prefix $after"
        return programmaticDraftValue(nextText, cursor = prefix.length + 1)
    }
    val caret = current.selection.end.coerceIn(0, text.length)
    val before = text.substring(0, caret)
    val after = text.substring(caret)
    val leadingSpace = if (before.isEmpty() || before.last().isWhitespace()) "" else " "
    val inserted = "$before$leadingSpace@$cleanToken"
    val nextText = if (after.startsWith(' ')) inserted + after else "$inserted $after"
    return programmaticDraftValue(nextText, cursor = inserted.length + 1)
}

/**
 * Formatting and state classification helpers for New Session's v21 agent cards and Agent picker
 * sheet (1:1 parity with iOS `NewSessionAgentFormat` & `AgentGuide`).
 */
internal object NewSessionAgentFormat {
    data class Subtitle(val text: String, val warning: Boolean = false)

    enum class InstallKind { PROGRAM, PACKAGE, SETUP }

    /**
     * Primary display title for agent cards and picker rows.
     * Because the leading [AgentMark] already identifies the harness, custom instances prioritize
     * their own alias (`status.name`) instead of prefixing a long harness name that gets truncated.
     */
    fun title(status: AgentStatus, fallbackHarnessName: String? = null): String {
        val ownName = status.name.trim()
        if (ownName.isNotEmpty()) return ownName
        val harness = status.harnessName?.trim()?.takeIf { it.isNotEmpty() }
            ?: fallbackHarnessName?.trim()?.takeIf { it.isNotEmpty() }
        return harness ?: status.id
    }

    /**
     * Secondary harness label for custom instances whose alias does not already include the
     * harness name (returns null for default instances or aliases containing the harness name).
     */
    fun harnessLabel(status: AgentStatus, fallbackHarnessName: String? = null): String? {
        if (status.isDefault != false) return null
        val harness = status.harnessName?.trim()?.takeIf { it.isNotEmpty() }
            ?: fallbackHarnessName?.trim()?.takeIf { it.isNotEmpty() }
            ?: return null
        val shownTitle = title(status, fallbackHarnessName)
        return if (shownTitle.contains(harness, ignoreCase = true)) null else harness
    }

    fun isOutdatedForNewSession(status: AgentStatus): Boolean {
        if (status.hidden == true || status.disabled == true || status.canStart) return false
        if (status.state == "node-outdated" || status.state == "outdated") return true
        val why = status.unusedProgram?.why?.kind
        return why == "range" || why == "manifest"
    }

    fun isTurnedOff(status: AgentStatus): Boolean =
        status.hidden != true && status.disabled == true

    fun isNotInstalled(status: AgentStatus): Boolean =
        status.hidden != true &&
            status.disabled != true &&
            !status.canStart &&
            !isOutdatedForNewSession(status)

    fun hasProgram(status: AgentStatus): Boolean =
        status.state !in setOf("not-installed", "node-missing", "node-outdated") || status.cli?.installed != null

    fun installKind(status: AgentStatus): InstallKind? {
        val programMissing = status.state == "not-installed" && status.cli?.installed == null
        if (programMissing && !status.installMethods.isNullOrEmpty()) return InstallKind.PROGRAM
        val pkg = status.pkg
        if (pkg != null && !pkg.installed && status.state == "available") {
            return if (pkg.isSdk == true) null else InstallKind.PACKAGE
        }
        if (status.state in setOf("not-installed", "node-missing", "node-outdated")) {
            return InstallKind.SETUP
        }
        return null
    }

    fun outdatedReason(status: AgentStatus): String {
        if (status.state == "node-outdated") return KettuStrings.t("Node.js is too old")
        val range = status.unusedProgram?.why?.range?.takeIf { it.isNotBlank() }
        if (range != null) return KettuStrings.tf("Too old (needs %@)", range)
        val detail = status.unusedProgram?.why?.detail?.takeIf { it.isNotBlank() }
        if (detail != null) return detail
        return KettuStrings.t("Update needed")
    }

    fun cardSubtitle(
        status: AgentStatus,
        officialDisabled: Boolean = false,
        boundProviderNames: List<String> = emptyList(),
        fallbackHarnessName: String? = null,
    ): Subtitle {
        if (officialDisabled) {
            return if (boundProviderNames.isNotEmpty()) {
                Subtitle(boundProviderNames.joinToString(" · "))
            } else {
                Subtitle(KettuStrings.t("No sources"), warning = true)
            }
        }
        if (status.signIn == "required") {
            return if (boundProviderNames.isNotEmpty()) {
                Subtitle(boundProviderNames.joinToString(" · "))
            } else {
                Subtitle(KettuStrings.t("Sign in"), warning = true)
            }
        }
        if (isOutdatedForNewSession(status)) return Subtitle(outdatedReason(status), warning = true)
        status.account?.let { acc ->
            if (acc.kind == "api-key" || acc.kind == "api_key") {
                val label = acc.label.trim()
                return Subtitle(
                    if (label.isEmpty()) KettuStrings.t("API key")
                    else KettuStrings.tf("%@ · API key", label),
                )
            }
            val tier = acc.tier?.trim().orEmpty()
            if (tier.isNotEmpty()) return Subtitle(tier)
            val label = acc.label.trim()
            if (label.isNotEmpty()) return Subtitle(label)
        }
        if (status.apiKey?.set == true) return Subtitle(KettuStrings.t("API key"))
        val version = status.version?.trim().orEmpty()
        if (version.isNotEmpty()) return Subtitle(version)
        val harness = harnessLabel(status, fallbackHarnessName)
        if (harness != null) return Subtitle(harness)
        return Subtitle("")
    }

    fun sheetSubtitle(
        status: AgentStatus,
        officialDisabled: Boolean = false,
        boundProviderNames: List<String> = emptyList(),
        fallbackHarnessName: String? = null,
    ): Subtitle {
        if (isOutdatedForNewSession(status)) return Subtitle(outdatedReason(status), warning = true)
        if (isTurnedOff(status)) return Subtitle(KettuStrings.t("Turned off"))
        if (isNotInstalled(status)) return Subtitle(KettuStrings.t("Not installed"))
        val harness = harnessLabel(status, fallbackHarnessName)
        fun withHarness(detail: String): Subtitle = Subtitle(
            if (harness != null) "$harness · $detail" else detail,
        )
        if (officialDisabled) {
            return if (boundProviderNames.isNotEmpty()) {
                withHarness(boundProviderNames.joinToString(" · "))
            } else {
                Subtitle(KettuStrings.t("No sources"), warning = true)
            }
        }
        if (status.signIn == "required") {
            return if (boundProviderNames.isNotEmpty()) {
                withHarness(boundProviderNames.joinToString(" · "))
            } else {
                Subtitle(KettuStrings.t("Not signed in"))
            }
        }
        status.account?.let { acc ->
            if (acc.kind == "api-key" || acc.kind == "api_key") {
                val label = acc.label.trim()
                val text = if (label.isEmpty()) {
                    KettuStrings.t("API key")
                } else {
                    KettuStrings.tf("%@ · API key", label)
                }
                return withHarness(text)
            }
            val parts = listOfNotNull(
                acc.tier?.trim()?.takeIf { it.isNotEmpty() },
                acc.email?.trim()?.takeIf { it.isNotEmpty() },
            )
            if (parts.isNotEmpty()) return withHarness(parts.joinToString(" · "))
            val label = acc.label.trim()
            if (label.isNotEmpty()) return withHarness(label)
        }
        if (status.apiKey?.set == true) return withHarness(KettuStrings.t("API key"))
        val version = status.version?.trim().orEmpty()
        if (version.isNotEmpty()) return withHarness(version)
        if (harness != null) return Subtitle(harness)
        return Subtitle("")
    }

    /** Highest usage warning badge (>= 80% amber, >= 95% red) from plan limits. */
    fun usageWarningTag(status: AgentStatus): Pair<String, Boolean>? {
        val top = status.limits.maxByOrNull { it.usedPercent ?: -1.0 } ?: return null
        val pct = top.usedPercent ?: return null
        if (pct < 80.0) return null
        val label = top.label.trim().ifEmpty { top.window }
        val pctInt = pct.toInt().coerceIn(0, 100)
        return "$label $pctInt%" to (pct >= 95.0)
    }
}
