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
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import sh.kettu.kit.remote.DiscoveryTranscript
import sh.kettu.kit.remote.PairGroup
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.round
import kotlin.math.roundToLong

// ============================================================================
// 主机设置、远程访问、更新、诊断报告、Harness 环境与记忆模型
// （1:1 对照 HostAdminTypes.swift / HarnessTypes.swift / MemoryTypes.swift）
// ============================================================================

/** 主机的直连地址（主机名或 IP + TCP 端口）。 */
@Serializable
data class DirectAddress(
    val host: String,
    val port: Int,
) {
    /** 大小写无关的唯一去重键。 */
    val key: String get() = "${host.lowercase(Locale.ROOT)} $port"

    companion object {
        fun fromJson(json: JsonElement?): DirectAddress? {
            val obj = json as? JsonObject ?: return null
            val host = obj.str("host")?.takeIf { it.isNotEmpty() && it.length <= 253 } ?: return null
            val port = obj.int("port")?.takeIf { it in 1..65535 } ?: return null
            return DirectAddress(host, port)
        }
    }
}

/** 主机侧完整设置（在所有配对设备上生效）。 */
@Serializable
data class HostSettings(
    val general: General,
    /** 以 harnessId 为键的配置表。 */
    val agents: Map<String, Harness> = emptyMap(),
    val addedAgents: List<AddedAgent> = emptyList(),
    /** 被关闭的 Agent ID 列表（保留全部数据但不再启动）。 */
    val disabledAgents: List<String> = emptyList(),
    val proxy: Proxy = Proxy.Environment,
    val terminal: Terminal = Terminal(),
    val git: Git = Git(),
    val mcp: Mcp = Mcp(),
    /** 各 Agent 新建会话的默认权限模式。 */
    val startModes: Map<String, String> = emptyMap(),
    val updates: Updates = Updates(),
    val usage: Usage = Usage(),
    val remote: Remote,
    /** 空闲 Claude Code 进程回收策略（0.1.4 之前的主机为 null）。 */
    val idleSessions: IdleSessions? = null,
    /** Workflow 并发执行设置（无 Workflow 能力的主机为 null）。 */
    val workflow: Workflow? = null,
    /** Read-only cloud availability reported by the host; absent from older hosts (treated as enabled). */
    val cloud: Cloud? = null,
    /** Read-only computer use settings reported by the host; absent from older or headless hosts. */
    val computerUse: ComputerUse? = null,
    /** Detailed records window on the host; absent from older hosts (treated as off). */
    val diagnostics: Diagnostics? = null,
) {
    /** Effective host cloud availability, defaulting to true when older hosts omit `cloud`. */
    val cloudEnabled: Boolean get() = cloud?.enabled ?: true

    /** Effective host computer use settings, defaulting to off when absent from older or headless hosts. */
    val effectiveComputerUse: ComputerUse get() = computerUse ?: ComputerUse.DEFAULT

    @Serializable
    data class Cloud(
        /** Whether Kettu's cloud services are turned on for this host; read-only for paired devices. */
        val enabled: Boolean,
    )

    /** Read-only computer use settings of the host; changes stay local to the computer. */
    @Serializable(with = HostSettingsComputerUseSerializer::class)
    data class ComputerUse(
        val enabled: Boolean,
        /** Apps the user allowed for every session on the host. */
        val allowedApps: List<App> = emptyList(),
        /** Whether a click or key in the app an agent uses pauses the agent until handed back. */
        val pauseOnUse: Boolean = true,
        /** Global accelerator that stops computer use from anywhere; empty means the platform default. */
        val stopShortcut: String = "",
    ) {
        /** An app always allowed for computer use on the host. */
        @Serializable
        data class App(
            /** Bundle identifier on macOS, or lowercased executable file name on Windows and Linux. */
            val id: String,
            val name: String,
        )

        companion object {
            val DEFAULT = ComputerUse(enabled = false, allowedApps = emptyList(), pauseOnUse = true, stopShortcut = "")
        }
    }

    @Serializable
    data class Diagnostics(
        /** Unix milliseconds until detailed records stay on; null when off. */
        val verboseUntil: Double? = null,
    ) {
        /** Whether detailed records are currently on at [nowMs] (Unix milliseconds). */
        fun isVerboseActive(nowMs: Double): Boolean {
            val until = verboseUntil ?: return false
            return until.isFinite() && until > nowMs
        }

        /** Whole hours remaining while detailed records are on, rounded up; null when off. */
        fun verboseHoursLeft(nowMs: Double): Int? {
            val until = verboseUntil ?: return null
            if (!until.isFinite() || until <= nowMs) return null
            return max(1, ceil((until - nowMs) / (60.0 * 60.0 * 1000.0)).toInt())
        }

        companion object {
            /** How long enabling detailed records lasts on the host (24 hours), in milliseconds. */
            const val VERBOSE_DURATION_MS: Double = 24.0 * 60.0 * 60.0 * 1000.0
        }
    }
    @Serializable
    data class General(
        /** Whether a light background model generates titles for unnamed sessions. */
        val sessionTitles: Boolean = true,
        /** Light task model strategy (null on hosts older than 0.1.13). */
        val lightModel: LightModel? = null,
        /** Whether the host predicts the next user message after a turn finishes (null on older hosts). */
        val promptSuggestions: Boolean? = null,
        /** Preferred agent id for new sessions (null follows desktop automatic order). */
        val defaultAgent: String? = null,
    )

    /** Kettu 轻量任务（生成标题/分支名/提交说明/报告草稿）的模型选择策略。 */
    @Serializable(with = LightModelSerializer::class)
    sealed class LightModel {
        data object Small : LightModel()
        data object Session : LightModel()
        data class Pinned(val agentId: String, val model: String) : LightModel()
        data class Other(val mode: String) : LightModel()

        companion object {
            const val MAX_MODEL_CHARS = 200
        }
    }

    /** 空闲会话进程释放设置。 */
    @Serializable
    data class IdleSessions(
        /** `auto`、`custom` 或 `never`。 */
        val release: String,
        /** 离开视野后多少分钟释放（1, 5, 15, 30, 60）。 */
        val outOfView: Int,
        /** 留在视野内闲置多少分钟释放（5, 15, 30, 60）。 */
        val inView: Int,
        /** 最多保留的空闲进程数（1, 2, 3, 5）；null 表示不限制。 */
        val limit: Int? = null,
    ) {
        companion object {
            val outOfViewMinutes = listOf(1, 5, 15, 30, 60)
            val inViewMinutes = listOf(5, 15, 30, 60)
            val limits: List<Int?> = listOf(null, 1, 2, 3, 5)
        }
    }

    /** 单个 Harness 在主机上的二进制路径、配置目录与开关。 */
    @Serializable
    data class Harness(
        val binaryPath: String? = null,
        val configDir: String? = null,
        val hidden: Boolean? = null,
        val enabled: Boolean? = null,
        val uninstalled: Boolean? = null,
        /** Kettu 自行安装的 Harness 是否自动更新；null 视为开启。 */
        val autoUpdate: Boolean? = null,
    )

    /** 用户在默认 Agent 之外额外添加的多账号 Agent 实例。 */
    @Serializable
    data class AddedAgent(
        val id: String,
        val name: String,
        val configDir: String,
        /** 目录是否由 Kettu 创建（删除时可移入回收站）。 */
        val created: Boolean = false,
        val color: String? = null,
    )

    /** 代理设置。 */
    @Serializable(with = ProxySerializer::class)
    sealed class Proxy {
        data object Environment : Proxy()
        data class Custom(val url: String, val noProxy: String = "") : Proxy()
    }

    @Serializable
    data class Terminal(
        /** null 表示使用系统默认 Shell。 */
        val shellPath: String? = null,
    )

    @Serializable
    data class Git(
        val backgroundFetch: Boolean = true,
        /** Worktree 根目录；null 表示放在各项目旁。 */
        val worktreeRoot: String? = null,
    )

    @Serializable
    data class Mcp(
        val kettu: Kettu = Kettu(),
    ) {
        @Serializable
        data class Kettu(
            /** 关闭 Kettu 内置 MCP 服务器的 Agent ID 列表。 */
            val off: List<String> = emptyList(),
        )
    }

    @Serializable
    data class Updates(
        /** `download`、`restart`、`notify` 或 `off`。 */
        val automatic: String = "download",
    )

    @Serializable
    data class Usage(
        val fromComputer: Boolean = false,
    )

    @Serializable
    data class Remote(
        val enabled: Boolean = false,
        val name: String? = null,
        val direct: Direct = Direct(),
        val terminal: Boolean = false,
        val relay: Boolean = false,
        /** Manually selected official relay region IDs, or null for automatic selection. */
        val relayRegions: List<String>? = null,
        val ownRelayEnabled: Boolean? = null,
        val discoverable: Boolean? = null,
        val relayChoice: RelayChoice? = null,
        val ownRelay: OwnRelaySettings? = null,
        val allowUserForwards: Boolean? = null,
        val allowLanForwards: Boolean? = null,
        val inbox: RemoteInboxSettings? = null,
        /** Idle sleep policy while remote access is on: `off`, `ac`, or `always`. */
        val preventSleep: String? = null,
    ) {
        @Serializable
        data class Direct(
            val enabled: Boolean = false,
            /** Whether the host serves the cleartext LAN HTTP web client on the direct port. */
            val web: Boolean = false,
            val port: Int? = null,
            val addresses: List<DirectAddress> = emptyList(),
        )

        /** Whether the official Kettu relay is enabled, across dual-relay and legacy hosts. */
        val kettuRelayEnabled: Boolean
            get() = if (ownRelayEnabled != null) relay else relayChoice?.let { it == RelayChoice.KETTU } ?: relay

        /** Whether the configured owner-hosted relay is active, across dual-relay and legacy hosts. */
        val isOwnRelayEnabled: Boolean
            get() = if (ownRelayEnabled != null) ownRelayEnabled && ownRelay != null else relayChoice == RelayChoice.OWN && ownRelay != null

        /** Legacy mutually exclusive relay summary for compatibility. */
        val choice: RelayChoice
            get() = relayChoice ?: if (relay) RelayChoice.KETTU else if (isOwnRelayEnabled) RelayChoice.OWN else RelayChoice.OFF
    }

    /** 主机所使用的中继模式。 */
    @Serializable
    enum class RelayChoice(val rawValue: String) {
        @SerialName("kettu")
        KETTU("kettu"),

        @SerialName("own")
        OWN("own"),

        @SerialName("off")
        OFF("off"),
    }

    /** 用户自建中继的配置信息（永不包含访问密钥）。 */
    @Serializable
    data class OwnRelaySettings(
        val url: String,
        val pin: String? = null,
    )

    @Serializable
    data class Workflow(
        val maxWorkingSteps: Int,
    ) {
        companion object {
            val workingStepLimits: List<Int> = (1..12).toList()
        }
    }
}

