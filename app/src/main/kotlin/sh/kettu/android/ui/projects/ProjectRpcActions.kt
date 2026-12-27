package cn.sparkon.tutti.ui.projects

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.runCatchingActive
import sh.kettu.kit.client.SessionSortGroup
import sh.kettu.kit.client.pinProject as rpcPinProject
import sh.kettu.kit.client.setSessionSort
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.FieldPatch
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSort
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.WorktreeSavedCommits
import sh.kettu.kit.push.NotificationsUpdate

/**
 * Direct host RPC wrappers and pure project/session logic helpers used across Home and Projects
 * screens (keeping HostModel/HostClient untouched during parallel workstream development).
 */
object ProjectRpcActions {

    private val WINDOWS_DRIVE_PREFIX = Regex("""^[a-zA-Z]:[\\/]""")
    private val POSIX_SAFE_ARG = Regex("""^[\w@%+=:,./-]+$""")
    private val WINDOWS_SAFE_ARG = Regex("""^[\w@%+=:,./\\-]+$""")

    /**
     * Builds the CLI command that resumes [summary] in its harness's own CLI from its folder,
     * matching iOS `ResumeCommand.of` 1:1. Returns null for unsupported harnesses or added agents.
     */
    fun resumeCommandOf(summary: SessionSummary): String? {
        val acpId = summary.acpSessionId?.takeIf { it.isNotBlank() } ?: return null
        if ('~' in summary.agentId) return null
        val folder = summary.folder
        val isWindows = isWindowsPath(folder)
        val quote: (String) -> String = if (isWindows) ::quoteWindows else ::quotePosix
        val cd = "${if (isWindows) "pushd" else "cd"} ${quote(folder)} && "
        return when (summary.agentId) {
            "claude-code" -> "${cd}claude --resume ${quote(acpId)}"
            "codex" -> "${cd}codex resume ${quote(acpId)}"
            else -> null
        }
    }

    /** Tells the computer's shell by the form of a [folder] on it. */
    private fun isWindowsPath(folder: String): Boolean =
        WINDOWS_DRIVE_PREFIX.containsMatchIn(folder) || folder.startsWith("\\\\")

    /** What brings the commits a removal saved back on a branch, run in a terminal on the computer. */
    fun restoreCommand(saved: List<WorktreeSavedCommits>): String = saved.mapIndexed { index, entry ->
        val name = if (index == 0) "recovered" else "recovered-${index + 1}"
        val repo = if (isWindowsPath(entry.repo)) quoteWindows(entry.repo) else quotePosix(entry.repo)
        "git -C $repo branch $name ${entry.ref}"
    }.joinToString("\n")

    private fun quotePosix(arg: String): String =
        if (POSIX_SAFE_ARG.matches(arg)) arg else "'${arg.replace("'", "'\\''")}'"

