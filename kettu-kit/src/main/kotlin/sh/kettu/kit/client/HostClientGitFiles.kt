package sh.kettu.kit.client

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.BranchList
import sh.kettu.kit.model.ChangedFile
import sh.kettu.kit.model.CommitDetails
import sh.kettu.kit.model.FieldPatch
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.FileDiff
import sh.kettu.kit.model.FileList
import sh.kettu.kit.model.FileSearch
import sh.kettu.kit.model.FileWritten
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.GitTools
import sh.kettu.kit.model.ImportableSessions
import sh.kettu.kit.model.IssueLookup
import sh.kettu.kit.model.MediaFile
import sh.kettu.kit.model.MediaRead
import sh.kettu.kit.model.MediaReferences
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.NoProject
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectWorktreeSettings
import sh.kettu.kit.model.PullRequest
import sh.kettu.kit.model.PullRequestDraft
import sh.kettu.kit.model.SessionSort
import sh.kettu.kit.model.SessionSummary
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID
import kotlin.coroutines.coroutineContext

// ============================================================================
// 项目管理、Git 仓库操作、项目文件与媒体读取 RPC
// （1:1 对照 HostClient+Projects.swift / HostClient+Git.swift / HostClient+Files.swift）
// ============================================================================

// ----------------------------------------------------------------------------
// Projects、会话导入与本地已检测 Harness 程序
// ----------------------------------------------------------------------------

suspend fun HostClient.addProject(path: String): Project =
    call("projects.add", buildJsonObject { put("path", path) })

/** Updates a project's display name, folders, or custom icon (pass FieldPatch.Set(null) to reset icon). */
suspend fun HostClient.updateProject(
    path: String,
    name: FieldPatch<String?> = FieldPatch.Unchanged,
    folders: List<String>? = null,
    icon: FieldPatch<ProjectIcon?> = FieldPatch.Unchanged,
): Project = call("projects.update", buildJsonObject {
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
})

/** Convenience RPC for setting or clearing a project's custom icon. */
suspend fun HostClient.updateProjectIcon(path: String, icon: ProjectIcon?): Project =
    updateProject(path = path, icon = FieldPatch.Set(icon))

/** The list whose order `projects.setSessionSort` sets. */
sealed class SessionSortGroup {
    data class Project(val path: String) : SessionSortGroup()
    data object NoProject : SessionSortGroup()
    data object Pinned : SessionSortGroup()
}

suspend fun HostClient.removeProject(path: String) {
    send("projects.remove", buildJsonObject { put("path", path) })
}

/** Places a project immediately before [before] on the same host, or last when [before] is null. */
suspend fun HostClient.moveProject(path: String, before: String?) {
    send("projects.move", buildJsonObject {
        put("path", path)
        put("before", before?.let { JsonPrimitive(it) } ?: JsonNull)
    })
}

/** Fetches the No project group's sort orders and the Pinned group's sort orders. */
suspend fun HostClient.noProject(): NoProject = call("projects.noProject")

/**
 * Pins or unpins a project (`path != null`) or No project (`path == null`) via `projects.pin`.
 * Without [sidebarPins], `scope` is never sent.
 */
suspend fun HostClient.pinProject(
    path: String?,
    pinned: Boolean,
    scope: PinScope? = null,
    sidebarPins: Boolean = true,
) {
    if (pinned && scope == PinScope.PROJECT) {
        throw HostRpcException("invalid_params", "Projects cannot be pinned in project scope")
    }
    if (pinned && scope == PinScope.SIDEBAR && !sidebarPins) {
        throw HostRpcException("unsupported", "Host does not support global sidebar pins")
    }
    val wireScope = if (pinned && sidebarPins) scope else null
    send("projects.pin", buildJsonObject {
        put("path", path?.let { JsonPrimitive(it) } ?: JsonNull)
        put("pinned", pinned)
        if (wireScope != null) put("scope", wireScope.rawValue)
    })
}

