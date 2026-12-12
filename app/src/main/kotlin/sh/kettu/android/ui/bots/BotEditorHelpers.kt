package cn.sparkon.tutti.ui.bots

import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.BotAuthorizedHost
import sh.kettu.kit.model.BotAuthorizedProject
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotAvatarPalette
import sh.kettu.kit.model.BotAvatarPreset
import sh.kettu.kit.model.BotChanges
import sh.kettu.kit.model.BotDraft
import sh.kettu.kit.model.BotHostProject
import sh.kettu.kit.model.BotHostProjectMode
import sh.kettu.kit.model.BotHostTarget
import sh.kettu.kit.model.BotLimits
import sh.kettu.kit.model.BotTargetMode
import sh.kettu.kit.model.BotTargetRef
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.PermissionScope
import sh.kettu.kit.model.Project
import java.util.Locale

internal const val BOT_NAME_MAX_CHARS = 60
internal const val BOT_HANDLE_MAX_CHARS = 32
internal const val BOT_DESCRIPTION_MAX_CHARS = 240
internal const val BOT_ROLE_MAX_CHARS = 20_000

private val BOT_HANDLE_REGEX = Regex("^[a-z0-9][a-z0-9_-]{0,31}$")

/** Starter preset shared by the empty-state onboarding and New Bot template strip. */
internal data class BotStarterTemplate(
    val id: String,
    val name: String,
    val handle: String,
    val description: String,
    val avatar: BotAvatar.Preset,
    val scope: PermissionScope,
    val limits: BotLimits,
    val roleMarkdown: String,
)

/** Built-in starter Bot templates matching iOS BotStarterTemplate presets. */
internal object BotStarterTemplates {
    fun presets(): List<BotStarterTemplate> = listOf(
        BotStarterTemplate(
            id = "dev-manager",
            name = KettuStrings.t("Dev Manager"),
            handle = "dev",
            description = KettuStrings.t("Dispatches features, bug fixes & release tasks"),
            avatar = BotAvatar.Preset(BotAvatarPreset.Architect, BotAvatarPalette.FOX),
            scope = PermissionScope(level = PermissionScope.Level.COMMANDS, web = true),
            limits = BotLimits.STANDARD,
            roleMarkdown = """
                # Dev Manager
                - Break incoming requests into focused project sessions and report concise progress.
                - Keep drafts, checklists, and summaries inside your Bot workspace.
                - Pause for user approval before destructive changes or releases.
            """.trimIndent(),
        ),
        BotStarterTemplate(
            id = "pr-reviewer",
            name = KettuStrings.t("PR Reviewer"),
            handle = "reviewer",
            description = KettuStrings.t("Reviews diffs for security, races & edge cases"),
            avatar = BotAvatar.Preset(BotAvatarPreset.Owl, BotAvatarPalette.INDIGO),
            scope = PermissionScope(level = PermissionScope.Level.READ, web = false),
            limits = BotLimits.STANDARD,
            roleMarkdown = """
                # PR Reviewer
                - Inspect pull requests strictly in read-only mode.
                - Prioritize correctness, concurrency hazards, security risks, and missing tests.
                - Return crisp, actionable review notes with exact file paths.
            """.trimIndent(),
        ),
        BotStarterTemplate(
            id = "ci-oncall",
            name = KettuStrings.t("CI On-Call"),
            handle = "oncall",
            description = KettuStrings.t("Monitors failed builds & prepares minimal fixes"),
            avatar = BotAvatar.Preset(BotAvatarPreset.Sentinel, BotAvatarPalette.AMBER),
            scope = PermissionScope(level = PermissionScope.Level.EDIT, web = true),
            limits = BotLimits.STANDARD,
            roleMarkdown = """
                # CI On-Call
                - Triage failing builds and flaky tests across managed repositories.
                - Isolate root causes and propose minimal, verified fixes without unrelated refactors.
            """.trimIndent(),
        ),
    )
}