    private fun quoteWindows(arg: String): String =
        if (WINDOWS_SAFE_ARG.matches(arg)) arg else "\"${arg.replace("\"", "\"\"")}\""

    /**
     * Collects all active user-started sub-sessions descending from [sessionId], oldest first
     * (matching iOS `HostModel.subSessions(of:)`).
     */
    fun userSubSessionsOf(hostState: HostUiState, sessionId: String): List<SessionSummary> {
        val out = mutableListOf<SessionSummary>()
        val queue = ArrayDeque<String>()
        val seen = HashSet<String>()
        queue.add(sessionId)
        seen.add(sessionId)
        while (queue.isNotEmpty()) {
            val parent = queue.removeFirst()
            val kids = hostState.sessions
                .filter { it.parentId == parent && it.archivedAt == null }
                .sortedWith(compareBy<SessionSummary> { it.createdAt }.thenBy { it.id })
            for (kid in kids) {
                if (seen.add(kid.id)) {
                    if (kid.origin == SessionOrigin.USER) out.add(kid)
                    queue.add(kid.id)
                }
            }
        }
        return out
    }

    /** Pins or unpins a project (`path != null`) or the No project group (`path == null`). */
    suspend fun pinProject(
        host: HostModel,
        path: String?,
        pinned: Boolean,
        scope: PinScope? = null,
    ): Result<Unit> = runCatchingActive {
        host.client.rpcPinProject(
            path = path,
            pinned = pinned,
            scope = scope,
            sidebarPins = host.state.value.supportsSidebarPins,
        )
        host.refreshAll()
    }

    /** Saves the custom order of pinned project paths on [host]. */
    suspend fun setPinnedProjectOrder(host: HostModel, order: List<String>): Result<Unit> = runCatchingActive {
        host.client.channel.request(
            "projects.setPinnedOrder",
            buildJsonObject {
                put("order", JsonArray(order.map { JsonPrimitive(it) }))
            },
        )
        host.refreshAll()
    }

    /** Archives [path] and its sessions on [host]. */
    suspend fun archiveProject(host: HostModel, path: String): Result<Project> = runCatchingActive {
        val raw = host.client.channel.request(
            "projects.archive",
            buildJsonObject { put("path", path) },
        ) ?: throw HostRpcException("internal", "Empty response from projects.archive")
        val decoded = KettuJson.decodeFromJsonElement<Project>(raw)
        host.refreshAll()
        decoded
    }

    /** Unarchives [path] on [host]. */
    suspend fun unarchiveProject(host: HostModel, path: String): Result<Project> = runCatchingActive {
        val raw = host.client.channel.request(
            "projects.unarchive",
            buildJsonObject { put("path", path) },
        ) ?: throw HostRpcException("internal", "Empty response from projects.unarchive")
        val decoded = KettuJson.decodeFromJsonElement<Project>(raw)
        host.refreshAll()
        decoded
    }

    /** Rescans discovered repositories inside [path] on [host]. */
    suspend fun rescanProject(host: HostModel, path: String): Result<Project> = runCatchingActive {
        val raw = host.client.channel.request(
            "projects.rescan",
            buildJsonObject { put("path", path) },
        ) ?: throw HostRpcException("internal", "Empty response from projects.rescan")
        val decoded = KettuJson.decodeFromJsonElement<Project>(raw)
        host.refreshAll()
        decoded
    }

    /**
     * Updates a project's display name, multi-folder list, custom icon, and ignored repositories
     * via `projects.update`.
     */
    suspend fun updateProjectFull(
        host: HostModel,
        path: String,
        name: FieldPatch<String?> = FieldPatch.Unchanged,
        folders: List<String>? = null,
        icon: FieldPatch<ProjectIcon?> = FieldPatch.Unchanged,
        ignoreRepositories: List<String>? = null,
    ): Result<Project> = runCatchingActive {
        val params = buildJsonObject {
            put("path", path)
            if (name is FieldPatch.Set) {
                put("name", name.value?.let { JsonPrimitive(it) } ?: JsonNull)
            }
            if (folders != null) {
                put("folders", JsonArray(folders.map { JsonPrimitive(it) }))
            }
            if (icon is FieldPatch.Set) {
                put("icon", icon.value?.toWireJson() ?: JsonNull)
            }
            if (ignoreRepositories != null) {
                put("ignoreRepositories", JsonArray(ignoreRepositories.map { JsonPrimitive(it) }))
            }
        }
        val raw = host.client.channel.request("projects.update", params)
            ?: throw HostRpcException("internal", "Empty response from projects.update")
        val decoded = KettuJson.decodeFromJsonElement<Project>(raw)
        host.refreshAll()
        decoded
    }

    /** Sets per-project (or No project) session sorting on [host]. */
    suspend fun setProjectSessionSort(
        host: HostModel,
        projectPath: String?,
        sort: SessionSort,
    ): Result<Unit> = runCatchingActive {
        val group = if (projectPath != null) SessionSortGroup.Project(projectPath) else SessionSortGroup.NoProject
        host.client.setSessionSort(sort = sort, group = group)
        host.refreshAll()
    }

    /** Toggles push notification muting for [sessionId] on [host]. */
    suspend fun setSessionMuted(host: HostModel, sessionId: String, muted: Boolean): Result<Boolean> = runCatchingActive {
        val current = host.cachedNotificationChoices
        val nextMuted = if (muted) {
            (current.muted + sessionId).distinct()
        } else {
            current.muted.filterNot { it == sessionId }
        }
        val optimistic = current.copy(muted = nextMuted)
        host.rememberNotificationChoices(optimistic)
        val link = host.remote
        if (link != null) {
            val updated = link.setNotifications(NotificationsUpdate(muted = nextMuted))
            host.rememberNotificationChoices(updated.choices)
        }
        muted
    }

    /** Returns a normalized path with trailing separators stripped (except `/`). */
    fun normalizePath(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed == "/") return trimmed
        return trimmed.trimEnd('/', '\\')
    }

    /** Compares two host paths with platform-appropriate case and separator sensitivity. */
    fun samePath(a: String, b: String): Boolean {
        val na = normalizePath(a)
        val nb = normalizePath(b)
        if ('\\' in na || '\\' in nb) {
            return na.replace('/', '\\').equals(nb.replace('/', '\\'), ignoreCase = true)
        }
        return na == nb
    }

    /** Computes a repository path relative to [rootPath], or null if not nested inside it. */
    fun relativeRepoPath(rootPath: String, repoPath: String): String? {
        val isWin = '\\' in rootPath || WINDOWS_DRIVE_PREFIX.containsMatchIn(rootPath)
        val root = normalizePath(rootPath).replace('\\', '/')
        val child = normalizePath(repoPath).replace('\\', '/')
        val rootCmp = if (isWin) root.lowercase() else root
        val childCmp = if (isWin) child.lowercase() else child
        if (childCmp == rootCmp || !childCmp.startsWith("$rootCmp/")) return null
        val rel = child.drop(root.length + 1)
        val parts = rel.split('/').filter { it.isNotEmpty() && it != "." }
        if (parts.isEmpty() || ".." in parts) return null
        return parts.joinToString("/")
    }

    /** Shortens `/Users/<name>/...` or `/home/<name>/...` to `~/...` for display. */
    fun shortDisplayPath(path: String): String {
        val posix = path.replace('\\', '/')
        val macMatch = Regex("""^/Users/[^/]+(/.*)?$""").matchEntire(posix)
        if (macMatch != null) return "~${macMatch.groupValues[1]}"
        val linuxMatch = Regex("""^/home/[^/]+(/.*)?$""").matchEntire(posix)
        if (linuxMatch != null) return "~${linuxMatch.groupValues[1]}"
        return path
    }

    /** Extracts the last folder name from POSIX or Windows paths. */
    fun folderName(path: String): String {
        val trimmed = normalizePath(path)
        val idx = trimmed.lastIndexOfAny(charArrayOf('/', '\\'))
        return if (idx >= 0 && idx < trimmed.lastIndex) trimmed.substring(idx + 1) else trimmed
    }
}