/** Sets how a project, No project, or Pinned group orders its sessions and tasks. */
suspend fun HostClient.setSessionSort(
    sort: SessionSort,
    group: SessionSortGroup,
    order: List<String>? = null,
) {
    send("projects.setSessionSort", buildJsonObject {
        put("sort", sort.rawValue)
        when (group) {
            is SessionSortGroup.Project -> put("path", group.path)
            SessionSortGroup.NoProject -> put("path", JsonNull)
            SessionSortGroup.Pinned -> put("pinned", true)
        }
        if (order != null) {
            put("order", JsonArray(order.map { JsonPrimitive(it) }))
        }
    })
}

suspend fun HostClient.worktreeSettings(path: String): ProjectWorktreeSettings =
    call("projects.worktreeSettings", buildJsonObject { put("path", path) })

suspend fun HostClient.setWorktreeSettings(path: String, settings: ProjectWorktreeSettings) {
    send("projects.setWorktreeSettings", buildJsonObject {
        put("path", path)
        put("settings", settings.toWireJson())
    })
}

suspend fun HostClient.gitBranches(projectPath: String): BranchList =
    call("git.branches", buildJsonObject { put("projectPath", projectPath) })

suspend fun HostClient.importableSessions(
    agentId: String,
    projectPath: String,
    cursor: String? = null,
): ImportableSessions = call("agents.listSessions", buildJsonObject {
    put("agentId", agentId)
    put("projectPath", projectPath)
    if (cursor != null) put("cursor", cursor)
})

suspend fun HostClient.importSession(
    agentId: String,
    projectPath: String,
    acpSessionId: String,
    fork: Boolean = false,
): SessionSummary = call("sessions.import", buildJsonObject {
    put("agentId", agentId)
    put("projectPath", projectPath)
    put("acpSessionId", acpSessionId)
    if (fork) put("fork", true)
})

suspend fun HostClient.detectedPrograms(): List<String> = call("agents.detectedPrograms")

// ----------------------------------------------------------------------------
// Git 状态、变更、Diff、提交、PR 与发布操作
// ----------------------------------------------------------------------------

private fun gitWatchParams(projectPath: String, watcher: String?): JsonObject = buildJsonObject {
    put("projectPath", projectPath)
    if (watcher != null) put("watcher", watcher)
}

private suspend fun HostClient.gitOperation(method: String, params: JsonObject): GitStatus {
    val result = channel.request(method, params) as? JsonObject
    val statusEl = result?.get("status")
        ?: throw HostRpcException("internal", "主机对 $method 缺少 status 字段")
    return ModelJson.decodeFromJsonElement(statusEl)
}

suspend fun HostClient.gitStatus(projectPath: String, watcher: String? = null): GitStatus =
    call("git.status", gitWatchParams(projectPath, watcher))

suspend fun HostClient.gitUnwatch(projectPath: String, watcher: String? = null) {
    send("git.unwatch", gitWatchParams(projectPath, watcher))
}

suspend fun HostClient.gitChanges(projectPath: String): List<ChangedFile> =
    call("git.changes", buildJsonObject { put("projectPath", projectPath) })

suspend fun HostClient.fileDiff(
    projectPath: String,
    path: String,
    oldPath: String?,
    ref: String? = null,
): FileDiff = call("git.fileDiff", buildJsonObject {
    put("projectPath", projectPath)
    put("path", path)
    put("oldPath", oldPath?.let { JsonPrimitive(it) } ?: JsonNull)
    put("ref", ref?.let { JsonPrimitive(it) } ?: JsonNull)
})

suspend fun HostClient.gitCommit(projectPath: String, oid: String): CommitDetails =
    call("git.commit", buildJsonObject {
        put("projectPath", projectPath)
        put("oid", oid)
    })

suspend fun HostClient.pullRequest(url: String): PullRequest =
    call("git.pullRequest", buildJsonObject { put("url", url) })

