package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str

/** Canonical MCP tool name used by agents to request macOS protected file access. */
const val FILE_ACCESS_TOOL = "request_file_access"

@Serializable(with = FileAccessModeSerializer::class)
enum class FileAccessMode(val rawValue: String) {
    READ("read"),
    WRITE("write"),
}

private object FileAccessModeSerializer : KSerializer<FileAccessMode> {
    override val descriptor = PrimitiveSerialDescriptor("FileAccessMode", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: FileAccessMode) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): FileAccessMode = when (decoder.decodeString()) {
        "write" -> FileAccessMode.WRITE
        else -> FileAccessMode.READ
    }
}

/**
 * Settled outcome of a [FileAccessEntry]. Unknown non-null wire values decode to [Other] so
 * future settled outcomes are never mistaken for pending (`null`) requests.
 */
@Serializable(with = FileAccessOutcomeSerializer::class)
sealed class FileAccessOutcome {
    data object Granted : FileAccessOutcome()
    data object Copied : FileAccessOutcome()
    data object Declined : FileAccessOutcome()
    data object NotApplicable : FileAccessOutcome()
    data class Other(val kind: String) : FileAccessOutcome()
}

private object FileAccessOutcomeSerializer : KSerializer<FileAccessOutcome> {
    override val descriptor = PrimitiveSerialDescriptor("FileAccessOutcome", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: FileAccessOutcome) {
        val raw = when (value) {
            FileAccessOutcome.Granted -> "granted"
            FileAccessOutcome.Copied -> "copied"
            FileAccessOutcome.Declined -> "declined"
            FileAccessOutcome.NotApplicable -> "not_applicable"
            is FileAccessOutcome.Other -> value.kind
        }
        encoder.encodeString(raw)
    }

    override fun deserialize(decoder: Decoder): FileAccessOutcome = when (val raw = decoder.decodeString()) {
        "granted" -> FileAccessOutcome.Granted
        "copied" -> FileAccessOutcome.Copied
        "declined" -> FileAccessOutcome.Declined
        "not_applicable" -> FileAccessOutcome.NotApplicable
        else -> FileAccessOutcome.Other(raw)
    }
}

enum class FileAccessCategory(val rawValue: String) {
    OTHER_APP("other_app"),
    DESKTOP("desktop"),
    DOCUMENTS("documents"),
    DOWNLOADS("downloads"),
    ICLOUD("icloud"),
    VOLUMES("volumes"),
    MAIL("mail"),
    MESSAGES("messages"),
    SAFARI("safari"),
    PROTECTED("protected"),
}

@Serializable
data class FileAccessCopiedFile(
    val originalPath: String,
    val copiedPath: String,
    val name: String,
)

data class ProtectedPathInfo(
    /** Expanded normalized absolute path. */
    val path: String,
    /** File or folder basename. */
    val name: String,
    val category: FileAccessCategory,
    /** Recognized application name when inside another app's container (e.g. "WeChat"). */
    val appName: String?,
    /** Short readable parent segments shown after the location label. */
    val crumbs: List<String>,
    val isDirectory: Boolean,
)

/**
 * macOS file access permission card: either a blocking `request_file_access` MCP call (`source == "tool"`)
 * waiting for the user, or a non-blocking turn-end hint card (`source == "fallback"`) when an agent hit
 * EPERM on a protected path without calling the tool.
 */
@Serializable(with = FileAccessEntrySerializer::class)
data class FileAccessEntry(
    val id: String,
    val source: String,
    val requestId: Int = 0,
    val paths: List<String> = emptyList(),
    val access: FileAccessMode = FileAccessMode.READ,
    val reason: String = "",
    val hasDirectory: Boolean = false,
    val outcome: FileAccessOutcome? = null,
    val copied: List<FileAccessCopiedFile>? = null,
    val reopened: Boolean? = null,
    val dismissed: Boolean? = null,
    val device: FromDevice? = null,
    val after: String? = null,
) {
    val isToolSource: Boolean get() = source == "tool"
    val isFallbackSource: Boolean get() = source == "fallback"
    val isWaiting: Boolean get() = isToolSource && outcome == null
}

private object FileAccessEntrySerializer : KSerializer<FileAccessEntry> {
    override val descriptor = buildClassSerialDescriptor("FileAccessEntry")