/** Curated default background palette paired with each origami animal preset. */
internal fun defaultPaletteForPreset(preset: BotAvatarPreset): BotAvatarPalette = when (preset) {
    BotAvatarPreset.Fox -> BotAvatarPalette.FOX
    BotAvatarPreset.Owl -> BotAvatarPalette.INDIGO
    BotAvatarPreset.Penguin -> BotAvatarPalette.AMBER
    BotAvatarPreset.Bear -> BotAvatarPalette.SAGE
    BotAvatarPreset.Rabbit -> BotAvatarPalette.ROSE
    BotAvatarPreset.Lion -> BotAvatarPalette.CYAN
    BotAvatarPreset.Elephant -> BotAvatarPalette.SLATE
    BotAvatarPreset.Whale -> BotAvatarPalette.PLUM
    BotAvatarPreset.Turtle -> BotAvatarPalette.SAGE
    BotAvatarPreset.Snail -> BotAvatarPalette.AMBER
    BotAvatarPreset.Bat -> BotAvatarPalette.INDIGO
    BotAvatarPreset.Lamb -> BotAvatarPalette.ROSE
    is BotAvatarPreset.Other -> BotAvatarPalette.FOX
}

/** Resolves the initial preset and palette for [BotEditorSheet] across edit, template, and blank modes. */
internal fun initialBotEditorAvatar(
    editingBot: BotView?,
    initialTemplate: BotStarterTemplate?,
): BotAvatar.Preset = when (val existing = editingBot?.avatar) {
    is BotAvatar.Preset -> existing
    null -> initialTemplate?.avatar ?: BotAvatar.Preset(BotAvatarPreset.Architect, BotAvatarPalette.FOX)
    else -> BotAvatar.Preset(BotAvatarPreset.Architect, BotAvatarPalette.FOX)
}

/** Converts a display name into a valid lowercase @handle aligned with host slugifyBotHandle. */
internal fun slugifyBotHandle(input: String): String {
    val lower = input.trim().lowercase(Locale.ROOT)
    val sb = StringBuilder(BOT_HANDLE_MAX_CHARS)
    var previousDash = false
    for (ch in lower) {
        if ((ch in 'a'..'z') || (ch in '0'..'9') || ch == '_') {
            sb.append(ch)
            previousDash = false
        } else if (!previousDash && sb.isNotEmpty()) {
            sb.append('-')
            previousDash = true
        }
        if (sb.length >= BOT_HANDLE_MAX_CHARS) break
    }
    var trimmed = sb.toString().trimEnd('-')
    while (trimmed.startsWith('-') || trimmed.startsWith('_')) {
        trimmed = trimmed.drop(1)
    }
    return trimmed.ifEmpty { "bot" }
}

/** Sanitizes user handle input to lowercase ASCII letters, digits, hyphens, and underscores (max 32). */
internal fun sanitizeBotHandleInput(input: String): String {
    val stripped = if (input.startsWith("@")) input.drop(1) else input
    val sb = StringBuilder(BOT_HANDLE_MAX_CHARS)
    for (ch in stripped.lowercase(Locale.ROOT)) {
        if ((ch in 'a'..'z') || (ch in '0'..'9') || ch == '-' || ch == '_') {
            sb.append(ch)
            if (sb.length >= BOT_HANDLE_MAX_CHARS) break
        }
    }
    return sb.toString()
}

/** Returns true when [handle] satisfies the host Bot handle grammar. */
internal fun isValidBotHandle(handle: String): Boolean = BOT_HANDLE_REGEX.matches(handle)

/** Resolves the submitted handle, deriving from [name] when [handleInput] is blank. */
internal fun resolveSubmittedBotHandle(name: String, handleInput: String): String {
    val clean = sanitizeBotHandleInput(handleInput)
    return if (clean.isEmpty()) slugifyBotHandle(name) else clean
}

/** Abbreviates home directory prefixes (`/Users/<name>/...` or `/home/<name>/...`) to `~/...`. */
internal fun compactBotProjectPath(path: String): String {
    if (path.startsWith("/Users/") || path.startsWith("/home/")) {
        val parts = path.split('/', limit = 4)
        if (parts.size == 4 && parts[3].isNotEmpty()) {
            return "~/${parts[3]}"
        }
    }
    return path
}

/** Friendly project name extracted from a [BotTargetRef]. */
internal fun botTargetDisplayName(target: BotTargetRef): String {
    val explicit = target.projectName?.trim()
    if (!explicit.isNullOrEmpty()) return explicit
    val cleaned = target.projectPath.trimEnd('/', '\\')
    val last = cleaned.substringAfterLast('/').substringAfterLast('\\')
    return last.ifEmpty { target.projectPath }
}