private object HostSettingsComputerUseSerializer : KSerializer<HostSettings.ComputerUse> {
    override val descriptor = buildClassSerialDescriptor("HostSettings.ComputerUse")

    override fun serialize(encoder: Encoder, value: HostSettings.ComputerUse) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("HostSettings.ComputerUse only supports JSON encoding")
        val obj = buildJsonObject {
            put("enabled", value.enabled)
            put("allowedApps", ModelJson.encodeToJsonElement(value.allowedApps))
            put("pauseOnUse", value.pauseOnUse)
            put("stopShortcut", value.stopShortcut)
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): HostSettings.ComputerUse {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("HostSettings.ComputerUse only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return HostSettings.ComputerUse.DEFAULT
        val enabled = obj.bool("enabled") ?: return HostSettings.ComputerUse.DEFAULT
        val parsedApps = ArrayList<HostSettings.ComputerUse.App>()
        val seen = HashSet<String>()
        val rawApps = obj["allowedApps"] as? JsonArray
        if (rawApps != null) {
            for (item in rawApps) {
                val itemObj = item as? JsonObject ?: continue
                val id = itemObj.str("id") ?: continue
                val name = itemObj.str("name") ?: continue
                if (id.isEmpty() || id.length > 512 || name.length > 512) continue
                if (seen.add(id)) {
                    parsedApps.add(HostSettings.ComputerUse.App(id = id, name = name))
                }
            }
        }
        val pauseOnUse = obj.bool("pauseOnUse") ?: true
        val rawShortcut = obj.str("stopShortcut")
        val stopShortcut = if (rawShortcut != null && ComputerUseShortcut.isValid(rawShortcut)) rawShortcut else ""
        return HostSettings.ComputerUse(
            enabled = enabled,
            allowedApps = parsedApps,
            pauseOnUse = pauseOnUse,
            stopShortcut = stopShortcut,
        )
    }
}

private object LightModelSerializer : KSerializer<HostSettings.LightModel> {
    override val descriptor = buildClassSerialDescriptor("HostSettings.LightModel")
    override fun serialize(encoder: Encoder, value: HostSettings.LightModel) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("LightModel 仅支持 JSON 编码")
        val obj = when (value) {
            HostSettings.LightModel.Small -> buildJsonObject { put("mode", "small") }
            HostSettings.LightModel.Session -> buildJsonObject { put("mode", "session") }
            is HostSettings.LightModel.Pinned -> buildJsonObject {
                put("mode", "pinned")
                put("agentId", value.agentId)
                put("model", value.model)
            }
            is HostSettings.LightModel.Other -> buildJsonObject { put("mode", value.mode) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): HostSettings.LightModel {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("LightModel 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("LightModel 必须是 JSON 对象")
        return when (val mode = obj.str("mode") ?: throw SerializationException("LightModel 缺少 mode")) {
            "small" -> HostSettings.LightModel.Small
            "session" -> HostSettings.LightModel.Session
            "pinned" -> HostSettings.LightModel.Pinned(
                agentId = obj.str("agentId") ?: throw SerializationException("pinned 缺少 agentId"),
                model = obj.str("model") ?: throw SerializationException("pinned 缺少 model"),
            )
            else -> HostSettings.LightModel.Other(mode)
        }
    }
}

private object ProxySerializer : KSerializer<HostSettings.Proxy> {
    override val descriptor = buildClassSerialDescriptor("HostSettings.Proxy")
    override fun serialize(encoder: Encoder, value: HostSettings.Proxy) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("Proxy 仅支持 JSON 编码")
        val obj = when (value) {
            HostSettings.Proxy.Environment -> buildJsonObject { put("mode", "environment") }
            is HostSettings.Proxy.Custom -> buildJsonObject {
                put("mode", "custom")
                put("url", value.url)
                put("noProxy", value.noProxy)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): HostSettings.Proxy {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("Proxy 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("Proxy 必须是 JSON 对象")
        return if (obj.str("mode") == "custom") {
            HostSettings.Proxy.Custom(
                url = obj.str("url") ?: throw SerializationException("custom proxy 缺少 url"),
                noProxy = obj.str("noProxy") ?: "",
            )
        } else {
            HostSettings.Proxy.Environment
        }
    }
}

/** 构造 `settings.update` 增量补丁的不可变流式构建器（保留显式 null）。 */
data class HostSettingsPatch(
    val json: JsonObject = JsonObject(emptyMap()),
) {
    private fun setting(section: String, value: JsonObject): HostSettingsPatch {
        val current = json[section] as? JsonObject ?: JsonObject(emptyMap())
        val next = json.toMutableMap()
        next[section] = current.mergingChanges(value)
        return HostSettingsPatch(JsonObject(next))
    }

    private fun replacing(section: String, value: JsonElement): HostSettingsPatch {
        val next = json.toMutableMap()
        next[section] = value
        return HostSettingsPatch(JsonObject(next))
    }

    fun sessionTitles(on: Boolean): HostSettingsPatch =
        setting("general", buildJsonObject { put("sessionTitles", on) })

    fun promptSuggestions(on: Boolean): HostSettingsPatch =
        setting("general", buildJsonObject { put("promptSuggestions", on) })

    fun lightModel(model: HostSettings.LightModel): HostSettingsPatch =
        setting("general", buildJsonObject { put("lightModel", ModelJson.encodeToJsonElement(model)) })

    fun defaultAgent(agentId: String?): HostSettingsPatch =
        setting("general", buildJsonObject { put("defaultAgent", agentId?.let { JsonPrimitive(it) } ?: JsonNull) })

    fun autoUpdate(harnessId: String, on: Boolean): HostSettingsPatch =
        setting("agents", buildJsonObject { put(harnessId, buildJsonObject { put("autoUpdate", on) }) })

    fun idleSessions(idle: HostSettings.IdleSessions): HostSettingsPatch =
        setting(
            "idleSessions",
            buildJsonObject {
                put("release", idle.release)
                put("outOfView", idle.outOfView)
                put("inView", idle.inView)
                put("limit", idle.limit?.let { JsonPrimitive(it) } ?: JsonNull)
            },
        )

    fun maxWorkingSteps(count: Int): HostSettingsPatch =
        setting("workflow", buildJsonObject { put("maxWorkingSteps", count) })

    fun backgroundFetch(on: Boolean): HostSettingsPatch =
        setting("git", buildJsonObject { put("backgroundFetch", on) })

    fun worktreeRoot(path: String?): HostSettingsPatch =
        setting("git", buildJsonObject { put("worktreeRoot", path?.let { JsonPrimitive(it) } ?: JsonNull) })

    fun usageFromComputer(on: Boolean): HostSettingsPatch =
        setting("usage", buildJsonObject { put("fromComputer", on) })

    fun automaticUpdates(mode: String): HostSettingsPatch =
        setting("updates", buildJsonObject { put("automatic", mode) })

    /** Turns detailed records on until [until] (Unix milliseconds), or off when null. */
    fun verboseUntil(until: Double?): HostSettingsPatch =
        setting(
            "diagnostics",
            buildJsonObject {
                if (until != null && until.isFinite()) {
                    put("verboseUntil", until.roundToLong())
                } else {
                    put("verboseUntil", JsonNull)
                }
            },
        )

    fun disabledAgents(ids: List<String>): HostSettingsPatch =
        replacing("disabledAgents", JsonArray(ids.map { JsonPrimitive(it) }))

    fun kettuServerOff(ids: List<String>): HostSettingsPatch =
        replacing("mcp", buildJsonObject { put("kettu", buildJsonObject { put("off", JsonArray(ids.map { JsonPrimitive(it) })) }) })

    fun startMode(agentId: String, mode: String?): HostSettingsPatch =
        setting("startModes", buildJsonObject { put(agentId, mode?.let { JsonPrimitive(it) } ?: JsonNull) })

    fun proxy(proxy: HostSettings.Proxy): HostSettingsPatch = when (proxy) {
        HostSettings.Proxy.Environment -> replacing("proxy", buildJsonObject { put("mode", "environment") })
        is HostSettings.Proxy.Custom -> replacing(
            "proxy",
            buildJsonObject {
                put("mode", "custom")
                put("url", proxy.url)
                put("noProxy", proxy.noProxy)
            },
        )
    }

    fun defaultShell(): HostSettingsPatch =
        setting("terminal", buildJsonObject { put("shellPath", JsonNull) })

    fun foundProgram(harnessId: String): HostSettingsPatch =
        setting("agents", buildJsonObject { put(harnessId, buildJsonObject { put("binaryPath", JsonNull) }) })

    fun addAgents(harnessIds: List<String>): HostSettingsPatch =
        setting(
            "agents",
            JsonObject(harnessIds.associateWith { buildJsonObject { put("enabled", true) } }),
        )

    fun reinstall(harnessId: String): HostSettingsPatch =
        setting("agents", buildJsonObject { put(harnessId, buildJsonObject { put("uninstalled", false) }) })

    fun uninstalled(harnessId: String): HostSettingsPatch =
        setting(
            "agents",
            buildJsonObject {
                put(harnessId, buildJsonObject {
                    put("uninstalled", true)
                    put("enabled", false)
                })
            },
        )

    /** Writable remotely: updates the computer display name. */
    fun hostName(name: String?): HostSettingsPatch = remote(buildJsonObject { put("name", name?.let { JsonPrimitive(it) } ?: JsonNull) })

    /** Writable remotely: updates official relay regions (null switches back to automatic). */
    fun relayRegions(regions: List<String>?): HostSettingsPatch = remote(
        buildJsonObject {
            put(
                "relayRegions",
                regions?.let { list -> JsonArray(list.map { JsonPrimitive(it) }) } ?: JsonNull,
            )
        },
    )

    /** Writable remotely when host supports remoteDataControl. */
    fun allowUserForwards(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("allowUserForwards", on) })

    /** Writable remotely when host supports remoteDataControl. */
    fun allowLanForwards(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("allowLanForwards", on) })

    /** Writable remotely when host supports remoteDataControl. */
    fun inboxRequireConfirm(on: Boolean): HostSettingsPatch = remote(
        buildJsonObject {
            put("inbox", buildJsonObject { put("requireConfirm", on) })
        },
    )

    // Protected host-only remote settings (rejected with `forbidden` over paired-device RPC on current hosts).
    fun remoteAccess(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("enabled", on) })
    fun terminal(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("terminal", on) })
    fun relay(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("relay", on) })
    fun ownRelayEnabled(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("ownRelayEnabled", on) })
    fun relay(choice: HostSettings.RelayChoice): HostSettingsPatch = remote(buildJsonObject { put("relay", choice.rawValue) })
    fun discoverable(on: Boolean): HostSettingsPatch = remote(buildJsonObject { put("discoverable", on) })
    fun preventSleep(mode: String): HostSettingsPatch = remote(buildJsonObject { put("preventSleep", mode) })
    fun directEnabled(on: Boolean): HostSettingsPatch = direct(buildJsonObject { put("enabled", on) })
    fun directWeb(on: Boolean): HostSettingsPatch = direct(buildJsonObject { put("web", on) })
    fun directPort(port: Int): HostSettingsPatch = direct(buildJsonObject { put("port", port) })
    fun directAddresses(addresses: List<DirectAddress>): HostSettingsPatch =
        direct(
            buildJsonObject {
                put(
                    "addresses",
                    JsonArray(
                        addresses.map { addr ->
                            buildJsonObject {
                                put("host", addr.host)
                                put("port", addr.port)
                            }
                        },
                    ),
                )
            },
        )

    private fun remote(value: JsonObject): HostSettingsPatch = setting("remote", value)

    private fun direct(value: JsonObject): HostSettingsPatch {
        val current = (json["remote"] as? JsonObject)?.get("direct") as? JsonObject ?: JsonObject(emptyMap())
        return setting("remote", buildJsonObject { put("direct", current.mergingChanges(value)) })
    }
}