    override fun serialize(encoder: Encoder, value: FileAccessEntry) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("FileAccessEntry supports JSON only")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("kind", "file_access")
                put("id", value.id)
                put("source", value.source)
                put("requestId", value.requestId)
                put("paths", JsonArray(value.paths.map { JsonPrimitive(it) }))
                put("access", value.access.rawValue)
                put("reason", value.reason)
                put("hasDirectory", value.hasDirectory)
                if (value.outcome != null) {
                    put("outcome", ModelJson.encodeToJsonElement(value.outcome))
                } else {
                    put("outcome", JsonNull)
                }
                if (value.copied != null) {
                    put("copied", ModelJson.encodeToJsonElement(value.copied))
                }
                if (value.reopened == true) put("reopened", true)
                if (value.dismissed == true) put("dismissed", true)
                if (value.device != null) put("device", ModelJson.encodeToJsonElement(value.device))
                if (value.after != null) put("after", value.after) else put("after", JsonNull)
            },
        )
    }

    override fun deserialize(decoder: Decoder): FileAccessEntry {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("FileAccessEntry supports JSON only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("FileAccessEntry must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("FileAccessEntry missing id")
        val source = obj.str("source") ?: "tool"
        val requestId = obj.int("requestId") ?: 0
        val paths = (obj["paths"] as? JsonArray)?.mapNotNull { el ->
            (el as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotBlank() }
        }.orEmpty()
        val access = when (obj.str("access")) {
            "write" -> FileAccessMode.WRITE
            else -> FileAccessMode.READ
        }
        val reason = obj.str("reason").orEmpty()
        val hasDirectory = obj.bool("hasDirectory") == true
        val outcomeEl = obj["outcome"]
        val outcome = if (outcomeEl == null || outcomeEl is JsonNull) {
            null
        } else {
            runCatching { ModelJson.decodeFromJsonElement<FileAccessOutcome>(outcomeEl) }
                .getOrElse { FileAccessOutcome.Other(outcomeEl.toString()) }
        }
        val copied = (obj["copied"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<FileAccessCopiedFile>(el) }.getOrNull()
        }?.takeIf { it.isNotEmpty() }
        val reopened = obj.bool("reopened")
        val dismissed = obj.bool("dismissed")
        val device = obj["device"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<FromDevice>(it) }.getOrNull()
        }
        val after = obj.str("after")
        return FileAccessEntry(
            id = id,
            source = source,
            requestId = requestId,
            paths = paths,
            access = access,
            reason = reason,
            hasDirectory = hasDirectory,
            outcome = outcome,
            copied = copied,
            reopened = reopened,
            dismissed = dismissed,
            device = device,
            after = after,
        )
    }
}

private val KNOWN_APP_CONTAINERS: List<Pair<Regex, String>> = listOf(
    Regex("^com\\.tencent\\.xinWeChat$", RegexOption.IGNORE_CASE) to "WeChat",
    Regex("xinWeChat", RegexOption.IGNORE_CASE) to "WeChat",
    Regex("^com\\.tencent\\.qq$", RegexOption.IGNORE_CASE) to "QQ",
    Regex("\\.tencent\\.qq\\b", RegexOption.IGNORE_CASE) to "QQ",
    Regex("^com\\.tencent\\.WeWorkMac$", RegexOption.IGNORE_CASE) to "WeCom",
    Regex("WeWorkMac", RegexOption.IGNORE_CASE) to "WeCom",
    Regex("^com\\.alibaba\\.DingTalkMac$", RegexOption.IGNORE_CASE) to "DingTalk",
    Regex("DingTalk", RegexOption.IGNORE_CASE) to "DingTalk",
    Regex("^(?:com\\.electron\\.lark|com\\.bytedance\\.feishu)$", RegexOption.IGNORE_CASE) to "Feishu",
    Regex("^ru\\.keepcoder\\.Telegram$", RegexOption.IGNORE_CASE) to "Telegram",
    Regex("Telegram", RegexOption.IGNORE_CASE) to "Telegram",
    Regex("WhatsApp", RegexOption.IGNORE_CASE) to "WhatsApp",
    Regex("^com\\.tinyspeck\\.slackmacgap$", RegexOption.IGNORE_CASE) to "Slack",
    Regex("^com\\.apple\\.Notes$", RegexOption.IGNORE_CASE) to "Notes",
    Regex("^com\\.apple\\.mail$", RegexOption.IGNORE_CASE) to "Mail",
    Regex("^com\\.apple\\.MobileSMS$", RegexOption.IGNORE_CASE) to "Messages",
    Regex("^com\\.apple\\.Safari$", RegexOption.IGNORE_CASE) to "Safari",
    Regex("^com\\.apple\\.Photos$", RegexOption.IGNORE_CASE) to "Photos",
    Regex("^com\\.apple\\.Preview$", RegexOption.IGNORE_CASE) to "Preview",
    Regex("^com\\.microsoft\\.Word$", RegexOption.IGNORE_CASE) to "Microsoft Word",
    Regex("^com\\.microsoft\\.Excel$", RegexOption.IGNORE_CASE) to "Microsoft Excel",
    Regex("^com\\.microsoft\\.Powerpoint$", RegexOption.IGNORE_CASE) to "Microsoft PowerPoint",
    Regex("^com\\.microsoft\\.Outlook$", RegexOption.IGNORE_CASE) to "Microsoft Outlook",
)

