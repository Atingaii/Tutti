package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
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
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Locale

// ============================================================================
// Marketplace、MCP 服务器、Skills、社区目录、发布流程与 Plugins 全量领域模型
// （1:1 对照 MarketplaceTypes / MarketCommunityTypes / MarketPublishTypes / PluginTypes / PluginRefTypes）
// ============================================================================

/** 服务器或 Skill 适用的 Agent 集合：全部（含未来新增）或指定 ID 列表。 */
@Serializable(with = MarketAgentsSerializer::class)
sealed class MarketAgents {
    data object All : MarketAgents()
    data class Some(val ids: List<String>) : MarketAgents()

    fun includes(agentId: String): Boolean = when (this) {
        All -> true
        is Some -> agentId in ids
    }
}

private object MarketAgentsSerializer : KSerializer<MarketAgents> {
    override val descriptor = buildClassSerialDescriptor("MarketAgents")
    override fun serialize(encoder: Encoder, value: MarketAgents) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("MarketAgents 仅支持 JSON 编码")
        val el: JsonElement = when (value) {
            MarketAgents.All -> JsonPrimitive("all")
            is MarketAgents.Some -> JsonArray(value.ids.map { JsonPrimitive(it) })
        }
        jsonEncoder.encodeJsonElement(el)
    }

    override fun deserialize(decoder: Decoder): MarketAgents {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("MarketAgents 仅支持 JSON 解码")
        val el = jsonDecoder.decodeJsonElement()
        return if (el is JsonArray) {
            MarketAgents.Some(el.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content })
        } else {
            MarketAgents.All
        }
    }
}

/** MCP 服务器安装时需由用户填写的 Header 或环境变量。 */
data class McpInput(
    val name: String,
    val secret: Boolean = false,
    val required: Boolean = false,
    val description: String? = null,
    val prefix: String? = null,
)

/** MCP 服务器运行规范（透传原始 JSON，确保写回时不丢失未知字段）。 */
@Serializable(with = McpSpecSerializer::class)
data class McpSpec(
    val json: JsonElement,
) {
    private val obj: JsonObject? get() = json as? JsonObject

    val isRemote: Boolean get() = obj?.str("type") == "http"
    val url: String? get() = if (isRemote) obj?.str("url") else null
    /** `streamable-http` 或 `sse`。 */
    val transport: String? get() = obj?.str("transport")
    /** `browser` 或 `device`（OAuth 远程服务器）。 */
    val oauthFlow: String? get() = if (isRemote) (obj?.get("oauth") as? JsonObject)?.str("flow") else null

    /** 返回运行命令行或远程 URL（不含用户填写的敏感值）。 */
    val runs: String
        get() {
            url?.let { return it }
            val cmd = obj?.str("command") ?: ""
            val args = (obj?.get("args") as? JsonArray)
                ?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
                ?: emptyList()
            return (listOf(cmd) + args).joinToString(" ")
        }

    /** 按声明顺序提取需要用户填写的输入项列表。 */
    val inputs: List<McpInput>
        get() {
            val arr = (if (isRemote) obj?.get("headers") else obj?.get("env")) as? JsonArray ?: return emptyList()
            return arr.mapNotNull { el ->
                val item = el as? JsonObject ?: return@mapNotNull null
                if (item.bool("input") != true) return@mapNotNull null
                val name = item.str("name") ?: return@mapNotNull null
                McpInput(
                    name = name,
                    secret = item.bool("secret") == true,
                    required = item.bool("required") == true,
                    description = item.str("description"),
                    prefix = item.str("prefix"),
                )
            }
        }
}

private object McpSpecSerializer : KSerializer<McpSpec> {
    override val descriptor = buildClassSerialDescriptor("McpSpec")
    override fun serialize(encoder: Encoder, value: McpSpec) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("McpSpec 仅支持 JSON 编码")
        jsonEncoder.encodeJsonElement(value.json)
    }

    override fun deserialize(decoder: Decoder): McpSpec {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("McpSpec 仅支持 JSON 解码")
        return McpSpec(jsonDecoder.decodeJsonElement())
    }
}

/** 远程 MCP 服务器的 OAuth 登录连接状态。 */
@Serializable(with = MarketConnectionSerializer::class)
sealed class MarketConnection {
    data class Connected(val account: String? = null) : MarketConnection()
    data object Disconnected : MarketConnection()
    data class NeedsReconnect(val reason: String) : MarketConnection()
    data class Error(val message: String) : MarketConnection()
}

private object MarketConnectionSerializer : KSerializer<MarketConnection> {
    override val descriptor = buildClassSerialDescriptor("MarketConnection")
    override fun serialize(encoder: Encoder, value: MarketConnection) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("MarketConnection 仅支持 JSON 编码")
        val obj = when (value) {
            is MarketConnection.Connected -> buildJsonObject {
                put("state", "connected")
                put("account", value.account?.let { JsonPrimitive(it) } ?: JsonNull)
            }
            MarketConnection.Disconnected -> buildJsonObject { put("state", "disconnected") }
            is MarketConnection.NeedsReconnect -> buildJsonObject {
                put("state", "needs-reconnect")
                put("reason", value.reason)
            }
            is MarketConnection.Error -> buildJsonObject {
                put("state", "error")
                put("message", value.message)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): MarketConnection {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("MarketConnection 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("MarketConnection 必须是 JSON 对象")
        return when (obj.str("state")) {
            "connected" -> MarketConnection.Connected(obj.str("account"))
            "needs-reconnect" -> MarketConnection.NeedsReconnect(obj.str("reason") ?: "")
            "error" -> MarketConnection.Error(obj.str("message") ?: "")
            else -> MarketConnection.Disconnected
        }
    }
}

/** 启动 OAuth 连接的返回：浏览器链接、设备码或无需登录。 */
@Serializable(with = ConnectStartSerializer::class)
sealed class ConnectStart {
    abstract val loginId: String

    data class Browser(
        override val loginId: String,
        val url: String,
        /** 请求 `openOnHost = true` 时表示主机是否已自动拉起本地浏览器；旧宿主省略时为 null。 */
        val openedOnHost: Boolean? = null,
    ) : ConnectStart()

    data class Device(
        override val loginId: String,
        val userCode: String,
        val verificationUri: String,
        val expiresAt: Double,
    ) : ConnectStart()

    data class Open(override val loginId: String) : ConnectStart()
}

/** 重新在主机浏览器中打开进行中的 OAuth 登录链接的返回结果（`market.openConnect`）。 */
@Serializable
data class MarketOpenConnectResult(
    val opened: Boolean = false,
)

private object ConnectStartSerializer : KSerializer<ConnectStart> {
    override val descriptor = buildClassSerialDescriptor("ConnectStart")
    override fun serialize(encoder: Encoder, value: ConnectStart) {
        throw SerializationException("ConnectStart 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): ConnectStart {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ConnectStart 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("ConnectStart 必须是 JSON 对象")
        val loginId = obj.str("loginId") ?: throw SerializationException("缺少 loginId")
        return when (obj.str("kind")) {
            "browser" -> ConnectStart.Browser(
                loginId = loginId,
                url = obj.str("url") ?: throw SerializationException("缺少 url"),
                openedOnHost = obj.bool("openedOnHost"),
            )
            "device" -> ConnectStart.Device(
                loginId = loginId,
                userCode = obj.str("userCode") ?: throw SerializationException("缺少 userCode"),
                verificationUri = obj.str("verificationUri") ?: throw SerializationException("缺少 verificationUri"),
                expiresAt = obj.double("expiresAt") ?: throw SerializationException("缺少 expiresAt"),
            )
            else -> ConnectStart.Open(loginId)
        }
    }
}

/** Kettu 托管保存的单个 MCP 服务器（编码时保留显式 `version: null` 及未知扩展字段 `rest`）。 */
@Serializable(with = MarketServerSerializer::class)
data class MarketServer(
    val id: String,
    val name: String,
    val title: String,
    /** `registry`、`manual`、`plugin` 或 `imported`。 */
    val source: String,
    val version: String? = null,
    val spec: McpSpec,
    val agents: MarketAgents = MarketAgents.All,
    val on: Boolean = true,
    /**
     * 该服务是否同步到已接管的终端/第三方应用配置中：
     * - `null`（省略）或 `true`：跟随主机终端接管状态同步；
     * - `false`：仅将该服务从终端接管配置中排除。
     */
    val terminal: Boolean? = null,
    /** 透传主机额外字段（如 `run`、`toolsOff`、`projects`、`importedFrom`、`plugin`），避免写回时丢失。 */
    val rest: Map<String, JsonElement> = emptyMap(),
) {
    private inline fun <reified T> restField(key: String): T? =
        rest[key]?.takeIf { it !is JsonNull }?.let { runCatching { ModelJson.decodeFromJsonElement<T>(it) }.getOrNull() }

    private inline fun <reified T> withRestField(key: String, value: T?): MarketServer {
        val next = rest.toMutableMap()
        if (value == null) next.remove(key) else next[key] = ModelJson.encodeToJsonElement(value)
        return copy(rest = next)
    }

    /** 运行模式与超时配置（省略字段即默认）。 */
    val run: McpRun? get() = restField("run")

    /** 被用户单独关闭的工具名称列表。 */
    val toolsOff: List<String> get() = restField<List<String>>("toolsOff") ?: emptyList()

    /** 项目适用范围（null 代表全部项目）。 */
    val projects: McpProjects? get() = restField("projects")

    /** 外部导入来源配置文件列表。 */
    val importedFrom: List<McpConfigSource> get() = restField<List<McpConfigSource>>("importedFrom") ?: emptyList()

    /** 若由某个插件附带安装，返回所属插件 ID（兼容字符串或 `{id}` 对象形式）。 */
    val pluginId: String?
        get() {
            val raw = rest["plugin"] ?: return if (source == "plugin") id.substringBefore(':').takeIf { it.isNotBlank() } else null
            return when (raw) {
                is JsonPrimitive -> raw.takeIf { it.isString }?.content?.takeIf { it.isNotBlank() }
                is JsonObject -> raw.str("id") ?: raw.str("pluginId") ?: raw.str("name")
                else -> null
            }
        }

    /** 若由某个插件附带安装，返回展示名称（优先取 `plugin.title` / `plugin.name`）。 */
    val pluginTitle: String?
        get() = when (val raw = rest["plugin"]) {
            is JsonObject -> raw.str("title") ?: raw.str("name") ?: raw.str("id")
            is JsonPrimitive -> raw.takeIf { it.isString }?.content
            else -> null
        }

    /** 是否归属插件（禁止在 MCP 详情页单独删除，须在插件主页整包卸载）。 */
    val isFromPlugin: Boolean get() = source == "plugin" || pluginId != null

    val runMode: String get() = run?.mode ?: McpRun.DEFAULT_MODE
    val idleMinutes: Int get() = run?.idleMinutes ?: McpRun.DEFAULT_IDLE_MINUTES
    /** 启动等待超时（远程服务器默认 60 秒，本地命令默认 30 秒）。 */
    val startSeconds: Int get() = run?.startSeconds ?: if (spec.isRemote) 60 else McpRun.DEFAULT_START_SECONDS

    fun withRun(next: McpRun?): MarketServer = withRestField("run", next?.trimmed)
    fun withToolsOff(next: List<String>): MarketServer = withRestField("toolsOff", next.takeIf { it.isNotEmpty() })
    fun withProjects(next: McpProjects?): MarketServer = withRestField("projects", next)
    /** 返回更新单个服务终端同步标志后的副本（保留所有未知扩展字段）。 */
    fun withTerminal(next: Boolean?): MarketServer = copy(terminal = next)

    companion object {
        private val NON_SLUG = Regex("""[^a-z0-9_-]+""")
        private val MULTI_DASH = Regex("""-{2,}""")
        private val TRIM_EDGE = Regex("""^[^a-z0-9]+|[-_]+$""")
        private val MCP_AFFIX = Regex("""(?i)^mcp[-_]?(server)?[-_]?|[-_]?mcp([-_]?server)?$""")
        private val VALID_NAME = Regex("""[a-z0-9][a-z0-9_-]{0,47}""")

        /** 为目录服务器生成不与已有列表和 `kettu` 冲突的简短名称。 */
        fun nameFor(id: String, kept: List<MarketServer>): String {
            val last = id.substringAfterLast('/')
            fun plain(text: String): String =
                text.lowercase(Locale.ROOT)
                    .replace(NON_SLUG, "-")
                    .replace(MULTI_DASH, "-")
                    .replace(TRIM_EDGE, "")

            val trimmed = last.replace(MCP_AFFIX, "")
            val short = plain(trimmed)
            val base = (short.ifEmpty { plain(last) }).take(40)
            val start = if (VALID_NAME.matches(base)) base else "server"
            val taken = kept.map { it.name }.toSet() + "kettu"
            if (start !in taken) return start
            var n = 2
            while ("$start-$n" in taken) n += 1
            return "$start-$n"
        }
    }
}

private object MarketServerSerializer : KSerializer<MarketServer> {
    private val MODELED_KEYS = setOf("id", "name", "title", "source", "version", "spec", "agents", "on", "terminal")
    override val descriptor = buildClassSerialDescriptor("MarketServer")
    override fun serialize(encoder: Encoder, value: MarketServer) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("MarketServer 仅支持 JSON 编码")
        val map = LinkedHashMap<String, JsonElement>(value.rest)
        map.remove("terminal")
        map["id"] = JsonPrimitive(value.id)
        map["name"] = JsonPrimitive(value.name)
        map["title"] = JsonPrimitive(value.title)
        map["source"] = JsonPrimitive(value.source)
        map["version"] = value.version?.let { JsonPrimitive(it) } ?: JsonNull
        map["spec"] = value.spec.json
        map["agents"] = ModelJson.encodeToJsonElement(value.agents)
        map["on"] = JsonPrimitive(value.on)
        // terminal 为 null 时省略该键，兼容旧宿主并符合主机端 schema（不接受 null）
        value.terminal?.let { map["terminal"] = JsonPrimitive(it) }
        jsonEncoder.encodeJsonElement(JsonObject(map))
    }

    override fun deserialize(decoder: Decoder): MarketServer {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("MarketServer 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("MarketServer 必须是 JSON 对象")
        val rest = obj.filterKeys { it !in MODELED_KEYS }
        return MarketServer(
            id = obj.str("id") ?: throw SerializationException("缺少 id"),
            name = obj.str("name") ?: throw SerializationException("缺少 name"),
            title = obj.str("title") ?: "",
            source = obj.str("source") ?: "registry",
            version = obj.str("version"),
            spec = McpSpec(obj["spec"] ?: JsonObject(emptyMap())),
            agents = obj["agents"]?.let { ModelJson.decodeFromJsonElement<MarketAgents>(it) } ?: MarketAgents.All,
            on = obj.bool("on") ?: true,
            terminal = obj.bool("terminal"),
            rest = rest,
        )
    }
}

/** 发现目录排序方式：热门、最新或官方优先。 */
enum class MarketDirectorySort(val rawValue: String) {
    POPULAR("popular"),
    RECENT("recent"),
    OFFICIAL("official"),
}

/** 云端版本附带的图标元数据（支持 PNG / WebP / JPEG）。 */
@Serializable
data class MarketIcon(
    val url: String,
    val sha256: String? = null,
    val type: String? = null,
)

/** 单语言条目文案覆盖（标题与简介）。 */
@Serializable
data class MarketLocalizedText(
    val name: String? = null,
    val title: String? = null,
    val description: String? = null,
)

/** 条目多语言元数据：同时兼容语言代码列表（`["en", "zh-CN"]`）和双语映射对象。 */
@Serializable(with = MarketLocalesSerializer::class)
sealed class MarketLocales {
    data class Codes(val list: List<String>) : MarketLocales()
    data class Texts(val map: Map<String, MarketLocalizedText>) : MarketLocales()

    /** 支持的语言标签列表。 */
    val codes: List<String>
        get() = when (this) {
            is Codes -> list
            is Texts -> map.keys.sorted()
        }

    /** 按当前界面语言优先挑选本地化名称。 */
    fun localizedName(locale: String): String? {
        val map = (this as? Texts)?.map ?: return null
        val short = locale.substringBefore('-')
        val picked = map[locale] ?: map[short] ?: map["en"]
        return (picked?.name ?: picked?.title)?.trim()?.takeIf { it.isNotEmpty() }
    }

    /** 按当前界面语言优先挑选本地化简介。 */
    fun localizedDescription(locale: String): String? {
        val map = (this as? Texts)?.map ?: return null
        val short = locale.substringBefore('-')
        val picked = map[locale] ?: map[short] ?: map["en"]
        return picked?.description?.trim()?.takeIf { it.isNotEmpty() }
    }
}

private object MarketLocalesSerializer : KSerializer<MarketLocales> {
    override val descriptor = buildClassSerialDescriptor("MarketLocales")
    override fun serialize(encoder: Encoder, value: MarketLocales) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("MarketLocales 仅支持 JSON 编码")
        val el: JsonElement = when (value) {
            is MarketLocales.Codes -> JsonArray(value.list.map { JsonPrimitive(it) })
            is MarketLocales.Texts -> ModelJson.encodeToJsonElement(value.map)
        }
        jsonEncoder.encodeJsonElement(el)
    }

    override fun deserialize(decoder: Decoder): MarketLocales {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("MarketLocales 仅支持 JSON 解码")
        val el = jsonDecoder.decodeJsonElement()
        return when (el) {
            is JsonArray -> MarketLocales.Codes(
                el.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content },
            )
            is JsonObject -> {
                val map = linkedMapOf<String, MarketLocalizedText>()
                for ((k, v) in el) {
                    when (v) {
                        is JsonObject -> {
                            runCatching { ModelJson.decodeFromJsonElement<MarketLocalizedText>(v) }
                                .getOrNull()?.let { map[k] = it }
                        }
                        is JsonPrimitive -> if (v.isString) map[k] = MarketLocalizedText(name = v.content)
                        else -> Unit
                    }
                }
                MarketLocales.Texts(map)
            }
            else -> MarketLocales.Codes(emptyList())
        }
    }
}

/** 兼容字符串（data URL / https URL）与 `MarketIcon` 对象的宽松图标字符串解码器。 */
private object FlexibleIconStringSerializer : KSerializer<String?> {
    override val descriptor = PrimitiveSerialDescriptor("FlexibleIconString", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: String?) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("仅支持 JSON 编码")
        jsonEncoder.encodeJsonElement(value?.let { JsonPrimitive(it) } ?: JsonNull)
    }

