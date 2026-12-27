package cn.sparkon.tutti.ui.common

import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.session.inferImageMimeType
import sh.kettu.kit.client.readMediaWithFallback
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.MediaKind
import sh.kettu.kit.model.MediaRead
import sh.kettu.kit.model.MediaReferences
import sh.kettu.kit.model.Project

/**
 * Pure routing decision produced when the user taps a Markdown link or file reference inside a
 * session thread, side chat, or Markdown file preview.
 */
internal sealed class LinkTapDecision {
    /**
     * Navigate to `AppRoute.FileViewer` for a file inside a project root.
     *
     * When [projectPath] is non-null, callers must pass it as the target `projectPath` instead of
     * the session's primary folder (for example when a file matched a secondary root in a
     * multi-root project or the main repo of a worktree session).
     */
    data class OpenProjectFile(
        val relativePath: String,
        val line: Int? = null,
        val projectPath: String? = null,
    ) : LinkTapDecision()

    /** Open a remote image in the full-screen `ImageViewerDialog` via `media.read`. */
    data class OpenMediaImage(
        val path: String,
        val title: String,
        val projectPath: String? = null,
    ) : LinkTapDecision()

    /** Download and open/play a session-authorized remote audio, video, or document via `media.read`. */
    data class OpenMediaFile(
        val path: String,
        val title: String,
        val kind: MediaKind,
        val projectPath: String? = null,
    ) : LinkTapDecision()

    /** Route an in-app `kettu://` deep link through `AppModel.handleIncomingUri()`. */
    data class OpenKettuUri(val uri: String) : LinkTapDecision()

    /** Prompt confirmation before launching an external `http://`, `https://`, or `mailto:` URI. */
    data class ConfirmExternalUrl(val url: String) : LinkTapDecision()

    /** Show a localized in-app toast (by `KettuStrings` key) without calling system `ACTION_VIEW`. */
    data class ShowNotice(val messageKey: String) : LinkTapDecision()

    /** Ignore silently (for empty targets or in-page `#anchor` fragments). */
    data object Ignore : LinkTapDecision()
}

/**
 * Finds the registered [Project] that owns [projectPath] across its primary folder, additional
 * multi-root folders, and scanned repositories.
 */
internal fun findProjectForPath(projects: List<Project>, projectPath: String): Project? {
    val target = projectPath.trim()
    if (target.isEmpty()) return null
    projects.firstOrNull { LocalFileLink.sameProjectRoot(it.path, target) }?.let { return it }
    projects.firstOrNull { project ->
        project.folders?.any { LocalFileLink.sameProjectRoot(it, target) } == true
    }?.let { return it }
    return projects.firstOrNull { project ->
        project.repositories?.any { LocalFileLink.sameProjectRoot(it.path, target) } == true
    }
}

/**
 * Builds the ordered, deduplicated list of allowed file roots for a session:
 * active working folder (worktree path if any) first, then the session's base project path,
 * then the owning project's primary folder, multi-root folders, and non-missing repositories.
 */
internal fun collectSessionProjectRoots(
    projectFolder: String?,
    sessionProjectPath: String? = null,
    project: Project? = null,
): List<String> = LocalFileLink.normalizeProjectRoots(
    buildList {
        projectFolder?.let(::add)
        sessionProjectPath?.let(::add)
        if (project != null) {
            add(project.path)
            project.folders?.let(::addAll)
            project.repositories
                ?.filter { it.missing != true }
                ?.forEach { add(it.path) }
        }
    },
)

/**
 * Classifies and routes a tapped Markdown link [rawUrl] in either a session thread
 * ([relativeToFile] == null, [allowOutOfProjectMedia] == true) or a Markdown file preview
 * ([relativeToFile] != null, [allowOutOfProjectMedia] == false).
 */