/** Three-segment permission ceiling labels used in BotEditorSheet. */
internal fun permissionSegmentLabel(level: PermissionScope.Level): String = when (level) {
    PermissionScope.Level.READ -> KettuStrings.t("Read")
    PermissionScope.Level.EDIT -> KettuStrings.t("Edit")
    PermissionScope.Level.COMMANDS -> KettuStrings.t("Edit & run")
}

/** Compact permission ceiling badge label used in template rows and Bot details. */
internal fun permissionCeilingLabel(level: PermissionScope.Level): String = when (level) {
    PermissionScope.Level.READ -> KettuStrings.t("Read only")
    PermissionScope.Level.EDIT -> KettuStrings.t("Edit")
    PermissionScope.Level.COMMANDS -> KettuStrings.t("Edit & run")
}

/** Concise explanation of each permission ceiling level. */
internal fun permissionCeilingDetail(level: PermissionScope.Level): String = when (level) {
    PermissionScope.Level.READ ->
        KettuStrings.t("Inspect code, diffs, and logs without modifying project files.")
    PermissionScope.Level.EDIT ->
        KettuStrings.t("Modify files inside authorized projects; shell commands stay disabled.")
    PermissionScope.Level.COMMANDS ->
        KettuStrings.t("Edit files and run builds or tests; sensitive actions still ask for approval.")
}

/** Normalized key identifying a project on either the local Home Host (`hostId == null`) or a paired host. */
internal data class BotProjectTargetKey(
    val hostId: String?,
    val projectPath: String,
)

/** Lightweight peer-host project list used to construct managed project sections without UI dependencies. */
internal data class PeerHostProjects(
    val hostId: String,
    val name: String,
    val online: Boolean,
    val projects: List<Project>,
)

/** One computer's projects group displayed in [BotProjectsSheet]. */
internal data class BotProjectSection(
    val id: String,
    val hostId: String?,
    val name: String,
    val online: Boolean,
    val isSelf: Boolean,
    val projects: List<BotHostProject>,
)

/** Normalizes a host id relative to the Bot's local Home Host (`null` represents the Home Host). */
internal fun normalizeBotTargetHostId(hostId: String?, homeHostId: String): String? =
    if (hostId.isNullOrBlank() || hostId == homeHostId) null else hostId

/** Converts a [BotTargetRef] into a normalized selection key. */
internal fun targetKeyOf(ref: BotTargetRef, homeHostId: String): BotProjectTargetKey =
    BotProjectTargetKey(
        hostId = normalizeBotTargetHostId(ref.hostId, homeHostId),
        projectPath = ref.projectPath,
    )

/**
 * Combines `bots.listTargets` results with locally cached projects on the Home Host and paired hosts,
 * preserving any already-selected custom paths so editing never silently drops entries.
 */
internal fun buildBotProjectSections(
    homeHostId: String,
    homeHostName: String,
    homeHostOnline: Boolean,
    homeHostProjects: List<Project>,
    discoveredTargets: List<BotHostTarget>,
    peerHosts: List<PeerHostProjects>,
    initialTargets: List<BotTargetRef>,
): List<BotProjectSection> {
    val result = mutableListOf<BotProjectSection>()
    val seenHosts = linkedSetOf<String>()

    for (target in discoveredTargets) {
        val normalizedHostId = if (target.isSelf) null else normalizeBotTargetHostId(target.hostId, homeHostId)
        val sectionId = normalizedHostId ?: "__self__"
        if (!seenHosts.add(sectionId)) continue
        var projects = target.projects
        if (projects.isEmpty() && normalizedHostId == null) {
            projects = homeHostProjects.filterNot { it.missing }.map { BotHostProject(path = it.path, name = it.name) }
        } else if (projects.isEmpty() && normalizedHostId != null) {
            val peer = peerHosts.firstOrNull { it.hostId == normalizedHostId }
            if (peer != null) {
                projects = peer.projects.filterNot { it.missing }.map { BotHostProject(path = it.path, name = it.name) }
            }
        }
        result.add(
            BotProjectSection(
                id = sectionId,
                hostId = normalizedHostId,
                name = target.name.ifBlank {
                    if (normalizedHostId == null) homeHostName
                    else peerHosts.firstOrNull { it.hostId == normalizedHostId }?.name ?: normalizedHostId
                },
                online = target.online,
                isSelf = normalizedHostId == null,
                projects = projects,
            ),
        )
    }

    if (seenHosts.add("__self__")) {
        result.add(
            0,
            BotProjectSection(
                id = "__self__",
                hostId = null,
                name = homeHostName,
                online = homeHostOnline,
                isSelf = true,
                projects = homeHostProjects.filterNot { it.missing }.map {
                    BotHostProject(path = it.path, name = it.name)
                },
            ),
        )
    }

    for (peer in peerHosts) {
        if (peer.hostId == homeHostId) continue
        if (!seenHosts.add(peer.hostId)) continue
        val peerProjects = peer.projects.filterNot { it.missing }.map { BotHostProject(path = it.path, name = it.name) }
        if (peerProjects.isEmpty()) continue
        result.add(
            BotProjectSection(
                id = peer.hostId,
                hostId = peer.hostId,
                name = peer.name,
                online = peer.online,
                isSelf = false,
                projects = peerProjects,
            ),
        )
    }

    // Re-attach any already-selected targets absent from the discovered sections.
    for (ref in initialTargets) {
        val key = targetKeyOf(ref, homeHostId)
        val sectionId = key.hostId ?: "__self__"
        val idx = result.indexOfFirst { it.id == sectionId }
        if (idx >= 0) {
            val section = result[idx]
            if (section.projects.none { it.path == ref.projectPath }) {
                result[idx] = section.copy(
                    projects = section.projects + BotHostProject(
                        path = ref.projectPath,
                        name = botTargetDisplayName(ref),
                    ),
                )
            }
        }
    }

    return result
}

