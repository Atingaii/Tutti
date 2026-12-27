package sh.kettu.kit.model

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets
import java.util.Locale

/**
 * Platform-independent parser and classifier for local file-path links inside agent replies and
 * Markdown previews, aligned with desktop (`local-links.ts`) and iOS (`LocalFileLink.swift`).
 *
 * Classifies `file:` URIs, POSIX/Windows absolute paths, and relative paths into project files,
 * media/audio targets, or unreadable paths with explicit security-boundary reasons, while leaving
 * external web/mailto URLs and in-page fragments untouched.
 */
object LocalFileLink {
    enum class UnreadableReason {
        OUTSIDE_PROJECT,
        TRAVERSAL,
        INVALID,
    }

    sealed class Action {
        /** Image or video target opened in the in-app media viewer via `media.read`. */
        data class Media(val path: String, val kind: MediaKind) : Action()

        /** Audio target referenced by path via `media.read`. */
        data class Audio(val path: String) : Action()

        /** Safe project-relative file opened in `FileViewerScreen` via `files.read`. */
        data class ProjectFile(val relativePath: String, val line: Int? = null) : Action()

        /** Local target that cannot be opened directly as a project file. */
        data class Unreadable(val path: String, val reason: UnreadableReason) : Action()
    }

    /**
     * Normalized `/`-separated relative path resolved inside one of a project or session's allowed
     * roots, paired with the matched [root] ready to pass as `projectPath` to host RPCs.
     */
    data class ResolvedProjectPath(
        val root: String,
        val relativePath: String,
        val line: Int? = null,
    )

    /**
     * Multi-root classification result pairing [action] with the matched [projectPath] root when
     * the target resolved inside one of the candidate project roots.
     */
    data class ClassifiedLink(
        val action: Action,
        val projectPath: String? = null,
    )

    /**
     * Outcome of validating a literal host filesystem path against candidate project roots for
     * `files.read`.
     */
    sealed class FileSystemPathResolution {
        data class InsideProject(val root: String, val relativePath: String) : FileSystemPathResolution()
        data class Unreadable(val path: String, val reason: UnreadableReason) : FileSystemPathResolution()
    }

    private data class ParsedFileUri(
        val path: String,
        val fragment: String?,
        val mediaRawPath: String,
    )

    private sealed class SegmentNormalization {
        data class Ok(val normalized: String) : SegmentNormalization()
        data object Traversal : SegmentNormalization()
        data object Empty : SegmentNormalization()
    }

    private val SCHEME_REGEX = Regex("""^[a-zA-Z][a-zA-Z\d+.-]*:""")
    private val DRIVE_REGEX = Regex("""^[a-zA-Z]:[\\/]""")
    private val DRIVE_RELATIVE_REGEX = Regex("""^[a-zA-Z]:(?![\\/])""")
    private val LINE_SUFFIX_REGEX =
        Regex("""^(.*?)(?::(\d+)(?:(?::\d+)|(?:[-–]\d+))?|#L(\d+)(?:-L?\d+)?)$""")
    private val FRAGMENT_LINE_REGEX = Regex("""^L(\d+)(?:-L?\d+)?$""")