internal fun routeLinkTap(
    rawUrl: String,
    projectPath: String?,
    relativeToFile: String? = null,
    allowOutOfProjectMedia: Boolean = relativeToFile == null,
    projectRoots: List<String> = emptyList(),
    explicitLine: Int? = null,
): LinkTapDecision {
    val trimmed = rawUrl.trim()
    if (trimmed.isEmpty() || trimmed.startsWith("#")) {
        return LinkTapDecision.Ignore
    }

    if (KettuLink.isKettuUri(trimmed)) {
        return LinkTapDecision.OpenKettuUri(trimmed)
    }

    val normalizedProject = projectPath?.trim()?.takeIf { it.isNotEmpty() }
    val roots = LocalFileLink.normalizeProjectRoots(
        buildList {
            if (normalizedProject != null) add(normalizedProject)
            addAll(projectRoots)
        },
    )
    val classified = LocalFileLink.classify(
        rawTarget = trimmed,
        projectRoots = roots,
        relativeToFile = relativeToFile,
    )
    return routeClassifiedTap(
        trimmed = trimmed,
        classified = classified,
        roots = roots,
        defaultProjectPath = normalizedProject,
        allowOutOfProjectMedia = allowOutOfProjectMedia,
        explicitLine = explicitLine,
        resolveProjectMedia = {
            if (roots.isEmpty()) {
                null
            } else {
                LocalFileLink.resolveProjectPath(
                    raw = trimmed,
                    projectRoots = roots,
                    relativeToFile = relativeToFile,
                )
            }
        },
    )
}

/**
 * Routes a tapped host file reference inside a session thread (tool location chip, tool diff
 * header, changes-card row, or message file reference) across all session/project [projectRoots]
 * (primary working folder first).
 *
 * Unlike [routeLinkTap] for Markdown links, non-`file:` paths preserve literal `#` and `%XX`
 * characters in file names while enforcing the same project boundary, traversal, and media
 * authorization rules.
 */
internal fun routeSessionFileTap(
    rawPath: String,
    projectRoots: List<String>,
    line: Int? = null,
    allowOutOfProjectMedia: Boolean = true,
): LinkTapDecision {
    val trimmed = rawPath.trim()
    if (trimmed.isEmpty() || trimmed.startsWith("#")) {
        return LinkTapDecision.Ignore
    }

    if (KettuLink.isKettuUri(trimmed)) {
        return LinkTapDecision.OpenKettuUri(trimmed)
    }

    val roots = LocalFileLink.normalizeProjectRoots(projectRoots)
    val classified = LocalFileLink.classifyFilePath(
        rawPath = trimmed,
        projectRoots = roots,
        explicitLine = line,
    )
    return routeClassifiedTap(
        trimmed = trimmed,
        classified = classified,
        roots = roots,
        defaultProjectPath = null,
        allowOutOfProjectMedia = allowOutOfProjectMedia,
        explicitLine = line,
        resolveProjectMedia = { actionPath ->
            if (roots.isEmpty()) {
                null
            } else if (LocalFileLink.isFileUri(trimmed)) {
                LocalFileLink.resolveProjectPath(raw = trimmed, projectRoots = roots)
            } else {
                LocalFileLink.resolveFileSystemPath(rawPath = actionPath, projectRoots = roots)
            }
        },
    )
}