// ============================================================================
// 远程访问、配对设备、中继状态与主机更新
// ============================================================================

/** 已配对可连接该主机的设备信息。 */
@Serializable
data class PairedDevice(
    val id: String,
    val name: String,
    /** `ios`、`android`、`web` 或 `desktop`。 */
    val kind: String,
    val platform: String,
    val model: String = "",
    val addedAt: Double = 0.0,
    val lastConnectedAt: Double? = null,
    /** 该设备最近一次 hello 上报的 Kettu 账号 ID；旧版主机或未登录为 null。 */
    val account: String? = null,
)

/** 主机局域网直连监听状态。 */
sealed class DirectStatus {
    data object Off : DirectStatus()
    data class Listening(val port: Int, val addresses: List<DirectAddress>) : DirectStatus()
    /** 原因：`port_in_use`、`not_permitted` 或 `other`。 */
    data class Failed(val port: Int, val reason: String) : DirectStatus()
}

/** 单个中继节点的连接状态。 */
data class RelayLink(
    /** `connecting`、`connected`、`retrying`、`conflict` 或 `refused`。 */
    val state: String,
    val error: String? = null,
)

/** Connection state of one relay region entry reported by the host. */
data class RelayRegionStatus(
    val id: String,
    val url: String,
    val connection: RelayLink,
    val name: String? = null,
    val names: Map<String, String> = emptyMap(),
    val rtt: Int? = null,
) {
    /**
     * Resolves the host-reported localized region label for [languageTag], falling back to [name].
     * Returns null when the host omitted both localized labels and a fallback display name.
     */
    fun localizedName(languageTag: String = java.util.Locale.getDefault().toLanguageTag()): String? {
        val fallback = name?.trim()?.takeIf { it.isNotEmpty() }
        if (fallback == null && names.isEmpty()) return null
        val resolved = sh.kettu.kit.remote.RelayRegions.localizedName(
            fallback = fallback ?: "",
            names = names,
            languageTag = languageTag,
        ).trim()
        return resolved.takeIf { it.isNotEmpty() }
    }
}

/** Overall official relay state reported by the host. */
sealed class RelayReport {
    data object Off : RelayReport()
    data object SignedOut : RelayReport()
    data class On(
        val relays: List<RelayRegionStatus>,
        val available: List<RelayRegionStatus> = emptyList(),
    ) : RelayReport()

    /** 汇总后的单一状态标识。 */
    val summary: String
        get() = when (this) {
            Off -> "off"
            SignedOut -> "signed_out"
            is On -> {
                val states = relays.map { it.connection.state }
                when {
                    "connected" in states -> "connected"
                    "conflict" in states -> "conflict"
                    states.any { it == "retrying" || it == "refused" } -> "failed"
                    else -> "connecting"
                }
            }
        }
}

/** Own relay runtime report, with independent control link status on dual-relay hosts. */
data class OwnRelayReport(
    val url: String,
    val pinned: Boolean = false,
    val version: String? = null,
    val rtt: Int? = null,
    val web: Boolean = false,
    val keyEnd: String? = null,
    val connection: RelayLink? = null,
) {
    companion object {
        fun fromJson(json: JsonElement?): OwnRelayReport? {
            val obj = json as? JsonObject ?: return null
            val url = obj.str("url") ?: return null
            val connObj = obj["connection"] as? JsonObject
            val connection = connObj?.str("state")?.let { state ->
                RelayLink(state = state, error = connObj.str("error"))
            }
            return OwnRelayReport(
                url = url,
                pinned = obj.bool("pinned") ?: false,
                version = obj.str("version"),
                rtt = obj.double("rtt")?.let { round(it).toInt() },
                web = obj.bool("web") ?: false,
                keyEnd = obj.str("keyEnd"),
                connection = connection,
            )
        }
    }
}

/** 自建中继连通性校验失败原因。 */
enum class OwnRelayProblem(val rawValue: String) {
    ADDRESS("address"),
    KETTU("kettu"),
    HTTP("http"),
    KEY("key"),
    UNREACHABLE("unreachable"),
    CERTIFICATE("certificate"),
    NOT_KETTU("not_kettu"),
    PROTOCOL("protocol"),
    NO_ACCESS_KEY("no_access_key"),
    KEY_REFUSED("key_refused"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): OwnRelayProblem =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

/** 校验自建中继的返回结果。 */
sealed class OwnRelayCheck {
    data class Ok(val url: String, val pin: String?, val version: String?) : OwnRelayCheck()
    data class Failed(val problem: OwnRelayProblem) : OwnRelayCheck()
}

/** 主机远程访问整体状态。 */
@Serializable(with = RemoteAccessStatusSerializer::class)
data class RemoteAccessStatus(
    /** `off`、`starting`、`on` 或 `failed`。 */
    val state: String,
    val hostName: String,
    val systemName: String,
    val devices: List<PairedDevice> = emptyList(),
    val online: List<String> = emptyList(),
    val plainTextKey: Boolean = false,
    val service: Boolean = false,
    val direct: DirectStatus = DirectStatus.Off,
    val relay: RelayReport? = null,
    val ownRelay: OwnRelayReport? = null,
    /** 主机当前登录的 Kettu 账号 ID；未登录或旧主机为 null。 */
    val account: String? = null,
    /** 主机已保存的自建中继密钥末尾字符（即便当前切到其他中继模式也会保留）。 */
    val ownRelayKeyEnd: String? = null,
) {
    /** Returns whether [device] belongs to a different Kettu account than this host. */
    fun isOtherAccount(device: PairedDevice): Boolean {
        val mine = account ?: return false
        val theirs = device.account ?: return false
        return mine != theirs
    }

    /**
     * Returns paired devices on the same account that are currently offline, excluding
     * [excludingDeviceId] when provided.
     */
    fun offlinePairedDevices(excludingDeviceId: String? = null): List<PairedDevice> {
        val onlineIds = online.toHashSet()
        return devices.filter { device ->
            device.id != excludingDeviceId && !isOtherAccount(device) && device.id !in onlineIds
        }
    }
}

/**
 * Evaluates whether turning off one relay on a dual-relay host risks stranding offline paired
 * devices that have not yet synced the alternate relay route.
 */
data class RelayDisableWarning(
    val target: Target,
    val offlineDevices: List<PairedDevice>,
) {
    /** Which relay is about to be turned off on a dual-relay host. */
    enum class Target {
        OFFICIAL,
        OWN,
    }

    companion object {
        /**
         * Returns a warning when both official and own relays are currently enabled and at least
         * one same-account paired device (excluding [excludingDeviceId]) is offline.
         */
        fun evaluate(
            target: Target,
            officialEnabled: Boolean,
            ownEnabled: Boolean,
            status: RemoteAccessStatus,
            excludingDeviceId: String? = null,
        ): RelayDisableWarning? {
            if (!officialEnabled || !ownEnabled) return null
            val offline = status.offlinePairedDevices(excludingDeviceId)
            if (offline.isEmpty()) return null
            return RelayDisableWarning(target = target, offlineDevices = offline)
        }
    }
}

/** Convenience entry point mirroring Desktop/iOS/HarmonyOS `evaluateRelayDisableWarning`. */
fun evaluateRelayDisableWarning(
    target: RelayDisableWarning.Target,
    officialEnabled: Boolean,
    ownEnabled: Boolean,
    status: RemoteAccessStatus,
    excludingDeviceId: String? = null,
): RelayDisableWarning? = RelayDisableWarning.evaluate(
    target = target,
    officialEnabled = officialEnabled,
    ownEnabled = ownEnabled,
    status = status,
    excludingDeviceId = excludingDeviceId,
)

private object RemoteAccessStatusSerializer : KSerializer<RemoteAccessStatus> {
    override val descriptor = buildClassSerialDescriptor("RemoteAccessStatus")
    override fun serialize(encoder: Encoder, value: RemoteAccessStatus) {
        throw SerializationException("RemoteAccessStatus 仅用于从主机解码")
    }