suspend fun HostClient.issue(url: String): IssueLookup =
    call("git.issue", buildJsonObject { put("url", url) })

suspend fun HostClient.avatarUrl(login: String): String? =
    callNullable("git.avatarUrl", buildJsonObject { put("login", login) })

suspend fun HostClient.watchReferences(urls: List<String>) {
    send("git.watchReferences", buildJsonObject {
        put("urls", JsonArray(urls.map { JsonPrimitive(it) }))
    })
}

suspend fun HostClient.gitTools(): GitTools = call("git.tools")

suspend fun HostClient.currentPullRequest(projectPath: String): PullRequest? =
    callNullable("git.currentPullRequest", buildJsonObject { put("projectPath", projectPath) })

suspend fun HostClient.gitFetch(projectPath: String): GitStatus =
    gitOperation("git.fetch", buildJsonObject { put("projectPath", projectPath) })

suspend fun HostClient.gitPull(projectPath: String): GitStatus =
    gitOperation("git.pull", buildJsonObject { put("projectPath", projectPath) })

suspend fun HostClient.gitPush(projectPath: String, remote: String, branch: String): GitStatus =
    gitOperation("git.push", buildJsonObject {
        put("projectPath", projectPath)
        put("remote", remote)
        put("branch", branch)
    })

suspend fun HostClient.gitCommitChanges(
    projectPath: String,
    message: String,
    paths: List<String>,
): GitStatus = gitOperation("git.commitChanges", buildJsonObject {
    put("projectPath", projectPath)
    put("message", message)
    put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
})

suspend fun HostClient.gitCreatePullRequest(
    projectPath: String,
    title: String,
    body: String = "",
    base: String,
    draft: Boolean = false,
): PullRequest = call("git.createPullRequest", buildJsonObject {
    put("projectPath", projectPath)
    put("title", title)
    put("body", body)
    put("base", base)
    put("draft", draft)
})

suspend fun HostClient.gitDiscard(projectPath: String, paths: List<String>): GitStatus =
    gitOperation("git.discardChanges", buildJsonObject {
        put("projectPath", projectPath)
        put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
    })

suspend fun HostClient.gitSwitchBranch(
    projectPath: String,
    branch: String,
    create: Boolean,
): GitStatus = gitOperation("git.switchBranch", buildJsonObject {
    put("projectPath", projectPath)
    put("branch", branch)
    put("create", create)
})

suspend fun HostClient.gitPublishBranch(projectPath: String, remote: String): GitStatus =
    gitOperation("git.publishBranch", buildJsonObject {
        put("projectPath", projectPath)
        put("remote", remote)
    })

suspend fun HostClient.gitPublishRepository(
    projectPath: String,
    name: String,
    isPublic: Boolean,
): GitStatus = gitOperation("git.publish", buildJsonObject {
    put("projectPath", projectPath)
    put("name", name)
    put("visibility", if (isPublic) "public" else "private")
})

suspend fun HostClient.gitCommitMessage(projectPath: String, paths: List<String>): String =
    call("git.commitMessage", buildJsonObject {
        put("projectPath", projectPath)
        put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
    })

suspend fun HostClient.gitPullRequestDraft(projectPath: String, base: String): PullRequestDraft =
    call("git.pullRequestDraft", buildJsonObject {
        put("projectPath", projectPath)
        put("base", base)
    })

// ----------------------------------------------------------------------------
// Files 文件读写、搜索、管理与 Media 分片读取
// ----------------------------------------------------------------------------

suspend fun HostClient.files(projectPath: String): FileList =
    call("files.list", buildJsonObject { put("projectPath", projectPath) })

suspend fun HostClient.readFile(projectPath: String, path: String): FileContent =
    call("files.read", buildJsonObject {
        put("projectPath", projectPath)
        put("path", path)
    })