private fun routeClassifiedTap(
    trimmed: String,
    classified: LocalFileLink.ClassifiedLink?,
    roots: List<String>,
    defaultProjectPath: String?,
    allowOutOfProjectMedia: Boolean,
    explicitLine: Int?,
    resolveProjectMedia: (actionPath: String) -> LocalFileLink.ResolvedProjectPath?,
): LinkTapDecision {
    fun projectOverride(matchedRoot: String?): String? =
        matchedRoot?.takeUnless { defaultProjectPath != null && it == defaultProjectPath }

    if (classified != null) {
        return when (val action = classified.action) {
            is LocalFileLink.Action.ProjectFile -> {
                val matchedRoot = classified.projectPath ?: roots.firstOrNull()
                if (matchedRoot == null) {
                    LinkTapDecision.ShowNotice("Can't open this file link.")
                } else {
                    LinkTapDecision.OpenProjectFile(
                        relativePath = action.relativePath,
                        line = explicitLine?.takeIf { it > 0 } ?: action.line,
                        projectPath = projectOverride(matchedRoot),
                    )
                }
            }
            is LocalFileLink.Action.Media -> {
                val projectResolved = resolveProjectMedia(action.path)
                val fallbackRoot = projectOverride(roots.firstOrNull())
                when (action.kind) {
                    MediaKind.IMAGE -> {
                        if (projectResolved != null) {
                            LinkTapDecision.OpenMediaImage(
                                path = projectResolved.relativePath,
                                title = MediaReferences.displayName(projectResolved.relativePath),
                                projectPath = projectOverride(projectResolved.root),
                            )
                        } else if (allowOutOfProjectMedia) {
                            LinkTapDecision.OpenMediaImage(
                                path = action.path,
                                title = MediaReferences.displayName(action.path),
                                projectPath = fallbackRoot,
                            )
                        } else {
                            outOfProjectMediaNotice(trimmed)
                        }
                    }
                    MediaKind.VIDEO, MediaKind.AUDIO, MediaKind.DOCUMENT -> {
                        if (projectResolved != null) {
                            LinkTapDecision.OpenProjectFile(
                                relativePath = projectResolved.relativePath,
                                line = null,
                                projectPath = projectOverride(projectResolved.root),
                            )
                        } else if (allowOutOfProjectMedia) {
                            LinkTapDecision.OpenMediaFile(
                                path = action.path,
                                title = MediaReferences.displayName(action.path),
                                kind = action.kind,
                                projectPath = fallbackRoot,
                            )
                        } else {
                            outOfProjectMediaNotice(trimmed)
                        }
                    }
                    MediaKind.OTHER -> {
                        if (projectResolved != null) {
                            LinkTapDecision.OpenProjectFile(
                                relativePath = projectResolved.relativePath,
                                line = null,
                                projectPath = projectOverride(projectResolved.root),
                            )
                        } else {
                            LinkTapDecision.ShowNotice("Can't play this here")
                        }
                    }
                }
            }
            is LocalFileLink.Action.Audio -> {
                val projectResolved = resolveProjectMedia(action.path)
                if (projectResolved != null) {
                    LinkTapDecision.OpenProjectFile(
                        relativePath = projectResolved.relativePath,
                        line = null,
                        projectPath = projectOverride(projectResolved.root),
                    )
                } else if (allowOutOfProjectMedia) {
                    LinkTapDecision.OpenMediaFile(
                        path = action.path,
                        title = MediaReferences.displayName(action.path),
                        kind = MediaKind.AUDIO,
                        projectPath = projectOverride(roots.firstOrNull()),
                    )
                } else {
                    outOfProjectMediaNotice(trimmed)
                }
            }
            is LocalFileLink.Action.Unreadable -> {
                val key = when (action.reason) {
                    LocalFileLink.UnreadableReason.OUTSIDE_PROJECT -> {
                        if (roots.isEmpty()) {
                            "Can't open this file link."
                        } else {
                            "This file is outside the project."
                        }
                    }
                    LocalFileLink.UnreadableReason.TRAVERSAL,
                    LocalFileLink.UnreadableReason.INVALID,
                    -> "Can't open this file link."
                }
                LinkTapDecision.ShowNotice(key)
            }
        }
    }
    if (LocalFileLink.isLocalTarget(trimmed) && roots.isEmpty()) {
        return LinkTapDecision.ShowNotice("Can't open this file link.")
    }

    if (LocalFileLink.isExternalLink(trimmed)) {
        return LinkTapDecision.ConfirmExternalUrl(trimmed)
    }

    return LinkTapDecision.ShowNotice("Cannot open link")
}

private fun outOfProjectMediaNotice(rawPath: String): LinkTapDecision.ShowNotice {
    val display = LocalFileLink.displayPath(rawPath)
    val isExplicitOutside = LocalFileLink.isFileUri(rawPath) ||
        display.startsWith("/") ||
        display.startsWith("~/") ||
        display.startsWith("~\\") ||
        display.matches(Regex("""^[a-zA-Z]:[\\/].*"""))
    val key = if (isExplicitOutside) {
        "This file is outside the project."
    } else {
        "Can't open this file link."
    }
    return LinkTapDecision.ShowNotice(key)
}

/**
 * 工作流文件交付物路径解析决策：
 * - [OpenFile]：已归一化为项目内 `/`-分隔相对路径，可安全传入 `AppRoute.FileViewer`；
 * - [Rejected]：越界、目录穿越、UNC、目录尾斜杠或非法路径，附带原因与本地化文案键。
 */
internal sealed class DeliverableFileDecision {
    data class OpenFile(
        val relativePath: String,
        val projectPath: String? = null,
    ) : DeliverableFileDecision()

    data class Rejected(
        val reason: LocalFileLink.UnreadableReason,
        val messageKey: String,
    ) : DeliverableFileDecision()
}

/**
 * Validated target for `FileViewerScreen`, guaranteeing that absolute, out-of-project, or
 * traversal paths are never sent directly to host `files.read`.
 */
internal sealed class FileViewerTarget {
    data class Valid(
        val projectPath: String,
        val relativePath: String,
    ) : FileViewerTarget()

    data class Invalid(
        val reason: LocalFileLink.UnreadableReason,
        val messageKey: String,
    ) : FileViewerTarget()
}

/**
 * Normalizes and validates a `FileViewerScreen` `(projectPath, filePath)` pair against
 * [projectPath] and any additional [projectRoots] before calling host `files.read`.
 */