    override fun deserialize(decoder: Decoder): RemoteAccessStatus {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("RemoteAccessStatus 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("RemoteAccessStatus 必须是 JSON 对象")
        val state = obj.str("state") ?: throw SerializationException("缺少 state")
        val hostName = obj.str("hostName") ?: throw SerializationException("缺少 hostName")
        val systemName = obj.str("systemName") ?: hostName
        val devices = obj["devices"]?.let { ModelJson.decodeFromJsonElement<List<PairedDevice>>(it) } ?: emptyList()
        val online = obj["online"]?.let { ModelJson.decodeFromJsonElement<List<String>>(it) } ?: emptyList()
        val plainTextKey = obj.bool("plainTextKey") ?: false
        val service = obj.bool("service") ?: false

        val directObj = obj["direct"] as? JsonObject
        val direct = when (directObj?.str("state")) {
            "listening" -> DirectStatus.Listening(
                port = directObj.int("port") ?: 0,
                addresses = (directObj["addresses"] as? JsonArray)
                    ?.mapNotNull { DirectAddress.fromJson(it) }
                    ?: emptyList(),
            )
            "failed" -> DirectStatus.Failed(
                port = directObj.int("port") ?: 0,
                reason = directObj.str("reason") ?: "other",
            )
            else -> DirectStatus.Off
        }

        val relayObj = obj["relay"] as? JsonObject
        val ownRelay: OwnRelayReport? = OwnRelayReport.fromJson(relayObj?.get("own"))
        val relay = when (relayObj?.str("state")) {
            "off" -> RelayReport.Off
            "signed_out" -> RelayReport.SignedOut
            "on" -> {
                fun parseRegionList(array: JsonArray?, requireConnection: Boolean): List<RelayRegionStatus> =
                    array?.mapNotNull { item ->
                        val itemObj = item as? JsonObject ?: return@mapNotNull null
                        val id = itemObj.str("id") ?: return@mapNotNull null
                        val conn = itemObj["connection"] as? JsonObject
                        val connState = conn?.str("state")
                        if (requireConnection && connState == null) return@mapNotNull null
                        val localizedNames = LinkedHashMap<String, String>()
                        val rawNames = itemObj["names"] as? JsonObject
                        if (rawNames != null) {
                            for ((locale, value) in rawNames) {
                                val label = (value as? JsonPrimitive)?.takeIf { it.isString }?.content
                                if (locale.isNotBlank() && !label.isNullOrBlank()) {
                                    localizedNames[locale] = label
                                }
                            }
                        }
                        RelayRegionStatus(
                            id = id,
                            url = itemObj.str("url") ?: "",
                            connection = RelayLink(state = connState ?: "off", error = conn?.str("error")),
                            name = itemObj.str("name")?.takeIf { it.isNotBlank() },
                            names = localizedNames,
                            rtt = itemObj.double("rtt")?.let { round(it).toInt() },
                        )
                    } ?: emptyList()

                val list = parseRegionList(relayObj["relays"] as? JsonArray, requireConnection = true)
                val available = parseRegionList(relayObj["available"] as? JsonArray, requireConnection = false)
                RelayReport.On(relays = list, available = available)
            }
            else -> null
        }

        val account = obj.str("account")
        val ownRelayKeyEnd = obj.str("ownRelayKeyEnd") ?: ownRelay?.keyEnd

        return RemoteAccessStatus(
            state = state,
            hostName = hostName,
            systemName = systemName,
            devices = devices,
            online = online,
            plainTextKey = plainTextKey,
            service = service,
            direct = direct,
            relay = relay,
            ownRelay = ownRelay,
            account = account,
            ownRelayKeyEnd = ownRelayKeyEnd,
        )
    }
}

/** 设备在主机上的审计活动记录（不含对话正文）。 */
@Serializable
data class DeviceActivity(
    val at: Double,
    val kind: String,
    val from: String? = null,
    val to: String? = null,
    val by: String? = null,
    val title: String? = null,
    val sessionId: String? = null,
    val projectPath: String? = null,
)

/** 正在请求配对的新设备信息。 */
@Serializable
data class PairingRequest(
    val name: String,
    val model: String = "",
    val kind: String,
    val platform: String = "",
    val known: Boolean = false,
)

/** Real-time progress state of a host-side pairing code. */
sealed class HostPairing {
    data class Waiting(val link: String, val expiresAt: Double) : HostPairing()
    /**
     * Waiting for the host owner to confirm a connecting device.
     * [code] holds the optional 6-digit verification code derived from the Noise IKpsk1 handshake.
     */
    data class Confirm(val device: PairingRequest, val code: String? = null) : HostPairing()
    data class Added(val device: PairedDevice) : HostPairing()
    /** `expired`, `attempts`, `rejected`, `closed`, `replaced`, or `stopped`. */
    data class Void(val reason: String) : HostPairing()

    companion object {
        fun fromJson(json: JsonElement?): HostPairing? {
            val obj = json as? JsonObject ?: return null
            return when (obj.str("state")) {
                "waiting" -> {
                    val link = obj.str("link") ?: return null
                    val expiresAt = obj.double("expiresAt") ?: return null
                    Waiting(link, expiresAt)
                }
                "confirm" -> {
                    val dev = obj["device"]?.let { runCatching { ModelJson.decodeFromJsonElement<PairingRequest>(it) }.getOrNull() }
                        ?: return null
                    val code = obj.str("code")?.takeIf { it.length == 6 && it.all(Char::isDigit) }
                    Confirm(dev, code = code)
                }
                "added" -> {
                    val dev = obj["device"]?.let { runCatching { ModelJson.decodeFromJsonElement<PairedDevice>(it) }.getOrNull() }
                        ?: return null
                    Added(dev)
                }
                "void" -> {
                    val reason = obj.str("reason") ?: return null
                    Void(reason)
                }
                else -> null
            }
        }
    }
}

/**
 * Details of a waiting same-account discovery request: asking device metadata, 6-digit code,
 * lifecycle timestamps, whether the asking device has confirmed the code, and optional group metadata.
 */
data class DiscoveryConfirm(
    val device: PairingRequest,
    val code: String,
    /** Unix timestamp in milliseconds when the request started. */
    val startedAt: Double,
    /** Unix timestamp in milliseconds when the request expires. */
    val expiresAt: Double,
    /** Whether the asking device's user has confirmed the 6-digit code. */
    val deviceConfirmed: Boolean,
    /** Exchange transcript used to derive a multi-host group code; null if omitted. */
    val transcript: DiscoveryTranscript? = null,
    /** Multi-host batch metadata when the asking device connects to multiple hosts at once. */
    val group: PairGroup? = null,
) {
    companion object {
        private fun isSixAsciiDigits(text: String): Boolean =
            text.length == 6 && text.all { it in '0'..'9' }

        fun fromJson(json: JsonElement?): DiscoveryConfirm? {
            val obj = json as? JsonObject ?: return null
            val device = obj["device"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<PairingRequest>(it) }.getOrNull() }
                ?: return null
            val code = obj.str("code")?.takeIf(::isSixAsciiDigits) ?: return null
            val startedAt = obj.double("startedAt")?.takeIf { it.isFinite() } ?: return null
            val expiresAt = obj.double("expiresAt")?.takeIf { it.isFinite() } ?: return null
            return DiscoveryConfirm(
                device = device,
                code = code,
                startedAt = startedAt,
                expiresAt = expiresAt,
                deviceConfirmed = obj.bool("deviceConfirmed") ?: false,
                transcript = DiscoveryTranscript.fromJson(obj["transcript"]),
                group = PairGroup.fromJson(obj["group"]),
            )
        }
    }
}

/**
 * Same-account discovery request lifecycle event broadcast by a host (`remote.discovery`)
 * or fetched on connect (`remote.pendingDiscovery`).
 */
data class DiscoveryRequestEvent(
    val requestId: Int,
    val state: State,
) {
    sealed class State {
        data class Confirm(val confirm: DiscoveryConfirm) : State()

        /**
         * Request ended with [reason] (`added`, `rejected`, `cancelled`, `expired`, or `stopped`).
         * [answeredOn] names the paired device whose answer counted, or null when answered on the host.
         */
        data class Closed(val reason: String, val answeredOn: String? = null) : State()
    }

    val confirm: DiscoveryConfirm?
        get() = (state as? State.Confirm)?.confirm

    companion object {
        fun fromJson(json: JsonElement?): DiscoveryRequestEvent? {
            val obj = json as? JsonObject ?: return null
            val requestId = obj.int("requestId")?.takeIf { it >= 1 } ?: return null
            val request = obj.obj("request") ?: return null
            return when (request.str("state")) {
                "confirm" -> {
                    val confirm = DiscoveryConfirm.fromJson(request) ?: return null
                    DiscoveryRequestEvent(requestId = requestId, state = State.Confirm(confirm))
                }
                "closed" -> {
                    val reason = request.str("reason")?.takeIf { it.isNotEmpty() } ?: return null
                    val answeredOn = request.str("answeredOn")?.takeIf { it.isNotEmpty() }
                    DiscoveryRequestEvent(
                        requestId = requestId,
                        state = State.Closed(reason = reason, answeredOn = answeredOn),
                    )
                }
                else -> null
            }
        }
    }
}

/** How a new device joined a host. */
enum class JoinedVia(val rawValue: String) {
    CODE("code"),
    ACCOUNT("account"),
    SSH("ssh"),
    REVERSE("reverse");

    companion object {
        fun fromRaw(raw: String?): JoinedVia? = entries.firstOrNull { it.rawValue == raw }
    }
}

/** Information about a device that joined a host, broadcast in `remote.deviceJoined`. */
data class JoinedDevice(
    val id: String,
    val name: String,
    val platform: String? = null,
    val via: JoinedVia? = null,
) {
    companion object {
        fun fromJson(json: JsonElement?): JoinedDevice? {
            val obj = json as? JsonObject ?: return null
            val device = obj.obj("device") ?: return null
            val id = device.str("id")?.takeIf { it.isNotEmpty() } ?: return null
            val name = device.str("name")?.takeIf { it.isNotEmpty() } ?: return null
            return JoinedDevice(
                id = id,
                name = name,
                platform = device.str("platform")?.takeIf { it.isNotEmpty() },
                via = JoinedVia.fromRaw(obj.str("via")),
            )
        }
    }
}

/** Basic host identity and capability flags reported by `host.info`. */
@Serializable
data class HostDetails(
    val name: String,
    val version: String,
    val system: String,
    val sharing: Boolean = false,
    val updates: Boolean = false,
    /** Whether the host supports the full remote update lifecycle and `updates.confirm` flow. */
    val remoteUpdateFlow: Boolean? = null,
    val remoteSwitch: Boolean = false,
    val remoteReset: Boolean = false,
    val ownRelay: Boolean? = null,
    val dualRelay: Boolean? = null,
    val relayMeasure: Boolean? = null,
    /** Whether the host supports `paths.drives`; absent from older hosts. */
    val drives: Boolean? = null,
    /** Whether the host reports computer use state (`computer.status` and read-only `computerUse` settings). */
    val computerUse: Boolean? = null,
    /** The host's log folder path; absent from older hosts or hosts without file logs. */
    val logsPath: String? = null,
    /** Whether the host supports `diagnostics.*` RPCs, `diagnostics.verboseUntil`, and `diagnostics.changed` events. */
    val diagnostics: Boolean? = null,
    /** Whether the host unlocks remote file/tunnel/inbox control (`file.read`, `file.archive`, `fs.*`, `forwards.*`, `inbox.status`). */
    val remoteDataControl: Boolean? = null,
    /** Whether the host supports remote E2EE Cloud Sync management (`sync.*`). */
    val configSync: Boolean? = null,
)

/** 远程更新时机确认可选动作，与主机端 `UpdateConfirmationAction` 协议严格一致。 */
enum class UpdateConfirmationAction(val rawValue: String) {
    /** 立即重启以安装更新。 */
    NOW("now"),