private val SELF_BUNDLE_RE = Regex("(?:^|\\.)sh\\.kettu\\.", RegexOption.IGNORE_CASE)

private val CONTAINER_SCAFFOLD = setOf(
    "Data",
    "Library",
    "Application Support",
    "Caches",
    "Documents",
    "xwechat_files",
)

private val OPAQUE_SEGMENT_RE = Regex(
    "^(?:[0-9a-f]{16,}|[0-9a-f-]{24,}|wxid_[a-z0-9_-]+|v\\d+_[a-z0-9]+)$",
    RegexOption.IGNORE_CASE,
)

private val MACOS_USER_HOME_RE = Regex("^(/Users/[^/]+)(?:/|$)")
private val LINUX_USER_HOME_RE = Regex("^(/home/[^/]+)(?:/|$)")

private fun normalizeSlashes(input: String): String {
    val collapsed = input.replace(Regex("/+"), "/")
    return if (collapsed.length > 1) collapsed.trimEnd('/') else collapsed
}

/** Expands a leading `~` against [homeDir] and normalizes redundant slashes. */
fun expandHomePath(rawPath: String, homeDir: String): String {
    val trimmed = rawPath.trim()
    if (trimmed.isEmpty()) return ""
    val home = normalizeSlashes(homeDir)
    if (trimmed == "~") return home
    if (trimmed.startsWith("~/")) return normalizeSlashes("$home/${trimmed.substring(2)}")
    return normalizeSlashes(trimmed)
}

/** Resolves `.` and `..` segments cleanly on a POSIX path without touching the filesystem. */
fun normalizeFileAccessPath(rawPath: String, homeDir: String): String {
    val expanded = expandHomePath(rawPath, homeDir)
    if (expanded.isEmpty()) return ""
    val absolute = expanded.startsWith("/")
    val parts = expanded.split('/').filter { it.isNotEmpty() && it != "." }
    val stack = ArrayList<String>(parts.size)
    for (segment in parts) {
        if (segment == "..") {
            if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex)
        } else {
            stack.add(segment)
        }
    }
    val joined = stack.joinToString("/")
    return if (joined.isNotEmpty()) {
        if (absolute) "/$joined" else joined
    } else {
        if (absolute) "/" else ""
    }
}

private fun appNameForContainer(id: String): String? {
    for ((pattern, name) in KNOWN_APP_CONTAINERS) {
        if (pattern.containsMatchIn(id)) return name
    }
    return null
}

private fun splitPathParts(normalized: String): Pair<List<String>, String> {
    val parts = normalized.split('/').filter { it.isNotEmpty() }
    val name = parts.lastOrNull() ?: normalized
    val parent = if (parts.size > 1) parts.dropLast(1) else emptyList()
    return parent to name
}

private fun readableCrumbs(segments: List<String>, filterContainer: Boolean = false): List<String> {
    val filtered = if (filterContainer) {
        segments.filterIndexed { index, seg ->
            if (seg in CONTAINER_SCAFFOLD) return@filterIndexed false
            if (index < segments.lastIndex && OPAQUE_SEGMENT_RE.matches(seg)) return@filterIndexed false
            true
        }
    } else {
        segments
    }
    val usable = if (filtered.isNotEmpty()) filtered else segments.takeLast(3)
    return usable.takeLast(3)
}

private fun relativeUnder(normalized: String, prefix: String): List<String>? {
    if (normalized == prefix) return emptyList()
    if (normalized.startsWith("$prefix/")) {
        return normalized.substring(prefix.length + 1).split('/').filter { it.isNotEmpty() }
    }
    return null
}