suspend fun HostClient.searchFiles(projectPath: String, query: String): FileSearch =
    call("files.search", buildJsonObject {
        put("projectPath", projectPath)
        put("query", query)
    })

suspend fun HostClient.readMedia(
    projectPath: String,
    path: String,
    sessionId: String? = null,
    offset: Int? = null,
    length: Int? = null,
): MediaRead {
    val result = channel.request("media.read", buildJsonObject {
        put("projectPath", projectPath)
        put("path", path)
        if (sessionId != null) put("sessionId", sessionId)
        if (offset != null) put("offset", offset)
        if (length != null) put("length", length)
    }) as? JsonObject ?: throw HostRpcException("internal", "主机对 media.read 返回了无效响应")
    return MediaRead.fromJson(result)
}

/**
 * Queries `media.read` across ordered path candidates ([MediaReferences.readCandidates]) so
 * out-of-project media files match the host's thread-mention check regardless of percent-encoding.
 */
suspend fun HostClient.readMediaWithFallback(
    projectPath: String,
    path: String,
    sessionId: String? = null,
    offset: Int? = null,
    length: Int? = null,
): MediaRead {
    val candidates = MediaReferences.readCandidates(path)
    var bestFailure: MediaRead = MediaRead.NotFound
    for ((index, candidate) in candidates.withIndex()) {
        val read = readMedia(
            projectPath = projectPath,
            path = candidate,
            sessionId = sessionId,
            offset = offset,
            length = length,
        )
        when (read) {
            is MediaRead.Granted -> return read
            MediaRead.NotFound -> bestFailure = MediaRead.NotFound
            MediaRead.Forbidden -> if (index == 0) bestFailure = MediaRead.Forbidden
            else -> return read
        }
    }
    return bestFailure
}

private fun MediaRead.requireGranted(): MediaRead.Granted = when (this) {
    is MediaRead.Granted -> this
    MediaRead.NotFound -> throw HostRpcException("media_read_failed", "File not found", reason = "not_found")
    MediaRead.Forbidden -> throw HostRpcException("media_read_failed", "Access denied", reason = "forbidden")
    MediaRead.NotMedia -> throw HostRpcException("media_read_failed", "Unsupported media type", reason = "not_media")
    is MediaRead.Unsupported -> throw HostRpcException(
        "media_read_failed",
        "Unsupported media response ($kind)",
        reason = "unsupported",
    )
}

/**
 * Streams a remote media file (including session-authorized out-of-project media) into a local cache
 * directory via `media.read`, returning `(file, mediaFile)` on success or throwing if denied/missing,
 * truncated, mutated mid-transfer, or cancelled. Any failure or cancellation removes the temporary
 * cache directory before rethrowing.
 */