    /** 等待正在运行的会话与终端命令完成后再重启。 */
    WHEN_IDLE("whenIdle"),

    /** 取消本次更新或重启。 */
    CANCEL("cancel"),
    ;

    companion object {
        fun fromRaw(raw: String?): UpdateConfirmationAction? = when (raw) {
            "now" -> NOW
            "whenIdle" -> WHEN_IDLE
            "cancel" -> CANCEL
            else -> null
        }
    }
}

/** 主机应用更新器状态，覆盖旧版主机基础状态与新版主机完整远程更新生命周期。 */
@Serializable(with = HostUpdateStatusSerializer::class)
data class HostUpdateStatus(
    val state: State,
    /** 当前运行的版本号。 */
    val current: String,
    /** `install` 或 `link`。 */
    val mode: String = "install",
    /** 应用是否运行在只读卷上（仅 macOS install 模式需先移入应用程序文件夹）。 */
    val readOnly: Boolean = false,
    /** 更新后首次启动时记录的升级前旧版本号。 */
    val updatedFrom: String? = null,
    val dismissed: String? = null,
    /** 当前下载是否由用户手动触发（下载完毕后将自动发起重启安装）。 */
    val manual: Boolean = false,
    /** 等待任务空闲后自动重启时的剩余活跃工作计数。 */
    val restartWhenIdle: RestartWhenIdle? = null,
    /** 新版主机上报的统一生命周期阶段；旧版主机缺省。 */
    val phase: Phase? = null,
    /** 当前活跃或最近结束的更新/重启请求 ID。 */
    val requestId: String? = null,
    /** 当前或最近一次更新操作的发起者。 */
    val initiator: Initiator? = null,
    /** 等待用户选择更新时机时的确认请求详情。 */
    val confirmation: ConfirmationRequest? = null,
    /** 等待主机端系统确认弹窗（Windows UAC/SmartScreen 或 macOS 授权）时的详情。 */
    val hostConfirmation: HostConfirmation? = null,
    /** 更新或重启流程以取消或失败结束时的结果详情。 */
    val outcome: Outcome? = null,
    /** 下载进度百分比（0–100），非下载阶段为 `null`。 */
    val progress: Double? = null,
    /** 错误是否源于将应用移入应用程序文件夹失败。 */
    val moveFailed: Boolean = false,
    /** 错误是否源于仅用 GitHub 源且无法连接 GitHub。 */
    val githubUnreachable: Boolean = false,
    /** 正在下载的新版本所替换的已就绪旧版本号。 */
    val replaces: String? = null,
) {
    sealed class State {
        data class Off(val reason: String) : State()
        data class Idle(val checkedAt: Double?) : State()
        data object Checking : State()
        data class Available(val version: String, val mode: String, val downloadUrl: String?) : State()
        data class Moving(val version: String) : State()
        data class Downloading(val version: String, val percent: Double) : State()
        data class Ready(val version: String, val notes: Map<String, List<String>>) : State()
        data class Error(val message: String) : State()
    }

    /** 主机端统一的更新生命周期阶段；对未来新增的未知阶段值以 [Unknown] 兜底容错。 */
    sealed class Phase(val rawValue: String) {
        data object Off : Phase("off")
        data object Idle : Phase("idle")
        data object Checking : Phase("checking")
        data object Available : Phase("available")
        data object Moving : Phase("moving")
        data object Accepted : Phase("accepted")
        data object Downloading : Phase("downloading")
        data object Ready : Phase("ready")
        data object AwaitingConfirmation : Phase("awaiting_confirmation")
        data object WaitingForIdle : Phase("waiting_for_idle")
        data object AwaitingHostConfirmation : Phase("awaiting_host_confirmation")
        data object Restarting : Phase("restarting")
        data object Cancelled : Phase("cancelled")
        data object Failed : Phase("failed")
        data class Unknown(val value: String) : Phase(value)

        companion object {
            fun fromRaw(raw: String): Phase = when (raw) {
                "off" -> Off
                "idle" -> Idle
                "checking" -> Checking
                "available" -> Available
                "moving" -> Moving
                "accepted" -> Accepted
                "downloading" -> Downloading
                "ready" -> Ready
                "awaiting_confirmation" -> AwaitingConfirmation
                "waiting_for_idle" -> WaitingForIdle
                "awaiting_host_confirmation" -> AwaitingHostConfirmation
                "restarting" -> Restarting
                "cancelled" -> Cancelled
                "failed" -> Failed
                else -> Unknown(raw)
            }
        }
    }

    /** 发起当前或最近一次更新操作的来源信息。 */
    data class Initiator(
        val kind: Kind,
        /** 远程发起时对应的配对设备 ID；本地桌面发起时为 `null`。 */
        val deviceId: String? = null,
        /** 远程发起时对应的设备显示名称；本地桌面发起时为 `null`。 */
        val deviceName: String? = null,
    ) {
        sealed class Kind(val rawValue: String) {
            data object Local : Kind("local")
            data object Remote : Kind("remote")
            data class Unknown(val value: String) : Kind(value)

            companion object {
                fun fromRaw(raw: String): Kind = when (raw) {
                    "local" -> Local
                    "remote" -> Remote
                    else -> Unknown(raw)
                }
            }
        }

        /** 判断是否由当前设备发起。 */
        fun isThisDevice(currentDeviceId: String?): Boolean =
            kind == Kind.Remote && !deviceId.isNullOrEmpty() && !currentDeviceId.isNullOrEmpty() && deviceId == currentDeviceId
    }

    /** 阻碍立即无感重启的运行中任务摘要。 */
    data class BusySummary(
        /** 运行中的总会话数（包含活跃轮次、子代理及后台任务）。 */
        val sessions: Int = 0,
        /** 可由 `whenIdle` 等待自然结束的工作会话数（活跃轮次与子代理）。 */
        val waitableSessions: Int = 0,
        /** 正在运行前台命令的终端数。 */
        val terminals: Int = 0,
        /** 桌面端编辑器中存在未保存修改的文件数。 */
        val unsavedFiles: Int = 0,
    )

    /** 主机处于 `awaiting_confirmation` 时等待用户决策的确认请求。 */
    data class ConfirmationRequest(
        val requestId: String,
        val version: String? = null,
        val initiator: Initiator,
        val busy: BusySummary = BusySummary(),
        /** 主机允许本次请求执行的操作列表（仅在可等待且无未保存文件时包含 `whenIdle`）。 */
        val choices: List<UpdateConfirmationAction> = emptyList(),
        /** 请求发出的 Unix 毫秒时间戳。 */
        val requestedAt: Double = 0.0,
    ) {
        /** 是否允许选择“等待空闲后重启”。 */
        val allowsWhenIdle: Boolean get() = UpdateConfirmationAction.WHEN_IDLE in choices

        /** 是否允许选择“立即重启”。 */
        val allowsNow: Boolean get() = UpdateConfirmationAction.NOW in choices

        /** 是否允许选择“取消”。 */
        val allowsCancel: Boolean get() = UpdateConfirmationAction.CANCEL in choices

        /** 只有发起本次远程更新的设备（或电脑桌面本地）可回答该确认请求。 */
        fun canAnswer(deviceId: String?): Boolean = initiator.isThisDevice(deviceId)
    }

    /** 主机处于 `awaiting_host_confirmation` 时等待本机操作系统原生弹窗确认的信息。 */
    data class HostConfirmation(
        /** 主机平台标识（如 `win32`、`darwin`）。 */
        val platform: String,
        val kind: Kind,
        val version: String? = null,
        val initiator: Initiator,
        /** 进入系统确认等待的 Unix 毫秒时间戳。 */
        val startedAt: Double = 0.0,
    ) {
        sealed class Kind(val rawValue: String) {
            /** Windows 系统提权或安全确认（UAC / SmartScreen）。 */
            data object WindowsSystem : Kind("windows_system")

            /** macOS 将应用移入“应用程序”文件夹的管理员授权。 */
            data object MacosAuthorization : Kind("macos_authorization")

            data class Unknown(val value: String) : Kind(value)

            companion object {
                fun fromRaw(raw: String): Kind = when (raw) {
                    "windows_system" -> WindowsSystem
                    "macos_authorization" -> MacosAuthorization
                    else -> Unknown(raw)
                }
            }
        }
    }

    /** 主机处于空闲等待重启阶段时剩余的活跃工作计数。 */
    data class RestartWhenIdle(
        val sessions: Int,
        val terminals: Int = 0,
    ) {
        val total: Int get() = sessions + terminals
    }

    /** 更新或重启流程以取消或失败结束时的终态结果。 */
    data class Outcome(
        val kind: Kind,
        val code: Code,
        val message: String? = null,
        val requestId: String? = null,
        val by: Source? = null,
        val at: Double = 0.0,
    ) {
        sealed class Kind(val rawValue: String) {
            data object Cancelled : Kind("cancelled")
            data object Failed : Kind("failed")
            data class Unknown(val value: String) : Kind(value)

            companion object {
                fun fromRaw(raw: String): Kind = when (raw) {
                    "cancelled" -> Cancelled
                    "failed" -> Failed
                    else -> Unknown(raw)
                }
            }
        }

        sealed class Code(val rawValue: String) {
            data object UserCancelled : Code("user_cancelled")
            data object InitiatorDisconnected : Code("initiator_disconnected")
            data object PermissionRevoked : Code("permission_revoked")
            data object DownloadFailed : Code("download_failed")
            data object CheckFailed : Code("check_failed")
            data object MoveFailed : Code("move_failed")
            data object HostConfirmationCancelled : Code("host_confirmation_cancelled")
            data object HostConfirmationFailed : Code("host_confirmation_failed")
            data object InstallFailed : Code("install_failed")
            data object RestartFailed : Code("restart_failed")
            data object Unsupported : Code("unsupported")
            data class Unknown(val value: String) : Code(value)

            companion object {
                fun fromRaw(raw: String): Code = when (raw) {
                    "user_cancelled" -> UserCancelled
                    "initiator_disconnected" -> InitiatorDisconnected
                    "permission_revoked" -> PermissionRevoked
                    "download_failed" -> DownloadFailed
                    "check_failed" -> CheckFailed
                    "move_failed" -> MoveFailed
                    "host_confirmation_cancelled" -> HostConfirmationCancelled
                    "host_confirmation_failed" -> HostConfirmationFailed
                    "install_failed" -> InstallFailed
                    "restart_failed" -> RestartFailed
                    "unsupported" -> Unsupported
                    else -> Unknown(raw)
                }
            }
        }

        sealed class Source(val rawValue: String) {
            data object Local : Source("local")
            data object Remote : Source("remote")
            data object Host : Source("host")
            data object System : Source("system")
            data class Unknown(val value: String) : Source(value)

            companion object {
                fun fromRaw(raw: String): Source = when (raw) {
                    "local" -> Local
                    "remote" -> Remote
                    "host" -> Host
                    "system" -> System
                    else -> Unknown(raw)
                }
            }
        }
    }

    /** 结合主机显式上报的 `phase` 与底层状态推导出的生效阶段，兼容旧版主机和未来未知阶段。 */
    val effectivePhase: Phase
        get() {
            val explicit = phase
            if (explicit != null) {
                if (explicit is Phase.Unknown) {
                    // 遇到未来新增的未知阶段时，优先识别已知的结构化状态，否则保留 Unknown 供调用方安全回退。
                    if (hostConfirmation != null) return Phase.AwaitingHostConfirmation
                    if (confirmation != null) return Phase.AwaitingConfirmation
                    if (restartWhenIdle != null) return Phase.WaitingForIdle
                    return explicit
                }
                return explicit
            }
            if (state is State.Off) return Phase.Off
            if (hostConfirmation != null) return Phase.AwaitingHostConfirmation
            if (confirmation != null) return Phase.AwaitingConfirmation
            if (restartWhenIdle != null) return Phase.WaitingForIdle
            val settled = outcome
            if (settled != null) {
                return if (settled.kind == Outcome.Kind.Failed) Phase.Failed else Phase.Cancelled
            }
            return when (state) {
                is State.Off -> Phase.Off
                is State.Idle -> Phase.Idle
                is State.Checking -> Phase.Checking
                is State.Available -> Phase.Available
                is State.Moving -> Phase.Moving
                is State.Downloading -> Phase.Downloading
                is State.Ready -> Phase.Ready
                is State.Error -> Phase.Failed
            }
        }

    /** 目标更新版本号（若当前存在可用、下载中、就绪、移动中或待确认的版本）。 */
    val targetVersion: String?
        get() {
            confirmation?.version?.takeIf { it.isNotEmpty() }?.let { return it }
            hostConfirmation?.version?.takeIf { it.isNotEmpty() }?.let { return it }
            return when (val st = state) {
                is State.Available -> st.version.takeIf { it.isNotEmpty() }
                is State.Moving -> st.version.takeIf { it.isNotEmpty() }
                is State.Downloading -> st.version.takeIf { it.isNotEmpty() }
                is State.Ready -> st.version.takeIf { it.isNotEmpty() }
                else -> null
            }
        }

    /** 当前下载进度（0–100），非下载状态时返回 `null`。 */
    val downloadPercent: Double?
        get() {
            if (progress != null && progress.isFinite()) return progress.coerceIn(0.0, 100.0)
            val st = state as? State.Downloading ?: return null
            return if (st.percent.isFinite()) st.percent.coerceIn(0.0, 100.0) else 0.0
        }

    /** 当前设备是否有权取消进行中的下载、确认请求或空闲等待，校验规则与主机端 `host-admin.ts` 一致。 */
    fun canCancel(deviceId: String?): Boolean {
        if (state is State.Downloading) return true
        val pendingConfirm = confirmation
        if (pendingConfirm != null) return pendingConfirm.canAnswer(deviceId)
        if (restartWhenIdle != null) {
            val owner = initiator
            if (owner != null && owner.kind == Initiator.Kind.Remote) {
                return owner.isThisDevice(deviceId)
            }
            return true
        }
        return false
    }
}

private object HostUpdateStatusSerializer : KSerializer<HostUpdateStatus> {
    override val descriptor = buildClassSerialDescriptor("HostUpdateStatus")
    override fun serialize(encoder: Encoder, value: HostUpdateStatus) {
        throw SerializationException("HostUpdateStatus 仅用于从主机解码")
    }