    override fun deserialize(decoder: Decoder): String? {
        val jsonDecoder = decoder as? JsonDecoder ?: return null
        return when (val el = jsonDecoder.decodeJsonElement()) {
            is JsonPrimitive -> el.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }
            is JsonObject -> el.str("url")?.takeIf { it.isNotEmpty() }
            else -> null
        }
    }
}

/** 兼容 `MarketIcon` 对象与纯 URL 字符串的图标元数据解码器。 */
private object FlexibleMarketIconSerializer : KSerializer<MarketIcon?> {
    override val descriptor = buildClassSerialDescriptor("FlexibleMarketIcon")
    override fun serialize(encoder: Encoder, value: MarketIcon?) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("仅支持 JSON 编码")
        jsonEncoder.encodeJsonElement(value?.let { ModelJson.encodeToJsonElement(it) } ?: JsonNull)
    }

    override fun deserialize(decoder: Decoder): MarketIcon? {
        val jsonDecoder = decoder as? JsonDecoder ?: return null
        return when (val el = jsonDecoder.decodeJsonElement()) {
            is JsonObject -> runCatching { ModelJson.decodeFromJsonElement<MarketIcon>(el) }.getOrNull()
            is JsonPrimitive -> el.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }?.let { MarketIcon(url = it) }
            else -> null
        }
    }
}

/** 兼容字符串（`content`/`sandbox`/`native`/`tier2`）与数字（`1`/`2`/`3`）的运行档位解码器。 */
private object FlexibleRuntimeTierSerializer : KSerializer<String?> {
    override val descriptor = PrimitiveSerialDescriptor("FlexibleRuntimeTier", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: String?) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("仅支持 JSON 编码")
        jsonEncoder.encodeJsonElement(value?.let { JsonPrimitive(it) } ?: JsonNull)
    }

    override fun deserialize(decoder: Decoder): String? {
        val jsonDecoder = decoder as? JsonDecoder ?: return null
        val prim = jsonDecoder.decodeJsonElement() as? JsonPrimitive ?: return null
        if (prim.isString) return prim.content.takeIf { it.isNotEmpty() }
        return prim.content.toIntOrNull()?.let { "tier$it" }
    }
}

/** Marketplace 目录中的单个 MCP 服务器条目。 */
@Serializable
data class CatalogServer(
    val id: String,
    val title: String,
    val publisher: String,
    val official: Boolean = false,
    val description: String = "",
    val version: String = "",
    val updated: String? = null,
    val repository: String? = null,
    val website: String? = null,
    val brand: String? = null,
    val spec: McpSpec,
    val category: String? = null,
    val tags: List<String>? = null,
    val locales: MarketLocales? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
) {
    fun shownTitle(locale: String): String = locales?.localizedName(locale) ?: title
    fun shownDescription(locale: String): String = locales?.localizedDescription(locale) ?: description
}

/** MCP 目录分组（`featured`、`development`、`data`、`productivity` 或 `design`）。 */
@Serializable
data class CatalogSection(
    val id: String,
    val items: List<CatalogServer> = emptyList(),
)

/** MCP 精选目录响应。 */
@Serializable
data class MarketCatalog(
    val sections: List<CatalogSection> = emptyList(),
    val fetchedAt: Double? = null,
    val error: String? = null,
)

/** MCP 目录搜索响应。 */
@Serializable
data class MarketSearch(
    val query: String,
    val items: List<CatalogServer> = emptyList(),
    val error: String? = null,
)

/** Kettu 托管保存的 Skill（编码时保留显式 `version: null`）。 */
@Serializable(with = MarketSkillSerializer::class)
data class MarketSkill(
    val id: String,
    val name: String,
    val description: String = "",
    /** `catalog`、`github`、`local` 或 `kettu`。 */
    val source: String,
    val origin: String = "",
    val version: String? = null,
    val agents: MarketAgents = MarketAgents.All,
    val on: Boolean = true,
)

private object MarketSkillSerializer : KSerializer<MarketSkill> {
    override val descriptor = buildClassSerialDescriptor("MarketSkill")
    override fun serialize(encoder: Encoder, value: MarketSkill) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("MarketSkill 仅支持 JSON 编码")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("id", value.id)
                put("name", value.name)
                put("description", value.description)
                put("source", value.source)
                put("origin", value.origin)
                put("version", value.version?.let { JsonPrimitive(it) } ?: JsonNull)
                put("agents", ModelJson.encodeToJsonElement(value.agents))
                put("on", value.on)
            },
        )
    }

    override fun deserialize(decoder: Decoder): MarketSkill {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("MarketSkill 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("MarketSkill 必须是 JSON 对象")
        return MarketSkill(
            id = obj.str("id") ?: throw SerializationException("缺少 id"),
            name = obj.str("name") ?: throw SerializationException("缺少 name"),
            description = obj.str("description") ?: "",
            source = obj.str("source") ?: "local",
            origin = obj.str("origin") ?: "",
            version = obj.str("version"),
            agents = obj["agents"]?.let { ModelJson.decodeFromJsonElement<MarketAgents>(it) } ?: MarketAgents.All,
            on = obj.bool("on") ?: true,
        )
    }
}

/** 目录中的 Skill 条目。 */
@Serializable
data class CatalogSkill(
    val id: String,
    val name: String,
    val description: String = "",
    val publisher: String = "",
    val official: Boolean = false,
    val repository: String = "",
    val path: String = "",
    val version: String? = null,
    val trust: String? = null,
    val license: String? = null,
    val allowedTools: List<String>? = null,
    val category: String? = null,
    val tags: List<String>? = null,
    val locales: MarketLocales? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
) {
    val isOfficial: Boolean get() = official || trust == "official"
    val isVerified: Boolean get() = trust == "verified"
    fun shownName(locale: String): String = locales?.localizedName(locale) ?: name
    fun shownDescription(locale: String): String = locales?.localizedDescription(locale) ?: description
}

/** Agent 自身管理的只读 Skill。 */
@Serializable
data class AgentOwnSkill(
    val agentId: String,
    val name: String,
    val description: String = "",
    val path: String = "",
    val enabled: Boolean = true,
    val plugin: String? = null,
)

/** Skill 目录仓库状态。 */
@Serializable
data class SkillRepository(
    val id: String,
    val publisher: String = "",
    /** `official`、`verified` 或 `community`。 */
    val trust: String = "community",
    val url: String = "",
    val read: Boolean = false,
    val error: String? = null,
    val stale: Boolean? = null,
)

/** 单个仓库及其下的 Skill 列表。 */
@Serializable
data class MarketSkillRepository(
    val repository: SkillRepository,
    val skills: List<CatalogSkill> = emptyList(),
)

/** Kettu built-in `kettu-*` skill descriptor. */
@Serializable
data class BuiltInSkill(
    val name: String,
    val description: String = "",
    val enabled: Boolean? = null,
    val on: Boolean? = null,
    val group: String? = null,
    val disabledByGroup: Boolean? = null,
) {
    val isEnabled: Boolean get() = enabled ?: on ?: true
}

/** Single file entry inside a skill folder. */
@Serializable
data class SkillFileEntry(
    val path: String,
    val size: Int = 0,
)

/** Contents of a skill's SKILL.md and its file listing (`market.skillFiles`). */
@Serializable
data class SkillFilesResult(
    val name: String = "",
    val description: String = "",
    val skillMd: String = "",
    val files: List<SkillFileEntry> = emptyList(),
    val truncated: Boolean? = null,
)