/** Initial project picker selection derived from an existing Bot's authorizedHosts or legacy targets. */
internal data class InitialBotProjectsSelection(
    val anyProject: Boolean,
    val selectedKeys: Set<BotProjectTargetKey>,
)

internal fun initialBotProjectsSelection(
    bot: BotView,
    homeHostId: String,
    sections: List<BotProjectSection>,
): InitialBotProjectsSelection {
    val auth = bot.authorizedHosts
    if (auth != null) {
        if (auth.isEmpty()) {
            return InitialBotProjectsSelection(anyProject = false, selectedKeys = emptySet())
        }
        val allProjectSectionIds = auth
            .filter { it.projectMode == BotHostProjectMode.ALL_PROJECTS }
            .map { normalizeBotTargetHostId(it.hostId, homeHostId) ?: "__self__" }
            .toSet()
        if (allProjectSectionIds.isNotEmpty() &&
            (sections.isEmpty() || sections.all { it.id in allProjectSectionIds })
        ) {
            return InitialBotProjectsSelection(anyProject = true, selectedKeys = emptySet())
        }
        val keys = linkedSetOf<BotProjectTargetKey>()
        for (entry in auth) {
            val normalizedHost = normalizeBotTargetHostId(entry.hostId, homeHostId)
            when (entry.projectMode) {
                BotHostProjectMode.SELECTED_PROJECTS -> {
                    for (project in entry.projects) {
                        keys.add(BotProjectTargetKey(hostId = normalizedHost, projectPath = project.path))
                    }
                }
                BotHostProjectMode.ALL_PROJECTS -> {
                    val sectionId = normalizedHost ?: "__self__"
                    sections.firstOrNull { it.id == sectionId }?.projects?.forEach { project ->
                        keys.add(BotProjectTargetKey(hostId = normalizedHost, projectPath = project.path))
                    }
                }
            }
        }
        return InitialBotProjectsSelection(anyProject = false, selectedKeys = keys)
    }

    val any = bot.targets.isEmpty() && bot.targetMode != BotTargetMode.Selected
    val keys = bot.targets.mapTo(linkedSetOf()) { targetKeyOf(it, homeHostId) }
    return InitialBotProjectsSelection(anyProject = any, selectedKeys = keys)
}

/** Converts selected project keys back into sorted [BotTargetRef] entries for legacy hosts and draft display. */
internal fun resolveTargetsFromSelection(
    anyProject: Boolean,
    selectedKeys: Set<BotProjectTargetKey>,
    sections: List<BotProjectSection>,
): List<BotTargetRef> {
    if (anyProject) return emptyList()
    val nameMap = buildMap<BotProjectTargetKey, String> {
        for (section in sections) {
            for (project in section.projects) {
                put(BotProjectTargetKey(section.hostId, project.path), project.name)
            }
        }
    }
    return selectedKeys
        .sortedWith(compareBy<BotProjectTargetKey>({ it.hostId ?: "" }, { it.projectPath }))
        .map { key ->
            BotTargetRef(
                hostId = key.hostId,
                projectPath = key.projectPath,
                projectName = nameMap[key],
            )
        }
}