internal fun resolveFileViewerTarget(
    projectPath: String,
    filePath: String,
    projectRoots: List<String> = emptyList(),
): FileViewerTarget {
    val roots = LocalFileLink.normalizeProjectRoots(
        buildList {
            if (projectPath.isNotBlank()) add(projectPath)
            addAll(projectRoots)
        },
    )
    if (roots.isEmpty()) {
        return FileViewerTarget.Invalid(
            reason = LocalFileLink.UnreadableReason.INVALID,
            messageKey = "Can't open this file link.",
        )
    }
    return when (
        val resolved = LocalFileLink.resolveFileSystemPathWithReason(
            rawPath = filePath,
            projectRoots = roots,
            rejectGlobs = false,
        )
    ) {
        is LocalFileLink.FileSystemPathResolution.InsideProject -> FileViewerTarget.Valid(
            projectPath = resolved.root,
            relativePath = resolved.relativePath,
        )
        is LocalFileLink.FileSystemPathResolution.Unreadable -> {
            val messageKey = when (resolved.reason) {
                LocalFileLink.UnreadableReason.OUTSIDE_PROJECT -> "This file is outside the project."
                LocalFileLink.UnreadableReason.TRAVERSAL,
                LocalFileLink.UnreadableReason.INVALID,
                -> "Can't open this file link."
            }
            FileViewerTarget.Invalid(reason = resolved.reason, messageKey = messageKey)
        }
    }
}

/**
 * 提取工作流文件交付物的兜底展示文件名，同时兼容 POSIX `/` 与 Windows `\` 分隔符。
 */
internal fun deliverableFileDisplayName(rawPath: String): String {
    val trimmed = rawPath.trim()
    if (trimmed.isEmpty()) return ""
    val withoutTrailing = trimmed.trimEnd('/', '\\')
    if (withoutTrailing.isEmpty()) return trimmed
    val lastSeparator = maxOf(withoutTrailing.lastIndexOf('/'), withoutTrailing.lastIndexOf('\\'))
    return if (lastSeparator >= 0 && lastSeparator < withoutTrailing.lastIndex) {
        withoutTrailing.substring(lastSeparator + 1)
    } else {
        withoutTrailing
    }
}

/**
 * 复用 [LocalFileLink] 将工作流文件交付物路径归一化为项目相对路径，并执行项目边界与安全校验：
 * - 支持项目内 POSIX / Windows 绝对路径与已有相对路径（统一输出 `/`-分隔相对路径）；
 * - 严格拒绝越界路径、目录穿越 `..`、UNC 路径、目录尾斜杠、空路径及其他非法路径。
 */
internal fun resolveDeliverableFile(
    rawPath: String,
    projectPath: String?,
    projectRoots: List<String> = emptyList(),
): DeliverableFileDecision {
    val trimmed = rawPath.trim()
    val normalizedProject = projectPath?.trim()?.takeIf { it.isNotEmpty() }
    val roots = LocalFileLink.normalizeProjectRoots(
        buildList {
            if (normalizedProject != null) add(normalizedProject)
            addAll(projectRoots)
        },
    )
    if (trimmed.isEmpty() || roots.isEmpty()) {
        return DeliverableFileDecision.Rejected(
            reason = LocalFileLink.UnreadableReason.INVALID,
            messageKey = "Can't open this file link.",
        )
    }

    val resolved = LocalFileLink.resolveProjectPath(
        raw = trimmed,
        projectRoots = roots,
    )
    if (resolved != null) {
        return DeliverableFileDecision.OpenFile(
            relativePath = resolved.relativePath,
            projectPath = resolved.root.takeUnless { normalizedProject != null && it == normalizedProject },
        )
    }

    val reason = classifyRejectedDeliverableReason(trimmed, roots)
    val messageKey = when (reason) {
        LocalFileLink.UnreadableReason.OUTSIDE_PROJECT -> "This file is outside the project."
        LocalFileLink.UnreadableReason.TRAVERSAL,
        LocalFileLink.UnreadableReason.INVALID,
        -> "Can't open this file link."
    }
    return DeliverableFileDecision.Rejected(reason = reason, messageKey = messageKey)
}

/**
 * 统一的工作流文件交付物打开入口：仅在路径归一化且通过项目边界校验时路由到 `AppRoute.FileViewer`，
 * 否则通过 [onError] 提示可读错误，绝不将绝对路径或非法路径传给文件接口。
 */