    override fun deserialize(decoder: Decoder): HostUpdateStatus {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("HostUpdateStatus 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("HostUpdateStatus 必须是 JSON 对象")
        val current = obj.str("current") ?: throw SerializationException("缺少 current")
        val mode = obj.str("mode") ?: "install"
        val readOnly = obj.bool("readOnly") == true
        val updatedFrom = obj.str("updatedFrom")
        val dismissed = obj.str("dismissed")
        val restartWhenIdle = obj.obj("restartWhenIdle")?.let { idleObj ->
            val sessions = idleObj.int("sessions") ?: return@let null
            HostUpdateStatus.RestartWhenIdle(
                sessions = sessions,
                terminals = idleObj.int("terminals") ?: 0,
            )
        }
        val phase = obj.str("phase")?.let { HostUpdateStatus.Phase.fromRaw(it) }
        val requestId = obj.str("requestId")
        val initiator = decodeInitiator(obj.obj("initiator"))
        val confirmation = decodeConfirmation(obj.obj("confirmation"))
        val hostConfirmation = decodeHostConfirmation(obj.obj("hostConfirmation"))
        val outcome = decodeOutcome(obj.obj("outcome"))
        val progress = obj.double("progress")

        val stateObj = obj["state"] as? JsonObject ?: JsonObject(emptyMap())
        val manual = stateObj.bool("manual") == true
        val moveFailed = stateObj.bool("move") == true
        val githubUnreachable = stateObj.bool("githubUnreachable") == true
        val replaces = stateObj.str("replaces")
        val version = stateObj.str("version") ?: ""
        val state = when (stateObj.str("kind")) {
            "off" -> HostUpdateStatus.State.Off(stateObj.str("reason") ?: "unsupported")
            "checking" -> HostUpdateStatus.State.Checking
            "available" -> HostUpdateStatus.State.Available(
                version = version,
                mode = stateObj.str("mode") ?: "install",
                downloadUrl = stateObj.str("downloadUrl"),
            )
            "moving" -> HostUpdateStatus.State.Moving(version)
            "downloading" -> HostUpdateStatus.State.Downloading(version, stateObj.double("percent") ?: 0.0)
            "ready" -> HostUpdateStatus.State.Ready(
                version = version,
                notes = stateObj["notes"]
                    ?.let { runCatching { ModelJson.decodeFromJsonElement<Map<String, List<String>>>(it) }.getOrNull() }
                    ?: emptyMap(),
            )
            "error" -> HostUpdateStatus.State.Error(stateObj.str("message") ?: "")
            else -> HostUpdateStatus.State.Idle(stateObj.double("checkedAt"))
        }
        return HostUpdateStatus(
            state = state,
            current = current,
            mode = mode,
            readOnly = readOnly,
            updatedFrom = updatedFrom,
            dismissed = dismissed,
            manual = manual,
            restartWhenIdle = restartWhenIdle,
            phase = phase,
            requestId = requestId,
            initiator = initiator,
            confirmation = confirmation,
            hostConfirmation = hostConfirmation,
            outcome = outcome,
            progress = progress,
            moveFailed = moveFailed,
            githubUnreachable = githubUnreachable,
            replaces = replaces,
        )
    }

    private fun decodeInitiator(obj: JsonObject?): HostUpdateStatus.Initiator? {
        if (obj == null) return null
        val kindName = obj.str("kind") ?: return null
        return HostUpdateStatus.Initiator(
            kind = HostUpdateStatus.Initiator.Kind.fromRaw(kindName),
            deviceId = obj.str("deviceId"),
            deviceName = obj.str("deviceName"),
        )
    }

    private fun decodeBusy(obj: JsonObject?): HostUpdateStatus.BusySummary {
        if (obj == null) return HostUpdateStatus.BusySummary()
        return HostUpdateStatus.BusySummary(
            sessions = obj.int("sessions") ?: 0,
            waitableSessions = obj.int("waitableSessions") ?: 0,
            terminals = obj.int("terminals") ?: 0,
            unsavedFiles = obj.int("unsavedFiles") ?: 0,
        )
    }

    private fun decodeConfirmation(obj: JsonObject?): HostUpdateStatus.ConfirmationRequest? {
        if (obj == null) return null
        val requestId = obj.str("requestId")?.takeIf { it.isNotEmpty() } ?: return null
        val initiator = decodeInitiator(obj.obj("initiator")) ?: return null
        val choices = obj.arr("choices")
            ?.mapNotNull { UpdateConfirmationAction.fromRaw(it.strVal()) }
            ?: emptyList()
        return HostUpdateStatus.ConfirmationRequest(
            requestId = requestId,
            version = obj.str("version"),
            initiator = initiator,
            busy = decodeBusy(obj.obj("busy")),
            choices = choices,
            requestedAt = obj.double("requestedAt") ?: 0.0,
        )
    }

    private fun decodeHostConfirmation(obj: JsonObject?): HostUpdateStatus.HostConfirmation? {
        if (obj == null) return null
        val platform = obj.str("platform") ?: return null
        val kindName = obj.str("kind") ?: return null
        val initiator = decodeInitiator(obj.obj("initiator")) ?: return null
        return HostUpdateStatus.HostConfirmation(
            platform = platform,
            kind = HostUpdateStatus.HostConfirmation.Kind.fromRaw(kindName),
            version = obj.str("version"),
            initiator = initiator,
            startedAt = obj.double("startedAt") ?: 0.0,
        )
    }

    private fun decodeOutcome(obj: JsonObject?): HostUpdateStatus.Outcome? {
        if (obj == null) return null
        val kindName = obj.str("kind") ?: return null
        val codeName = obj.str("code") ?: return null
        return HostUpdateStatus.Outcome(
            kind = HostUpdateStatus.Outcome.Kind.fromRaw(kindName),
            code = HostUpdateStatus.Outcome.Code.fromRaw(codeName),
            message = obj.str("message"),
            requestId = obj.str("requestId"),
            by = obj.str("by")?.let { HostUpdateStatus.Outcome.Source.fromRaw(it) },
            at = obj.double("at") ?: 0.0,
        )
    }
}

/** `paths.complete` 路径补全响应。 */
@Serializable
data class PathCompletion(
    val folder: String,
    val entries: List<Entry> = emptyList(),
    val exact: Exact? = null,
) {
    @Serializable
    data class Entry(
        val name: String,
        /** `folder` 或 `file`。 */
        val kind: String,
        val executable: Boolean = false,
        val repo: Boolean? = null,
    )

    @Serializable
    data class Exact(
        val kind: String,
        val executable: Boolean = false,
    )
}

// ============================================================================
// Remote Host Diagnostics & Debug Mode
// ============================================================================

/** Steps to reproduce being recorded on the host, in Unix milliseconds. */
@Serializable
data class ReportRecording(
    val startedAt: Double,
    val endsAt: Double,
) {
    /** Formats elapsed recording time as `m:ss`, clamped to `0:00` if clocks differ. */
    fun elapsedText(nowMs: Double): String {
        val elapsedMs = nowMs - startedAt
        val totalSeconds = if (elapsedMs.isFinite()) max(0, floor(elapsedMs / 1000.0).toInt()) else 0
        val minutes = totalSeconds / 60
        val seconds = totalSeconds % 60
        return "$minutes:${if (seconds < 10) "0" else ""}$seconds"
    }
}

/** A finished recording's time span in Unix milliseconds, matching a `span` report range. */
@Serializable
data class RecordedSpan(
    val from: Double,
    val to: Double,
)

/** A debug run's open local ports on the host, as reported in diagnostics status. */
@Serializable(with = HostDebugStatusSerializer::class)
data class HostDebugStatus(
    val on: Boolean = false,
    val cdp: CDP? = null,
    val inspectors: List<Inspector> = emptyList(),
    val file: String? = null,
) {
    /** The renderer's Chrome DevTools Protocol port, pipe, failure, or null until known. */
    sealed class CDP {
        data class Port(val port: Int) : CDP()
        data object Pipe : CDP()
        data object Failed : CDP()
    }

    /** One process's Node.js inspector listening on 127.0.0.1. */
    @Serializable
    data class Inspector(
        val name: String,
        val url: String,
    ) {
        val id: String get() = name
    }

    /** Loopback address when [cdp] is a numeric port; null otherwise. */
    val cdpAddress: String?
        get() = (cdp as? CDP.Port)?.let { "127.0.0.1:${it.port}" }

    companion object {
        val OFF = HostDebugStatus()
    }
}

private object HostDebugStatusSerializer : KSerializer<HostDebugStatus> {
    override val descriptor = buildClassSerialDescriptor("HostDebugStatus")