/** Conflict summary when previewing a local skill folder with a duplicate name. */
@Serializable
data class LocalSkillConflict(
    val id: String,
    val name: String,
    val origin: String = "",
    val description: String = "",
    val skillMd: String = "",
)

/** Pre-flight preview of a local skill folder (`market.previewLocalSkill`). */
@Serializable
data class LocalSkillPreview(
    val path: String,
    val name: String,
    val description: String = "",
    val license: String? = null,
    val allowedTools: List<String> = emptyList(),
    val skillMd: String = "",
    val files: List<SkillFileEntry> = emptyList(),
    val conflict: LocalSkillConflict? = null,
)

/** Conflict resolution strategy when importing an external agent skill. */
enum class ExternalSkillConflictStrategy(val rawValue: String) {
    CHECK("check"),
    REPLACE("replace"),
    RENAME("rename"),
}

/** Result of importing an external agent skill (`market.importExternalSkill`). */
@Serializable(with = ExternalSkillImportResultSerializer::class)
sealed class ExternalSkillImportResult {
    data class Imported(
        val skill: MarketSkill,
        val replacedId: String? = null,
    ) : ExternalSkillImportResult()

    data class Conflict(
        val existing: LocalSkillConflict,
        val incomingName: String,
        val incomingDescription: String,
        val incomingPath: String,
        val incomingSkillMd: String,
    ) : ExternalSkillImportResult()
}

private object ExternalSkillImportResultSerializer : KSerializer<ExternalSkillImportResult> {
    override val descriptor = buildClassSerialDescriptor("ExternalSkillImportResult")
    override fun serialize(encoder: Encoder, value: ExternalSkillImportResult) {
        throw SerializationException("ExternalSkillImportResult is decode-only")
    }

    override fun deserialize(decoder: Decoder): ExternalSkillImportResult {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("ExternalSkillImportResult requires JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ExternalSkillImportResult must be a JSON object")
        return when (obj.str("status")) {
            "imported" -> {
                val skillEl = obj["skill"] ?: throw SerializationException("Missing skill")
                ExternalSkillImportResult.Imported(
                    skill = ModelJson.decodeFromJsonElement(skillEl),
                    replacedId = obj.str("replacedId"),
                )
            }
            else -> {
                val existingEl = obj["existing"] ?: throw SerializationException("Missing existing")
                val incoming = obj["incoming"] as? JsonObject ?: JsonObject(emptyMap())
                ExternalSkillImportResult.Conflict(
                    existing = ModelJson.decodeFromJsonElement(existingEl),
                    incomingName = incoming.str("name") ?: "",
                    incomingDescription = incoming.str("description") ?: "",
                    incomingPath = incoming.str("path") ?: "",
                    incomingSkillMd = incoming.str("skillMd") ?: "",
                )
            }
        }
    }
}

/** Upstream update status for a single installed skill. */
@Serializable
data class SkillUpdateInfo(
    val id: String,
    val current: String? = null,
    val latest: String? = null,
    val hasUpdate: Boolean = false,
    val error: String? = null,
)

/** Batch update check result for installed skills (`market.checkSkillUpdates`). */
@Serializable
data class SkillUpdatesResult(
    val updates: Map<String, SkillUpdateInfo> = emptyMap(),
)

/** Full metadata and SKILL.md content for a built-in skill. */
@Serializable
data class BuiltinSkillInfo(
    val name: String,
    val description: String = "",
    val enabled: Boolean = true,
    val group: String? = null,
    val disabledByGroup: Boolean? = null,
    val skillMd: String = "",
    val files: List<SkillFileEntry> = emptyList(),
)

/** Response of `market.builtinSkills`. */
@Serializable
data class BuiltinSkillsResult(
    val skills: List<BuiltinSkillInfo> = emptyList(),
)

/** Managed symlink sync status for an agent's terminal skills directory (`market.skillTerminal`). */
@Serializable
data class SkillTerminalRow(
    val agentId: String,
    val dir: String = "",
    val on: Boolean = false,
    val syncedCount: Int = 0,
    val conflicts: List<String> = emptyList(),
    val error: String? = null,
)

/** Installed command item returned by `market.commandsAndRoles`. */
@Serializable
data class MarketCommandItem(
    val name: String,
    val description: String = "",
    val inputHint: String? = null,
    val origin: String = "user",
    val pluginId: String? = null,
    val file: String = "",
)

/** Installed role item returned by `market.commandsAndRoles`. */
@Serializable
data class MarketRoleItem(
    val name: String,
    val title: String = "",
    val description: String = "",
    val suggests: String? = null,
    val origin: String = "user",
    val pluginId: String? = null,
    val file: String = "",
)

/** Response of `market.commandsAndRoles`. */
@Serializable
data class CommandsAndRolesResult(
    val commands: List<MarketCommandItem> = emptyList(),
    val roles: List<MarketRoleItem> = emptyList(),
    val commandsDir: String = "",
    val rolesDir: String = "",
    val roleEditing: Boolean = false,
)

/** 全部目录与 Agent 自带 Skills 汇总。 */
@Serializable
data class MarketSkills(
    val catalog: List<CatalogSkill> = emptyList(),
    val own: List<AgentOwnSkill> = emptyList(),
    val error: String? = null,
    val builtIn: List<BuiltInSkill>? = null,
    val stale: Boolean? = null,
    val repositories: List<SkillRepository>? = null,
)

/** 安装 Skill 时的来源描述。 */
sealed class SkillSource {
    data class Catalog(val id: String) : SkillSource()
    data class GitHub(val url: String) : SkillSource()
    data class Local(val path: String) : SkillSource()
    data class Kettu(val id: String) : SkillSource()

    fun toJson(): JsonObject = when (this) {
        is Catalog -> buildJsonObject {
            put("kind", "catalog")
            put("id", id)
        }
        is GitHub -> buildJsonObject {
            put("kind", "github")
            put("url", url)
        }
        is Local -> buildJsonObject {
            put("kind", "local")
            put("path", path)
        }
        is Kettu -> buildJsonObject {
            put("kind", "kettu")
            put("id", id)
        }
    }
}

/** 主机内置 Kettu MCP 服务器及各 Agent 自行管理的 MCP 配置位置。 */
@Serializable
data class McpStatus(
    val servers: List<Server> = emptyList(),
    val places: List<Place> = emptyList(),
) {
    @Serializable
    data class Server(
        val name: String,
        val title: String = "",
        val builtIn: Boolean = false,
        val running: Boolean = false,
        val error: String? = null,
        val tools: List<Tool> = emptyList(),
    ) {
        @Serializable
        data class Tool(
            val name: String,
            val description: String = "",
        )
    }

    @Serializable
    data class Place(
        val agentId: String,
        val path: String,
        val exists: Boolean = false,
        val project: String = "",
        val listCommand: String? = null,
    )
}

/** 主机设置中的 `marketplace` 段。 */
@Serializable
data class MarketSettings(
    val mcp: List<MarketServer> = emptyList(),
    val skills: List<MarketSkill> = emptyList(),
    /** 被用户关闭的 Kettu 内置 Skill 名称列表（兼容旧宿主缺失返回）。 */
    val builtInSkillsOff: List<String>? = null,
)

/** `market.connectionChanged` 事件载荷。 */
@Serializable
data class MarketConnectionChange(
    val serverId: String,
    val connection: MarketConnection,
    val loginId: String? = null,
    val error: String? = null,
) {
    companion object {
        fun fromEvent(event: JsonObject): MarketConnectionChange? {
            if (event.str("type") != "market.connectionChanged") return null
            return runCatching { ModelJson.decodeFromJsonElement<MarketConnectionChange>(event) }.getOrNull()
        }
    }
}

// ============================================================================
// Kettu 社区市场、.mcpb 表单包与版本比较（MarketCommunityTypes.swift）
// ============================================================================

/** 上架可见性复用 [MarketPublishEntry.Visibility]。 */
typealias ListingVisibility = MarketPublishEntry.Visibility

/**
 * Visibility options accepted by desktop `market.publishFolder` (`public` / `private`).
 *
 * Unlike [ListingVisibility] (which also includes `unlisted` for post-publish updates via
 * `market.updateListing`), desktop rejects `unlisted` in `market.publishFolder`.
 */
enum class PublishVisibility(val rawValue: String) {
    EVERYONE("public"),
    ONLY_ME("private");

    fun toListingVisibility(): ListingVisibility = when (this) {
        EVERYONE -> ListingVisibility.EVERYONE
        ONLY_ME -> ListingVisibility.ONLY_ME
    }

    companion object {
        /**
         * Normalizes a [ListingVisibility] from `market.checkFolder` into a value accepted by
         * `market.publishFolder` (`private` stays private; anything else defaults to `public`).
         */
        fun fromListingVisibility(visibility: ListingVisibility?): PublishVisibility = when (visibility) {
            ListingVisibility.ONLY_ME -> ONLY_ME
            ListingVisibility.EVERYONE, ListingVisibility.UNLISTED, null -> EVERYONE
        }
    }
}

/** Kettu Marketplace 条目本地安装 ID 工具。 */
object CommunityIds {
    private const val PREFIX = "kettu:"
    private val LISTING_ID_REGEX = Regex("""[a-z2-7]{10}""")

    fun kept(listingId: String): String = PREFIX + listingId

    fun listingOf(id: String): String? {
        if (!id.startsWith(PREFIX)) return null
        val rest = id.removePrefix(PREFIX)
        return if (LISTING_ID_REGEX.matches(rest)) rest else null
    }
}

/** 社区目录中的单条上架项。 */
@Serializable
data class CommunityItem(
    val id: String,
    val handle: String,
    val slug: String,
    val name: String,
    /** `skill`, `workflow`, `agent-plugin`, `mcp-server`, or `theme`. */
    val kind: String,
    val harness: String? = null,
    val description: String = "",
    val visibility: ListingVisibility = ListingVisibility.EVERYONE,
    val version: String? = null,
    val installs: Int? = null,
    val updatedAt: String = "",
    val official: Boolean? = null,
    val steps: List<String>? = null,
    val waits: List<String>? = null,
    val adds: List<MarketPublishEntry.Adds>? = null,
    /** Host-verified icon data URL or remote icon URL. */
    @Serializable(with = FlexibleIconStringSerializer::class)
    val icon: String? = null,
    val category: String? = null,
    val tags: List<String>? = null,
    val locales: MarketLocales? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
    /** Summary for `theme` listings so Discover cards render without downloading the package. */
    val theme: MarketThemeSummary? = null,
    /** Host-verified preview image data URL for `theme` listings. */
    @Serializable(with = FlexibleIconStringSerializer::class)
    val themeImage: String? = null,
) {
    fun shownName(locale: String): String = locales?.localizedName(locale) ?: name
    fun shownDescription(locale: String): String = locales?.localizedDescription(locale) ?: description
}

/** 社区目录分页响应（首页附带账号自己的 `yours` 列表）。 */
@Serializable
data class CommunityDirectory(
    val signedIn: Boolean = false,
    val items: List<CommunityItem> = emptyList(),
    val next: String? = null,
    val yours: List<CommunityItem> = emptyList(),
    val error: String? = null,
)

/** 单个上架项的详情页数据。 */
@Serializable
data class MarketListing(
    val id: String,
    val handle: String,
    val slug: String,
    val name: String,
    val kind: String,
    val harness: String? = null,
    val description: String = "",
    val about: String? = null,
    val visibility: ListingVisibility = ListingVisibility.EVERYONE,
    val version: String = "",
    val versions: List<String> = emptyList(),
    val adds: List<MarketPublishEntry.Adds>? = null,
    val installs: Int = 0,
    val updatedAt: String = "",
    val mine: Boolean = false,
    val official: Boolean? = null,
    @Serializable(with = FlexibleMarketIconSerializer::class)
    val icon: MarketIcon? = null,
    /** 宿主预校验并缓存的 data URL 图标（来自 `CommunityListing` 顶层 `icon` 字段）。 */
    val iconDataUrl: String? = null,
    val category: String? = null,
    val tags: List<String>? = null,
    val locales: MarketLocales? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
    /** Summary for `theme` listings. */
    val theme: MarketThemeSummary? = null,
    /** Host-verified preview image data URL merged from top-level `CommunityListing.themeImage`. */
    val themeImageDataUrl: String? = null,
) {
    /** Prefers host-verified icon data URL over raw icon metadata URL. */
    val resolvedIcon: String? get() = iconDataUrl ?: icon?.url
    /** Prefers host-verified theme preview image data URL over summary image URL. */
    val resolvedThemeImage: String? get() = themeImageDataUrl ?: theme?.image?.url
    fun shownName(locale: String): String = locales?.localizedName(locale) ?: name
    fun shownDescription(locale: String): String = locales?.localizedDescription(locale) ?: description
}

