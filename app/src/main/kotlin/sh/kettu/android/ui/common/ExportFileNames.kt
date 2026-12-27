package cn.sparkon.tutti.ui.common

import java.io.File
import java.util.Locale

internal const val DEFAULT_MAX_EXPORT_FILENAME_UTF8_BYTES: Int = 180

private val CONTROL_WS_CHARS = Regex("""[\r\n\t]+""")
private val STRIP_CONTROL_AND_BIDI = Regex("""[\u0000-\u001F\u007F-\u009F\u202A-\u202E\u2066-\u2069]""")
private val FORBIDDEN_PATH_CHARS = Regex("""[/\\:*?"<>|]""")
private val WHITESPACE_RUN = Regex("""\s+""")

private val WINDOWS_RESERVED_BASENAMES: Set<String> = setOf(
    "CON", "PRN", "AUX", "NUL",
    "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
    "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
)

/**
 * Builds a single-segment, filesystem-safe export filename preserving Unicode characters while
 * removing path separators, control/bidi characters, dots-only names, Windows reserved device
 * names, and UTF-8 byte overflows (leaving room for `.$extension`).
 *
 * When [lastSegmentOnly] is true (untrusted remote/host-supplied filenames), only the trailing
 * path segment is considered before sanitization so directory prefixes are discarded.
 */
internal fun sanitizeExportFileName(
    rawName: String,
    extension: String,
    defaultStem: String = "artifact",
    lastSegmentOnly: Boolean = false,
    maxUtf8Bytes: Int = DEFAULT_MAX_EXPORT_FILENAME_UTF8_BYTES,
): String {
    val cleanExt = extension
        .trim()
        .trimStart('.')
        .replace(STRIP_CONTROL_AND_BIDI, "")
        .replace(FORBIDDEN_PATH_CHARS, "")
        .replace(WHITESPACE_RUN, "")
        .take(16)
        .ifEmpty { "bin" }

    val fallbackStem = cleanStemFragment(defaultStem).ifEmpty { "file" }

    val source = if (lastSegmentOnly) {
        rawName
            .trimEnd('/', '\\')
            .substringAfterLast('/')
            .substringAfterLast('\\')
    } else {
        rawName
    }

    var stem = source
        .replace(CONTROL_WS_CHARS, " ")
        .replace(STRIP_CONTROL_AND_BIDI, "")
        .replace(FORBIDDEN_PATH_CHARS, "-")
        .replace(WHITESPACE_RUN, " ")
        .trim()

    val suffix = ".$cleanExt"
    if (stem.endsWith(suffix, ignoreCase = true)) {
        stem = stem.dropLast(suffix.length)
    }
    stem = stem.trim('.', ' ', '-')

    if (stem.isEmpty()) {
        stem = fallbackStem
    }
    if (isWindowsReservedFileName(stem)) {
        stem = "_$stem"
    }

    val safeMaxBytes = maxUtf8Bytes.coerceAtLeast(suffix.toByteArray(Charsets.UTF_8).size + 1)
    val suffixBytes = suffix.toByteArray(Charsets.UTF_8).size
    val stemBudget = (safeMaxBytes - suffixBytes).coerceAtLeast(1)

    stem = truncateUtf8ByCodePoints(stem, stemBudget).trimEnd('.', ' ', '-')
    if (stem.isEmpty()) {
        stem = truncateUtf8ByCodePoints(fallbackStem, stemBudget).trimEnd('.', ' ', '-').ifEmpty { "f" }
    }
    if (isWindowsReservedFileName(stem)) {
        stem = truncateUtf8ByCodePoints("_$stem", stemBudget).trimEnd('.', ' ', '-').ifEmpty { "f" }
    }

    return "$stem$suffix"
}

/**
 * Resolves [safeFileName] inside [dir] and verifies the canonical path stays strictly a direct
 * child of [dir]. Throws [SecurityException] if the resolved path would escape [dir].
 */
internal fun resolveExportFileInDir(dir: File, safeFileName: String): File {
    if (safeFileName.isBlank() ||
        safeFileName == "." ||
        safeFileName == ".." ||
        safeFileName.contains('/') ||
        safeFileName.contains('\\') ||
        safeFileName.any { it.code < 0x20 || it.code == 0x7F }
    ) {
        throw SecurityException("Invalid export filename")
    }
    if (!dir.exists() && !dir.mkdirs()) {
        throw java.io.IOException("Couldn't create export directory")
    }
    val canonicalDir = dir.canonicalFile
    val canonicalTarget = File(canonicalDir, safeFileName).canonicalFile
    if (canonicalTarget.parentFile != canonicalDir) {
        throw SecurityException("Export path escapes target directory")
    }
    return canonicalTarget
}

/** Sanitizes [rawName], verifies containment inside [dir], writes [bytes], and returns the file. */
internal fun writeExportFileSafely(
    dir: File,
    rawName: String?,
    extension: String,
    defaultStem: String,
    bytes: ByteArray,
    lastSegmentOnly: Boolean = true,
): File {
    val safeName = sanitizeExportFileName(
        rawName = rawName.orEmpty(),
        extension = extension,
        defaultStem = defaultStem,
        lastSegmentOnly = lastSegmentOnly,
    )
    val target = resolveExportFileInDir(dir, safeName)
    target.writeBytes(bytes)
    return target
}

private fun cleanStemFragment(raw: String): String {
    val cleaned = raw
        .replace(CONTROL_WS_CHARS, " ")
        .replace(STRIP_CONTROL_AND_BIDI, "")
        .replace(FORBIDDEN_PATH_CHARS, "-")
        .replace(WHITESPACE_RUN, " ")
        .trim('.', ' ', '-')
    return if (isWindowsReservedFileName(cleaned)) "_$cleaned" else cleaned
}

private fun isWindowsReservedFileName(stem: String): Boolean {
    val base = stem.substringBefore('.').trimEnd(' ').uppercase(Locale.ROOT)
    return base in WINDOWS_RESERVED_BASENAMES
}

private fun truncateUtf8ByCodePoints(text: String, maxBytes: Int): String {
    if (maxBytes <= 0 || text.isEmpty()) return ""
    val sb = StringBuilder(text.length.coerceAtMost(maxBytes))
    var usedBytes = 0
    var i = 0
    while (i < text.length) {
        val cp = text.codePointAt(i)
        val cpBytes = when {
            cp <= 0x7F -> 1
            cp <= 0x7FF -> 2
            cp <= 0xFFFF -> 3
            else -> 4
        }
        if (usedBytes + cpBytes > maxBytes) break
        sb.appendCodePoint(cp)
        usedBytes += cpBytes
        i += Character.charCount(cp)
    }
    return sb.toString()
}