    override fun serialize(encoder: Encoder, value: HostDebugStatus) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("HostDebugStatus only supports JSON encoding")
        val obj = buildJsonObject {
            put("on", value.on)
            when (val cdp = value.cdp) {
                is HostDebugStatus.CDP.Port -> put("cdp", cdp.port)
                HostDebugStatus.CDP.Pipe -> put("cdp", "pipe")
                HostDebugStatus.CDP.Failed -> put("cdp", "failed")
                null -> put("cdp", JsonNull)
            }
            put("inspectors", ModelJson.encodeToJsonElement(value.inspectors))
            put("file", value.file?.let { JsonPrimitive(it) } ?: JsonNull)
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): HostDebugStatus {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("HostDebugStatus only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("HostDebugStatus must be a JSON object")
        val on = obj.bool("on") ?: throw SerializationException("HostDebugStatus missing on")
        val cdpEl = obj["cdp"]
        val cdp: HostDebugStatus.CDP? = when {
            cdpEl == null || cdpEl is JsonNull -> null
            cdpEl is JsonPrimitive && !cdpEl.isString -> {
                val rawNum = cdpEl.content.toDoubleOrNull()
                if (rawNum != null && rawNum.isFinite() && rawNum == floor(rawNum) && rawNum in Int.MIN_VALUE.toDouble()..Int.MAX_VALUE.toDouble()) {
                    HostDebugStatus.CDP.Port(rawNum.toInt())
                } else {
                    null
                }
            }
            cdpEl is JsonPrimitive && cdpEl.isString -> when (cdpEl.content) {
                "pipe" -> HostDebugStatus.CDP.Pipe
                "failed" -> HostDebugStatus.CDP.Failed
                else -> null
            }
            else -> null
        }
        val inspectors = obj["inspectors"]
            ?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<HostDebugStatus.Inspector>>(it) }.getOrNull() }
            ?: emptyList()
        val file = obj.str("file")
        return HostDebugStatus(on = on, cdp = cdp, inspectors = inspectors, file = file)
    }
}

/**
 * The host's live diagnostics state and which diagnostics actions this host supports. Turning
 * debug mode on stays strictly local on the host computer itself and is never exposed remotely.
 */
@Serializable(with = HostDiagnosticsStatusSerializer::class)
data class HostDiagnosticsStatus(
    val recording: ReportRecording? = null,
    val debug: HostDebugStatus = HostDebugStatus.OFF,
    val canRecord: Boolean = false,
    val canClearVerbose: Boolean = false,
    val canRestartNormally: Boolean = false,
) {
    /** Whether the DevTools Protocol row should appear when debug mode is on. */
    val showsCDP: Boolean get() = debug.cdp != null || canRestartNormally

    /** Whether the debug ports list has any rows to show. */
    val showsDebugPorts: Boolean get() = debug.on && (showsCDP || debug.inspectors.isNotEmpty())
}

private object HostDiagnosticsStatusSerializer : KSerializer<HostDiagnosticsStatus> {
    override val descriptor = buildClassSerialDescriptor("HostDiagnosticsStatus")

    override fun serialize(encoder: Encoder, value: HostDiagnosticsStatus) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("HostDiagnosticsStatus only supports JSON encoding")
        val obj = buildJsonObject {
            put("recording", value.recording?.let { ModelJson.encodeToJsonElement(it) } ?: JsonNull)
            put("debug", ModelJson.encodeToJsonElement(value.debug))
            put("canRecord", value.canRecord)
            put("canClearVerbose", value.canClearVerbose)
            put("canRestartNormally", value.canRestartNormally)
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): HostDiagnosticsStatus {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("HostDiagnosticsStatus only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("HostDiagnosticsStatus must be a JSON object")
        val debugEl = obj["debug"] ?: throw SerializationException("HostDiagnosticsStatus missing debug")
        val debug = ModelJson.decodeFromJsonElement<HostDebugStatus>(debugEl)
        val canRecord = obj.bool("canRecord") ?: throw SerializationException("HostDiagnosticsStatus missing canRecord")
        val canClearVerbose = obj.bool("canClearVerbose")
            ?: throw SerializationException("HostDiagnosticsStatus missing canClearVerbose")
        val canRestartNormally = obj.bool("canRestartNormally")
            ?: throw SerializationException("HostDiagnosticsStatus missing canRestartNormally")
        val recording = obj["recording"]
            ?.takeIf { it !is JsonNull }
            ?.let { ModelJson.decodeFromJsonElement<ReportRecording>(it) }
        return HostDiagnosticsStatus(
            recording = recording,
            debug = debug,
            canRecord = canRecord,
            canClearVerbose = canClearVerbose,
            canRestartNormally = canRestartNormally,
        )
    }
}

/** Answer to `diagnostics.stopRecording`: updated diagnostics state and the recorded span, if any. */
@Serializable
data class DiagnosticsStopRecordingResult(
    val status: HostDiagnosticsStatus,
    val span: RecordedSpan? = null,
)

/** What a problem report covers: a named range ending now, or the span of a recording. */
sealed class ReportRange {
    data object HOUR : ReportRange()
    data object TODAY : ReportRange()
    data object TWO_DAYS : ReportRange()
    data class Span(val from: Double, val to: Double) : ReportRange()

    val rawValue: String
        get() = when (this) {
            HOUR -> "hour"
            TODAY -> "today"
            TWO_DAYS -> "twoDays"
            is Span -> "span"
        }

    fun toJson(): JsonObject = when (this) {
        HOUR -> buildJsonObject { put("kind", "hour") }
        TODAY -> buildJsonObject { put("kind", "today") }
        TWO_DAYS -> buildJsonObject { put("kind", "twoDays") }
        is Span -> buildJsonObject {
            put("kind", "span")
            put("from", from.roundToLong())
            put("to", to.roundToLong())
        }
    }

    companion object {
        /** Named ranges offered in the problem report form. */
        val namedCases: List<ReportRange> = listOf(HOUR, TODAY, TWO_DAYS)
    }
}

/** 问题报告附加日志开关。 */
enum class ReportExtra(val rawValue: String) {
    TITLES("titles"),
    MESSAGES("messages"),
    VERBOSE("verbose"),
    DUMPS("dumps"),
}

/** 主机打包好的问题报告 ZIP 包。 */
data class DeviceReport(
    val files: List<File>,
    val size: Int,
    val ref: String,
    val zip: ByteArray,
) {
    @Serializable
    data class File(
        val path: String,
        val size: Int,
    )

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is DeviceReport) return false
        return files == other.files && size == other.size && ref == other.ref && zip.contentEquals(other.zip)
    }

    override fun hashCode(): Int {
        var result = files.hashCode()
        result = 31 * result + size
        result = 31 * result + ref.hashCode()
        result = 31 * result + zip.contentHashCode()
        return result
    }
}

/** 构建诊断报告失败异常（`too_large` 或 `failed`）。 */
class ReportNotBuiltException(val reason: String) : Exception("无法生成诊断报告: $reason")

/** 已成功提交的问题报告回执。 */
@Serializable
data class SubmittedReport(
    val id: String,
    val version: String,
    val system: String,
)

/** 提交诊断报告失败异常。 */
class ReportNotSubmittedException(val reason: String) : Exception("提交诊断报告失败: $reason")

/** 主机管理类实时推送事件。 */
sealed class HostAdminEvent {
    data class SettingsChanged(val settings: HostSettings) : HostAdminEvent()
    data class RemoteChanged(val status: RemoteAccessStatus) : HostAdminEvent()
    data class Pairing(val codeId: Int, val pairing: HostPairing) : HostAdminEvent()
    data class Discovery(val event: DiscoveryRequestEvent) : HostAdminEvent()
    data class DeviceJoined(val device: JoinedDevice) : HostAdminEvent()
    data class SharingChanged(val status: SharingStatus) : HostAdminEvent()
    data class UpdatesChanged(val status: HostUpdateStatus) : HostAdminEvent()
    data class DiagnosticsChanged(val status: HostDiagnosticsStatus) : HostAdminEvent()
    data class ForwardsChanged(val status: UserForwardsStatus) : HostAdminEvent()
    data class InboxChanged(val status: HostInboxStatus) : HostAdminEvent()
    data class SyncChanged(val state: HostConfigSyncState) : HostAdminEvent()
    data class ThemesChanged(val themes: HostThemes) : HostAdminEvent()
    data class SshVaultChanged(val snapshot: SshVaultFullSnapshot) : HostAdminEvent()

