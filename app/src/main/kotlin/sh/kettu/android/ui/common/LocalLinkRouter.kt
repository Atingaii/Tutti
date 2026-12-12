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

/**
 * Pure routing decision produced when the user taps a Markdown link inside a session thread,
 * side chat, or Markdown file preview.
 */
internal sealed class LinkTapDecision {
    /** Navigate to `AppRoute.FileViewer` for a file inside the current project. */
    data class OpenProjectFile(val relativePath: String, val line: Int? = null) : LinkTapDecision()

    /** Open a remote image in the full-screen `ImageViewerDialog` via `media.read`. */
    data class OpenMediaImage(val path: String, val title: String) : LinkTapDecision()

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
 * Classifies and routes a tapped Markdown link [rawUrl] in either a session thread
 * ([relativeToFile] == null, [allowOutOfProjectMedia] == true) or a Markdown file preview
 * ([relativeToFile] != null, [allowOutOfProjectMedia] == false).
 */
internal fun routeLinkTap(
    rawUrl: String,
    projectPath: String?,
    relativeToFile: String? = null,
    allowOutOfProjectMedia: Boolean = relativeToFile == null,
): LinkTapDecision {
    val trimmed = rawUrl.trim()
    if (trimmed.isEmpty() || trimmed.startsWith("#")) {
        return LinkTapDecision.Ignore
    }

    if (KettuLink.isKettuUri(trimmed)) {
        return LinkTapDecision.OpenKettuUri(trimmed)
    }

    val normalizedProject = projectPath?.trim()?.takeIf { it.isNotEmpty() }
    if (LocalFileLink.isLocalTarget(trimmed) && normalizedProject == null) {
        return LinkTapDecision.ShowNotice("Can't open this file link.")
    }

    val action = LocalFileLink.classify(
        rawTarget = trimmed,
        projectPath = normalizedProject,
        relativeToFile = relativeToFile,
    )
    if (action != null) {
        val project = normalizedProject ?: return LinkTapDecision.ShowNotice("Can't open this file link.")
        return when (action) {
            is LocalFileLink.Action.ProjectFile -> {
                LinkTapDecision.OpenProjectFile(relativePath = action.relativePath, line = action.line)
            }
            is LocalFileLink.Action.Media -> {
                val projectRel = LocalFileLink.resolveProjectRelativePath(
                    raw = trimmed,
                    projectPath = project,
                    relativeToFile = relativeToFile,
                )
                when (action.kind) {
                    MediaKind.IMAGE -> {
                        if (allowOutOfProjectMedia) {
                            LinkTapDecision.OpenMediaImage(
                                path = projectRel ?: action.path,
                                title = MediaReferences.displayName(action.path),
                            )
                        } else if (projectRel != null) {
                            LinkTapDecision.OpenMediaImage(
                                path = projectRel,
                                title = MediaReferences.displayName(projectRel),
                            )
                        } else {
                            outOfProjectMediaNotice(trimmed)
                        }
                    }
                    MediaKind.VIDEO -> {
                        if (projectRel != null) {
                            LinkTapDecision.OpenProjectFile(relativePath = projectRel, line = null)
                        } else if (allowOutOfProjectMedia) {
                            LinkTapDecision.ShowNotice("Can't play this here")
                        } else {
                            outOfProjectMediaNotice(trimmed)
                        }
                    }
                    MediaKind.AUDIO, MediaKind.DOCUMENT, MediaKind.OTHER -> {
                        if (projectRel != null) {
                            LinkTapDecision.OpenProjectFile(relativePath = projectRel, line = null)
                        } else {
                            LinkTapDecision.ShowNotice("Can't play this here")
                        }
                    }
                }
            }
            is LocalFileLink.Action.Audio -> {
                val projectRel = LocalFileLink.resolveProjectRelativePath(
                    raw = trimmed,
                    projectPath = project,
                    relativeToFile = relativeToFile,
                )
                if (projectRel != null) {
                    LinkTapDecision.OpenProjectFile(relativePath = projectRel, line = null)
                } else if (allowOutOfProjectMedia) {
                    LinkTapDecision.ShowNotice("Can't play this here")
                } else {
                    outOfProjectMediaNotice(trimmed)
                }
            }
            is LocalFileLink.Action.Unreadable -> {
                val key = when (action.reason) {
                    LocalFileLink.UnreadableReason.OUTSIDE_PROJECT -> "This file is outside the project."
                    LocalFileLink.UnreadableReason.TRAVERSAL,
                    LocalFileLink.UnreadableReason.INVALID,
                    -> "Can't open this file link."
                }
                LinkTapDecision.ShowNotice(key)
            }
        }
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
    data class OpenFile(val relativePath: String) : DeliverableFileDecision()

    data class Rejected(
        val reason: LocalFileLink.UnreadableReason,
        val messageKey: String,
    ) : DeliverableFileDecision()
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
): DeliverableFileDecision {
    val trimmed = rawPath.trim()
    val normalizedProject = projectPath?.trim()?.takeIf { it.isNotEmpty() }
    if (trimmed.isEmpty() || normalizedProject == null) {
        return DeliverableFileDecision.Rejected(
            reason = LocalFileLink.UnreadableReason.INVALID,
            messageKey = "Can't open this file link.",
        )
    }

    val resolvedRelative = LocalFileLink.resolveProjectRelativePath(
        raw = trimmed,
        projectPath = normalizedProject,
    )
    if (resolvedRelative != null) {
        return DeliverableFileDecision.OpenFile(relativePath = resolvedRelative)
    }

    val reason = classifyRejectedDeliverableReason(trimmed, normalizedProject)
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
) {
    when (val decision = resolveDeliverableFile(rawPath = rawPath, projectPath = projectPath)) {
        is DeliverableFileDecision.OpenFile -> {
            val normalizedProject = projectPath!!.trim()
            onNavigate(AppRoute.FileViewer(hostId, normalizedProject, decision.relativePath))
        }
        is DeliverableFileDecision.Rejected -> {
            onError(KettuStrings.t(decision.messageKey))
        }
    }
}

/** 判别被拒绝的交付物路径原因（补充处理媒体扩展名绕过 [LocalFileLink.classify] 边界检查的场景）。 */
private fun classifyRejectedDeliverableReason(
    trimmedPath: String,
    normalizedProject: String,
): LocalFileLink.UnreadableReason {
    if (trimmedPath.startsWith("\\\\") || trimmedPath.startsWith("//")) {
        return LocalFileLink.UnreadableReason.INVALID
    }
    return when (val action = LocalFileLink.classify(rawTarget = trimmedPath, projectPath = normalizedProject)) {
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