internal fun openDeliverableFile(
    hostId: String,
    projectPath: String?,
    rawPath: String,
    onNavigate: (AppRoute) -> Unit,
    onError: (String) -> Unit,
    projectRoots: List<String> = emptyList(),
) {
    when (val decision = resolveDeliverableFile(rawPath = rawPath, projectPath = projectPath, projectRoots = projectRoots)) {
        is DeliverableFileDecision.OpenFile -> {
            val targetProject = decision.projectPath ?: projectPath?.trim().orEmpty()
            if (targetProject.isBlank()) {
                onError(KettuStrings.t("Can't open this file link."))
                return
            }
            onNavigate(AppRoute.FileViewer(hostId, targetProject, decision.relativePath))
        }
        is DeliverableFileDecision.Rejected -> {
            onError(KettuStrings.t(decision.messageKey))
        }
    }
}

/** 判别被拒绝的交付物路径原因（补充处理媒体扩展名绕过 [LocalFileLink.classify] 边界检查的场景）。 */
private fun classifyRejectedDeliverableReason(
    trimmedPath: String,
    roots: List<String>,
): LocalFileLink.UnreadableReason {
    if (trimmedPath.startsWith("\\\\") || trimmedPath.startsWith("//")) {
        return LocalFileLink.UnreadableReason.INVALID
    }
    return when (val action = LocalFileLink.classify(rawTarget = trimmedPath, projectRoots = roots)?.action) {
        is LocalFileLink.Action.Unreadable -> action.reason
        is LocalFileLink.Action.Media,
        is LocalFileLink.Action.Audio,
        -> classifyRejectedMediaPath(trimmedPath)
        is LocalFileLink.Action.ProjectFile,
        null,
        -> LocalFileLink.UnreadableReason.INVALID
    }
}

/** 对未通过项目内路径解析的媒体路径区分非法、目录穿越与项目外路径。 */
private fun classifyRejectedMediaPath(rawPath: String): LocalFileLink.UnreadableReason {
    val display = LocalFileLink.displayPath(rawPath)
    if (
        display.isEmpty() ||
        display.startsWith("\\\\") ||
        display.startsWith("//") ||
        display.endsWith("/") ||
        display.endsWith("\\")
    ) {
        return LocalFileLink.UnreadableReason.INVALID
    }
    val segments = display.split('/', '\\')
    if (segments.any { it == ".." }) {
        return LocalFileLink.UnreadableReason.TRAVERSAL
    }
    val isExplicitOutside = LocalFileLink.isFileUri(rawPath) ||
        display.startsWith("/") ||
        display.startsWith("\\") ||
        display == "~" ||
        display.startsWith("~/") ||
        display.startsWith("~\\") ||
        display.matches(Regex("""^[a-zA-Z]:[\\/].*"""))
    return if (isExplicitOutside) {
        LocalFileLink.UnreadableReason.OUTSIDE_PROJECT
    } else {
        LocalFileLink.UnreadableReason.INVALID
    }
}

/** Creates a [ViewerImage] backed by host `media.read` with candidate fallback. */
internal fun createRemoteMediaViewerImage(
    host: HostModel,
    projectPath: String,
    path: String,
    title: String,
    sessionId: String?,
): ViewerImage = ViewerImage(
    id = "media:${host.id}:$projectPath:$path",
    mimeType = inferImageMimeType(title),
    title = title,
    load = {
        loadRemoteMediaImageBytes(
            host = host,
            projectPath = projectPath,
            path = path,
            sessionId = sessionId,
        )
    },
)

/** Reads full image bytes from the host via `media.read`, falling back across encoded/decoded candidates. */
internal suspend fun loadRemoteMediaImageBytes(
    host: HostModel,
    projectPath: String,
    path: String,
    sessionId: String?,
): ByteArray {
    return when (val read = host.client.readMediaWithFallback(projectPath, path, sessionId = sessionId)) {
        is MediaRead.Granted -> read.bytes.takeIf { it.isNotEmpty() }
            ?: throw IllegalStateException(KettuStrings.t("The picture has no content"))
        MediaRead.NotFound -> throw IllegalStateException(KettuStrings.t("Media file not found"))
        MediaRead.Forbidden -> throw IllegalStateException(KettuStrings.t("Media file is not accessible"))
        MediaRead.NotMedia -> throw IllegalStateException(KettuStrings.t("File is not a supported image"))
        is MediaRead.Unsupported -> throw IllegalStateException(KettuStrings.tf("Unsupported media response: %@", read.kind))
    }
}
