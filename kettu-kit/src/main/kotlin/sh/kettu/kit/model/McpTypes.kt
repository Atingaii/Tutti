package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.net.URI
import java.util.Locale

// ============================================================================
// MCP 托管库全量模型：指纹、命令解析、外部发现与导入、检查与洞察、终端接管、工具变更审阅
// （1:1 对照 McpTypes.swift / McpToolChanges.swift / McpCommand.swift / McpImportPlan.swift）
// ============================================================================

/**
 * MCP 同源端点指纹计算工具，与桌面端 `src/shared/mcp-fingerprint.ts` 保持完全一致。
 * 用于在 Discover 与已安装库之间按目标地址或启动命令去重识别同源服务器。
 */
object McpFingerprint {
    /** 匹配 npx 包名并剥离 `@version` 后缀。 */
    private val NPX_PACKAGE = Regex("""^((?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*)(?:@[^/\\\s]+)?$""", RegexOption.IGNORE_CASE)

    /** 根据远程 URL 计算标准化指纹。 */
    fun remote(url: String): String {
        val trimmed = url.trim()
        val normalized = normalizeRemoteUrl(trimmed) ?: trimmed
        return encodeParts(listOf("remote", normalized))
    }

    /** 根据本地 stdio 命令与参数计算标准化指纹。 */
    fun stdio(command: String, args: List<String>): String {
        if (command == "npx" && args.size >= 2 && (args[0] == "-y" || args[0] == "--yes")) {
            val match = NPX_PACKAGE.matchEntire(args[1])
            if (match != null) {
                val pkg = match.groupValues[1]
                return encodeParts(listOf("npx", pkg) + args.drop(2))
            }
        }
        return encodeParts(listOf("stdio", command) + args)
    }