/** Converts selected project keys into explicit [BotAuthorizedHost] records for modern hosts. */
internal fun resolveAuthorizedHostsFromSelection(
    anyProject: Boolean,
    selectedKeys: Set<BotProjectTargetKey>,
    sections: List<BotProjectSection>,
    homeHostName: String,
): List<BotAuthorizedHost> {
    if (anyProject) {
        if (sections.isEmpty()) {
            return listOf(
                BotAuthorizedHost(
                    hostId = null,
                    hostName = homeHostName,
                    projectMode = BotHostProjectMode.ALL_PROJECTS,
                    projects = emptyList(),
                ),
            )
        }
        return sections.map { section ->
            BotAuthorizedHost(
                hostId = section.hostId,
                hostName = section.name,
                projectMode = BotHostProjectMode.ALL_PROJECTS,
                projects = emptyList(),
            )
        }
    }

    val result = mutableListOf<BotAuthorizedHost>()
    val handledKeys = mutableSetOf<BotProjectTargetKey>()
    for (section in sections) {
        val picked = section.projects.filter { project ->
            val key = BotProjectTargetKey(section.hostId, project.path)
            if (key in selectedKeys) {
                handledKeys.add(key)
                true
            } else {
                false
            }
        }
        if (picked.isEmpty()) continue
        result.add(
            BotAuthorizedHost(
                hostId = section.hostId,
                hostName = section.name,
                projectMode = BotHostProjectMode.SELECTED_PROJECTS,
                projects = picked.map { BotAuthorizedProject(path = it.path, name = it.name.ifBlank { null }) },
            ),
        )
    }
    // Preserve any selected keys whose host wasn't present in sections.
    val remainingByHost = selectedKeys.filterNot { it in handledKeys }.groupBy { it.hostId }
    for ((hostId, keys) in remainingByHost) {
        result.add(
            BotAuthorizedHost(
                hostId = hostId,
                hostName = if (hostId == null) homeHostName else null,
                projectMode = BotHostProjectMode.SELECTED_PROJECTS,
                projects = keys.map { BotAuthorizedProject(path = it.projectPath) },
            ),
        )
    }
    return result
}

/** Compact summary shown on the Managed projects row in [BotEditorSheet] and Bot details. */
internal fun botManagedProjectsSummary(bot: BotView): String {
    val auth = bot.authorizedHosts
    if (auth != null) {
        if (auth.isEmpty()) return KettuStrings.tf("%lld selected", 0)
        if (auth.size == 1 && auth[0].hostId == null && auth[0].projectMode == BotHostProjectMode.ALL_PROJECTS) {
            return KettuStrings.t("This computer")
        }
        if (auth.any { it.projectMode == BotHostProjectMode.ALL_PROJECTS }) {
            return KettuStrings.t("Any project")
        }
        val count = auth.sumOf { it.projects.size }
        return KettuStrings.tf("%lld selected", count)
    }
    return if (bot.targets.isEmpty() && bot.targetMode != BotTargetMode.Selected) {
        KettuStrings.t("Any project")
    } else {
        KettuStrings.tf("%lld selected", bot.targets.size)
    }
}

/** Summary shown on the Managed projects row for draft or edited selection state. */
internal fun draftProjectsSummary(anyProject: Boolean, targets: List<BotTargetRef>): String =
    if (anyProject) KettuStrings.t("Any project") else KettuStrings.tf("%lld selected", targets.size)