    /**
     * Trims, drops blanks, and deduplicates candidate project roots while preserving their order
     * and original spelling (treating trailing-slash differences, repeated slashes, Windows case,
     * and macOS `/private/{tmp,var,etc}` aliases as equivalent roots).
     */
    fun normalizeProjectRoots(roots: Iterable<String>): List<String> {
        val seen = LinkedHashSet<String>()
        val normalized = ArrayList<String>()
        for (raw in roots) {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) continue
            if (seen.add(canonicalRootKey(trimmed))) {
                normalized.add(trimmed)
            }
        }
        return normalized
    }

    /**
     * Returns true when [a] and [b] refer to the same project root directory.
     */
    fun sameProjectRoot(a: String, b: String): Boolean {
        val left = a.trim()
        val right = b.trim()
        if (left.isEmpty() || right.isEmpty()) return false
        return canonicalRootKey(left) == canonicalRootKey(right)
    }

    /**
     * Returns true when [raw] represents a local file link (`file:` URI, Windows drive path, or
     * schemeless path) rather than an external URL, mailto link, fragment, or protocol-relative URL.
     */
    fun isLocalTarget(raw: String): Boolean {
        val value = raw.trim()
        if (value.isEmpty() || value.startsWith("#") || value.startsWith("//")) return false
        if (isFileUri(value)) return true
        if (hasDrive(value)) return true
        return !hasScheme(value)
    }

    /**
     * Returns true when [raw] is an external link safe to confirm and hand to the system handler
     * (`http://`, `https://`, or `mailto:`).
     */
    fun isExternalLink(raw: String): Boolean {
        val value = raw.trim()
        if (value.isEmpty() || value.any { it == '\n' || it == '\r' || it == '\u0000' }) return false
        val lower = value.lowercase(Locale.ROOT)
        return (lower.startsWith("http://") && value.length > 7) ||
            (lower.startsWith("https://") && value.length > 8) ||
            (lower.startsWith("mailto:") && value.length > 7)
    }

    /**
     * Classifies a local link target for in-app routing. Returns `null` when [rawTarget] is not a
     * local link (for example `https://...`, `mailto:...`, `#anchor`, or `//cdn...`).
     */
    fun classify(
        rawTarget: String,
        projectPath: String?,
        relativeToFile: String? = null,
    ): Action? = classify(
        rawTarget = rawTarget,
        projectRoots = listOfNotNull(projectPath),
        relativeToFile = relativeToFile,
    )?.action

    /**
     * Classifies a local link target across one or more candidate [projectRoots] (primary working
     * folder first). Returns `null` when [rawTarget] is not a local link.
     */
    fun classify(
        rawTarget: String,
        projectRoots: List<String>,
        relativeToFile: String? = null,
    ): ClassifiedLink? {
        val trimmed = rawTarget.trim()
        if (!isLocalTarget(trimmed)) return null
        if (containsInvalidControlChars(trimmed) || containsGlob(trimmed)) {
            return ClassifiedLink(Action.Unreadable(path = trimmed, reason = UnreadableReason.INVALID))
        }

        val decodedPath: String
        val fragment: String?
        val mediaRawPath: String
        if (isFileUri(trimmed)) {
            val parsed = parseFileUri(trimmed)
                ?: return ClassifiedLink(Action.Unreadable(path = trimmed, reason = UnreadableReason.INVALID))
            decodedPath = parsed.path
            fragment = parsed.fragment
            mediaRawPath = parsed.mediaRawPath
        } else {
            val hashIdx = trimmed.indexOf('#')
            val rawWithoutFragment: String
            val rawFragment: String?
            if (hashIdx >= 0) {
                rawWithoutFragment = trimmed.substring(0, hashIdx)
                rawFragment = trimmed.substring(hashIdx + 1)
            } else {
                rawWithoutFragment = trimmed
                rawFragment = null
            }
            val decoded = percentDecode(rawWithoutFragment) ?: rawWithoutFragment
            if (isUncPath(decoded)) {
                return ClassifiedLink(Action.Unreadable(path = decoded, reason = UnreadableReason.INVALID))
            }
            decodedPath = decoded
            fragment = rawFragment?.let { percentDecode(it) ?: it }
            mediaRawPath = decoded
        }

        val fragmentLine = fragment?.let(::parseFragmentLine)
        val (cleanPath, suffixLine) = splitLineSuffix(decodedPath)
        val line = fragmentLine ?: suffixLine
        if (cleanPath.isEmpty() || containsInvalidControlChars(cleanPath) || containsGlob(cleanPath)) {
            return ClassifiedLink(
                Action.Unreadable(path = cleanPath.ifEmpty { trimmed }, reason = UnreadableReason.INVALID),
            )
        }

        val roots = normalizeProjectRoots(projectRoots)

        // Media files route to `media.read`, which supports both project files and out-of-project
        // files explicitly named by the active session's thread.
        val mediaKind = FilePath.mediaKind(cleanPath)
            ?: if (FilePath.isDocument(cleanPath)) MediaKind.DOCUMENT else null
        if (mediaKind != null) {
            val resolvedInside = if (roots.isNotEmpty()) {
                resolveInsideProjectRoots(
                    raw = trimmed,
                    roots = roots,
                    relativeToFile = relativeToFile,
                )
            } else {
                null
            }
            val mediaPath = if (
                relativeToFile != null &&
                roots.isNotEmpty() &&
                !isAbsolute(cleanPath) &&
                !isHomeRelative(cleanPath)
            ) {
                resolvedInside?.relativePath ?: cleanPath
            } else if (isFileUri(mediaRawPath)) {
                mediaRawPath
            } else {
                cleanPath
            }
            when (mediaKind) {
                MediaKind.IMAGE, MediaKind.VIDEO, MediaKind.DOCUMENT -> return ClassifiedLink(
                    action = Action.Media(path = mediaPath, kind = mediaKind),
                    projectPath = resolvedInside?.root,
                )
                MediaKind.AUDIO -> return ClassifiedLink(
                    action = Action.Audio(path = mediaPath),
                    projectPath = resolvedInside?.root,
                )
                MediaKind.OTHER -> Unit
            }
        }

        // Non-media files open in `FileViewerScreen` via `files.read`, which strictly requires a
        // normalized project-relative path inside a project root.
        if (roots.isEmpty()) {
            return ClassifiedLink(Action.Unreadable(path = cleanPath, reason = UnreadableReason.OUTSIDE_PROJECT))
        }
        return resolveProjectFileAcrossRoots(
            cleanPath = cleanPath,
            line = line,
            roots = roots,
            relativeToFile = relativeToFile,
        )
    }

    /**
     * Classifies a host filesystem path (such as a tool location chip, tool diff path, or
     * changes-card row) across [projectRoots] (primary working folder first).
     *
     * Unlike [classify] for Markdown links, non-`file:` paths preserve literal `#` and `%XX`
     * characters in file names rather than stripping URI fragments or percent-decoding.
     */
    fun classifyFilePath(
        rawPath: String,
        projectRoots: List<String>,
        explicitLine: Int? = null,
    ): ClassifiedLink? {
        val trimmed = rawPath.trim()
        if (!isLocalTarget(trimmed)) return null
        if (containsInvalidControlChars(trimmed) || containsGlob(trimmed)) {
            return ClassifiedLink(Action.Unreadable(path = trimmed, reason = UnreadableReason.INVALID))
        }
        val normalizedExplicitLine = explicitLine?.takeIf { it > 0 }
        if (isFileUri(trimmed)) {
            val classified = classify(rawTarget = trimmed, projectRoots = projectRoots) ?: return null
            if (normalizedExplicitLine != null && classified.action is Action.ProjectFile) {
                return classified.copy(action = classified.action.copy(line = normalizedExplicitLine))
            }
            return classified
        }
        if (isUncPath(trimmed)) {
            return ClassifiedLink(Action.Unreadable(path = trimmed, reason = UnreadableReason.INVALID))
        }

        val cleanPath: String
        val line: Int?
        if (normalizedExplicitLine != null) {
            cleanPath = trimmed
            line = normalizedExplicitLine
        } else {
            val (head, suffixLine) = splitLineSuffix(trimmed)
            cleanPath = head
            line = suffixLine
        }
        if (cleanPath.isEmpty() || containsInvalidControlChars(cleanPath) || containsGlob(cleanPath)) {
            return ClassifiedLink(
                Action.Unreadable(path = cleanPath.ifEmpty { trimmed }, reason = UnreadableReason.INVALID),
            )
        }

        val roots = normalizeProjectRoots(projectRoots)
        val mediaKind = FilePath.mediaKind(cleanPath)
            ?: if (FilePath.isDocument(cleanPath)) MediaKind.DOCUMENT else null
        if (mediaKind != null) {
            val resolvedInside = resolveFileSystemPath(
                rawPath = cleanPath,
                projectRoots = roots,
                rejectGlobs = true,
            )
            when (mediaKind) {
                MediaKind.IMAGE, MediaKind.VIDEO, MediaKind.DOCUMENT -> return ClassifiedLink(
                    action = Action.Media(path = cleanPath, kind = mediaKind),
                    projectPath = resolvedInside?.root,
                )
                MediaKind.AUDIO -> return ClassifiedLink(
                    action = Action.Audio(path = cleanPath),
                    projectPath = resolvedInside?.root,
                )
                MediaKind.OTHER -> Unit
            }
        }

        if (roots.isEmpty()) {
            return ClassifiedLink(Action.Unreadable(path = cleanPath, reason = UnreadableReason.OUTSIDE_PROJECT))
        }
        return resolveProjectFileAcrossRoots(
            cleanPath = cleanPath,
            line = line,
            roots = roots,
            relativeToFile = null,
        )
    }

    /**
     * Resolves a local path written inside a previewed Markdown file ([relativeToFile], relative to
     * [projectPath]) into a normalized project-relative path with `/`, or returns `null` when it
     * escapes the project root, uses a non-local scheme, or is invalid.
     */
    fun resolveRelativeMedia(
        written: String,
        relativeToFile: String,
        projectPath: String,
    ): String? = resolveProjectPath(
        raw = written,
        projectRoots = listOf(projectPath),
        relativeToFile = relativeToFile,
    )?.relativePath

    /**
     * Resolves a local path into a normalized project-relative path with `/`, or returns `null`
     * when it points outside [projectPath] or traverses above the project root.
     */
    fun resolveProjectRelativePath(
        raw: String,
        projectPath: String?,
        relativeToFile: String? = null,
    ): String? {
        if (projectPath.isNullOrBlank()) return null
        return resolveProjectPath(
            raw = raw,
            projectRoots = listOf(projectPath),
            relativeToFile = relativeToFile,
        )?.relativePath
    }

    /**
     * Resolves a local link target against one or more candidate [projectRoots] (primary working
     * folder first), returning the matched root and normalized `/`-separated relative path, or
     * `null` when outside all roots, traversing above a root, or invalid.
     */
    fun resolveProjectPath(
        raw: String,
        projectRoots: List<String>,
        relativeToFile: String? = null,
    ): ResolvedProjectPath? {
        val roots = normalizeProjectRoots(projectRoots)
        if (roots.isEmpty()) return null
        return resolveInsideProjectRoots(
            raw = raw,
            roots = roots,
            relativeToFile = relativeToFile,
        )
    }

    /**
     * Resolves a literal host filesystem path (preserving `#`, `%XX`, and `:suffix` characters in
     * non-`file:` paths) against [projectRoots], returning `null` when outside all roots,
     * traversing above a root, or invalid for `files.read`.
     */
    fun resolveFileSystemPath(
        rawPath: String,
        projectRoots: List<String>,
        rejectGlobs: Boolean = true,
    ): ResolvedProjectPath? = when (
        val res = resolveFileSystemPathWithReason(
            rawPath = rawPath,
            projectRoots = projectRoots,
            rejectGlobs = rejectGlobs,
        )
    ) {
        is FileSystemPathResolution.InsideProject -> ResolvedProjectPath(
            root = res.root,
            relativePath = res.relativePath,
        )
        is FileSystemPathResolution.Unreadable -> null
    }

    /**
     * Validates a literal host filesystem path against [projectRoots] and returns either the
     * matched root + normalized `/`-separated relative path or an explicit [UnreadableReason].
     */
    fun resolveFileSystemPathWithReason(
        rawPath: String,
        projectRoots: List<String>,
        rejectGlobs: Boolean = true,
    ): FileSystemPathResolution {
        val trimmed = rawPath.trim()
        if (trimmed.isEmpty() || containsInvalidControlChars(trimmed) || (rejectGlobs && containsGlob(trimmed))) {
            return FileSystemPathResolution.Unreadable(trimmed, UnreadableReason.INVALID)
        }
        val value = if (isFileUri(trimmed)) {
            parseFileUri(trimmed)?.path
                ?: return FileSystemPathResolution.Unreadable(trimmed, UnreadableReason.INVALID)
        } else {
            if (isUncPath(trimmed)) {
                return FileSystemPathResolution.Unreadable(trimmed, UnreadableReason.INVALID)
            }
            if (isExternalLink(trimmed) || trimmed.contains("://") || DRIVE_RELATIVE_REGEX.containsMatchIn(trimmed)) {
                return FileSystemPathResolution.Unreadable(trimmed, UnreadableReason.INVALID)
            }
            if (rejectGlobs && !hasDrive(trimmed) && hasScheme(trimmed)) {
                return FileSystemPathResolution.Unreadable(trimmed, UnreadableReason.INVALID)
            }
            stripLeadingSlashBeforeDrive(trimmed)
        }
        if (value.isEmpty() || containsInvalidControlChars(value) || (rejectGlobs && containsGlob(value))) {
            return FileSystemPathResolution.Unreadable(value.ifEmpty { trimmed }, UnreadableReason.INVALID)
        }
        if (isHomeRelative(value)) {
            return FileSystemPathResolution.Unreadable(value, UnreadableReason.OUTSIDE_PROJECT)
        }
        if (isUncPath(value) || value.endsWith("/") || value.endsWith("\\")) {
            return FileSystemPathResolution.Unreadable(value, UnreadableReason.INVALID)
        }
        val roots = normalizeProjectRoots(projectRoots)
        if (roots.isEmpty()) {
            return FileSystemPathResolution.Unreadable(value, UnreadableReason.INVALID)
        }
        val classified = resolveProjectFileAcrossRoots(value, line = null, roots = roots, relativeToFile = null)
        return when (val action = classified.action) {
            is Action.ProjectFile -> {
                val root = classified.projectPath
                    ?: return FileSystemPathResolution.Unreadable(value, UnreadableReason.INVALID)
                FileSystemPathResolution.InsideProject(root = root, relativePath = action.relativePath)
            }
            is Action.Unreadable -> FileSystemPathResolution.Unreadable(action.path, action.reason)
            else -> FileSystemPathResolution.Unreadable(value, UnreadableReason.INVALID)
        }
    }

    /**
     * Strips `:line`, `:line:col`, `:line-end`, or `#Lline(-Lend)` suffixes from a local file path.
     */
    fun splitLineSuffix(path: String): Pair<String, Int?> {
        val match = LINE_SUFFIX_REGEX.matchEntire(path) ?: return path to null
        val head = match.groupValues[1]
        if (head.isEmpty()) return path to null
        val lineText = match.groupValues[2].ifEmpty { match.groupValues[3] }
        val line = lineText.toIntOrNull()?.takeIf { it > 0 }
        return head to line
    }

    /**
     * Extracts a human-readable file path from a `file:` URI or percent-encoded local path.
     */
    fun displayPath(raw: String): String {
        val trimmed = raw.trim()
        if (isFileUri(trimmed)) {
            parseFileUri(trimmed)?.let { return it.path }
        }
        return percentDecode(trimmed) ?: trimmed
    }

    fun isFileUri(text: String): Boolean =
        text.length >= 5 && text.regionMatches(0, "file:", 0, 5, ignoreCase = true)

    internal fun hasScheme(text: String): Boolean = SCHEME_REGEX.containsMatchIn(text)

    internal fun hasDrive(text: String): Boolean = DRIVE_REGEX.containsMatchIn(text)

    internal fun containsGlob(text: String): Boolean = '*' in text || '?' in text

    internal fun parseFileUriPath(raw: String): String? = parseFileUri(raw)?.path

    /**
     * RFC 3986 percent-decoding into UTF-8 without converting `+` to space. Returns `null` when
     * [input] contains malformed `%` escape sequences or invalid UTF-8 byte sequences.
     */
    fun percentDecode(input: String): String? {
        if ('%' !in input) return input
        val out = StringBuilder(input.length)
        val bytes = ByteArray(input.length)
        var i = 0
        while (i < input.length) {
            val ch = input[i]
            if (ch != '%') {
                out.append(ch)
                i += 1
                continue
            }
            var byteCount = 0
            while (i < input.length && input[i] == '%') {
                if (i + 2 >= input.length) return null
                val hi = hexDigit(input[i + 1])
                val lo = hexDigit(input[i + 2])
                if (hi < 0 || lo < 0) return null
                bytes[byteCount++] = ((hi shl 4) or lo).toByte()
                i += 3
            }
            val decoded = decodeUtf8Strict(bytes, byteCount) ?: return null
            out.append(decoded)
        }
        return out.toString()
    }

    /**
     * Percent-encodes spaces and non-ASCII characters inside a `file:` URI while leaving URI
     * delimiters and existing percent escapes intact.
     */
    internal fun encodeFileUri(text: String): String? {
        if (!isFileUri(text)) return null
        val out = StringBuilder(text.length + 16)
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            val charCount = Character.charCount(cp)
            if (cp < 0x80 && isAllowedInFileUri(cp.toChar())) {
                out.append(cp.toChar())
            } else {
                val utf8 = text.substring(i, i + charCount).toByteArray(StandardCharsets.UTF_8)
                for (b in utf8) {
                    val unsigned = b.toInt() and 0xFF
                    out.append('%')
                    out.append(HEX_CHARS[unsigned ushr 4])
                    out.append(HEX_CHARS[unsigned and 0x0F])
                }
            }
            i += charCount
        }
        return out.toString()
    }

    /**
     * Percent-encodes path segments (preserving `/` and `:`) for fallback `media.read` matching.
     */
    internal fun encodePathForMediaFallback(path: String): String {
        val out = StringBuilder(path.length + 16)
        var i = 0
        while (i < path.length) {
            val cp = path.codePointAt(i)
            val charCount = Character.charCount(cp)
            if (cp < 0x80 && isAllowedInUrlPath(cp.toChar())) {
                out.append(cp.toChar())
            } else {
                val utf8 = path.substring(i, i + charCount).toByteArray(StandardCharsets.UTF_8)
                for (b in utf8) {
                    val unsigned = b.toInt() and 0xFF
                    out.append('%')
                    out.append(HEX_CHARS[unsigned ushr 4])
                    out.append(HEX_CHARS[unsigned and 0x0F])
                }
            }
            i += charCount
        }
        return out.toString()
    }

    private fun resolveInsideProjectRoots(
        raw: String,
        roots: List<String>,
        relativeToFile: String?,
    ): ResolvedProjectPath? {
        val trimmed = raw.trim()
        if (!isLocalTarget(trimmed) || containsInvalidControlChars(trimmed) || containsGlob(trimmed)) {
            return null
        }
        var value = if (isFileUri(trimmed)) {
            parseFileUri(trimmed)?.path ?: return null
        } else {
            val hashIdx = trimmed.indexOf('#')
            val withoutFragment = if (hashIdx >= 0) trimmed.substring(0, hashIdx) else trimmed
            percentDecode(withoutFragment) ?: withoutFragment
        }
        value = splitLineSuffix(value).first
        value = stripLeadingSlashBeforeDrive(value)
        if (value.isEmpty() || isHomeRelative(value) || isUncPath(value) || value.endsWith("/") || value.endsWith("\\")) {
            return null
        }
        val resolved = resolveProjectFileAcrossRoots(
            cleanPath = value,
            line = null,
            roots = roots,
            relativeToFile = relativeToFile,
        )
        val projectFile = resolved.action as? Action.ProjectFile ?: return null
        val matchedRoot = resolved.projectPath ?: return null
        return ResolvedProjectPath(
            root = matchedRoot,
            relativePath = projectFile.relativePath,
        )
    }

    private fun resolveProjectFileAcrossRoots(
        cleanPath: String,
        line: Int?,
        roots: List<String>,
        relativeToFile: String?,
    ): ClassifiedLink {
        val value = stripLeadingSlashBeforeDrive(cleanPath)
        if (isHomeRelative(value)) {
            return ClassifiedLink(Action.Unreadable(path = value, reason = UnreadableReason.OUTSIDE_PROJECT))
        }
        if (isUncPath(value) || value.endsWith("/") || value.endsWith("\\")) {
            return ClassifiedLink(Action.Unreadable(path = value, reason = UnreadableReason.INVALID))
        }

        if (isAbsolute(value)) {
            if (roots.any { insideRoot(value, it) == "" }) {
                return ClassifiedLink(Action.Unreadable(path = value, reason = UnreadableReason.INVALID))
            }
            for (root in roots) {
                val inside = insideRoot(value, root) ?: continue
                return when (val normalized = normalizeSegments(inside.split('/', '\\'))) {
                    is SegmentNormalization.Ok -> ClassifiedLink(
                        action = Action.ProjectFile(relativePath = normalized.normalized, line = line),
                        projectPath = root,
                    )
                    SegmentNormalization.Traversal -> ClassifiedLink(
                        action = Action.Unreadable(path = value, reason = UnreadableReason.TRAVERSAL),
                        projectPath = root,
                    )
                    SegmentNormalization.Empty -> ClassifiedLink(
                        action = Action.Unreadable(path = value, reason = UnreadableReason.INVALID),
                        projectPath = root,
                    )
                }
            }
            return ClassifiedLink(Action.Unreadable(path = value, reason = UnreadableReason.OUTSIDE_PROJECT))
        }

        val primaryRoot = roots.firstOrNull()
            ?: return ClassifiedLink(Action.Unreadable(path = value, reason = UnreadableReason.OUTSIDE_PROJECT))
        val baseSegments = baseFolderSegments(relativeToFile)
        val rawSegments = value.split('/', '\\')
        return when (val normalized = normalizeSegments(baseSegments + rawSegments)) {
            is SegmentNormalization.Ok -> ClassifiedLink(
                action = Action.ProjectFile(relativePath = normalized.normalized, line = line),
                projectPath = primaryRoot,
            )
            SegmentNormalization.Traversal -> ClassifiedLink(
                action = Action.Unreadable(path = value, reason = UnreadableReason.TRAVERSAL),
                projectPath = primaryRoot,
            )
            SegmentNormalization.Empty -> ClassifiedLink(
                action = Action.Unreadable(path = value, reason = UnreadableReason.INVALID),
                projectPath = primaryRoot,
            )
        }
    }

    private fun parseFileUri(raw: String): ParsedFileUri? {
        if (!isFileUri(raw)) return null
        val hashIdx = raw.indexOf('#')
        val rawWithoutFragment = if (hashIdx >= 0) raw.substring(0, hashIdx) else raw
        val rawFragment = if (hashIdx >= 0) raw.substring(hashIdx + 1) else null

        val afterScheme = rawWithoutFragment.substring(5)
        val queryIdx = afterScheme.indexOf('?')
        val authorityAndPath = if (queryIdx >= 0) afterScheme.substring(0, queryIdx) else afterScheme

        val rawPath = when {
            authorityAndPath.startsWith("//") -> {
                val afterSlashes = authorityAndPath.substring(2)
                val slashIdx = afterSlashes.indexOf('/')
                if (slashIdx < 0) return null
                val rawHost = afterSlashes.substring(0, slashIdx)
                val host = percentDecode(rawHost) ?: return null
                if (host.isNotEmpty() && !host.equals("localhost", ignoreCase = true)) {
                    return null
                }
                afterSlashes.substring(slashIdx)
            }
            authorityAndPath.startsWith("/") -> authorityAndPath
            else -> return null
        }

        var decodedPath = percentDecode(rawPath) ?: return null
        if (decodedPath.isEmpty()) return null
        decodedPath = stripLeadingSlashBeforeDrive(decodedPath)
        if (isUncPath(decodedPath)) return null

        val decodedFragment = rawFragment?.let { percentDecode(it) ?: it }
        return ParsedFileUri(
            path = decodedPath,
            fragment = decodedFragment,
            mediaRawPath = rawWithoutFragment,
        )
    }

    private fun parseFragmentLine(fragment: String): Int? {
        val match = FRAGMENT_LINE_REGEX.matchEntire(fragment) ?: return null
        return match.groupValues[1].toIntOrNull()?.takeIf { it > 0 }
    }

    private fun baseFolderSegments(relativeToFile: String?): List<String> {
        if (relativeToFile.isNullOrBlank()) return emptyList()
        val baseFolder = FilePath.folder(relativeToFile.replace('\\', '/'))
        return if (baseFolder.isEmpty()) emptyList() else baseFolder.split('/')
    }

    private fun isAbsolute(path: String): Boolean =
        path.startsWith("/") || path.startsWith("\\") || hasDrive(path)

    private fun isHomeRelative(path: String): Boolean =
        path == "~" || path.startsWith("~/") || path.startsWith("~\\")

    private fun isUncPath(path: String): Boolean =
        path.startsWith("\\\\") || path.startsWith("//")

    private fun stripLeadingSlashBeforeDrive(path: String): String =
        if (path.length >= 4 && path[0] == '/' && hasDrive(path.substring(1))) {
            path.substring(1)
        } else {
            path
        }

    private fun insideRoot(path: String, projectPath: String): String? {
        val trimmedRoot = projectPath.trim()
        if (trimmedRoot.isEmpty() || isUncPath(trimmedRoot)) return null
        val isWindowsRoot = hasDrive(trimmedRoot)
        if (isWindowsRoot) {
            if (!hasDrive(path)) return null
            val normRoot = normalizeWindowsRoot(trimmedRoot)
            val slashed = collapseInternalSlashes(path.replace('\\', '/'))
            if (normRoot.length == 3 && normRoot[1] == ':' && normRoot[2] == '/') {
                if (slashed.equals(normRoot, ignoreCase = true)) return ""
                return if (slashed.regionMatches(0, normRoot, 0, normRoot.length, ignoreCase = true)) {
                    slashed.substring(normRoot.length)
                } else {
                    null
                }
            }
            if (slashed.equals(normRoot, ignoreCase = true)) return ""
            val prefix = "$normRoot/"
            if (!slashed.regionMatches(0, prefix, 0, prefix.length, ignoreCase = true)) return null
            return slashed.substring(prefix.length)
        }

        if (!trimmedRoot.startsWith("/") || !path.startsWith("/")) return null
        val normRoot = normalizePosixRoot(trimmedRoot)
        val slashed = collapseInternalSlashes(path.replace('\\', '/'))
        matchPosixRoot(slashed, normRoot)?.let { return it }
        macOsPrivateAlias(normRoot)?.let { alias ->
            matchPosixRoot(slashed, alias)?.let { return it }
        }
        return null
    }

    private fun matchPosixRoot(slashedPath: String, root: String): String? {
        if (root == "/") {
            if (slashedPath == "/") return ""
            return if (slashedPath.startsWith("/")) slashedPath.substring(1) else null
        }
        if (slashedPath == root) return ""
        val prefix = "$root/"
        return if (slashedPath.startsWith(prefix)) slashedPath.substring(prefix.length) else null
    }

    private fun normalizeWindowsRoot(root: String): String {
        var slashed = collapseInternalSlashes(root.replace('\\', '/'))
        while (slashed.length > 3 && slashed.endsWith('/')) {
            slashed = slashed.dropLast(1)
        }
        return slashed
    }

    private fun normalizePosixRoot(root: String): String {
        var slashed = collapseInternalSlashes(root.replace('\\', '/'))
        while (slashed.length > 1 && slashed.endsWith('/')) {
            slashed = slashed.dropLast(1)
        }
        return slashed
    }

    private fun canonicalRootKey(root: String): String {
        if (hasDrive(root)) {
            return normalizeWindowsRoot(root).lowercase(Locale.ROOT)
        }
        if (root.startsWith("\\\\")) {
            return root.trimEnd('\\', '/').lowercase(Locale.ROOT)
        }
        if (root.startsWith("/")) {
            val norm = normalizePosixRoot(root)
            return when {
                norm == "/private/tmp" || norm.startsWith("/private/tmp/") ||
                    norm == "/private/var" || norm.startsWith("/private/var/") ||
                    norm == "/private/etc" || norm.startsWith("/private/etc/") -> norm.removePrefix("/private")
                else -> norm
            }
        }
        return root.trimEnd('/', '\\')
    }

    private fun macOsPrivateAlias(posixRoot: String): String? = when {
        posixRoot == "/tmp" || posixRoot.startsWith("/tmp/") -> "/private$posixRoot"
        posixRoot == "/var" || posixRoot.startsWith("/var/") -> "/private$posixRoot"
        posixRoot == "/etc" || posixRoot.startsWith("/etc/") -> "/private$posixRoot"
        posixRoot == "/private/tmp" || posixRoot.startsWith("/private/tmp/") -> posixRoot.removePrefix("/private")
        posixRoot == "/private/var" || posixRoot.startsWith("/private/var/") -> posixRoot.removePrefix("/private")
        posixRoot == "/private/etc" || posixRoot.startsWith("/private/etc/") -> posixRoot.removePrefix("/private")
        else -> null
    }

    private fun collapseInternalSlashes(path: String): String {
        if ("//" !in path) return path
        val out = StringBuilder(path.length)
        var prevSlash = false
        for (ch in path) {
            if (ch == '/') {
                if (!prevSlash) out.append('/')
                prevSlash = true
            } else {
                out.append(ch)
                prevSlash = false
            }
        }
        return out.toString()
    }

    private fun normalizeSegments(segments: List<String>): SegmentNormalization {
        val resolved = ArrayList<String>(segments.size)
        for (segment in segments) {
            if (segment.isEmpty() || segment == ".") continue
            if (segment == "..") {
                if (resolved.isEmpty()) return SegmentNormalization.Traversal
                resolved.removeAt(resolved.lastIndex)
            } else {
                resolved.add(segment)
            }
        }
        return if (resolved.isEmpty()) {
            SegmentNormalization.Empty
        } else {
            SegmentNormalization.Ok(resolved.joinToString("/"))
        }
    }

    private fun containsInvalidControlChars(value: String): Boolean =
        value.any { it == '\n' || it == '\r' || it == '\u0000' }

    private fun hexDigit(c: Char): Int = when (c) {
        in '0'..'9' -> c - '0'
        in 'a'..'f' -> c - 'a' + 10
        in 'A'..'F' -> c - 'A' + 10
        else -> -1
    }

    private fun decodeUtf8Strict(bytes: ByteArray, length: Int): String? {
        val decoder = StandardCharsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        return try {
            decoder.decode(ByteBuffer.wrap(bytes, 0, length)).toString()
        } catch (_: CharacterCodingException) {
            null
        }
    }

    private fun isAllowedInFileUri(ch: Char): Boolean =
        ch in 'A'..'Z' ||
            ch in 'a'..'z' ||
            ch in '0'..'9' ||
            ch in "-._~:/?#[]@!$&'()*+,;=%"

    private fun isAllowedInUrlPath(ch: Char): Boolean =
        ch in 'A'..'Z' ||
            ch in 'a'..'z' ||
            ch in '0'..'9' ||
            ch in "-._~:/@!$&'()*+,;="

    private val HEX_CHARS = charArrayOf(
        '0', '1', '2', '3', '4', '5', '6', '7',
        '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
    )
}