    companion object {
        fun fromJson(json: JsonObject): HostAdminEvent? = when (json.str("type")) {
            "settings.changed" -> json["settings"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<HostSettings>(it) }.getOrNull() }
                ?.let { SettingsChanged(it) }
            "remote.changed" -> json["status"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<RemoteAccessStatus>(it) }.getOrNull() }
                ?.let { RemoteChanged(it) }
            "remote.pairing" -> {
                val event = json["event"] as? JsonObject ?: return null
                val codeId = event.int("codeId") ?: return null
                val pairing = HostPairing.fromJson(event["pairing"]) ?: return null
                Pairing(codeId, pairing)
            }
            "remote.discovery" -> DiscoveryRequestEvent.fromJson(json["event"])?.let { Discovery(it) }
            "remote.deviceJoined" -> JoinedDevice.fromJson(json)?.let { DeviceJoined(it) }
            "sharing.changed" -> json["status"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<SharingStatus>(it) }.getOrNull() }
                ?.let { SharingChanged(it) }
            "updates.changed" -> json["status"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<HostUpdateStatus>(it) }.getOrNull() }
                ?.let { UpdatesChanged(it) }
            "diagnostics.changed" -> json["status"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<HostDiagnosticsStatus>(it) }.getOrNull() }
                ?.let { DiagnosticsChanged(it) }
            "forwards.changed" -> json["status"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<UserForwardsStatus>(it) }.getOrNull() }
                ?.let { ForwardsChanged(it) }
            "inbox.changed" -> json["status"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<HostInboxStatus>(it) }.getOrNull() }
                ?.let { InboxChanged(it) }
            "sync.changed" -> json["state"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<HostConfigSyncState>(it) }.getOrNull() }
                ?.let { SyncChanged(it) }
            "themes.changed" -> json["themes"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<HostThemes>(it) }.getOrNull() }
                ?.let { ThemesChanged(it) }
            "sshVault.changed" -> json["snapshot"]
                ?.let { runCatching { ModelJson.decodeFromJsonElement<SshVaultFullSnapshot>(it) }.getOrNull() }
                ?.let { SshVaultChanged(it) }
            else -> null
        }
    }
}

// ============================================================================
// Claude Code 专项设置、自动压缩、重置额度与 Harness 环境信息
// ============================================================================

/** Claude Code 用户配置文件中的上下文窗口与缓存时长设置。 */
@Serializable
data class ClaudeSettings(
    val defaultWindow: Int? = null,
    val compact: List<CompactRow> = emptyList(),
    /** `5m` 或 `1h`。 */
    val promptCacheTtl: String? = null,
) {
    @Serializable
    data class CompactRow(
        val model: String,
        val name: String? = null,
        val window: Int? = null,
    )

    companion object {
        val windowSteps = listOf(100_000, 200_000, 300_000, 400_000, 500_000, 750_000, 1_000_000)
        val cacheDurations = listOf("5m", "1h")
    }
}

/** 对 Claude Code 配置文件的单次修改。 */
sealed class ClaudeSettingChange {
    data class AutoCompactWindow(val model: String?, val tokens: Int?) : ClaudeSettingChange()
    data class PromptCacheTtl(val ttl: String?) : ClaudeSettingChange()

    fun toJson(): JsonObject = when (this) {
        is AutoCompactWindow -> buildJsonObject {
            put("setting", "autoCompactWindow")
            put("model", model?.let { JsonPrimitive(it) } ?: JsonNull)
            put("value", tokens?.let { JsonPrimitive(it) } ?: JsonNull)
        }
        is PromptCacheTtl -> buildJsonObject {
            put("setting", "promptCacheTtl")
            put("value", ttl?.let { JsonPrimitive(it) } ?: JsonNull)
        }
    }
}

/** 通用 Harness 自动压缩设置（按原单位读写：`window`、`trigger`、`percent` 或 `reserve`）。 */
@Serializable
data class AutoCompactSettings(
    val unit: String,
    val min: Int,
    val max: Int,
    val all: Int? = null,
    val allOther: String? = null,
    val models: List<Row>? = null,
    val file: String? = null,
) {
    @Serializable
    data class Row(
        val model: String,
        val name: String? = null,
        val value: Int? = null,
        val other: String? = null,
    )

    fun takes(value: Int): Boolean = value in min..max
}

/** 消耗速率重置额度的结果码。 */
@Serializable(with = ResetSpendCodeSerializer::class)
enum class ResetSpendCode(val rawValue: String) {
    RESET("reset"),
    NOTHING_TO_RESET("nothing_to_reset"),
    NO_CREDIT("no_credit"),
    ALREADY_REDEEMED("already_redeemed"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): ResetSpendCode =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object ResetSpendCodeSerializer : KSerializer<ResetSpendCode> {
    override val descriptor = PrimitiveSerialDescriptor("ResetSpendCode", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ResetSpendCode) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ResetSpendCode = ResetSpendCode.fromRaw(decoder.decodeString())
}

/** 可固定用于轻量后台请求的 Agent 条目。 */
@Serializable
data class LightAgent(
    val agentId: String,
    val name: String,
) {
    val id: String get() = agentId
}

/** Agent 起草的问题反馈草稿。 */
@Serializable
data class ReportDraft(
    val draft: String? = null,
    val agent: String? = null,
)

/** 打开“反馈问题”的来源入口。 */
enum class ReportOrigin(val rawValue: String) {
    TURN("turn"),
    ERROR("error"),
    ARTIFACT("artifact"),
    USAGE("usage"),
    HOST("host"),
    CRASH("crash"),
    RECORDING("recording"),
}

/** 主机上 Agent 环境变量解析来源信息。 */
@Serializable
data class EnvironmentInfo(
    /** `pending`、`login-shell`、`inherited` 或 `fallback`。 */
    val source: String,
    val shell: String? = null,
    val resolvedAt: Double? = null,
    val durationMs: Double? = null,
    val warning: String? = null,
    val nodeVersion: String? = null,
)

/** 卸载 Harness 时执行的命令与错误说明。 */
@Serializable
data class HarnessUninstall(
    val command: String? = null,
    val error: String? = null,
)

// ============================================================================
// 主机记忆系统（MemoryTypes.swift）
// ============================================================================

/** Memory storage scope: user-wide global memory, a project directory, or a Bot's own memory. */
sealed class MemoryScope {
    data object Global : MemoryScope()
    data class Project(val path: String) : MemoryScope()
    data class Bot(override val botId: String) : MemoryScope()

    val project: String? get() = (this as? Project)?.path
    open val botId: String? get() = null

    fun toJson(): JsonObject = when (this) {
        Global -> buildJsonObject { put("layer", "global") }
        is Project -> buildJsonObject {
            put("layer", "project")
            put("project", path)
        }
        is Bot -> buildJsonObject {
            put("layer", "bot")
            put("botId", botId)
        }
    }
}

/** 记忆最后一次写入来源（Agent 会话，或两者皆 null 表示用户手写）。 */
@Serializable
data class MemorySource(
    val agentId: String? = null,
    val sessionId: String? = null,
)

/** 单条持久化的 Kettu 记忆。 */
@Serializable
data class MemoryEntry(
    val id: String,
    val title: String,
    val description: String = "",
    val body: String = "",
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val source: MemorySource = MemorySource(),
) {
    /** 创建后是否被再次编辑过（间隔超过 1 分钟）。 */
    val changedSinceWritten: Boolean
        get() = updatedAt - (if (createdAt > 0.0) createdAt else updatedAt) > 60_000.0
}

/** 写入或更新记忆的表单草稿。 */
data class MemoryDraft(
    val title: String,
    val description: String,
    val body: String,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("title", title)
        put("description", description)
        put("body", body)
    }

    companion object {
        const val TITLE_CHARS = 80
        const val DESCRIPTION_CHARS = 200
        const val BODY_CHARS = 8_000
    }
}

/** 记忆页列出的单个项目及其条数。 */
@Serializable
data class MemoryProject(
    val path: String,
    val name: String = "",
    val count: Int = 0,
) {
    val id: String get() = path
    val displayName: String get() = name.ifEmpty { path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\') }
}

/** 记忆总览响应。 */
@Serializable
data class MemoryOverview(
    val enabled: Boolean,
    val global: List<MemoryEntry> = emptyList(),
    val projects: List<MemoryProject> = emptyList(),
    val importable: Int = 0,
)

/** 可从外部 Harness 导入的单条记忆候选。 */
@Serializable
data class MemoryImportEntry(
    val key: String,
    val title: String,
    val description: String = "",
    val aboutUser: Boolean = false,
) {
    val id: String get() = key
}

/** 某个 Agent 在某个项目下的外部记忆源。 */
@Serializable
data class MemoryImportSource(
    val agentId: String,
    val agentName: String = "",
    val project: String,
    val projectName: String = "",
    val entries: List<MemoryImportEntry> = emptyList(),
) {
    val id: String get() = "$agentId\n$project"
    val displayAgentName: String get() = agentName.ifEmpty { agentId }
    val displayProjectName: String get() = projectName.ifEmpty { project.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\') }
}

/** 扫描外部记忆源的结果。 */
@Serializable
data class MemoryImportScan(
    val sources: List<MemoryImportSource> = emptyList(),
) {
    val count: Int get() = sources.sumOf { it.entries.size }
}

/** 执行记忆导入的统计结果。 */
@Serializable
data class MemoryImportResult(
    val imported: Int = 0,
    val skipped: Int = 0,
    val global: Int = 0,
)

/** 主机拒绝记忆操作的原因码。 */
enum class MemoryRefusal(val rawValue: String) {
    SECRET("memory_secret"),
    FULL("memory_full"),
    CHANGED("memory_changed"),
    GONE("memory_gone"),
    OFF("memory_off"),
    NOT_FOUND("memory_not_found"),
    CONFLICT("memory_conflict"),
    INVALID("memory_invalid");

    companion object {
        fun fromRaw(raw: String?): MemoryRefusal? = entries.firstOrNull { it.rawValue == raw }

        fun fromError(error: Throwable): MemoryRefusal? {
            val rpc = error as? HostRpcException ?: return null
            return fromRaw(rpc.reason)
        }
    }
}