suspend fun HostClient.downloadMediaToDir(
    cacheRoot: File,
    projectPath: String,
    path: String,
    sessionId: String? = null,
    chunkSize: Int = 1024 * 1024,
): Pair<File, MediaFile> {
    require(chunkSize > 0) { "chunkSize must be positive: $chunkSize" }
    val first = readMediaWithFallback(
        projectPath = projectPath,
        path = path,
        sessionId = sessionId,
        offset = 0,
        length = chunkSize,
    ).requireGranted()
    val media = first.media
    val expectedSize = media.size.toLong()
    if (expectedSize < 0L) {
        throw IOException("Invalid remote media size: ${media.size}")
    }
    val safeName = media.name
        .replace('/', '_')
        .replace('\\', '_')
        .replace('\u0000', '_')
        .trim()
        .takeUnless { it.isEmpty() || it == "." || it == ".." }
        ?: "media"
    if (expectedSize > 0L && first.bytes.isEmpty()) {
        throw IOException("Incomplete media download for $safeName: expected $expectedSize bytes, received 0")
    }
    if (first.bytes.size.toLong() > expectedSize) {
        throw IOException(
            "Media download exceeded expected size for $safeName: expected $expectedSize bytes, received ${first.bytes.size}",
        )
    }

    val dir = File(cacheRoot, "kettu-media-${UUID.randomUUID()}")
    val outFile = File(dir, safeName)
    var received = first.bytes.size.toLong()
    try {
        withContext(Dispatchers.IO) {
            if (!dir.mkdirs() && !dir.isDirectory) {
                throw IOException("Failed to create media cache directory: ${dir.path}")
            }
            FileOutputStream(outFile).use { fos ->
                if (first.bytes.isNotEmpty()) fos.write(first.bytes)
                while (received < expectedSize) {
                    coroutineContext.ensureActive()
                    val next = readMediaWithFallback(
                        projectPath = projectPath,
                        path = path,
                        sessionId = sessionId,
                        offset = received.toInt(),
                        length = chunkSize,
                    ).requireGranted()
                    if (next.media.size != media.size) {
                        throw IOException(
                            "Remote media changed during download for $safeName: expected $expectedSize bytes, got ${next.media.size}",
                        )
                    }
                    if (next.bytes.isEmpty()) {
                        throw IOException(
                            "Incomplete media download for $safeName: expected $expectedSize bytes, received $received",
                        )
                    }
                    val nextTotal = received + next.bytes.size.toLong()
                    if (nextTotal > expectedSize) {
                        throw IOException(
                            "Media download exceeded expected size for $safeName: expected $expectedSize bytes, received $nextTotal",
                        )
                    }
                    fos.write(next.bytes)
                    received = nextTotal
                }
                fos.flush()
            }
        }
        if (received != expectedSize) {
            throw IOException("Incomplete media download for $safeName: expected $expectedSize bytes, received $received")
        }
        return outFile to media
    } catch (t: Throwable) {
        withContext(NonCancellable + Dispatchers.IO) {
            runCatching { dir.deleteRecursively() }
        }
        throw t
    }
}

suspend fun HostClient.createFile(projectPath: String, path: String, folder: Boolean) {
    send("files.create", buildJsonObject {
        put("projectPath", projectPath)
        put("path", path)
        put("kind", if (folder) "folder" else "file")
    })
}

suspend fun HostClient.renameFile(projectPath: String, from: String, to: String) {
    send("files.rename", buildJsonObject {
        put("projectPath", projectPath)
        put("from", from)
        put("to", to)
    })
}

suspend fun HostClient.copyFiles(projectPath: String, paths: List<String>, folder: String): List<String> =
    call("files.copy", buildJsonObject {
        put("projectPath", projectPath)
        put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
        put("folder", folder)
    })

suspend fun HostClient.deleteFiles(
    projectPath: String,
    paths: List<String>,
    permanently: Boolean = false,
) {
    send("files.delete", buildJsonObject {
        put("projectPath", projectPath)
        put("paths", JsonArray(paths.map { JsonPrimitive(it) }))
        if (permanently) put("permanently", true)
    })
}

/**
 * Writes UTF-8 [text] to a project file via `files.write`.
 *
 * Pass the SHA-256 [version] obtained from `files.read` to detect concurrent edits on the host
 * (the host rejects with `conflict` if the file changed), or pass `null` to overwrite anyway.
 */
suspend fun HostClient.writeFile(
    projectPath: String,
    path: String,
    text: String,
    version: String?,
): FileWritten = call(
    "files.write",
    buildJsonObject {
        put("projectPath", projectPath)
        put("path", path)
        put("text", text)
        put("version", version?.let { JsonPrimitive(it) } ?: JsonNull)
    },
)

/** True when `files.write` rejected the write because the file changed on disk since reading. */
val HostRpcException.isFileConflict: Boolean
    get() = code == "conflict"

/** True when `files.delete` could not move a file to Trash (offering permanent delete fallback). */
val HostRpcException.isTrashUnavailable: Boolean
    get() = code == "unavailable"