    /** 从 [McpSpec] 提取端点信息并计算指纹；缺少必要字段时返回 null。 */
    fun of(spec: McpSpec): String? {
        val obj = spec.json as? JsonObject ?: return null
        val kind = obj.str("type")
        if (kind == "http" || kind == "sse") {
            val url = obj.str("url")?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            return remote(url)
        }
        val command = obj.str("command")?.takeIf { it.isNotEmpty() } ?: return null
        val args = (obj["args"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            ?: emptyList()
        return stdio(command, args)
    }

    private fun normalizeRemoteUrl(raw: String): String? {
        val uri = runCatching { URI(raw) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
        val host = uri.host?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
        val defaultPort = (scheme == "https" && uri.port == 443) || (scheme == "http" && uri.port == 80)
        val port = if (uri.port == -1 || defaultPort) -1 else uri.port
        val rawPath = uri.rawPath.orEmpty().let { path ->
            if (path.endsWith("/")) path.dropLast(1) else path
        }
        val sb = StringBuilder()
        sb.append(scheme).append("://")
        uri.rawUserInfo?.let { sb.append(it).append('@') }
        sb.append(host)
        if (port != -1) sb.append(':').append(port)
        sb.append(rawPath)
        uri.rawQuery?.let { sb.append('?').append(it) }
        return sb.toString()
    }

    private fun encodeParts(parts: List<String>): String =
        JsonArray(parts.map { JsonPrimitive(it) }).toString()
}

/**
 * 本地 MCP 命令行拆分与格式化工具，与桌面端及 iOS `McpCommand.swift` 规则完全一致。
 */
object McpCommand {
    private val PLAIN_WORD = Regex("""^[a-zA-Z0-9_./:@=+-]+$""")

    /** 按 Shell 空白、单双引号与反斜杠规则拆分为词组；存在未闭合引号时返回 null。 */
    fun split(line: String): List<String>? {
        val words = mutableListOf<String>()
        val word = StringBuilder()
        var has = false
        var quote: Char? = null
        var i = 0
        while (i < line.length) {
            val ch = line[i]
            val open = quote
            if (open != null) {
                when {
                    ch == open -> quote = null
                    ch == '\\' && open == '"' && i + 1 < line.length -> {
                        i++
                        word.append(line[i])
                    }
                    else -> word.append(ch)
                }
            } else {
                when {
                    ch == '"' || ch == '\'' -> {
                        quote = ch
                        has = true
                    }
                    ch == '\\' && i + 1 < line.length -> {
                        i++
                        word.append(line[i])
                        has = true
                    }
                    ch.isWhitespace() -> {
                        if (has) words.add(word.toString())
                        word.setLength(0)
                        has = false
                    }
                    else -> {
                        word.append(ch)
                        has = true
                    }
                }
            }
            i++
        }
        if (quote != null) return null
        if (has) words.add(word.toString())
        return words
    }

    /** 将命令与参数列表格式化为可被 [split] 无损还原的单行命令文本。 */
    fun format(command: String, args: List<String>): String =
        (listOf(command) + args).joinToString(" ") { word ->
            if (PLAIN_WORD.matches(word)) word else "'${word.replace("'", "'\\''")}'"
        }
}

/** 当前 [McpSpec] 对应的标准化同源端点指纹。 */
val McpSpec.fingerprint: String?
    get() = McpFingerprint.of(this)

/** 命令型服务器返回可编辑单行命令，远程服务器返回完整地址。 */
val McpSpec.commandLine: String
    get() {
        url?.let { return it }
        val obj = json as? JsonObject
        val args = (obj?.get("args") as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            ?: emptyList()
        return McpCommand.format(obj?.str("command").orEmpty(), args)
    }

/** 返回替换了启动命令行的本地 [McpSpec]；若非本地命令或命令语法无效返回 null。 */
fun McpSpec.running(line: String): McpSpec? {
    if (isRemote) return null
    val obj = json as? JsonObject ?: return null
    val words = McpCommand.split(line) ?: return null
    val first = words.firstOrNull()?.takeIf { it.isNotEmpty() } ?: return null
    val next = obj.toMutableMap()
    next["command"] = JsonPrimitive(first)
    next["args"] = JsonArray(words.drop(1).map { JsonPrimitive(it) })
    return McpSpec(JsonObject(next))
}

/** 返回替换了远程连接地址的 HTTP [McpSpec]；若非远程服务器或地址为空返回 null。 */
fun McpSpec.withUrl(newUrl: String): McpSpec? {
    if (!isRemote) return null
    val trimmed = newUrl.trim()
    if (trimmed.isEmpty()) return null
    val obj = json as? JsonObject ?: return null
    val next = obj.toMutableMap()
    next["url"] = JsonPrimitive(trimmed)
    return McpSpec(JsonObject(next))
}

// ----------------------------------------------------------------------------
// 发现与导入（market.discoverMcp / market.previewMcp / market.importMcp / market.addMcp）
// ----------------------------------------------------------------------------

/** Agent、第三方应用或项目级 MCP 配置文件定位信息。 */
@Serializable
data class McpConfigSource(
    val path: String,
    val agentId: String? = null,
    val app: String? = null,
    val project: String? = null,
    val entryName: String? = null,
)

/** 单个配置文件中发现的服务器条目；`keys` 仅包含键名、不含明文密钥值。 */
@Serializable
data class McpDiscoverySource(
    val id: String,
    val name: String,
    val path: String,
    val agentId: String? = null,
    val app: String? = null,
    val project: String? = null,
    val keys: List<String> = emptyList(),
    val spec: McpSpec? = null,
    /** Kettu 是否已导入此来源条目。 */
    val imported: Boolean? = null,
)

/** 扫描外部配置文件时遇到的读取或解析错误。 */
@Serializable
data class McpDiscoveryFileError(
    val source: McpConfigSource,
    /** `permission`、`not-file`、`too-large`、`invalid-json`、`invalid-toml`、`invalid-yaml`、`invalid-server` 或 `unreadable`。 */
    val reason: String,
    val line: Int? = null,
)

/** 合并同源端点后的单条发现记录。 */
@Serializable
data class McpDiscoveryRow(
    val id: String,
    val name: String,
    val spec: McpSpec,
    val sources: List<McpDiscoverySource> = emptyList(),
    /** 多份配置中值存在差异的键名列表（不含敏感值本身）。 */
    val differentKeys: List<String> = emptyList(),
    /** 已存在于 Kettu 库中的同源服务器 ID 列表。 */
    val existing: List<String> = emptyList(),
    /** 与 Kettu 库中另一台不同服务器存在重名冲突。 */
    val nameConflict: Boolean = false,
    val isNew: Boolean = false,
) {
    /** 是否应在“在别处发现的”分区展示：尚未导入，或存在尚未导入且密钥值不同的另一来源。 */
    val listedAsFound: Boolean
        get() = existing.isEmpty() || (differentKeys.isNotEmpty() && sources.any { it.imported != true })
}

/** `market.discoverMcp` 返回的完整外部发现结果。 */
@Serializable
data class McpDiscovery(
    val servers: List<McpDiscoveryRow> = emptyList(),
    val errors: List<McpDiscoveryFileError> = emptyList(),
    /** 非空时表示存在待展示的新发现提醒 ID，可用于调用 `market.dismissMcpNotice`。 */
    val notice: String? = null,
)

/** 导入或添加单台 MCP 服务器时的用户选择。 */
@Serializable
data class McpImportChoice(
    val id: String,
    /** 多来源密钥值不一致时指定采用哪份文件的凭据。 */
    val sourceId: String? = null,
    val name: String,
    val agents: MarketAgents = MarketAgents.All,
    /** 与库中同源服务器并存的独立副本（例如工作/个人双账号）。 */
    val another: Boolean? = null,
)

/** 导入或粘贴添加弹窗中的单行勾选状态（规则与桌面端 / iOS 完全一致）。 */
data class McpImportPick(
    val rowId: String,
    val sourceId: String? = null,
    val name: String,
    val agents: MarketAgents = MarketAgents.All,
    val checked: Boolean,
    val copy: Boolean = false,
    val another: Boolean = false,
) {
    val id: String get() = if (copy) "$rowId#copy" else rowId

    companion object {
        fun from(row: McpDiscoveryRow, checked: Boolean, copy: Boolean = false): McpImportPick = McpImportPick(
            rowId = row.id,
            sourceId = null,
            name = if (copy || row.nameConflict) "" else row.name,
            agents = MarketAgents.All,
            checked = checked && row.differentKeys.isEmpty() && !row.nameConflict && !copy,
            copy = copy,
            another = copy || row.existing.isNotEmpty(),
        )
    }
}

/** MCP 外部导入与手动添加弹窗的表单校验与选择辅助逻辑。 */
object McpImportPlan {
    private val VALID_NAME_REGEX = Regex("""[a-z0-9][a-z0-9_-]{0,47}""")

    /** 校验服务器短名规则（不得与内置 `kettu` 重名）。 */
    fun validName(name: String): Boolean = VALID_NAME_REGEX.matches(name) && name != "kettu"

    /** 生成弹窗初始勾选列表。 */
    fun picks(rows: List<McpDiscoveryRow>, add: Boolean, given: String? = null): List<McpImportPick> =
        rows.filter { add || it.existing.isEmpty() || it.id == given }
            .map { McpImportPick.from(it, checked = given == null || it.id == given, copy = it.existing.isNotEmpty()) }

    /** 指定多来源冲突行采用哪一份配置文件的值，同步刷新默认名。 */
    fun choose(sourceId: String, row: McpDiscoveryRow, pick: McpImportPick): McpImportPick {
        val previous = row.sources.firstOrNull { it.id == pick.sourceId }
        val chosen = row.sources.firstOrNull { it.id == sourceId }
        val shouldFollowName = !pick.copy && !row.nameConflict && (previous == null || pick.name == previous.name)
        return if (shouldFollowName && chosen != null) {
            pick.copy(sourceId = sourceId, name = chosen.name, checked = false)
        } else {
            pick.copy(sourceId = sourceId)
        }
    }

    /** 判断某来源文件是否不可再选（已导入或已被同行的另一副本占用）。 */
    fun blocked(source: McpDiscoverySource, pick: McpImportPick, picks: List<McpImportPick>): Boolean =
        source.imported == true || picks.any { it.rowId == pick.rowId && it.id != pick.id && it.sourceId == source.id }

    /** 校验所有已选项并组装为提交给主机的 [McpImportChoice] 列表；任一项不合法时返回 null。 */
    fun choices(picks: List<McpImportPick>, add: Boolean, keptNames: List<String>): List<McpImportChoice>? {
        val selected = picks.filter { add || it.checked }
        if (selected.isEmpty()) return null
        val names = keptNames.toMutableSet()
        for (pick in selected) {
            if (!validName(pick.name) || pick.name in names) return null
            names.add(pick.name)
        }
        return selected.map {
            McpImportChoice(
                id = it.rowId,
                sourceId = it.sourceId,
                name = it.name,
                agents = it.agents,
                another = if (it.another) true else null,
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 服务器检查与运行策略（McpCheck / McpProjects / McpRun）
// ----------------------------------------------------------------------------

/** 单台 MCP 服务器最近一次分步连接检查结果。 */
@Serializable(with = McpCheckSerializer::class)
sealed class McpCheck {
    data object Checking : McpCheck()
    data class Connected(
        val tools: Int,
        val startMs: Double = 0.0,
        val initializeMs: Double = 0.0,
        val toolsMs: Double = 0.0,
    ) : McpCheck()

    data object NeedsSignIn : McpCheck()
    data object ProjectOnly : McpCheck()

    /**
     * `reason`: `command-not-found`、`exited`、`timeout`、`http`、`cannot-connect`、`missing-variable` 等；
     * `step`: `start`、`initialize` 或 `tools`。
     */
    data class Error(
        val reason: String = "exited",
        val step: String? = null,
        val seconds: Double? = null,
        val status: Int? = null,
        val detail: String? = null,
    ) : McpCheck()

    companion object {
        /** 结合最近检查态与 OAuth 连接态计算行上最终展示状态（与桌面端规则一致）。 */
        fun shown(check: McpCheck?, oauth: Boolean, connection: MarketConnection?): McpCheck? {
            if (check is Checking) return check
            if (check is NeedsSignIn && connection is MarketConnection.Connected) return null
            if (oauth && connection != null) {
                if (connection is MarketConnection.Connected) return check
                if (check is Error) return check
                return NeedsSignIn
            }
            return check
        }
    }
}

private object McpCheckSerializer : KSerializer<McpCheck> {
    override val descriptor = buildClassSerialDescriptor("McpCheck")
    override fun serialize(encoder: Encoder, value: McpCheck) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("McpCheck 仅支持 JSON 编码")
        val obj = when (value) {
            McpCheck.Checking -> buildJsonObject { put("state", "checking") }
            is McpCheck.Connected -> buildJsonObject {
                put("state", "connected")
                put("tools", value.tools)
                put("startMs", value.startMs)
                put("initializeMs", value.initializeMs)
                put("toolsMs", value.toolsMs)
            }
            McpCheck.NeedsSignIn -> buildJsonObject { put("state", "needs-sign-in") }
            McpCheck.ProjectOnly -> buildJsonObject { put("state", "project-only") }
            is McpCheck.Error -> buildJsonObject {
                put("state", "error")
                put("reason", value.reason)
                value.step?.let { put("step", it) }
                value.seconds?.let { put("seconds", it) }
                value.status?.let { put("status", it) }
                value.detail?.let { put("detail", it) }
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): McpCheck {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("McpCheck 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("McpCheck 必须是 JSON 对象")
        return when (obj.str("state")) {
            "checking" -> McpCheck.Checking
            "connected" -> McpCheck.Connected(
                tools = obj.int("tools") ?: 0,
                startMs = obj.double("startMs") ?: 0.0,
                initializeMs = obj.double("initializeMs") ?: 0.0,
                toolsMs = obj.double("toolsMs") ?: 0.0,
            )
            "needs-sign-in" -> McpCheck.NeedsSignIn
            "project-only" -> McpCheck.ProjectOnly
            else -> McpCheck.Error(
                reason = obj.str("reason") ?: "exited",
                step = obj.str("step"),
                seconds = obj.double("seconds"),
                status = obj.int("status"),
                detail = obj.str("detail"),
            )
        }
    }
}

/** `market.mcpCheckChanged` 主机推送事件载荷。 */
data class McpCheckChange(
    val serverId: String,
    val check: McpCheck,
) {
    companion object {
        fun fromEvent(event: JsonObject): McpCheckChange? {
            if (event.str("type") != "market.mcpCheckChanged") return null
            val serverId = event.str("serverId") ?: return null
            val checkEl = event["check"] ?: return null
            val check = runCatching { ModelJson.decodeFromJsonElement<McpCheck>(checkEl) }.getOrNull() ?: return null
            return McpCheckChange(serverId = serverId, check = check)
        }
    }
}

/** 服务器允许交付的项目范围；为 null 时交付给全部项目。 */
@Serializable
data class McpProjects(
    /** `only` 或 `except`。 */
    val mode: String,
    val paths: List<String> = emptyList(),
)

/** Kettu 运行本地/远程 MCP 服务器的生命周期参数；省略字段代表默认值。 */
@Serializable
data class McpRun(
    /** `session`、`folder`、`all` 或 `agent`。 */
    val mode: String? = null,
    val idleMinutes: Int? = null,
    val startSeconds: Int? = null,
) {
    /** 剥离所有默认值后的精简对象；若全为默认值则返回 null。 */
    val trimmed: McpRun?
        get() {
            val m = mode?.takeIf { it != DEFAULT_MODE }
            val idle = idleMinutes?.takeIf { it != DEFAULT_IDLE_MINUTES }
            val start = startSeconds?.takeIf { it != DEFAULT_START_SECONDS }
            return if (m == null && idle == null && start == null) null else McpRun(m, idle, start)
        }

    companion object {
        val MODES = listOf("session", "folder", "all", "agent")
        const val DEFAULT_MODE = "session"
        const val DEFAULT_IDLE_MINUTES = 10
        const val DEFAULT_START_SECONDS = 30
    }
}

// ----------------------------------------------------------------------------
// 洞察、实例、调用记录与运行日志（market.mcpInsight / mcpInstances / mcpCalls / mcpLogs）
// ----------------------------------------------------------------------------

/** 服务器最近一次列出的单个工具元数据。 */
@Serializable
data class McpToolInfo(
    val name: String,
    val summary: String = "",
    /** 工具 JSON 定义大小（字节）。 */
    val bytes: Int = 0,
    /** `read-only`、`changes` 或 `deletes`。 */
    val tags: List<String> = emptyList(),
    val off: Boolean = false,
    /** `added` 或 `changed`（相对上次接受定义的变化）。 */
    val change: String? = null,
    /** 变更尚未被用户接受，当前已对 Agent 扣留隐藏。 */
    val held: Boolean? = null,
) {
    val isHeld: Boolean get() = held == true
}

/** 单个 Agent 每轮为该服务器承担的上下文成本估算。 */
@Serializable
data class McpAgentCost(
    val agentId: String,
    /** `full`、`names` 或 `gateway`。 */
    val carry: String,
    val tokens: Int = 0,
)

/** 单台托管 MCP 服务器的工具列表与按 Agent 上下文消耗。 */
@Serializable
data class McpServerInsight(
    val serverId: String,
    /** 尚未成功拉取过工具列表时为 null。 */
    val tools: List<McpToolInfo>? = null,
    val agents: List<McpAgentCost> = emptyList(),
)

/** Router 当前维护的单个进程或连接实例（时间戳为 Unix 毫秒）。 */
@Serializable
data class McpInstanceInfo(
    val id: String,
    /** `session`、`folder`、`all` 或 `link`。 */
    val sharing: String = "session",
    val sessionId: String? = null,
    val folder: String = "",
    val startedAt: Double? = null,
    val lastCallAt: Double? = null,
    val stopsAt: Double? = null,
    val running: Boolean = false,
)

/** 单次经 Router 转发的工具调用元数据（不保存参数与返回值）。 */
@Serializable
data class McpCallRecord(
    val at: Double,
    val serverId: String,
    val sessionId: String? = null,
    val agentId: String? = null,
    val tool: String,
    val ms: Double = 0.0,
    val bytes: Int = 0,
    /** `ok`、`tool-error`、`error`、`refused` 或 `cancelled`。 */
    val result: String = "ok",
    val error: String? = null,
    /** 来自终端 CLI 调用时的工作目录。 */
    val folder: String? = null,
    /** 来自第三方应用配置调用时的应用标识。 */
    val app: String? = null,
)

/** 单个本地命令实例的最近 stderr 日志（敏感密钥已遮罩）。 */
@Serializable
data class McpServerLog(
    val instance: String,
    val serverId: String,
    val sessionId: String? = null,
    val folder: String = "",
    val running: Boolean = false,
    val text: String = "",
)

// ----------------------------------------------------------------------------
// 终端 CLI 与第三方应用接管（market.mcpTerminal*）
// ----------------------------------------------------------------------------

/** 支持 Kettu MCP 接管的第三方应用名称表。 */
object McpTerminalApps {
    val NAMES: Map<String, String> = mapOf(
        "claude-desktop" to "Claude Desktop",
        "cursor" to "Cursor",
        "vscode" to "VS Code",
        "windsurf" to "Windsurf",
        "devin" to "Devin Desktop",
        "zed" to "Zed",
    )

    /** 若 `target` 为 `app:<id>` 且属于已知应用，返回应用 ID，否则返回 null。 */
    fun appOf(target: String): String? {
        if (!target.startsWith("app:")) return null
        val id = target.removePrefix("app:")
        return if (id in NAMES) id else null
    }

    /** 将 `target` 转为友好显示名称（支持 `app:<id>` 查表）。 */
    fun displayName(target: String, agentName: String? = null): String {
        val appId = appOf(target)
        if (appId != null) return NAMES[appId] ?: appId
        return agentName?.takeIf { it.isNotBlank() } ?: target
    }
}

/** 终端里的单个 Agent CLI 或第三方应用的托管状态行。 */
@Serializable
data class McpTerminalRow(
    /** Agent ID 或 `app:<id>`。 */
    val target: String,
    val file: String,
    val on: Boolean = false,
    /** `format` 或 `no-bridge`：Kettu 无法写入，此时开关禁用。 */
    val unsupported: String? = null,
    /** 文件中尚未导入 Kettu 的自有服务器数。 */
    val own: Int = 0,
    /** 上次备份时间（Unix 毫秒）。 */
    val backedUpAt: Double? = null,
    /** 在 Kettu 之外被改动过的桥条目数。 */
    val changed: Int = 0,
    /** 文件当前不可读的错误原因码。 */
    val error: String? = null,
    /** 共用同一份配置文件的其他应用列表。 */
    val shared: List<String>? = null,
) {
    /** 是否应禁用接管开关。 */
    val switchDisabled: Boolean get() = unsupported != null || (error != null && !on)
}

/** 接管计划中对单个配置文件的预览改动。 */
@Serializable
data class McpTerminalFileChange(
    val path: String,
    val keys: List<String> = emptyList(),
    /** `servers` 或 `tools`。 */
    val kind: String = "servers",
    val tools: Int? = null,
    val before: String = "",
    val after: String = "",
)

/** 打开终端接管前的预览方案（`market.mcpTerminalPlan`）。 */
@Serializable
data class McpTerminalPlan(
    val target: String,
    /** 提交 `market.mcpTerminalOn` 时回传的计划校验令牌。 */
    val id: String,
    val files: List<McpTerminalFileChange> = emptyList(),
    val imports: List<Import> = emptyList(),
    val entries: List<Entry> = emptyList(),
) {
    @Serializable
    data class Import(
        val name: String,
        val command: String,
        val keys: Boolean = false,
    )

    @Serializable
    data class Entry(
        val name: String,
        val replaces: Boolean = false,
    )
}

/** 关闭终端接管前的还原预览方案（`market.mcpTerminalOffPlan`）。 */
@Serializable
data class McpTerminalOffPlan(
    val target: String,
    val back: List<McpTerminalPlan.Import> = emptyList(),
    val removed: List<String> = emptyList(),
    val tools: Int = 0,
)

/** 单份加密备份快照元数据（`market.mcpTerminalBackups`）。 */
@Serializable
data class McpTerminalBackup(
    val id: String,
    /** 备份时间（Unix 毫秒）。 */
    val at: Double,
    /** `takeover`、`update`、`apply`、`restore` 或 `off`。 */
    val reason: String,
    val servers: Int = 0,
    /** 是否为首次接管前的原始备份（还原此备份会同时关闭接管）。 */
    val first: Boolean = false,
)

/** Kettu 写入后在外部被修改或删除的单个漂移条目（`market.mcpTerminalDrift`）。 */
@Serializable
data class McpTerminalDrift(
    val name: String,
    /** `changed` 或 `removed`。 */
    val kind: String,
    /** What the file's entry runs or connects to now; empty when the computer can't read the entry. */
    val command: String? = null,
    val keys: Boolean? = null,
) {
    val isRemoved: Boolean get() = kind == "removed"

    /** What the file has now is known, so it can be shown beside Kettu's. */
    val isReadable: Boolean get() = isRemoved || (kind == "changed" && !command.isNullOrBlank())
}

/** What is picked for each entry before the user picks: the file's version, and nothing for one that can't be read. */
fun List<McpTerminalDrift>.firstChoices(): Map<String, String> =
    filter { it.isReadable }.associate { it.name to "file" }

/** Whether every entry has a pick, so the choices can be applied. */
fun List<McpTerminalDrift>.areDecided(choices: Map<String, String>): Boolean =
    isNotEmpty() && all { it.name in choices }

// ----------------------------------------------------------------------------
// 工具定义变更检测与 Diff 审阅（market.mcpToolChanges / mcpToolDiff / acceptMcpTools）
// ----------------------------------------------------------------------------

/** 单台服务器工具定义相对上次接受版本的差异摘要。 */
@Serializable
data class McpToolChanges(
    val serverId: String,
    @SerialName("guard")
    val guardKind: Guard = Guard.HOLD,
    val added: List<String> = emptyList(),
    val changed: List<String> = emptyList(),
    val removed: List<String> = emptyList(),
    /** 首次发现差异的时间（Unix 毫秒）。 */
    val since: Double = 0.0,
) {
    @Serializable(with = GuardSerializer::class)
    enum class Guard(val rawValue: String) {
        HOLD("hold"),
        NOTE("note"),
        BY_AGENT("by-agent");

        companion object {
            fun fromRaw(raw: String?): Guard = entries.firstOrNull { it.rawValue == raw } ?: HOLD
        }
    }

    /** 等待用户审阅接受的工具数（新增 + 修改）。 */
    val count: Int get() = added.size + changed.size

    /** 是否已对 Agent 扣留隐藏直到用户接受。 */
    val holds: Boolean get() = guardKind == Guard.HOLD && count > 0
}

private object GuardSerializer : KSerializer<McpToolChanges.Guard> {
    override val descriptor = PrimitiveSerialDescriptor("McpToolChangesGuard", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: McpToolChanges.Guard) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): McpToolChanges.Guard = McpToolChanges.Guard.fromRaw(decoder.decodeString())
}

/** 单个工具的描述与 JSON Schema 参数定义。 */
@Serializable
data class McpToolDefinition(
    val name: String,
    val description: String? = null,
    val inputSchema: JsonElement? = null,
)

/** 单个工具的新旧定义 Diff，用于审阅弹窗展示。 */
@Serializable
data class McpToolDiff(
    val name: String,
    val kind: Kind,
    val before: McpToolDefinition? = null,
    val after: McpToolDefinition? = null,
) {
    @Serializable(with = KindSerializer::class)
    enum class Kind(val rawValue: String) {
        ADDED("added"),
        CHANGED("changed"),
        REMOVED("removed");

        companion object {
            fun fromRaw(raw: String?): Kind = entries.firstOrNull { it.rawValue == raw } ?: CHANGED
        }
    }

    /** 一行差异变更文本（新增或删除）。 */
    data class Line(
        val added: Boolean,
        val text: String,
    )

    /** 工具说明的新旧差异行；移除型或无变化时返回空。 */
    val descriptionLines: List<Line>
        get() {
            if (kind == Kind.REMOVED) return emptyList()
            val oldText = before?.description.orEmpty()
            val newText = after?.description.orEmpty()
            if (kind != Kind.ADDED && oldText == newText) return emptyList()
            return buildList {
                if (kind != Kind.ADDED && oldText.isNotEmpty()) add(Line(added = false, text = oldText))
                if (newText.isNotEmpty()) add(Line(added = true, text = newText))
            }
        }

    /** 工具顶层参数的新旧差异行（每项为 `name: type`）。 */
    val parameterLines: List<Line>
        get() = when (kind) {
            Kind.REMOVED -> emptyList()
            Kind.ADDED -> {
                val now = parameters(after?.inputSchema)
                if (now.isEmpty()) emptyList()
                else listOf(Line(added = true, text = now.joinToString(", ") { "${it.first}: ${it.second}" }))
            }
            Kind.CHANGED -> {
                val was = parameters(before?.inputSchema).toMap()
                val now = parameters(after?.inputSchema).toMap()
                val lines = mutableListOf<Line>()
                for (paramName in (was.keys + now.keys).sorted()) {
                    val oldType = was[paramName]
                    val newType = now[paramName]
                    if (oldType == newType) continue
                    if (oldType != null) lines.add(Line(added = false, text = "$paramName: $oldType"))
                    if (newType != null) lines.add(Line(added = true, text = "$paramName: $newType"))
                }
                lines
            }
        }

    companion object {
        /** 提取 JSON Schema 顶层 `properties` 及其可读类型字符串。 */
        fun parameters(schema: JsonElement?): List<Pair<String, String>> {
            val props = (schema as? JsonObject)?.get("properties") as? JsonObject ?: return emptyList()
            return props.keys.sorted().map { key -> key to typeText(props[key]) }
        }

        /** 将字段 JSON Schema 规约为人类可读的类型表达式。 */
        fun typeText(schema: JsonElement?): String {
            val obj = schema as? JsonObject ?: return "any"
            val enumValues = obj["enum"] as? JsonArray
            if (enumValues != null && enumValues.isNotEmpty()) {
                return enumValues.joinToString(" | ") { literal(it) }
            }
            obj["const"]?.let { return literal(it) }
            for (key in listOf("anyOf", "oneOf")) {
                val options = obj[key] as? JsonArray
                if (options != null && options.isNotEmpty()) {
                    return options.joinToString(" | ") { typeText(it) }
                }
            }
            obj.str("\$ref")?.let { ref ->
                return ref.substringAfterLast('/').ifEmpty { ref }
            }
            return when (val typeEl = obj["type"]) {
                is JsonPrimitive -> if (typeEl.isString) {
                    if (typeEl.content == "array") "${typeText(obj["items"])}[]" else typeEl.content
                } else {
                    if (obj["properties"] != null) "object" else "any"
                }
                is JsonArray -> typeEl.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
                    .joinToString(" | ")
                    .ifEmpty { "any" }
                else -> if (obj["properties"] != null) "object" else "any"
            }
        }

        private fun literal(value: JsonElement): String = when (value) {
            is JsonNull -> "null"
            is JsonPrimitive -> if (value.isString) "\"${value.content}\"" else value.content
            else -> "…"
        }
    }
}

private object KindSerializer : KSerializer<McpToolDiff.Kind> {
    override val descriptor = PrimitiveSerialDescriptor("McpToolDiffKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: McpToolDiff.Kind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): McpToolDiff.Kind = McpToolDiff.Kind.fromRaw(decoder.decodeString())
}

/** Returns true when an MCP tool carries any risk tag (such as `changes` or `deletes`). */
fun hasRiskToolTags(tags: List<String>): Boolean =
    tags.any { tag ->
        val normalized = tag.trim().lowercase(Locale.ROOT)
        normalized.isNotEmpty() && normalized != "read-only" && normalized != "readonly"
    }

/**
 * Computes initial preselection for MCP tool-change review:
 * preselects non-removed tools that carry no risk tags (safe tools),
 * while leaving risk-tagged tools unchecked for explicit user review.
 */
fun preselectSafeChangedTools(
    diffs: List<McpToolDiff>,
    tagsByTool: Map<String, List<String>>,
): Set<String> = diffs
    .filter { it.kind != McpToolDiff.Kind.REMOVED }
    .filter { diff -> !hasRiskToolTags(tagsByTool[diff.name].orEmpty()) }
    .map { it.name }
    .toSet()

/** `market.mcpToolsChanged` 主机推送事件载荷。 */
data class McpToolsChange(
    val serverId: String,
    /** 当与已接受版本无差异时为 null。 */
    val changes: McpToolChanges? = null,
) {
    companion object {
        fun fromEvent(event: JsonObject): McpToolsChange? {
            if (event.str("type") != "market.mcpToolsChanged") return null
            val serverId = event.str("serverId") ?: return null
            val raw = event["changes"]
            val changes = if (raw == null || raw is JsonNull) {
                null
            } else {
                runCatching { ModelJson.decodeFromJsonElement<McpToolChanges>(raw) }.getOrNull() ?: return null
            }
            return McpToolsChange(serverId = serverId, changes = changes)
        }
    }
}