/** MCP Bundle（`.mcpb`）文件来源。 */
@Serializable(with = BundleRefSerializer::class)
sealed class BundleRef {
    data class Upload(val size: Int) : BundleRef()
    data class Url(val url: String) : BundleRef()
}

private object BundleRefSerializer : KSerializer<BundleRef> {
    override val descriptor = buildClassSerialDescriptor("BundleRef")
    override fun serialize(encoder: Encoder, value: BundleRef) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("BundleRef 仅支持 JSON 编码")
        val obj = when (value) {
            is BundleRef.Upload -> buildJsonObject {
                put("from", "upload")
                put("size", value.size)
            }
            is BundleRef.Url -> buildJsonObject {
                put("from", "url")
                put("url", value.url)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BundleRef {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("BundleRef 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("BundleRef 必须是 JSON 对象")
        return if (obj.str("from") == "url") {
            BundleRef.Url(obj.str("url") ?: throw SerializationException("BundleRef 缺少 url"))
        } else {
            BundleRef.Upload(obj.int("size") ?: 0)
        }
    }
}

/** 社区上架项的页面状态。 */
@Serializable(with = CommunityListingSerializer::class)
sealed class CommunityListing {
    data class Listed(
        val listing: MarketListing,
        val server: CatalogServer? = null,
        val bundle: BundleRef? = null,
    ) : CommunityListing()

    data object TakenDown : CommunityListing()
    data object Gone : CommunityListing()
}

private object CommunityListingSerializer : KSerializer<CommunityListing> {
    override val descriptor = buildClassSerialDescriptor("CommunityListing")
    override fun serialize(encoder: Encoder, value: CommunityListing) {
        throw SerializationException("CommunityListing 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): CommunityListing {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("CommunityListing 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("CommunityListing 必须是 JSON 对象")
        return when (obj.str("state")) {
            "listed" -> {
                val decoded = ModelJson.decodeFromJsonElement<MarketListing>(
                    obj["listing"] ?: throw SerializationException("缺少 listing"),
                )
                val topIcon = when (val raw = obj["icon"]) {
                    is JsonPrimitive -> raw.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }
                    is JsonObject -> raw.str("url")?.takeIf { it.isNotEmpty() }
                    else -> null
                }
                val topThemeImage = when (val raw = obj["themeImage"]) {
                    is JsonPrimitive -> raw.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }
                    is JsonObject -> raw.str("url")?.takeIf { it.isNotEmpty() }
                    else -> null
                }
                CommunityListing.Listed(
                    listing = decoded.copy(
                        iconDataUrl = topIcon ?: decoded.iconDataUrl,
                        themeImageDataUrl = topThemeImage ?: decoded.themeImageDataUrl,
                    ),
                    server = obj["server"]?.takeIf { it !is JsonNull }?.let { ModelJson.decodeFromJsonElement(it) },
                    bundle = obj["bundle"]?.takeIf { it !is JsonNull }?.let { ModelJson.decodeFromJsonElement(it) },
                )
            }
            "taken-down" -> CommunityListing.TakenDown
            else -> CommunityListing.Gone
        }
    }
}

/** 已安装社区条目与线上版本的同步状态。 */
@Serializable(with = CommunityStandingSerializer::class)
sealed class CommunityStanding {
    data class Listed(
        val current: String,
        val versions: List<String> = emptyList(),
        val unlisted: Boolean = false,
    ) : CommunityStanding()

    data object TakenDown : CommunityStanding()
    data object Gone : CommunityStanding()
    data class Unknown(val error: String = "") : CommunityStanding()

    /** 返回应当升级（或因原版本撤回而切换）到的目标版本号；无需切换返回 null。 */
    fun updateFrom(installed: String?): String? {
        val listed = this as? Listed ?: return null
        if (installed == null || installed == listed.current) return null
        return if (MarketVersion.compare(listed.current, installed) > 0 || installed !in listed.versions) {
            listed.current
        } else {
            null
        }
    }
}

private object CommunityStandingSerializer : KSerializer<CommunityStanding> {
    override val descriptor = buildClassSerialDescriptor("CommunityStanding")
    override fun serialize(encoder: Encoder, value: CommunityStanding) {
        throw SerializationException("CommunityStanding 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): CommunityStanding {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("CommunityStanding 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("CommunityStanding 必须是 JSON 对象")
        return when (val state = obj.str("state")) {
            "listed", "unlisted" -> CommunityStanding.Listed(
                current = obj.str("current") ?: throw SerializationException("缺少 current"),
                versions = obj["versions"]?.let { ModelJson.decodeFromJsonElement<List<String>>(it) } ?: emptyList(),
                unlisted = state == "unlisted",
            )
            "taken-down" -> CommunityStanding.TakenDown
            "gone" -> CommunityStanding.Gone
            else -> CommunityStanding.Unknown(obj.str("error") ?: "")
        }
    }
}

/** 已安装社区条目的状态映射。 */
@Serializable
data class CommunityInstalled(
    val standings: Map<String, CommunityStanding> = emptyMap(),
)

/** `.mcpb` 包 manifest 中的单个用户表单项。 */
@Serializable
data class BundleInput(
    val key: String,
    val title: String,
    val description: String? = null,
    /** `string`、`number`、`boolean`、`directory` 或 `file`。 */
    val type: String,
    val secret: Boolean = false,
    val required: Boolean = false,
    val multiple: Boolean = false,
    val default: String? = null,
    val min: Double? = null,
    val max: Double? = null,
    val env: String? = null,
    val args: Boolean = false,
)

/** 主机已解包检查但尚未安装的 `.mcpb` 预检方案。 */
@Serializable
data class BundlePlan(
    val token: String? = null,
    val name: String,
    val version: String = "",
    /** `node`、`python`、`uv` 或 `binary`。 */
    val type: String = "node",
    val runs: String = "",
    val inputs: List<BundleInput> = emptyList(),
    val blocked: String? = null,
    val previous: Map<String, String>? = null,
) {
    data class SplitValues(
        val args: Map<String, String>,
        val env: Map<String, String>,
    )

    /** 将表单填写结果拆分为普通启动参数与敏感环境变量。 */
    fun split(values: Map<String, String>): SplitValues {
        val args = linkedMapOf<String, String>()
        val env = linkedMapOf<String, String>()
        for (input in inputs) {
            val value = values[input.key]?.trim().orEmpty()
            if (input.env != null && value.isNotEmpty()) env[input.env] = value
            if (input.args) args[input.key] = value
        }
        return SplitValues(args, env)
    }
}

/** 语义化版本号比较（与主机排序规则完全一致，预发布版本排在正式版之前）。 */
object MarketVersion {
    private val SEMVER_REGEX = Regex("""(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?""")

    private data class Parts(val major: Int, val minor: Int, val patch: Int, val pre: String?)

    private fun parse(version: String): Parts? {
        val m = SEMVER_REGEX.matchEntire(version) ?: return null
        return Parts(
            major = m.groupValues[1].toIntOrNull() ?: return null,
            minor = m.groupValues[2].toIntOrNull() ?: return null,
            patch = m.groupValues[3].toIntOrNull() ?: return null,
            pre = m.groupValues[4].takeIf { it.isNotEmpty() }?.removePrefix("-"),
        )
    }

    fun compare(a: String, b: String): Int {
        val x = parse(a)
        val y = parse(b)
        if (x == null || y == null) return a.compareTo(b)
        if (x.major != y.major) return x.major - y.major
        if (x.minor != y.minor) return x.minor - y.minor
        if (x.patch != y.patch) return x.patch - y.patch
        return when {
            x.pre == null && y.pre == null -> 0
            x.pre == null -> 1
            y.pre == null -> -1
            else -> compareNumericStrings(x.pre, y.pre)
        }
    }

    private fun compareNumericStrings(a: String, b: String): Int {
        var i = 0
        var j = 0
        while (i < a.length && j < b.length) {
            val ca = a[i]
            val cb = b[j]
            if (ca.isDigit() && cb.isDigit()) {
                var iEnd = i
                while (iEnd < a.length && a[iEnd].isDigit()) iEnd++
                var jEnd = j
                while (jEnd < b.length && b[jEnd].isDigit()) jEnd++
                val na = a.substring(i, iEnd).trimStart('0')
                val nb = b.substring(j, jEnd).trimStart('0')
                if (na.length != nb.length) return na.length - nb.length
                val cmp = na.compareTo(nb)
                if (cmp != 0) return cmp
                i = iEnd
                j = jEnd
            } else {
                if (ca != cb) return ca.compareTo(cb)
                i++
                j++
            }
        }
        return (a.length - i) - (b.length - j)
    }
}

/** 社区 Workflow 上架项的当前流程图定义。 */
@Serializable
data class CommunityWorkflow(
    val version: String,
    val workflow: Workflow? = null,
    val problem: String? = null,
)

// ============================================================================
// Marketplace › Published（发布管理与草稿，MarketPublishTypes.swift）
// ============================================================================

@Serializable
data class MarketAccount(
    val name: String? = null,
    val email: String,
)

@Serializable
data class MarketPublisher(
    val handle: String,
    val since: String,
)

@Serializable
data class VersionCheck(
    val check: String,
    val target: String? = null,
    /** `passed` 或 `skipped`。 */
    val result: String,
    val note: String? = null,
)

@Serializable(with = VersionStatusSerializer::class)
enum class VersionStatus(val rawValue: String) {
    LIVE("live"),
    WITHDRAWN("withdrawn"),
    HELD("held"),
    REFUSED("refused"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): VersionStatus = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object VersionStatusSerializer : KSerializer<VersionStatus> {
    override val descriptor = PrimitiveSerialDescriptor("VersionStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: VersionStatus) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): VersionStatus = VersionStatus.fromRaw(decoder.decodeString())
}

/** 自己发布的单个版本记录。 */
@Serializable
data class MineVersion(
    val version: String,
    val notes: String = "",
    val status: VersionStatus = VersionStatus.UNKNOWN,
    val bytes: Int = 0,
    val files: Int = 0,
    val checks: List<VersionCheck> = emptyList(),
    val agent: String? = null,
    val session: String? = null,
    val refusal: Refusal? = null,
    val publishedAt: String = "",
) {
    @Serializable
    data class Refusal(
        val reason: String,
        val at: String,
    )

    val live: Boolean get() = status == VersionStatus.LIVE
    /** 仅 `REFUSED` 状态对外暴露拒绝原因。 */
    val effectiveRefusal: Refusal? get() = if (status == VersionStatus.REFUSED) refusal else null
}

/** 当前账号自己发布的单个条目。 */
@Serializable
data class MineListing(
    val id: String,
    val handle: String,
    val slug: String,
    val name: String,
    val kind: String,
    val harness: String? = null,
    val description: String = "",
    val about: String? = null,
    val visibility: ListingVisibility = ListingVisibility.EVERYONE,
    val current: String? = null,
    val versions: List<MineVersion> = emptyList(),
    val installs: Installs = Installs(),
    val takenDown: TakenDown? = null,
    val createdAt: String = "",
    val updatedAt: String = "",
    val official: Boolean? = null,
    @Serializable(with = FlexibleMarketIconSerializer::class)
    val icon: MarketIcon? = null,
    val installable: Boolean? = null,
    val category: String? = null,
    val tags: List<String>? = null,
    val locales: MarketLocales? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
) {
    @Serializable
    data class Installs(
        val total: Int = 0,
        val week: Int = 0,
        val days: List<Int> = emptyList(),
    )

    @Serializable
    data class TakenDown(
        val reason: String,
        val at: String,
    )

    /** 仍需发布者关注的审核中或被拒版本（已被更新版本覆盖的拒绝项除外）。 */
    val reviewVersions: List<MineVersion>
        get() = versions.filter { v ->
            when (v.status) {
                VersionStatus.HELD -> true
                VersionStatus.REFUSED -> versions.none { other ->
                    (other.status == VersionStatus.LIVE || other.status == VersionStatus.HELD) &&
                        MarketVersion.compare(other.version, v.version) > 0
                }
                else -> false
            }
        }
}

/** 发布操作的响应：完整条目及可选的待审核版本号。 */
@Serializable(with = PublishResultSerializer::class)
data class PublishResult(
    val listing: MineListing,
    val held: String? = null,
)

private object PublishResultSerializer : KSerializer<PublishResult> {
    override val descriptor = buildClassSerialDescriptor("PublishResult")
    override fun serialize(encoder: Encoder, value: PublishResult) {
        throw SerializationException("PublishResult 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PublishResult {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PublishResult 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PublishResult 必须是 JSON 对象")
        val listing = ModelJson.decodeFromJsonElement<MineListing>(obj)
        val held = obj.str("held")
        return PublishResult(listing = listing, held = held)
    }
}

/** 当前账号已发布清单与存储空间配额。 */
@Serializable
data class MarketMine(
    val publisher: MarketPublisher? = null,
    val listings: List<MineListing> = emptyList(),
    val storage: Storage = Storage(),
) {
    @Serializable
    data class Storage(
        val bytes: Int = 0,
        val limit: Int = 0,
    )
}

/** 发布草稿的清单元数据。 */
@Serializable
data class PublishManifest(
    val slug: String,
    val name: String,
    val kind: String,
    val harness: String? = null,
    val description: String = "",
    val version: String = "",
    val notes: String? = null,
    val agent: String? = null,
    val session: String? = null,
)

/** 保存在主机上的未发布或被拒绝的草稿。 */
@Serializable
data class PublishDraft(
    val id: String,
    val path: String,
    val manifest: PublishManifest,
    val listingId: String? = null,
    val sessionId: String? = null,
    val sessionTitle: String? = null,
    val agentId: String? = null,
    val createdAt: Double = 0.0,
    val error: String? = null,
    val problems: List<MarketPublishEntry.Problem> = emptyList(),
) {
    val refused: Boolean get() = error != null
}

/** 记录某条目的本地来源路径及各版本对应的会话 ID。 */
@Serializable
data class PublishOrigin(
    val path: String,
    val sessions: Map<String, String> = emptyMap(),
)

/** Published 标签页汇总数据。 */
@Serializable
data class MarketPublished(
    val account: MarketAccount? = null,
    val mine: MarketMine? = null,
    val error: String? = null,
    val drafts: List<PublishDraft> = emptyList(),
    val origins: Map<String, PublishOrigin> = emptyMap(),
    /** 当前账号各插件条目已缓存的图标 data URL，按 listingId 索引；旧宿主省略时为 null。 */
    val icons: Map<String, String>? = null,
) {
    fun refused(listingId: String): PublishDraft? =
        drafts.firstOrNull { it.listingId == listingId && it.refused }
}

/** 单个版本已上传的文件列表或 `server.json`。 */
@Serializable
data class MarketVersionFiles(
    val files: List<File> = emptyList(),
    val server: JsonElement? = null,
) {
    @Serializable
    data class File(
        val path: String,
        val size: Int,
    )
}

/** 修改上架条目信息的变化集合。 */
data class ListingChange(
    val name: String? = null,
    val description: String? = null,
    val about: String? = null,
    val visibility: ListingVisibility? = null,
) {
    val isEmpty: Boolean get() = name == null && description == null && about == null && visibility == null

    fun toJson(): JsonObject = buildJsonObject {
        name?.let { put("name", it) }
        description?.let { put("description", it) }
        about?.let { put("about", it) }
        visibility?.let { put("visibility", it.rawValue) }
    }
}

/** 检查本地文件夹能否发布的预检结果。 */
@Serializable(with = PublishPlanSerializer::class)
data class PublishPlan(
    val ask: MarketPublishEntry? = null,
    val problems: List<MarketPublishEntry.Problem> = emptyList(),
)

private object PublishPlanSerializer : KSerializer<PublishPlan> {
    override val descriptor = buildClassSerialDescriptor("PublishPlan")
    override fun serialize(encoder: Encoder, value: PublishPlan) {
        throw SerializationException("PublishPlan 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PublishPlan {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PublishPlan 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PublishPlan 必须是 JSON 对象")
        val problems = obj["problems"]?.let { ModelJson.decodeFromJsonElement<List<MarketPublishEntry.Problem>>(it) } ?: emptyList()
        val askObj = obj["ask"] as? JsonObject
        val ask = askObj?.let { raw ->
            val withId = raw.toMutableMap().apply { putIfAbsent("id", JsonPrimitive("folder")) }
            ModelJson.decodeFromJsonElement<MarketPublishEntry>(JsonObject(withId))
        }
        return PublishPlan(ask = ask, problems = problems)
    }
}

// ============================================================================
// Kettu Plugins（PluginTypes.swift / PluginRefTypes.swift / AgentOwnPlugins）
// ============================================================================

/** 插件安装来源。 */
@Serializable(with = PluginSourceSerializer::class)
sealed class PluginSource {
    data class Local(val path: String) : PluginSource()
    data class GitHub(val url: String) : PluginSource()
    data class Kettu(val id: String) : PluginSource()
}

private object PluginSourceSerializer : KSerializer<PluginSource> {
    override val descriptor = buildClassSerialDescriptor("PluginSource")
    override fun serialize(encoder: Encoder, value: PluginSource) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("PluginSource 仅支持 JSON 编码")
        val obj = when (value) {
            is PluginSource.Local -> buildJsonObject {
                put("kind", "local")
                put("path", value.path)
            }
            is PluginSource.GitHub -> buildJsonObject {
                put("kind", "github")
                put("url", value.url)
            }
            is PluginSource.Kettu -> buildJsonObject {
                put("kind", "kettu")
                put("id", value.id)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): PluginSource {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PluginSource 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PluginSource 必须是 JSON 对象")
        return when (obj.str("kind")) {
            "github" -> PluginSource.GitHub(obj.str("url") ?: throw SerializationException("缺少 url"))
            "kettu" -> PluginSource.Kettu(obj.str("id") ?: throw SerializationException("缺少 id"))
            else -> PluginSource.Local(obj.str("path") ?: "")
        }
    }
}

@Serializable
data class PluginItem(
    val name: String,
    val title: String? = null,
    val description: String = "",
    val path: String = "",
)

@Serializable
data class PluginSkill(
    val name: String,
    val description: String = "",
    val path: String = "",
)

@Serializable
data class PluginServer(
    val name: String,
    /** `stdio`、`streamable-http` 或 `sse`。 */
    val type: String,
    val runs: String,
) {
    val isRemote: Boolean get() = type != "stdio"

    /** 远程服务器取域名，本地命令取完整命令行。 */
    val place: String
        get() = if (isRemote) {
            runCatching { URI(runs).host }.getOrNull()?.takeIf { it.isNotEmpty() } ?: runs
        } else {
            runs
        }
}

/** 插件设置项取值（布尔或字符串）。 */
sealed class PluginSettingValue {
    data class BoolVal(val value: Boolean) : PluginSettingValue()
    data class TextVal(val value: String) : PluginSettingValue()

    fun toJson(): JsonPrimitive = when (this) {
        is BoolVal -> JsonPrimitive(value)
        is TextVal -> JsonPrimitive(value)
    }

    companion object {
        fun fromJson(el: JsonElement?): PluginSettingValue? {
            val prim = el as? JsonPrimitive ?: return null
            return if (prim.isString) {
                TextVal(prim.content)
            } else {
                prim.content.toBooleanStrictOrNull()?.let { BoolVal(it) }
            }
        }
    }
}

/** Single configuration setting declared by a plugin manifest. */
@Serializable(with = PluginSettingSerializer::class)
data class PluginSetting(
    val key: String,
    /** `boolean`、`string`、`select`、`secret` 或 `url`。 */
    val type: String,
    val title: String,
    val titles: Map<String, String>? = null,
    val description: String? = null,
    val descriptions: Map<String, String>? = null,
    val default: JsonElement? = null,
    val options: List<Option>? = null,
    val required: Boolean? = null,
) {
    @Serializable(with = PluginSettingOptionSerializer::class)
    data class Option(
        val value: String,
        val title: String,
        val titles: Map<String, String>? = null,
    ) {
        fun shownTitle(locale: String): String =
            titles?.takeIf { it.isNotEmpty() }?.let { PluginText.pick(it, title, locale) } ?: title
    }

    val id: String get() = key
    val isSecret: Boolean get() = type == "secret"
    val isSelect: Boolean get() = type == "select"

    /** Whether [value] can be set: a choice takes only what it lists. */
    fun offers(value: String): Boolean = !isSelect || options.orEmpty().any { it.value == value }

    val defaultValue: PluginSettingValue? get() = PluginSettingValue.fromJson(default)

    fun shownTitle(locale: String): String =
        titles?.takeIf { it.isNotEmpty() }?.let { PluginText.pick(it, title, locale) } ?: title

    fun shownDescription(locale: String): String? {
        val fallback = description.orEmpty()
        val picked = descriptions?.takeIf { it.isNotEmpty() }
            ?.let { PluginText.pick(it, fallback, locale) }
            ?: fallback
        return picked.takeIf { it.isNotEmpty() }
    }
}

private fun decodeLocalizedTextPair(
    rawField: JsonElement?,
    rawMapField: JsonElement?,
    fallback: String,
): Pair<String, Map<String, String>?> {
    val mergedMap = LinkedHashMap<String, String>()
    var plain: String? = null
    when (rawField) {
        is JsonPrimitive -> if (rawField.isString) plain = rawField.content
        is JsonObject -> {
            for ((k, v) in rawField) {
                (v as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { mergedMap[k] = it }
            }
        }
        else -> Unit
    }
    if (rawMapField is JsonObject) {
        for ((k, v) in rawMapField) {
            (v as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { mergedMap.putIfAbsent(k, it) }
        }
    }
    val mapOut = mergedMap.takeIf { it.isNotEmpty() }
    val resolvedPlain = plain
        ?: mapOut?.let { PluginText.pick(it, fallback, "en") }
        ?: fallback
    return resolvedPlain to mapOut
}

private object PluginSettingOptionSerializer : KSerializer<PluginSetting.Option> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("PluginSetting.Option")

    override fun serialize(encoder: Encoder, value: PluginSetting.Option) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("PluginSetting.Option requires JSON")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("value", value.value)
                put("title", value.title)
                value.titles?.takeIf { it.isNotEmpty() }?.let { map ->
                    put("titles", buildJsonObject { map.forEach { (k, v) -> put(k, v) } })
                }
            },
        )
    }

    override fun deserialize(decoder: Decoder): PluginSetting.Option {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("PluginSetting.Option requires JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Expected object for PluginSetting.Option")
        val value = (obj["value"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?: throw SerializationException("Missing option value")
        val (title, titles) = decodeLocalizedTextPair(obj["title"], obj["titles"], fallback = value)
        return PluginSetting.Option(value = value, title = title, titles = titles)
    }
}

private object PluginSettingSerializer : KSerializer<PluginSetting> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("PluginSetting")

    override fun serialize(encoder: Encoder, value: PluginSetting) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("PluginSetting requires JSON")
        val json = jsonEncoder.json
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("key", value.key)
                put("type", value.type)
                put("title", value.title)
                value.titles?.takeIf { it.isNotEmpty() }?.let { map ->
                    put("titles", buildJsonObject { map.forEach { (k, v) -> put(k, v) } })
                }
                value.description?.let { put("description", it) }
                value.descriptions?.takeIf { it.isNotEmpty() }?.let { map ->
                    put("descriptions", buildJsonObject { map.forEach { (k, v) -> put(k, v) } })
                }
                value.default?.let { put("default", it) }
                value.options?.let { opts ->
                    put("options", JsonArray(opts.map { json.encodeToJsonElement(PluginSettingOptionSerializer, it) }))
                }
                value.required?.let { put("required", it) }
            },
        )
    }

    override fun deserialize(decoder: Decoder): PluginSetting {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("PluginSetting requires JSON")
        val json = jsonDecoder.json
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Expected object for PluginSetting")
        val key = (obj["key"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?: throw SerializationException("Missing setting key")
        val type = (obj["type"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?: throw SerializationException("Missing setting type")
        val (title, titles) = decodeLocalizedTextPair(obj["title"], obj["titles"], fallback = key)
        val (rawDesc, descriptions) = decodeLocalizedTextPair(obj["description"], obj["descriptions"], fallback = "")
        val description = rawDesc.takeIf { it.isNotEmpty() }
        val default = obj["default"]?.takeIf { it !is JsonNull }
        val options = (obj["options"] as? JsonArray)?.map {
            json.decodeFromJsonElement(PluginSettingOptionSerializer, it)
        }
        val required = (obj["required"] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
        return PluginSetting(
            key = key,
            type = type,
            title = title,
            titles = titles,
            description = description,
            descriptions = descriptions,
            default = default,
            options = options,
            required = required,
        )
    }
}

@Serializable
data class PluginTool(
    val name: String,
    val description: String = "",
)

@Serializable
data class PluginViewDecl(
    val id: String,
    /** `list`、`detail`、`form` 或 `actions`。 */
    val kind: String,
    val title: Map<String, String> = emptyMap(),
    val description: Map<String, String>? = null,
    val pane: Boolean? = null,
    val page: Boolean? = null,
) {
    fun shownTitle(locale: String): String = PluginText.pick(title, id, locale)
    fun shownDescription(locale: String): String? =
        description?.let { PluginText.pick(it, "", locale).takeIf { s -> s.isNotEmpty() } }
}

/** 插件向搜索命令面板注册的动作声明。 */
@Serializable
data class PluginActionDecl(
    val id: String,
    val title: Map<String, String> = emptyMap(),
    val description: Map<String, String>? = null,
    val icon: String? = null,
) {
    fun shownTitle(locale: String): String = PluginText.pick(title, id, locale)
    fun shownDescription(locale: String): String? =
        description?.let { PluginText.pick(it, "", locale).takeIf { s -> s.isNotEmpty() } }
}

/** 插件声明的通知渠道（如飞书提醒、ntfy）。 */
@Serializable
data class PluginChannelDecl(
    val id: String,
    val title: Map<String, String> = emptyMap(),
    val description: Map<String, String>? = null,
) {
    fun shownTitle(locale: String): String = PluginText.pick(title, id, locale)
    fun shownDescription(locale: String): String? =
        description?.let { PluginText.pick(it, "", locale).takeIf { s -> s.isNotEmpty() } }
}

/** 插件通知渠道支持的 5 类系统提醒。 */
enum class PluginNoticeKind(val rawValue: String) {
    PERMISSION("permission"),
    TURN_ENDED("turnEnded"),
    ERROR("error"),
    ROUTINES("routines"),
    PLAN_LIMITS("planLimits"),
}

/** 插件双向 Bot 渠道的能力标记。 */
@Serializable
data class PluginBotChannelCapabilities(
    val direct: Boolean? = null,
    val group: Boolean? = null,
    val pairing: Boolean? = null,
    val replyModes: List<String>? = null,
    val scopes: Boolean? = null,
    val sharedApp: Boolean? = null,
)

/** 插件声明的双向 Bot 渠道（如 Telegram / 飞书 / GitHub 渠道）。 */
@Serializable
data class PluginBotChannelDecl(
    val id: String,
    val title: Map<String, String> = emptyMap(),
    val description: Map<String, String>? = null,
    /** 头部胶囊与卡片短标（例如 TG / FS / GH）。 */
    val shortLabel: String? = null,
    val capabilities: PluginBotChannelCapabilities? = null,
    /** 在该平台上向 Bot 提问的示例模板（如 `@{{handle}} ...`）。 */
    val howToAsk: String? = null,
) {
    fun shownTitle(locale: String): String = PluginText.pick(title, id, locale)
    fun shownDescription(locale: String): String? =
        description?.let { PluginText.pick(it, "", locale).takeIf { s -> s.isNotEmpty() } }
}

/** 插件安装时因与已有 Skill 同名而被跳过的技能信息。 */
@Serializable
data class PluginSkippedSkill(
    val name: String,
    val from: String,
)

@Serializable
data class PluginMentionDecl(
    val id: String,
    val title: Map<String, String> = emptyMap(),
    val icon: String? = null,
)

@Serializable
data class PluginLinkDecl(
    val id: String,
    val patterns: List<String> = emptyList(),
    val icon: String? = null,
) {
    /** 判断某 URL 是否命中此链接卡片的任一匹配模式。 */
    fun matches(url: String): Boolean = patterns.any { PluginLinkPattern.parse(it)?.match(url) != null }
}

/** Multi-language text picker (exact locale -> base language -> zh fallback -> English -> default). */
object PluginText {
    fun pick(texts: Map<String, String>, own: String, locale: String): String {
        if (texts.isEmpty()) return own
        val normalized = locale.replace('_', '-')
        val short = normalized.substringBefore('-')
        val prefix = "${short.lowercase(Locale.ROOT)}-"
        return texts[normalized]?.takeIf { it.isNotEmpty() }
            ?: texts[short]?.takeIf { it.isNotEmpty() }
            ?: (if (short.equals("zh", ignoreCase = true)) {
                texts["zh-CN"]?.takeIf { it.isNotEmpty() } ?: texts["zh-Hans"]?.takeIf { it.isNotEmpty() }
            } else {
                null
            })
            ?: texts.entries.firstOrNull { (k, v) ->
                k.replace('_', '-').lowercase(Locale.ROOT).startsWith(prefix) && v.isNotEmpty()
            }?.value
            ?: texts["en"]?.takeIf { it.isNotEmpty() }
            ?: own.takeIf { it.isNotEmpty() }
            ?: texts.values.firstOrNull { it.isNotEmpty() }
            ?: own
    }
}

/** 插件内含能力清单的紧凑标签。 */
data class PluginTag(
    val kind: Kind,
    val count: Int,
    val name: String? = null,
) {
    enum class Kind(val rawValue: String) {
        SKILL("skill"),
        SERVER("server"),
        COMMAND("command"),
        ROLE("role"),
        WORKFLOW("workflow"),
        THEME("theme"),
        TEMPLATE("template"),
        SCRIPT("script"),
    }

    val id: Kind get() = kind

    companion object {
        fun of(adds: List<MarketPublishEntry.Adds>?): List<PluginTag> {
            val groups = listOf(
                "skills" to Kind.SKILL,
                "servers" to Kind.SERVER,
                "commands" to Kind.COMMAND,
                "roles" to Kind.ROLE,
                "workflows" to Kind.WORKFLOW,
                "themes" to Kind.THEME,
                "templates" to Kind.TEMPLATE,
            )
            val list = adds ?: emptyList()
            val tags = mutableListOf<PluginTag>()
            for ((label, kind) in groups) {
                val items = list.filter { it.label == label }.flatMap { it.items }
                if (items.isNotEmpty()) {
                    tags.add(PluginTag(kind, items.size, if (kind == Kind.SERVER && items.size == 1) items[0] else null))
                }
            }
            if (list.any { it.label == "script" }) {
                tags.add(PluginTag(Kind.SCRIPT, 1, null))
            }
            return tags
        }
    }
}

/** 静态检查解析出的插件包内容清单。 */
@Serializable
data class PluginContents(
    val name: String,
    val title: String = name,
    val description: String = "",
    val version: String? = null,
    val author: String? = null,
    val homepage: String? = null,
    val repository: String? = null,
    val license: String? = null,
    val titles: Map<String, String> = emptyMap(),
    val descriptions: Map<String, String> = emptyMap(),
    val kettu: String? = null,
    val icon: String? = null,
    val skills: List<PluginSkill> = emptyList(),
    val servers: List<PluginServer> = emptyList(),
    val commands: List<PluginItem> = emptyList(),
    val roles: List<PluginItem> = emptyList(),
    val workflows: List<PluginItem> = emptyList(),
    val themes: List<PluginItem> = emptyList(),
    val templates: List<PluginItem> = emptyList(),
    val script: Script? = null,
    val permissions: List<String> = emptyList(),
    val events: List<String> = emptyList(),
    val settings: List<PluginSetting> = emptyList(),
    val tools: List<PluginTool> = emptyList(),
    val views: List<PluginViewDecl> = emptyList(),
    val actions: List<PluginActionDecl> = emptyList(),
    val mentions: List<PluginMentionDecl> = emptyList(),
    val links: List<PluginLinkDecl> = emptyList(),
    val channels: List<PluginChannelDecl> = emptyList(),
    val botChannels: List<PluginBotChannelDecl> = emptyList(),
    val memoryBackend: PluginMemoryBackendDecl? = null,
    val category: String? = null,
    @SerialName("tags")
    val keywordTags: List<String>? = null,
    val locales: MarketLocales? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
    val hooks: Boolean = false,
    val warnings: List<String> = emptyList(),
) {
    @Serializable
    data class Script(
        val entry: String,
        val api: Int,
    )

    fun shownTitle(locale: String): String = PluginText.pick(titles, title, locale)
    fun shownDescription(locale: String): String = PluginText.pick(descriptions, description, locale)

    val itemCount: Int
        get() = skills.size + servers.size + commands.size + roles.size + workflows.size + themes.size + templates.size

    val tags: List<PluginTag>
        get() {
            val out = mutableListOf<PluginTag>()
            fun add(kind: PluginTag.Kind, count: Int, name: String? = null) {
                if (count > 0) out.add(PluginTag(kind, count, name))
            }
            add(PluginTag.Kind.SKILL, skills.size)
            add(PluginTag.Kind.SERVER, servers.size, if (servers.size == 1) servers[0].name else null)
            add(PluginTag.Kind.COMMAND, commands.size)
            add(PluginTag.Kind.ROLE, roles.size)
            add(PluginTag.Kind.WORKFLOW, workflows.size)
            add(PluginTag.Kind.THEME, themes.size)
            add(PluginTag.Kind.TEMPLATE, templates.size)
            if (script != null) out.add(PluginTag(PluginTag.Kind.SCRIPT, 1, null))
            return out
        }
}

/** 因新增脚本或更高权限而暂停自动应用的插件更新。 */
@Serializable
data class PluginHeldUpdate(
    val version: String? = null,
    val revision: String,
    val script: Boolean = false,
    val permissions: List<String> = emptyList(),
    val declared: List<String>? = null,
    val foundAt: Double = 0.0,
) {
    val unchanged: List<String> get() = (declared ?: emptyList()).filter { it !in permissions }
}

/** 主机上已安装的 Kettu 插件。 */
@Serializable
data class InstalledKettuPlugin(
    val id: String,
    val source: PluginSource,
    val development: Boolean = false,
    val enabled: Boolean = true,
    val installedAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val revision: String? = null,
    val origin: String? = null,
    val contents: PluginContents,
    val kept: Kept = Kept(),
    val previous: Previous? = null,
    val held: PluginHeldUpdate? = null,
    val updateError: String? = null,
    /** 因与已有 Skill 同名而被跳过的技能列表；旧宿主省略时为 null。 */
    val skipped: List<PluginSkippedSkill>? = null,
    val values: Map<String, JsonElement>? = null,
    val secretsSet: List<String>? = null,
    /** 每个通知渠道订阅的通知类型列表，按 channelId 索引。 */
    val channelKinds: Map<String, List<String>>? = null,
    /** `active`、`idle` 或 `disabled`。 */
    val scriptState: String? = null,
    /** 脚本通过插件 API 上报的一行纯文字状态（不超过 120 字符）。 */
    val status: String? = null,
    /** 插件工具分配给哪些 Agent；省略时默认交给全部 Agent。 */
    val toolAgents: MarketAgents? = null,
    val category: String? = null,
    @Serializable(with = FlexibleRuntimeTierSerializer::class)
    val runtimeTier: String? = null,
    val botChannels: List<PluginBotChannelDecl>? = null,
    val activeMemoryLayers: List<String>? = null,
) {
    /** 由 Kettu 规范判定的运行状态，与桌面端及 iOS `InstalledKettuPlugin.State` 完全一致。 */
    enum class State { READY, NEEDS_SETUP, OFF, ERROR }

    @Serializable
    data class Kept(
        val skills: List<String> = emptyList(),
        val servers: List<String> = emptyList(),
        val workflows: List<String> = emptyList(),
    )

    @Serializable
    data class Previous(
        val version: String? = null,
        val revision: String? = null,
    )

    fun setting(key: String): PluginSettingValue? = PluginSettingValue.fromJson(values?.get(key))
    fun secretIsSet(key: String): Boolean = secretsSet?.contains(key) == true

    /** 插件声明的双向 Bot 渠道（优先读 `contents.botChannels`，兼容顶层 `botChannels`）。 */
    val declaredBotChannels: List<PluginBotChannelDecl>
        get() = contents.botChannels.ifEmpty { botChannels.orEmpty() }

    /** 插件所属能力分类（优先顶层，回退 `contents.category`）。 */
    val resolvedCategory: String? get() = category ?: contents.category

    /** 插件运行安全档位（优先顶层，回退 `contents.runtimeTier`）。 */
    val resolvedRuntimeTier: String? get() = runtimeTier ?: contents.runtimeTier

    /** 尚未填写的必填设置项（密钥未设置，或文本/URL 去除空白后为空）。 */
    val missingRequiredSettings: List<PluginSetting>
        get() = contents.settings.filter { setting ->
            if (setting.required != true) return@filter false
            if (setting.type == "secret") return@filter !secretIsSet(setting.key)
            if (setting.type != "string" && setting.type != "url") return@filter false
            val current = setting(setting.key)
            val fallback = setting.defaultValue
            val value = when {
                current is PluginSettingValue.TextVal -> current.value
                fallback is PluginSettingValue.TextVal -> fallback.value
                else -> ""
            }
            value.trim().isEmpty()
        }

    /** 规范运行状态：已关 / 脚本崩溃停用 / 需要设置 / 可用。 */
    val state: State
        get() = when {
            !enabled -> State.OFF
            scriptState == "disabled" -> State.ERROR
            missingRequiredSettings.isNotEmpty() -> State.NEEDS_SETUP
            else -> State.READY
        }
}

/** 插件预检方案（待用户确认后才安装）。 */
@Serializable
data class PluginPlan(
    val token: String,
    val source: PluginSource,
    val contents: PluginContents,
    val replaces: String? = null,
    val blocked: String? = null,
    /** 因同名被跳过的技能列表；旧宿主省略时为 null。 */
    val skipped: List<PluginSkippedSkill>? = null,
)

/** 插件脚本权限的风险等级。 */
enum class PluginRisk(val level: Int) {
    NORMAL(0),
    CAUTION(1),
    HIGH(2),
}

/** 解析后的单条插件脚本权限声明。 */
data class PluginPermission(
    val raw: String,
    val kind: Kind,
    val domain: String? = null,
    val subdomains: Boolean = false,
) {
    enum class Kind(val rawValue: String) {
        SESSIONS_SUMMARY("sessions.summary"),
        TOOLS("tools"),
        PROMPT_ATTACH("prompt.attach"),
        REQUESTS_CHECK("requests.check"),
        SESSIONS_CONTENT("sessions.content"),
        REQUESTS_ANSWER("requests.answer"),
        SESSIONS_START("sessions.start"),
        BOTS_BRIDGE("bots.bridge"),
        NETWORK_CUSTOM("network.custom"),
        KETTU_CONNECTOR("kettu.connector"),
        NETWORK("network"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String): Kind = entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    val id: String get() = raw

    val risk: PluginRisk
        get() = when (kind) {
            Kind.PROMPT_ATTACH, Kind.REQUESTS_CHECK -> PluginRisk.CAUTION
            Kind.SESSIONS_CONTENT,
            Kind.REQUESTS_ANSWER,
            Kind.SESSIONS_START,
            Kind.BOTS_BRIDGE,
            Kind.NETWORK_CUSTOM,
            Kind.KETTU_CONNECTOR,
            -> PluginRisk.HIGH
            else -> PluginRisk.NORMAL
        }

    companion object {
        fun parse(raw: String): PluginPermission {
            if (raw.startsWith("network:")) {
                var domain = raw.removePrefix("network:")
                val sub = domain.startsWith("*.")
                if (sub) domain = domain.removePrefix("*.")
                return PluginPermission(raw = raw, kind = Kind.NETWORK, domain = domain, subdomains = sub)
            }
            return PluginPermission(raw = raw, kind = Kind.fromRaw(raw))
        }

        /** 按风险升序（高风险置底）并保留同级原始顺序。 */
        fun listed(raws: List<String>): List<PluginPermission> =
            raws.map { parse(it) }
                .withIndex()
                .sortedWith(compareBy<IndexedValue<PluginPermission>> { it.value.risk.level }.thenBy { it.index })
                .map { it.value }
    }
}

// ============================================================================
// 命令、角色、@提及与链接卡片（PluginRefTypes.swift）
// ============================================================================

/** Kettu 文件型命令或角色的来源（插件或用户目录）。 */
@Serializable(with = CommandOriginSerializer::class)
sealed class CommandOrigin {
    data class Plugin(val id: String, val name: String, val title: String) : CommandOrigin()
    data object User : CommandOrigin()

    /** 重名时的命名空间前缀（如 `plugin:command`）。 */
    val qualifier: String
        get() = when (this) {
            is Plugin -> name
            User -> "user"
        }
}

private object CommandOriginSerializer : KSerializer<CommandOrigin> {
    override val descriptor = buildClassSerialDescriptor("CommandOrigin")
    override fun serialize(encoder: Encoder, value: CommandOrigin) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("CommandOrigin 仅支持 JSON 编码")
        val obj = when (value) {
            is CommandOrigin.Plugin -> buildJsonObject {
                put("kind", "plugin")
                put("id", value.id)
                put("name", value.name)
                put("title", value.title)
            }
            CommandOrigin.User -> buildJsonObject { put("kind", "user") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): CommandOrigin {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("CommandOrigin 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("CommandOrigin 必须是 JSON 对象")
        return if (obj.str("kind") == "plugin") {
            val name = obj.str("name") ?: throw SerializationException("缺少 name")
            CommandOrigin.Plugin(
                id = obj.str("id") ?: throw SerializationException("缺少 id"),
                name = name,
                title = obj.str("title") ?: name,
            )
        } else {
            CommandOrigin.User
        }
    }
}

/** 斜杠命令列表中的命令来源（额外包含内置 `kettu`）。 */
@Serializable(with = CommandSourceSerializer::class)
sealed class CommandSource {
    data class Plugin(val id: String, val name: String, val title: String) : CommandSource()
    data object User : CommandSource()
    data object Kettu : CommandSource()

    companion object {
        fun from(origin: CommandOrigin): CommandSource = when (origin) {
            is CommandOrigin.Plugin -> Plugin(origin.id, origin.name, origin.title)
            CommandOrigin.User -> User
        }
    }
}

private object CommandSourceSerializer : KSerializer<CommandSource> {
    override val descriptor = buildClassSerialDescriptor("CommandSource")
    override fun serialize(encoder: Encoder, value: CommandSource) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("CommandSource 仅支持 JSON 编码")
        val obj = when (value) {
            CommandSource.Kettu -> buildJsonObject { put("kind", "kettu") }
            CommandSource.User -> buildJsonObject { put("kind", "user") }
            is CommandSource.Plugin -> buildJsonObject {
                put("kind", "plugin")
                put("id", value.id)
                put("name", value.name)
                put("title", value.title)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): CommandSource {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("CommandSource 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("CommandSource 必须是 JSON 对象")
        return when (obj.str("kind")) {
            "kettu" -> CommandSource.Kettu
            "plugin" -> {
                val name = obj.str("name") ?: throw SerializationException("缺少 name")
                CommandSource.Plugin(
                    id = obj.str("id") ?: throw SerializationException("缺少 id"),
                    name = name,
                    title = obj.str("title") ?: name,
                )
            }
            else -> CommandSource.User
        }
    }
}

/** 插件或用户目录提供的 Kettu 命令。 */
@Serializable
data class KettuCommand(
    val name: String,
    val description: String = "",
    val inputHint: String? = null,
    val origin: CommandOrigin,
)

/** 主机展开执行的一条 Kettu 命令记录。 */
@Serializable
data class CommandRun(
    val name: String,
    val origin: CommandOrigin,
    val sent: String,
)

/** 将文件命令与 Agent 自带斜杠命令合并，遇重名时自动为文件命令加上前缀，并对 Agent 自身重复项稳定去重。 */
fun List<SlashCommand>.mergedWithKettu(kettu: List<KettuCommand>): List<SlashCommand> {
    val dedupedAgent = LinkedHashMap<String, SlashCommand>()
    for (command in this) {
        dedupedAgent.putIfAbsent(command.name, command)
    }
    val agentNames = dedupedAgent.keys
    val counts = kettu.groupingBy { it.name }.eachCount()
    val files = kettu.map { cmd ->
        val clash = cmd.name in agentNames || (counts[cmd.name] ?: 0) > 1
        SlashCommand(
            name = if (clash) "${cmd.origin.qualifier}:${cmd.name}" else cmd.name,
            description = cmd.description,
            inputHint = cmd.inputHint,
            source = CommandSource.from(cmd.origin),
        )
    }
    return files + dedupedAgent.values
}

/** 角色对新建会话的建议配置。 */
@Serializable
data class RoleSuggests(
    val agent: String? = null,
    val model: String? = null,
    val effort: String? = null,
) {
    companion object {
        /** 在指定配置项中按精确优先、包含次之（忽略大小写）匹配建议值。 */
        fun choice(wanted: String?, inOption: ConfigOption?): String? {
            val query = wanted?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            val choices = inOption?.choices ?: return null
            choices.firstOrNull {
                it.value.equals(query, ignoreCase = true) || it.name.equals(query, ignoreCase = true)
            }?.let { return it.value }
            return choices.firstOrNull {
                it.name.contains(query, ignoreCase = true) || it.value.contains(query, ignoreCase = true)
            }?.value
        }
    }
}

/** 插件或用户目录定义的会话角色。 */
@Serializable
data class KettuRole(
    val ref: String,
    val title: String,
    val description: String = "",
    val suggests: RoleSuggests = RoleSuggests(),
    val origin: CommandOrigin,
    val version: String? = null,
) {
    val id: String get() = ref
}

/** 某插件在消息发送前附加到上下文中的内容块。 */
@Serializable
data class PluginAttached(
    val pluginId: String,
    val plugin: String,
    val items: List<Item> = emptyList(),
) {
    @Serializable
    data class Item(
        val title: String? = null,
        val text: String = "",
        val failed: String? = null,
    )

    val added: List<Item> get() = items.filter { it.failed == null }
    val missed: List<Item> get() = items.filter { it.failed != null }
}

/** 插件自动拒绝某次权限请求时写入对话流的条目。 */
@Serializable
data class PluginDenialEntry(
    val id: String,
    val pluginId: String,
    val plugin: String,
    val request: String,
    val reason: String,
    val after: String? = null,
)

/** Plugin `@` mention reference selected in the composer. */
@Serializable
data class PluginMentionRef(
    val pluginId: String,
    val source: String,
    val item: String,
    val word: String,
    val name: String,
)

/** 插件对外声明的 `@` 数据源与回复链接卡片信息。 */
@Serializable
data class PluginRefSource(
    val pluginId: String,
    val name: String,
    val title: String,
    val icon: String? = null,
    val mentions: List<PluginMentionDecl> = emptyList(),
    val links: List<PluginLinkDecl> = emptyList(),
) {
    val id: String get() = pluginId
}

/** 插件视图/数据源/链接卡片执行失败原因。 */
@Serializable
data class PluginViewError(
    val code: String,
    val detail: String? = null,
)

/** `@` 提及搜索返回的单条候选。 */
@Serializable
data class PluginMentionItem(
    val id: String,
    val title: String,
    val subtitle: String? = null,
    val end: String? = null,
    val icon: String? = null,
    val word: String? = null,
)

/** `@` 提及搜索结果。 */
@Serializable(with = PluginMentionResultSerializer::class)
sealed class PluginMentionResult {
    data class Found(val items: List<PluginMentionItem>, val truncated: Boolean = false) : PluginMentionResult()
    data class Failed(val error: PluginViewError) : PluginMentionResult()
}

private object PluginMentionResultSerializer : KSerializer<PluginMentionResult> {
    override val descriptor = buildClassSerialDescriptor("PluginMentionResult")
    override fun serialize(encoder: Encoder, value: PluginMentionResult) {
        throw SerializationException("PluginMentionResult 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PluginMentionResult {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PluginMentionResult 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PluginMentionResult 必须是 JSON 对象")
        return if (obj.bool("ok") == true) {
            PluginMentionResult.Found(
                items = obj["items"]?.let { ModelJson.decodeFromJsonElement<List<PluginMentionItem>>(it) } ?: emptyList(),
                truncated = obj.bool("truncated") ?: false,
            )
        } else {
            PluginMentionResult.Failed(
                ModelJson.decodeFromJsonElement(obj["error"] ?: throw SerializationException("缺少 error")),
            )
        }
    }
}

@Serializable
data class PluginViewBadge(
    val text: String,
    /** `neutral`、`info`、`success`、`warning` 或 `danger`。 */
    val tone: String? = null,
)

@Serializable
data class PluginViewField(
    val label: String,
    val value: String,
    val mono: Boolean? = null,
)

/** 回复内超链接渲染卡片。 */
@Serializable
data class PluginLinkCard(
    val label: String? = null,
    val title: String,
    val subtitle: String? = null,
    val icon: String? = null,
    val badges: List<PluginViewBadge>? = null,
    val fields: List<PluginViewField>? = null,
    val body: String? = null,
)

/** 链接卡片查询结果。 */
@Serializable(with = PluginLinkResultSerializer::class)
sealed class PluginLinkResult {
    data class Card(val card: PluginLinkCard) : PluginLinkResult()
    data class Failed(val error: PluginViewError) : PluginLinkResult()
}

private object PluginLinkResultSerializer : KSerializer<PluginLinkResult> {
    override val descriptor = buildClassSerialDescriptor("PluginLinkResult")
    override fun serialize(encoder: Encoder, value: PluginLinkResult) {
        throw SerializationException("PluginLinkResult 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PluginLinkResult {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PluginLinkResult 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PluginLinkResult 必须是 JSON 对象")
        return if (obj.bool("ok") == true) {
            PluginLinkResult.Card(ModelJson.decodeFromJsonElement(obj["card"] ?: throw SerializationException("缺少 card")))
        } else {
            PluginLinkResult.Failed(ModelJson.decodeFromJsonElement(obj["error"] ?: throw SerializationException("缺少 error")))
        }
    }
}

// ----------------------------------------------------------------------------
// 插件声明式视图与动作载荷（plugins.viewData / plugins.viewAction / plugins.actionRun）
// ----------------------------------------------------------------------------

@Serializable
data class PluginViewOpenTarget(
    val view: String,
    val params: Map<String, String> = emptyMap(),
)

@Serializable
data class PluginViewAction(
    val id: String,
    val label: String,
    val icon: String? = null,
    val description: String? = null,
    val primary: Boolean = false,
    val destructive: Boolean = false,
    val confirm: String? = null,
    val disabled: Boolean = false,
    val open: PluginViewOpenTarget? = null,
)

@Serializable
data class PluginViewRow(
    val id: String,
    val title: String,
    val subtitle: String? = null,
    val mono: Boolean = false,
    val icon: String? = null,
    val badges: List<PluginViewBadge> = emptyList(),
    val end: String? = null,
    val actions: List<PluginViewAction> = emptyList(),
)

@Serializable
data class PluginViewEmptyState(
    val title: String,
    val description: String? = null,
)

@Serializable
data class PluginFormOption(
    val value: String,
    val label: String,
)

@Serializable
data class PluginFormField(
    val key: String,
    val label: String,
    val description: String? = null,
    /** `switch`、`choice` 或 `text`。 */
    val type: String,
    val value: JsonElement? = null,
    val options: List<PluginFormOption> = emptyList(),
    val placeholder: String? = null,
    val maxLength: Int? = null,
    val required: Boolean = false,
)

/** 插件声明式视图内容（4 种固定结构：list / detail / form / actions）。 */
@Serializable(with = PluginViewContentSerializer::class)
sealed class PluginViewContent {
    abstract val scope: List<String>
    abstract val actions: List<PluginViewAction>

    data class ListContent(
        override val scope: List<String> = emptyList(),
        override val actions: List<PluginViewAction> = emptyList(),
        val rows: List<PluginViewRow> = emptyList(),
        val truncated: Boolean = false,
        val empty: PluginViewEmptyState? = null,
    ) : PluginViewContent()

    data class DetailContent(
        override val scope: List<String> = emptyList(),
        override val actions: List<PluginViewAction> = emptyList(),
        val title: String? = null,
        val subtitle: String? = null,
        val icon: String? = null,
        val badges: List<PluginViewBadge> = emptyList(),
        val fields: List<PluginViewField> = emptyList(),
        val body: String? = null,
    ) : PluginViewContent()

    data class FormContent(
        override val scope: List<String> = emptyList(),
        override val actions: List<PluginViewAction> = emptyList(),
        val fields: List<PluginFormField> = emptyList(),
        val submit: PluginViewAction? = null,
    ) : PluginViewContent()

    data class ActionsContent(
        override val scope: List<String> = emptyList(),
        override val actions: List<PluginViewAction> = emptyList(),
        val text: String? = null,
    ) : PluginViewContent()
}

private object PluginViewContentSerializer : KSerializer<PluginViewContent> {
    override val descriptor = buildClassSerialDescriptor("PluginViewContent")
    override fun serialize(encoder: Encoder, value: PluginViewContent) {
        throw SerializationException("PluginViewContent 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PluginViewContent {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PluginViewContent 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PluginViewContent 必须是 JSON 对象")
        val scope = obj["scope"]?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() } ?: emptyList()
        val actions = obj["actions"]?.let { runCatching { ModelJson.decodeFromJsonElement<List<PluginViewAction>>(it) }.getOrNull() } ?: emptyList()
        return when (obj.str("kind")) {
            "list" -> PluginViewContent.ListContent(
                scope = scope,
                actions = actions,
                rows = obj["rows"]?.let { runCatching { ModelJson.decodeFromJsonElement<List<PluginViewRow>>(it) }.getOrNull() } ?: emptyList(),
                truncated = obj.bool("truncated") ?: false,
                empty = obj["empty"]?.takeIf { it !is JsonNull }?.let { runCatching { ModelJson.decodeFromJsonElement<PluginViewEmptyState>(it) }.getOrNull() },
            )
            "detail" -> PluginViewContent.DetailContent(
                scope = scope,
                actions = actions,
                title = obj.str("title"),
                subtitle = obj.str("subtitle"),
                icon = obj.str("icon"),
                badges = obj["badges"]?.let { runCatching { ModelJson.decodeFromJsonElement<List<PluginViewBadge>>(it) }.getOrNull() } ?: emptyList(),
                fields = obj["fields"]?.let { runCatching { ModelJson.decodeFromJsonElement<List<PluginViewField>>(it) }.getOrNull() } ?: emptyList(),
                body = obj.str("body"),
            )
            "form" -> PluginViewContent.FormContent(
                scope = scope,
                actions = actions,
                fields = obj["fields"]?.let { runCatching { ModelJson.decodeFromJsonElement<List<PluginFormField>>(it) }.getOrNull() } ?: emptyList(),
                submit = obj["submit"]?.takeIf { it !is JsonNull }?.let { runCatching { ModelJson.decodeFromJsonElement<PluginViewAction>(it) }.getOrNull() },
            )
            else -> PluginViewContent.ActionsContent(
                scope = scope,
                actions = actions,
                text = obj.str("text"),
            )
        }
    }
}

/** `plugins.viewData` 返回结果。 */
@Serializable(with = PluginViewResultSerializer::class)
sealed class PluginViewResult {
    data class Ready(val view: PluginViewContent) : PluginViewResult()
    data class Failed(val error: PluginViewError) : PluginViewResult()
}

private object PluginViewResultSerializer : KSerializer<PluginViewResult> {
    override val descriptor = buildClassSerialDescriptor("PluginViewResult")
    override fun serialize(encoder: Encoder, value: PluginViewResult) {
        throw SerializationException("PluginViewResult 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PluginViewResult {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PluginViewResult 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PluginViewResult 必须是 JSON 对象")
        return if (obj.bool("ok") == true) {
            PluginViewResult.Ready(ModelJson.decodeFromJsonElement(obj["view"] ?: throw SerializationException("缺少 view")))
        } else {
            PluginViewResult.Failed(ModelJson.decodeFromJsonElement(obj["error"] ?: throw SerializationException("缺少 error")))
        }
    }
}

/** `plugins.viewAction` 与 `plugins.actionRun` 返回结果。 */
@Serializable(with = PluginViewActionResultSerializer::class)
sealed class PluginViewActionResult {
    data class Ok(
        val notice: String? = null,
        val open: PluginViewOpenTarget? = null,
    ) : PluginViewActionResult()

    data class Failed(val error: PluginViewError) : PluginViewActionResult()
}

private object PluginViewActionResultSerializer : KSerializer<PluginViewActionResult> {
    override val descriptor = buildClassSerialDescriptor("PluginViewActionResult")
    override fun serialize(encoder: Encoder, value: PluginViewActionResult) {
        throw SerializationException("PluginViewActionResult 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): PluginViewActionResult {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PluginViewActionResult 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("PluginViewActionResult 必须是 JSON 对象")
        return if (obj.bool("ok") == true) {
            PluginViewActionResult.Ok(
                notice = obj.str("notice"),
                open = obj["open"]?.takeIf { it !is JsonNull }?.let { runCatching { ModelJson.decodeFromJsonElement<PluginViewOpenTarget>(it) }.getOrNull() },
            )
        } else {
            PluginViewActionResult.Failed(ModelJson.decodeFromJsonElement(obj["error"] ?: throw SerializationException("缺少 error")))
        }
    }
}

/** `@` 提及词规范化工具。 */
object PluginMention {
    const val WORD_LIMIT = 40
    private val VALID = Regex("""[\p{L}\p{N}](?:[\p{L}\p{N}._#/\-]*[\p{L}\p{N}])?""")
    private val INVALID_RUN = Regex("""[^\p{L}\p{N}._#/\-]+""")
    private val EDGE_PUNCT = Regex("""^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$""")

    private fun isWord(text: String): Boolean = text.length <= WORD_LIMIT && VALID.matches(text)

    /** 计算插入在 `@` 之后的简短标识词。 */
    fun wordFor(item: PluginMentionItem): String {
        for (candidate in listOf(item.word, item.id)) {
            if (candidate != null && isWord(candidate)) return candidate
        }
        val made = item.title.trim().replace(INVALID_RUN, "-")
        val cut = made.take(WORD_LIMIT).replace(EDGE_PUNCT, "")
        return if (isWord(cut)) cut else "item"
    }
}

/** 声明式 HTTPS 链接匹配模式（无代码执行风险）。 */
data class PluginLinkPattern(
    val host: String,
    val segments: List<Segment>,
    val rest: Boolean,
) {
    sealed class Segment {
        data class Literal(val text: String) : Segment()
        data object AnyOne : Segment()
        data class Capture(val name: String) : Segment()
    }

    private fun covers(name: String): Boolean {
        if (!host.startsWith("*.")) return name == host
        val suffix = host.removePrefix("*")
        return name.endsWith(suffix) && name.length > suffix.length
    }

    /** 匹配给定 URL 并返回所有 `{name}` 捕获组键值；不匹配时返回 null。 */
    fun match(urlString: String): Map<String, String>? {
        val uri = runCatching { URI(urlString) }.getOrNull() ?: return null
        if (uri.scheme != "https" || uri.rawUserInfo != null || uri.port != -1) return null
        val hostName = uri.host?.lowercase(Locale.ROOT) ?: return null
        if (!covers(hostName)) return null
        val rawPath = uri.rawPath ?: ""
        val parts = if (rawPath.isEmpty() || rawPath == "/") {
            mutableListOf()
        } else {
            rawPath.removePrefix("/").split('/').toMutableList()
        }
        if (parts.size > 1 && parts.last().isEmpty()) parts.removeAt(parts.lastIndex)
        if (parts.size < segments.size || (!rest && parts.size != segments.size)) return null
        val found = linkedMapOf<String, String>()
        for ((index, seg) in segments.withIndex()) {
            val part = parts[index]
            if (part.isEmpty()) return null
            when (seg) {
                is Segment.Literal -> if (seg.text != part) return null
                is Segment.Capture -> {
                    val decoded = runCatching { URLDecoder.decode(part, StandardCharsets.UTF_8) }.getOrDefault(part)
                    found[seg.name] = decoded.take(200)
                }
                Segment.AnyOne -> Unit
            }
        }
        return found
    }

    companion object {
        private val HOST_REGEX = Regex("""(?:\*\.)?(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}""")
        private val LITERAL_REGEX = Regex("""[A-Za-z0-9._~%:@!$&'()+,;=\-]+""")
        private val CAPTURE_REGEX = Regex("""[a-z][a-zA-Z0-9_]{0,31}""")
        private val BAD_TAIL = Regex("""[?#\s\\]""")

        fun parse(text: String): PluginLinkPattern? {
            if (text.length > 200 || !text.startsWith("https://")) return null
            val tail = text.removePrefix("https://")
            if (BAD_TAIL.containsMatchIn(tail)) return null
            val slash = tail.indexOf('/')
            val host = (if (slash >= 0) tail.substring(0, slash) else tail).lowercase(Locale.ROOT)
            if (!HOST_REGEX.matches(host)) return null
            val path = if (slash >= 0) tail.substring(slash + 1) else ""
            val parts = if (path.isEmpty()) mutableListOf() else path.split('/').toMutableList()
            if (parts.size > 1 && parts.last().isEmpty()) parts.removeAt(parts.lastIndex)
            if (parts.size > 12) return null
            val segments = mutableListOf<Segment>()
            val names = hashSetOf<String>()
            var rest = false
            for ((index, part) in parts.withIndex()) {
                when {
                    part == "**" -> {
                        if (index != parts.lastIndex) return null
                        rest = true
                    }
                    part == "*" -> segments.add(Segment.AnyOne)
                    part.startsWith("{") && part.endsWith("}") -> {
                        val name = part.substring(1, part.length - 1)
                        if (!CAPTURE_REGEX.matches(name) || !names.add(name) || names.size > 8) return null
                        segments.add(Segment.Capture(name))
                    }
                    part.isNotEmpty() && part != "." && part != ".." && part.length <= 100 && LITERAL_REGEX.matches(part) ->
                        segments.add(Segment.Literal(part))
                    else -> return null
                }
            }
            return PluginLinkPattern(host = host, segments = segments, rest = rest)
        }
    }
}

/** 插件工具名称拆解（如 `release_tools__summary` -> `"Release tools"` / `"Summary"`）。 */
data class PluginToolName(
    val plugin: String,
    val tool: String,
) {
    companion object {
        private val SHAPE = Regex("""([a-z0-9_]{1,24})__([a-z][a-z0-9_]{0,23})""")

        fun parse(name: String): PluginToolName? {
            val match = SHAPE.matchEntire(name) ?: return null
            return PluginToolName(
                plugin = words(match.groupValues[1]),
                tool = words(match.groupValues[2]),
            )
        }

        private fun words(raw: String): String {
            val spaced = raw.split('_').filter { it.isNotEmpty() }.joinToString(" ")
            return if (spaced.isEmpty()) spaced else spaced.substring(0, 1).uppercase(Locale.ROOT) + spaced.substring(1)
        }
    }
}

/** Claude Code 或 Codex 自身配置中的只读插件条目。 */
@Serializable
data class AgentOwnPlugin(
    val id: String,
    /** `claude-code` 或 `codex`。 */
    val harness: String,
    val agentId: String,
    val version: String? = null,
    val enabled: Boolean = true,
) {
    val name: String
        get() {
            val at = id.lastIndexOf('@')
            return if (at > 0) id.substring(0, at) else id
        }
}

/** Agent 自带插件列表与扫描报错。 */
@Serializable
data class AgentOwnPlugins(
    val plugins: List<AgentOwnPlugin> = emptyList(),
    val errors: List<Failure> = emptyList(),
) {
    @Serializable
    data class Failure(
        val agentId: String,
        val message: String,
    )
}