/** Builds a [BotDraft] for `bots.create` compatible with both newer and older hosts. */
internal fun buildBotDraft(
    name: String,
    handleInput: String,
    description: String,
    avatar: BotAvatar,
    agentId: String,
    model: String?,
    anyProject: Boolean,
    projectsCustomized: Boolean,
    selectedTargets: List<BotTargetRef>,
    sections: List<BotProjectSection>,
    homeHostId: String,
    homeHostName: String,
    scope: PermissionScope,
    limits: BotLimits,
    roleMarkdown: String,
): BotDraft {
    val trimmedName = name.trim().take(BOT_NAME_MAX_CHARS)
    val resolvedHandle = resolveSubmittedBotHandle(trimmedName, handleInput)
    val trimmedDescription = description.trim().take(BOT_DESCRIPTION_MAX_CHARS)
    val cleanModel = model?.trim()?.takeIf { it.isNotEmpty() }
    val trimmedRole = roleMarkdown.take(BOT_ROLE_MAX_CHARS)
    val selectedKeys = selectedTargets.mapTo(linkedSetOf()) { targetKeyOf(it, homeHostId) }
    val authorizedHosts = when {
        !anyProject -> resolveAuthorizedHostsFromSelection(
            anyProject = false,
            selectedKeys = selectedKeys,
            sections = sections,
            homeHostName = homeHostName,
        )
        projectsCustomized -> resolveAuthorizedHostsFromSelection(
            anyProject = true,
            selectedKeys = emptySet(),
            sections = sections,
            homeHostName = homeHostName,
        )
        else -> listOf(
            BotAuthorizedHost(
                hostId = null,
                hostName = homeHostName,
                projectMode = BotHostProjectMode.ALL_PROJECTS,
                projects = emptyList(),
            ),
        )
    }
    return BotDraft(
        name = trimmedName,
        handle = resolvedHandle,
        description = trimmedDescription,
        avatar = avatar,
        agentId = agentId,
        model = cleanModel,
        authorizedHosts = authorizedHosts,
        targets = if (anyProject) emptyList() else selectedTargets,
        scope = scope,
        limits = limits,
        roleMarkdown = trimmedRole.takeIf { it.isNotEmpty() },
    )
}

/**
 * Builds a minimal [BotChanges] payload for `bots.update`, preserving custom avatars and desktop
 * grant structures when those sections were not edited, and selecting `authorizedHosts` vs `targets`
 * according to the host's reported schema.
 */
internal fun buildBotChanges(
    existing: BotView,
    name: String,
    handleInput: String,
    description: String,
    selectedAvatar: BotAvatar,
    avatarEdited: Boolean,
    agentId: String,
    model: String?,
    projectsModified: Boolean,
    anyProject: Boolean,
    selectedTargets: List<BotTargetRef>,
    sections: List<BotProjectSection>,
    homeHostId: String,
    homeHostName: String,
    scope: PermissionScope,
    limits: BotLimits,
    roleMarkdown: String,
): BotChanges {
    val trimmedName = name.trim().take(BOT_NAME_MAX_CHARS)
    val resolvedHandle = resolveSubmittedBotHandle(trimmedName, handleInput)
    val trimmedDescription = description.trim().take(BOT_DESCRIPTION_MAX_CHARS)
    val cleanModel = model?.trim()?.takeIf { it.isNotEmpty() }
    val clearModel = cleanModel == null && !existing.model.isNullOrBlank()
    val modelChanged = cleanModel != existing.model?.trim()?.takeIf { it.isNotEmpty() }
    val agentChanged = agentId != existing.agentId
    val avatarToSend = when {
        avatarEdited -> selectedAvatar
        existing.avatar is BotAvatar.Preset && selectedAvatar != existing.avatar -> selectedAvatar
        else -> null
    }
    val selectedKeys = selectedTargets.mapTo(linkedSetOf()) { targetKeyOf(it, homeHostId) }
    val nextAuthorizedHosts = if (projectsModified && existing.authorizedHosts != null) {
        resolveAuthorizedHostsFromSelection(
            anyProject = anyProject,
            selectedKeys = selectedKeys,
            sections = sections,
            homeHostName = homeHostName,
        )
    } else {
        null
    }
    val nextTargets = if (projectsModified && existing.authorizedHosts == null) {
        if (anyProject) emptyList() else selectedTargets
    } else {
        null
    }
    val trimmedRole = roleMarkdown.take(BOT_ROLE_MAX_CHARS)

    return BotChanges(
        name = trimmedName,
        handle = resolvedHandle,
        description = trimmedDescription,
        avatar = avatarToSend,
        agentId = if (agentChanged) agentId else null,
        model = if (modelChanged && !clearModel) cleanModel else null,
        clearModel = clearModel,
        authorizedHosts = nextAuthorizedHosts,
        targets = nextTargets,
        scope = if (scope != existing.scope) scope else null,
        limits = if (limits != existing.limits) limits else null,
        roleMarkdown = if (trimmedRole != existing.roleMarkdown) trimmedRole else null,
    )
}