/**
 * Infers a POSIX home directory (e.g. `/Users/alice`) from a set of paths when running on a remote
 * client that does not know the host's `os.homedir()`.
 */
fun inferFileAccessHomeDir(paths: List<String>, fallbackProjectPath: String? = null): String {
    val candidates = buildList {
        addAll(paths)
        if (!fallbackProjectPath.isNullOrBlank()) add(fallbackProjectPath)
    }
    for (raw in candidates) {
        val trimmed = raw.trim()
        MACOS_USER_HOME_RE.find(trimmed)?.groupValues?.getOrNull(1)?.let { return it }
        LINUX_USER_HOME_RE.find(trimmed)?.groupValues?.getOrNull(1)?.let { return it }
    }
    return "/Users/user"
}

/**
 * Classifies a macOS path into a privacy-protected location, or returns `null` when the path is
 * outside macOS's privacy-protected areas.
 */
fun classifyProtectedPath(
    rawPath: String,
    homeDir: String,
    isDirectoryHint: Boolean? = null,
): ProtectedPathInfo? {
    val trimmed = rawPath.trim()
    if (trimmed.isEmpty()) return null
    val isDirectory = isDirectoryHint ?: (trimmed.length > 1 && trimmed.endsWith("/"))
    val normalized = normalizeFileAccessPath(trimmed, homeDir)
    val home = normalizeFileAccessPath(homeDir, homeDir)
    if (normalized.isEmpty() || home.isEmpty()) return null

    val (_, name) = splitPathParts(normalized)

    // ~/Library/Containers/<bundleId>/...
    val containers = relativeUnder(normalized, "$home/Library/Containers")
    if (containers != null && containers.isNotEmpty()) {
        val bundleId = containers[0]
        if (SELF_BUNDLE_RE.containsMatchIn(bundleId)) return null
        val appName = appNameForContainer(bundleId)
        val rest = containers.drop(1)
        val parentSegs = if (isDirectory) rest else rest.dropLast(1)
        return ProtectedPathInfo(
            path = normalized,
            name = if (rest.isNotEmpty()) name else bundleId,
            category = FileAccessCategory.OTHER_APP,
            appName = appName,
            crumbs = readableCrumbs(parentSegs, filterContainer = true),
            isDirectory = isDirectory || rest.isEmpty(),
        )
    }

    // ~/Library/Group Containers/<groupId>/...
    val groupContainers = relativeUnder(normalized, "$home/Library/Group Containers")
    if (groupContainers != null && groupContainers.isNotEmpty()) {
        val groupId = groupContainers[0]
        if (SELF_BUNDLE_RE.containsMatchIn(groupId)) return null
        val appName = appNameForContainer(groupId)
        val rest = groupContainers.drop(1)
        val parentSegs = if (isDirectory) rest else rest.dropLast(1)
        return ProtectedPathInfo(
            path = normalized,
            name = if (rest.isNotEmpty()) name else groupId,
            category = FileAccessCategory.OTHER_APP,
            appName = appName,
            crumbs = readableCrumbs(parentSegs, filterContainer = true),
            isDirectory = isDirectory || rest.isEmpty(),
        )
    }

    // Mail, Messages, Safari, and other protected Library locations
    relativeUnder(normalized, "$home/Library/Mail")?.let { mail ->
        return ProtectedPathInfo(
            path = normalized,
            name = if (mail.isNotEmpty()) name else "Mail",
            category = FileAccessCategory.MAIL,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) mail else mail.dropLast(1)),
            isDirectory = isDirectory || mail.isEmpty(),
        )
    }
    relativeUnder(normalized, "$home/Library/Messages")?.let { messages ->
        return ProtectedPathInfo(
            path = normalized,
            name = if (messages.isNotEmpty()) name else "Messages",
            category = FileAccessCategory.MESSAGES,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) messages else messages.dropLast(1)),
            isDirectory = isDirectory || messages.isEmpty(),
        )
    }
    relativeUnder(normalized, "$home/Library/Safari")?.let { safari ->
        return ProtectedPathInfo(
            path = normalized,
            name = if (safari.isNotEmpty()) name else "Safari",
            category = FileAccessCategory.SAFARI,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) safari else safari.dropLast(1)),
            isDirectory = isDirectory || safari.isEmpty(),
        )
    }

    val protectedLibraryRoots = listOf(
        "$home/Library/Calendars",
        "$home/Library/Contacts",
        "$home/Library/Cookies",
        "$home/Library/HomeKit",
        "$home/Library/Suggestions",
        "$home/Library/Application Support/AddressBook",
        "$home/Library/Application Support/CallHistoryDB",
        "$home/Library/Application Support/com.apple.TCC",
        "/Library/Application Support/com.apple.TCC",
    )
    for (root in protectedLibraryRoots) {
        val rel = relativeUnder(normalized, root)
        if (rel != null) {
            return ProtectedPathInfo(
                path = normalized,
                name = name,
                category = FileAccessCategory.PROTECTED,
                appName = null,
                crumbs = readableCrumbs(if (isDirectory) rel else rel.dropLast(1)),
                isDirectory = isDirectory || rel.isEmpty(),
            )
        }
    }

    // Desktop, Documents, Downloads
    relativeUnder(normalized, "$home/Desktop")?.let { desktop ->
        return ProtectedPathInfo(
            path = normalized,
            name = if (desktop.isNotEmpty()) name else "Desktop",
            category = FileAccessCategory.DESKTOP,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) desktop else desktop.dropLast(1)),
            isDirectory = isDirectory || desktop.isEmpty(),
        )
    }
    relativeUnder(normalized, "$home/Documents")?.let { documents ->
        return ProtectedPathInfo(
            path = normalized,
            name = if (documents.isNotEmpty()) name else "Documents",
            category = FileAccessCategory.DOCUMENTS,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) documents else documents.dropLast(1)),
            isDirectory = isDirectory || documents.isEmpty(),
        )
    }
    relativeUnder(normalized, "$home/Downloads")?.let { downloads ->
        return ProtectedPathInfo(
            path = normalized,
            name = if (downloads.isNotEmpty()) name else "Downloads",
            category = FileAccessCategory.DOWNLOADS,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) downloads else downloads.dropLast(1)),
            isDirectory = isDirectory || downloads.isEmpty(),
        )
    }

    // iCloud Drive (~/Library/Mobile Documents)
    relativeUnder(normalized, "$home/Library/Mobile Documents")?.let { icloud ->
        val cleaned = if (icloud.firstOrNull() == "com~apple~CloudDocs") icloud.drop(1) else icloud
        return ProtectedPathInfo(
            path = normalized,
            name = if (cleaned.isNotEmpty()) name else "iCloud Drive",
            category = FileAccessCategory.ICLOUD,
            appName = null,
            crumbs = readableCrumbs(if (isDirectory) cleaned else cleaned.dropLast(1)),
            isDirectory = isDirectory || cleaned.isEmpty(),
        )
    }

    // Removable and network volumes (/Volumes/<volume>/...)
    val volumes = relativeUnder(normalized, "/Volumes")
    if (volumes != null && volumes.isNotEmpty()) {
        val volumeName = volumes[0]
        val rest = volumes.drop(1)
        val parentSegs = if (rest.isNotEmpty()) {
            listOf(volumeName) + (if (isDirectory) rest else rest.dropLast(1))
        } else {
            emptyList()
        }
        return ProtectedPathInfo(
            path = normalized,
            name = if (rest.isNotEmpty()) name else volumeName,
            category = FileAccessCategory.VOLUMES,
            appName = null,
            crumbs = readableCrumbs(parentSegs),
            isDirectory = isDirectory || rest.isEmpty(),
        )
    }

    return null
}

/**
 * Formats any path for display in the file access card, falling back to generic [FileAccessCategory.PROTECTED]
 * metadata when an agent calls `request_file_access` on a path outside the built-in location table.
 */
fun describeFileAccessPath(
    rawPath: String,
    homeDir: String,
    isDirectoryHint: Boolean? = null,
): ProtectedPathInfo {
    classifyProtectedPath(rawPath, homeDir, isDirectoryHint)?.let { return it }
    val trimmed = rawPath.trim()
    val isDirectory = isDirectoryHint ?: (trimmed.length > 1 && trimmed.endsWith("/"))
    val normalized = normalizeFileAccessPath(trimmed, homeDir).ifEmpty { trimmed }
    val (parent, name) = splitPathParts(normalized)
    return ProtectedPathInfo(
        path = normalized,
        name = name,
        category = FileAccessCategory.PROTECTED,
        appName = null,
        crumbs = readableCrumbs(parent),
        isDirectory = isDirectory,
    )
}
