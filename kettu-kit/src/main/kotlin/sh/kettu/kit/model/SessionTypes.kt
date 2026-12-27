package sh.kettu.kit.model

import kotlin.math.roundToLong
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.descriptors.nullable
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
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
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.long
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import java.time.Instant
import java.time.OffsetDateTime
import java.util.Locale
import java.util.UUID

/** 内部宽容 JSON 编解码器：在 KettuJson 基础上开启 coerceInputValues 以兼容旧主机发出的显式 null。 */
internal val ModelJson: Json = Json(KettuJson) {
    coerceInputValues = true
}

/**
 * Saturating JSON integer serializer that accepts 64-bit integers and finite floating-point
 * JSON numbers without failing on 32-bit JVM Int overflow (such as cumulative token counters
 * in long desktop sessions).
 */
internal object FlexibleIntSerializer : KSerializer<Int> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("FlexibleInt", PrimitiveKind.INT)

    override fun serialize(encoder: Encoder, value: Int) {
        encoder.encodeInt(value)
    }

    override fun deserialize(decoder: Decoder): Int {
        val jsonDecoder = decoder as? JsonDecoder ?: return decoder.decodeInt()
        val primitive = jsonDecoder.decodeJsonElement() as? JsonPrimitive
            ?: throw SerializationException("Expected JSON number for FlexibleInt")
        return parseFlexibleInt(primitive)
            ?: throw SerializationException("Expected JSON number for FlexibleInt, got: ${primitive.content}")
    }
}

internal fun parseFlexibleInt(primitive: JsonPrimitive?): Int? {
    if (primitive == null || primitive is JsonNull || primitive.isString) return null
    primitive.longOrNull?.let {
        return it.coerceIn(Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong()).toInt()
    }
    val dbl = primitive.doubleOrNull?.takeIf { it.isFinite() } ?: return null
    return when {
        dbl >= Int.MAX_VALUE.toDouble() -> Int.MAX_VALUE
        dbl <= Int.MIN_VALUE.toDouble() -> Int.MIN_VALUE
        else -> dbl.roundToLong().coerceIn(Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong()).toInt()
    }
}

internal object FlexibleLongSerializer : KSerializer<Long> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("FlexibleLong", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: Long) {
        encoder.encodeLong(value)
    }

    override fun deserialize(decoder: Decoder): Long {
        val jsonDecoder = decoder as? JsonDecoder ?: return decoder.decodeLong()
        val primitive = jsonDecoder.decodeJsonElement() as? JsonPrimitive
            ?: throw SerializationException("Expected JSON number for FlexibleLong")
        return parseFlexibleLong(primitive)
            ?: throw SerializationException("Expected JSON number for FlexibleLong, got: ${primitive.content}")
    }
}

internal fun parseFlexibleLong(primitive: JsonPrimitive?): Long? {
    if (primitive == null || primitive is JsonNull || primitive.isString) return null
    primitive.longOrNull?.let { return it }
    val dbl = primitive.doubleOrNull?.takeIf { it.isFinite() } ?: return null
    return when {
        dbl >= Long.MAX_VALUE.toDouble() -> Long.MAX_VALUE
        dbl <= Long.MIN_VALUE.toDouble() -> Long.MIN_VALUE
        else -> dbl.roundToLong()
    }
}

internal fun JsonElement?.flexInt(key: String): Int? =
    parseFlexibleInt((this as? JsonObject)?.get(key) as? JsonPrimitive)

internal fun JsonElement?.flexLong(key: String): Long? =
    parseFlexibleLong((this as? JsonObject)?.get(key) as? JsonPrimitive)

// ============================================================================
// 主机信息与系统负载（对照 HostInfo.swift / HostLoad.swift）
// ============================================================================

/** 设备主机列表中所保存的一台可达主机。 */
@Serializable
data class HostInfo(
    val id: String,
    val name: String,
    val kind: Kind,
    /** 共享该主机的协作者；用户自己的主机为 null。 */
    val sharedBy: String? = null,
    /** 主机上次上报的操作系统与 Kettu 版本，例如 "macOS 26.1" 与 "0.1.0"。 */
    val system: String? = null,
    val version: String? = null,
    /** 当主机通过用户自建 Relay 而非官方 Relay 连接时的地址；此时无需 Kettu 账号。 */
    val ownRelay: String? = null,
) {
    @Serializable
    enum class Kind {
        @SerialName("laptop") LAPTOP,
        @SerialName("desktop") DESKTOP,
        @SerialName("server") SERVER,
    }
}

/** 主机负载协议常量，与桌面端 `src/shared/host-load.ts` 保持一致。 */
object HostLoadProtocol {
    /** 支持负载读取的主机在 welcome.features 中宣告的特性名。 */
    const val FEATURE: String = "load"
    /** 单次 `host.load.watch` 租约时长（秒）。 */
    const val LEASE_SECONDS: Double = 30.0
    /** 租约到期前提前续约的间隔（秒）。 */
    const val RENEW_SECONDS: Double = LEASE_SECONDS - 10.0
    /** 被观察的主机推送 `host.load` 事件的间隔（秒）。 */
    const val READ_SECONDS: Double = 2.0
    /** 磁盘剩余空间低于 10 GB 显示警告色、低于 2 GB 显示严重告警色（十进制字节）。 */
    const val DISK_WARN_BYTES: Double = 10e9
    const val DISK_CRITICAL_BYTES: Double = 2e9
    /** 使用电池供电时，电量 <= 20% 为警告，<= 10% 为严重告警。 */
    const val BATTERY_WARN_PERCENT: Double = 20.0
    const val BATTERY_CRITICAL_PERCENT: Double = 10.0
}

/** 负载指标相对于阈值的告警级别，用于 UI 颜色区分。 */
enum class LoadLevel {
    OK, WARN, CRITICAL
}

/** 主机电池状态。 */
@Serializable
data class HostBattery(
    /** 电量百分比；Windows 上可能未知。 */
    val percent: Double? = null,
    val charging: Boolean = false,
    val onBattery: Boolean = false,
    /** 电池放电时为剩余可用分钟数，充电时为充满剩余分钟数；无估算时为 null。 */
    val minutesLeft: Double? = null,
) {
    /** 仅在电池供电时按 20% / 10% 判定告警级别。 */
    val level: LoadLevel
        get() {
            if (!onBattery || percent == null) return LoadLevel.OK
            return when {
                percent <= HostLoadProtocol.BATTERY_CRITICAL_PERCENT -> LoadLevel.CRITICAL
                percent <= HostLoadProtocol.BATTERY_WARN_PERCENT -> LoadLevel.WARN
                else -> LoadLevel.OK
            }
        }
}

/** Real-time host load snapshot: CPU, memory, disk, disk I/O, network, battery, and optional power. */
@Serializable(with = HostLoadSerializer::class)
data class HostLoad(
    /** Collection timestamp in milliseconds since epoch. */
    val at: Double,
    val cpu: Cpu,
    val memory: Memory,
    /** Null when disk metrics could not be read. */
    val disk: Disk? = null,
    val io: Io? = null,
    val network: Network? = null,
    /** Null without a battery or on Windows while running on mains power. */
    val battery: HostBattery? = null,
    /** Optional unprivileged power consumption readings in watts; null when unavailable. */
    val power: HostPowerLoad? = null,
    /** True when the daemon runs in a container and CPU/memory reflect container limits. */
    val container: Boolean = false,
) {
    @Serializable
    data class Cpu(
        /** 整机 CPU 使用率或容器占配额百分比（0-100）。 */
        val percent: Double,
        /** 物理/逻辑核心数或容器 CPU 核数配额。 */
        val cores: Double,
    )

    @Serializable(with = MemoryStateSerializer::class)
    enum class MemoryState(val rawValue: String) {
        PLENTY("plenty"),
        TIGHT("tight"),
        CRITICAL("critical"),
        UNKNOWN("unknown");

        companion object {
            fun fromRaw(raw: String?): MemoryState =
                entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
        }
    }

    @Serializable
    data class Memory(
        /** 已用内存（字节）。 */
        val used: Double,
        /** 总内存（字节）。 */
        val total: Double,
        /** 系统内存压力判定状态。 */
        val state: MemoryState = MemoryState.UNKNOWN,
    ) {
        /** 内存占用百分比（0-100）。 */
        val percent: Double
            get() = if (total > 0.0) (used / total * 100.0).coerceIn(0.0, 100.0) else 0.0

        /** 内存压力对应的告警级别。 */
        val level: LoadLevel
            get() = when (state) {
                MemoryState.CRITICAL -> LoadLevel.CRITICAL
                MemoryState.TIGHT -> LoadLevel.WARN
                MemoryState.PLENTY, MemoryState.UNKNOWN -> LoadLevel.OK
            }
    }

    /** 存放项目或 Kettu 数据的卷中剩余空间最小的那一块磁盘。 */
    @Serializable
    data class Disk(
        val name: String,
        /** 用户可用剩余字节数（macOS 含可清理空间）。 */
        val free: Double,
        val total: Double,
    ) {
        /** 已用比例（0-1）。 */
        val usedShare: Double
            get() = if (total > 0.0) ((total - free) / total).coerceIn(0.0, 1.0) else 0.0

        /** 剩余空间低于 10 GB 警告、低于 2 GB 严重告警。 */
        val level: LoadLevel
            get() = when {
                free < HostLoadProtocol.DISK_CRITICAL_BYTES -> LoadLevel.CRITICAL
                free < HostLoadProtocol.DISK_WARN_BYTES -> LoadLevel.WARN
                else -> LoadLevel.OK
            }
    }

    /** 整机磁盘读写速率（字节/秒）。 */
    @Serializable
    data class Io(
        val readPerSecond: Double,
        val writePerSecond: Double,
    )

    /** 物理网卡接收与发送速率（字节/秒）。 */
    @Serializable
    data class Network(
        val receivePerSecond: Double,
        val sendPerSecond: Double,
    )

    companion object {
        /** 从 `host.load` 事件 JSON 中解析负载快照；非该事件返回 null。 */
        fun fromEvent(json: JsonElement?): HostLoad? {
            if (json.str("type") != "host.load") return null
            val loadEl = json.obj("load") ?: return null
            return runCatching { ModelJson.decodeFromJsonElement<HostLoad>(loadEl) }.getOrNull()
        }
    }
}

private object MemoryStateSerializer : KSerializer<HostLoad.MemoryState> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("MemoryState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: HostLoad.MemoryState) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): HostLoad.MemoryState = HostLoad.MemoryState.fromRaw(decoder.decodeString())
}

/** Resilient HostLoad serializer: malformed optional sub-objects are ignored instead of failing the snapshot. */
private object HostLoadSerializer : KSerializer<HostLoad> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("HostLoad")

    override fun serialize(encoder: Encoder, value: HostLoad) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("HostLoad only supports JSON encoding")
        val obj = buildJsonObject {
            put("at", value.at)
            put("cpu", ModelJson.encodeToJsonElement(value.cpu))
            put("memory", ModelJson.encodeToJsonElement(value.memory))
            value.disk?.let { put("disk", ModelJson.encodeToJsonElement(it)) }
            value.io?.let { put("io", ModelJson.encodeToJsonElement(it)) }
            value.network?.let { put("network", ModelJson.encodeToJsonElement(it)) }
            value.battery?.let { put("battery", ModelJson.encodeToJsonElement(it)) }
            value.power?.let { put("power", ModelJson.encodeToJsonElement(it)) }
            put("container", value.container)
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): HostLoad {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("HostLoad only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("HostLoad must be a JSON object")
        val at = obj.double("at") ?: throw SerializationException("Missing at field")
        val cpuEl = obj["cpu"] ?: throw SerializationException("Missing cpu field")
        val memEl = obj["memory"] ?: throw SerializationException("Missing memory field")
        val cpu = ModelJson.decodeFromJsonElement<HostLoad.Cpu>(cpuEl)
        val memory = ModelJson.decodeFromJsonElement<HostLoad.Memory>(memEl)
        val disk = obj["disk"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<HostLoad.Disk>(it) }.getOrNull() }
        val io = obj["io"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<HostLoad.Io>(it) }.getOrNull() }
        val network = obj["network"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<HostLoad.Network>(it) }.getOrNull() }
        val battery = obj["battery"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<HostBattery>(it) }.getOrNull() }
        val power = obj["power"]?.takeIf { it !is JsonNull }
            ?.let { HostPowerLoad.parse(it) }
        val container = obj.bool("container") == true
        return HostLoad(
            at = at,
            cpu = cpu,
            memory = memory,
            disk = disk,
            io = io,
            network = network,
            battery = battery,
            power = power,
            container = container,
        )
    }
}

/** `host.load.watch` 的响应：当前负载快照。 */
@Serializable
data class HostLoadWatch(
    val load: HostLoad,
)

/** 主机负载实时历史记录（保留最近 1 小时曲线点，供实时折线图渲染）。 */
data class LiveLoad(
    val load: HostLoad,
    /** 按时间升序排列的历史采样点。 */
    val readings: List<Reading>,
) {
    data class Reading(
        /** 主机采集时间（毫秒）。 */
        val at: Double,
        /** 本设备收到时的本地时间戳（毫秒）。 */
        val receivedAtMillis: Long,
        val cpu: Double,
        val memory: Double,
    )

    companion object {
        /** 历史保留窗口：1 小时（毫秒）。 */
        const val KEPT_MS: Double = 60.0 * 60.0 * 1000.0

        fun create(load: HostLoad, receivedAtMillis: Long = System.currentTimeMillis()): LiveLoad =
            LiveLoad(
                load = load,
                readings = listOf(Reading(load.at, receivedAtMillis, load.cpu.percent, load.memory.percent)),
            )
    }

    /** 接收一条新读数；时间不晚于最后一条的读数仅更新当前值、不重复追加曲线点。 */
    fun receive(next: HostLoad, receivedAtMillis: Long = System.currentTimeMillis()): LiveLoad {
        val lastAt = readings.lastOrNull()?.at ?: Double.NEGATIVE_INFINITY
        if (next.at <= lastAt) {
            return copy(load = next)
        }
        val appended = readings + Reading(next.at, receivedAtMillis, next.cpu.percent, next.memory.percent)
        val cutoff = next.at - KEPT_MS
        val trimmed = if (appended.first().at <= cutoff) appended.filter { it.at > cutoff } else appended
        return LiveLoad(load = next, readings = trimmed)
    }

    /** 返回在指定本地时间戳之后收到的采样点。 */
    fun readingsSince(sinceMillis: Long): List<Reading> =
        readings.filter { it.receivedAtMillis >= sinceMillis }
}

// ============================================================================
// 项目与 Worktree 分支配置（对照 ProjectTypes.swift / HostTypes.swift）
// ============================================================================

/** How a project or the No project group orders its sessions and tasks; `pin` is for Pinned alone. */
@Serializable(with = SessionSortSerializer::class)
enum class SessionSort(val rawValue: String) {
    ACTIVITY("activity"),
    CREATED("created"),
    NAME("name"),
    CUSTOM("custom"),
    PIN("pin");

    companion object {
        fun fromRaw(raw: String?): SessionSort? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object SessionSortSerializer : KSerializer<SessionSort> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("SessionSort", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SessionSort) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SessionSort {
        val raw = decoder.decodeString()
        return SessionSort.fromRaw(raw)
            ?: throw SerializationException("Unknown SessionSort: $raw")
    }
}

/** One folder of a project's repository list: root folder, discovered repo, or added folder. */
@Serializable
data class ProjectRepository(
    val path: String,
    val name: String,
    /** `"root"`, `"discovered"`, or `"added"`. */
    val source: String,
    /** False for a project folder or an added folder that is not a Git repository. */
    val git: Boolean,
    val missing: Boolean? = null,
)

/** A project folder registered on a host. */
@Serializable(with = ProjectSerializer::class)
data class Project(
    val path: String,
    val name: String,
    val missing: Boolean = false,
    val lastOpenedAt: Double = 0.0,
    /** Project pin timestamp (ms); null when unpinned or on older hosts. */
    val pinnedAt: Double? = null,
    /** Where this project is pinned (`"sidebar"` for global Pinned; absent/other means on its computer). */
    val pinScope: PinScope? = null,
    /** Desktop manual order position; null until moved (when host orders by latest opened). */
    val order: Double? = null,
    /** True when the project uses a user-defined display name instead of the folder basename. */
    val customName: Boolean? = null,
    /** Custom sidebar icon (built-in icon with optional preset color, emoji, or custom image); null uses the default folder mark. */
    val icon: ProjectIcon? = null,
    /** Every source folder (`path` first) when the project spans multiple folders. */
    val folders: List<String>? = null,
    /** Archive timestamp (ms) when archived on desktop; null while active. */
    val archivedAt: Double? = null,
    /** True when the host tracks project order (sent `"order"` key on wire, even if null). */
    val movable: Boolean = order != null,
    /** How its sessions and tasks are ordered; null on hosts without session sorting. */
    val sessionSort: SessionSort? = null,
    /** Session and task ids in user-defined order when `sessionSort == SessionSort.CUSTOM`. */
    val sessionOrder: List<String>? = null,
    /** The project folder, discovered repositories, and added folders; null on older hosts or before scan. */
    val repositories: List<ProjectRepository>? = null,
) {
    val id: String get() = path

    /** True when at least one scanned folder is a Git repository. */
    val isRepository: Boolean get() = repositories?.any { it.git } == true

    /** True when this project can be reordered on its host. */
    val canMove: Boolean get() = movable || order != null

    /** True when pinned on its computer or globally. */
    val isPinned: Boolean get() = pinnedAt != null

    /** True when pinned globally in the top Pinned section (`pinScope == "sidebar"`). */
    val isPinnedGlobally: Boolean get() = pinnedAt != null && pinScope == PinScope.SIDEBAR

    /** True when pinned on its computer (absent or `"global"`). */
    val isPinnedOnComputer: Boolean get() = pinnedAt != null && pinScope != PinScope.SIDEBAR
}

private object ProjectSerializer : KSerializer<Project> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("Project")

    override fun serialize(encoder: Encoder, value: Project) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("Project only supports JSON encoding")
        val obj = buildJsonObject {
            put("path", value.path)
            put("name", value.name)
            value.customName?.let { put("customName", it) }
            value.icon?.let { put("icon", it.toWireJson()) }
            value.folders?.let { put("folders", JsonArray(it.map { f -> JsonPrimitive(f) })) }
            put("missing", value.missing)
            put("lastOpenedAt", value.lastOpenedAt)
            value.pinnedAt?.let { put("pinnedAt", it) }
            value.pinScope?.let { put("pinScope", it.rawValue) }
            value.archivedAt?.let { put("archivedAt", it) }
            if (value.order != null) {
                put("order", value.order)
            } else if (value.movable) {
                put("order", JsonNull)
            }
            value.sessionSort?.let { put("sessionSort", it.rawValue) }
            value.sessionOrder?.let { put("sessionOrder", JsonArray(it.map { id -> JsonPrimitive(id) })) }
            value.repositories?.let { put("repositories", ModelJson.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): Project {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("Project only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Project must be a JSON object")
        val path = obj.str("path") ?: throw SerializationException("Project missing path")
        val name = obj.str("name") ?: throw SerializationException("Project missing name")
        val customName = obj.bool("customName")
        val icon = obj["icon"]?.takeIf { it !is JsonNull }?.let { ProjectIcon.parse(it) }
        val folders = obj["folders"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() }
        val missing = obj.bool("missing") ?: false
        val lastOpenedAt = obj.double("lastOpenedAt") ?: 0.0
        val pinnedAt = obj.double("pinnedAt")
        val pinScope = PinScope.fromWire(obj.str("pinScope"))
        val archivedAt = obj.double("archivedAt")
        val order = obj.double("order")
        val movable = obj.containsKey("order")
        val sessionSort = obj.str("sessionSort")?.let { SessionSort.fromRaw(it) }
        val sessionOrder = obj["sessionOrder"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() }
        val repositories = obj["repositories"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<ProjectRepository>>(it) }.getOrNull() }
        return Project(
            path = path,
            name = name,
            missing = missing,
            lastOpenedAt = lastOpenedAt,
            pinnedAt = pinnedAt,
            pinScope = pinScope,
            order = order,
            customName = customName,
            icon = icon,
            folders = folders,
            archivedAt = archivedAt,
            movable = movable,
            sessionSort = sessionSort,
            sessionOrder = sessionOrder,
            repositories = repositories,
        )
    }
}

/**
 * The sidebar's No project group holding sessions started without a project, along with
 * desktop sort orders for No project and the Pinned group.
 */
@Serializable(with = NoProjectSerializer::class)
data class NoProject(
    val pinnedAt: Double? = null,
    val pinScope: PinScope? = null,
    val sidebarPins: Boolean = false,
    val sessionSort: SessionSort? = null,
    val sessionOrder: List<String>? = null,
    val pinnedSessionSort: SessionSort? = null,
    val pinnedSessionOrder: List<String>? = null,
    val pinnedProjectOrder: List<String>? = null,
    val pinnedBotOrder: List<String>? = null,
    val pinnedProjectSort: String? = null,
) {
    /** True when No project is pinned on its computer or globally. */
    val isPinned: Boolean get() = pinnedAt != null

    /** True when No project is pinned globally (`pinScope == "sidebar"`). */
    val isPinnedGlobally: Boolean get() = pinnedAt != null && pinScope == PinScope.SIDEBAR

    /** True when No project is pinned on its computer (absent or `"global"`). */
    val isPinnedOnComputer: Boolean get() = pinnedAt != null && pinScope != PinScope.SIDEBAR
}

private object NoProjectSerializer : KSerializer<NoProject> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("NoProject")

    override fun serialize(encoder: Encoder, value: NoProject) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("NoProject only supports JSON encoding")
        val obj = buildJsonObject {
            value.pinnedAt?.let { put("pinnedAt", it) }
            value.pinScope?.let { put("pinScope", it.rawValue) }
            if (value.sidebarPins) put("sidebarPins", true)
            value.sessionSort?.let { put("sessionSort", it.rawValue) }
            value.sessionOrder?.let { put("sessionOrder", JsonArray(it.map { id -> JsonPrimitive(id) })) }
            value.pinnedSessionSort?.let { put("pinnedSessionSort", it.rawValue) }
            value.pinnedSessionOrder?.let { put("pinnedSessionOrder", JsonArray(it.map { id -> JsonPrimitive(id) })) }
            value.pinnedProjectOrder?.let { put("pinnedProjectOrder", JsonArray(it.map { id -> JsonPrimitive(id) })) }
            value.pinnedBotOrder?.let { put("pinnedBotOrder", JsonArray(it.map { id -> JsonPrimitive(id) })) }
            value.pinnedProjectSort?.let { put("pinnedProjectSort", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): NoProject {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("NoProject only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("NoProject must be a JSON object")
        return NoProject(
            pinnedAt = obj.double("pinnedAt"),
            pinScope = PinScope.fromWire(obj.str("pinScope")),
            sidebarPins = obj.bool("sidebarPins") == true,
            sessionSort = obj.str("sessionSort")?.let { SessionSort.fromRaw(it) },
            sessionOrder = obj["sessionOrder"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() },
            pinnedSessionSort = obj.str("pinnedSessionSort")?.let { SessionSort.fromRaw(it) },
            pinnedSessionOrder = obj["pinnedSessionOrder"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() },
            pinnedProjectOrder = obj["pinnedProjectOrder"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() },
            pinnedBotOrder = obj["pinnedBotOrder"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() },
            pinnedProjectSort = obj.str("pinnedProjectSort"),
        )
    }
}

/** `Project` 的别名，便于跨模块统一使用。 */
typealias ProjectInfo = Project

/** 项目新会话创建 Worktree 时的命名与初始化配置。 */
@Serializable
data class ProjectWorktreeSettings(
    /** 分支名模板，支持 `{slug}`、`{type}`、`{issue}` 占位符。 */
    val branchTemplate: String = DEFAULT_TEMPLATE,
    /** 除 `.worktreeinclude` 外需复制到新 Worktree 的相对路径列表。 */
    val copy: List<String> = emptyList(),
    /** 新 Worktree 中运行的初始化命令；为 null 时不运行。 */
    val setup: String? = null,
    /** 第一条消息是否等待文件复制与初始化命令完成。 */
    val waitForSetup: Boolean = false,
) {
    /** 序列化为含显式 null 键的 JSON 对象（主机要求 setup 不可省略键）。 */
    fun toWireJson(): JsonObject = jsonObjNullable(
        "branchTemplate" to branchTemplate,
        "copy" to copy,
        "setup" to setup,
        "waitForSetup" to waitForSetup,
    )

    companion object {
        const val DEFAULT_TEMPLATE: String = "kettu/{slug}"
    }
}

/** 本地 Git 分支信息。 */
@Serializable
data class BranchInfo(
    val name: String,
    /** 分支尖端提交哈希；空仓库未提交分支为 null。 */
    val oid: String? = null,
    val committedAt: Double? = null,
    val current: Boolean = false,
    /** 若另一 Worktree 已检出该分支，记录其目录路径。 */
    val worktree: String? = null,
)

/** 远程追踪分支信息，例如 `origin/main`。 */
@Serializable
data class RemoteBranchInfo(
    val name: String,
    val oid: String,
    val committedAt: Double? = null,
)

/** 项目的分支与远程列表。 */
@Serializable
data class BranchList(
    val branches: List<BranchInfo> = emptyList(),
    /** 不包含 `<remote>/HEAD`。 */
    val remoteBranches: List<RemoteBranchInfo> = emptyList(),
    val remotes: List<GitStatus.Remote> = emptyList(),
)

/** 可导入的外部 Agent 会话（如用户在终端直接发起的会话）。 */
@Serializable
data class ImportableSession(
    val acpSessionId: String,
    val title: String? = null,
    /** ISO 8601 时间字符串。 */
    val updatedAt: String? = null,
    /** 是否已经存在于 Kettu 列表中。 */
    val imported: Boolean = false,
    /** 最近一小时使用过的 Claude Code 会话 Prompt 缓存信息。 */
    val cache: PromptCache? = null,
    /** 外部进程（如终端）是否仍占用该会话。 */
    val held: Boolean? = null,
) {
    val id: String get() = acpSessionId

    /** 将 ISO 8601 更新时间解析为毫秒时间戳。 */
    val updatedTime: Double?
        get() = updatedAt?.let { raw ->
            runCatching { Instant.parse(raw).toEpochMilli().toDouble() }
                .recoverCatching { OffsetDateTime.parse(raw).toInstant().toEpochMilli().toDouble() }
                .getOrNull()
        }
}

/** 可导入会话分页结果。 */
@Serializable
data class ImportableSessions(
    val sessions: List<ImportableSession> = emptyList(),
    val nextCursor: String? = null,
)

/** 创建会话时指定的新 Worktree 参数。 */
@Serializable
data class NewWorktree(
    val base: String,
    val branch: String? = null,
) {
    fun toJson(): JsonObject = jsonObj(
        "base" to base,
        "branch" to branch,
    )
}

/** Worktree 分支名校验与模板填充工具，与 Git `check-ref-format --branch` 保持一致。 */
object BranchName {
    const val MAX_LENGTH: Int = 100
    private val SPECIAL_CHARS = setOf('~', '^', ':', '?', '*', '[', '\\')

    fun isValid(name: String): Boolean = problem(name) == null

    /** 返回分支名不合法的原因；合法返回 null。 */
    fun problem(name: String): String? {
        if (name.isEmpty()) return "it is empty"
        if (name.length > MAX_LENGTH) return "it is longer than $MAX_LENGTH characters"
        if (name.startsWith("-")) return "it starts with \"-\""
        if (name == "@" || name == "HEAD") return "it is reserved"
        if (name.any { it.code <= 0x20 || it.code == 0x7F || it in SPECIAL_CHARS }) {
            return "it has a space, a control or a special character"
        }
        if (".." in name) return "it has \"..\""
        if ("@{" in name) return "it has \"@{\""
        if (name.startsWith("/") || name.endsWith("/") || "//" in name) return "it has an empty path component"
        if (name.endsWith(".")) return "it ends with \".\""
        for (component in name.split('/')) {
            if (component.startsWith(".")) return "a path component starts with \".\""
            if (component.endsWith(".lock")) return "a path component ends with \".lock\""
        }
        return null
    }

    /** 提取模板中 `{slug}` 前后的固定文本。 */
    fun frame(template: String): Pair<String, String> {
        val filled = fill(template, "\u0000")
        val parts = filled.split('\u0000')
        if (parts.size < 2) return "" to ""
        return parts[0] to parts.drop(1).joinToString("")
    }

    /** 将用户输入的 slug 填入模板生成完整分支名。 */
    fun named(slug: String?, template: String): String? {
        if (slug.isNullOrEmpty()) return null
        val (before, after) = frame(template)
        return before + slug + after
    }

    private fun fill(template: String, slug: String): String {
        var filled = if (template.isBlank()) ProjectWorktreeSettings.DEFAULT_TEMPLATE else template
        for (issue in listOf("{issue}-", "-{issue}", "{issue}")) {
            filled = filled.replace(issue, "")
        }
        return filled.replace("{slug}", slug).replace("{type}", "feat")
    }
}

// ============================================================================
// 会话摘要、状态、引用与视图（对照 Session.swift / HostTypes.swift）
// ============================================================================

/** 会话运行状态。 */
@Serializable(with = SessionStatusSerializer::class)
enum class SessionStatus(val rawValue: String) {
    STARTING("starting"),
    AUTH_REQUIRED("auth_required"),
    READY("ready"),
    RUNNING("running"),
    AWAITING_PERMISSION("awaiting_permission"),
    FAILED("failed"),
    CLOSED("closed");

    /** 当前是否处于轮次执行中（含等待权限审批）。 */
    val isRunning: Boolean
        get() = this == RUNNING || this == AWAITING_PERMISSION

    companion object {
        fun fromRaw(raw: String?): SessionStatus =
            entries.firstOrNull { it.rawValue == raw } ?: READY
    }
}

private object SessionStatusSerializer : KSerializer<SessionStatus> {
    override val descriptor = PrimitiveSerialDescriptor("SessionStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SessionStatus) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SessionStatus = SessionStatus.fromRaw(decoder.decodeString())
}

/** 会话来源。 */
@Serializable(with = SessionOriginSerializer::class)
enum class SessionOrigin(val rawValue: String) {
    USER("user"),
    SUBAGENT("subagent"),
    ROUTINE("routine"),
    TASK("task"),
    BOT_MAIN("bot_main"),
    BOT_WORK("bot_work"),
    UNKNOWN("unknown");

    /** True for Bot-owned sessions (`bot_main` or `bot_work`). */
    val isBot: Boolean get() = this == BOT_MAIN || this == BOT_WORK

    companion object {
        fun fromRaw(raw: String?): SessionOrigin =
            entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object SessionOriginSerializer : KSerializer<SessionOrigin> {
    override val descriptor = PrimitiveSerialDescriptor("SessionOrigin", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SessionOrigin) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SessionOrigin = SessionOrigin.fromRaw(decoder.decodeString())
}

/** 会话关注提示级别。 */
@Serializable(with = SessionAttentionSerializer::class)
enum class SessionAttention(val rawValue: String) {
    NONE("none"),
    PERMISSION("permission"),
    UNREAD("unread"),
    ERROR("error");

    companion object {
        fun fromRaw(raw: String?): SessionAttention =
            entries.firstOrNull { it.rawValue == raw } ?: NONE
    }
}

private object SessionAttentionSerializer : KSerializer<SessionAttention> {
    override val descriptor = PrimitiveSerialDescriptor("SessionAttention", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SessionAttention) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SessionAttention = SessionAttention.fromRaw(decoder.decodeString())
}

/** 会话的简化 PR 引用。 */
@Serializable
data class PullRequestRef(
    val number: Int,
    val state: String,
    val url: String,
)

/** 会话关联的一个完整 Pull Request 摘要。 */
@Serializable
data class SessionPullRequest(
    val url: String,
    val owner: String,
    val repo: String,
    val number: Int,
    /** `open`、`draft`、`merged` 或 `closed`；主机 gh 未返回前为 null。 */
    val state: String? = null,
    /** 打开中的 PR 是否存在失败的检查项。 */
    val failing: Boolean = false,
) {
    val id: String get() = url
}

/** 会话轻量引用。 */
@Serializable
data class SessionRef(
    val sessionId: String,
    val title: String? = null,
)

/** 步骤会话对其所属 Workflow 任务的引用。 */
@Serializable
data class SessionTaskRef(
    val taskId: String,
    val stepId: String,
    val roundId: String,
)

/** `SessionTaskRef` 的别名。 */
typealias TaskRef = SessionTaskRef

/** 会话上一轮结束方式及限额信息。 */
@Serializable
data class LastTurn(
    val reason: Reason,
    /** 结束时间戳（毫秒）。 */
    val endedAt: Double,
    /** `failed` 或 `limit` 时的首行错误信息。 */
    val error: String? = null,
    val limit: Limit? = null,
    /** Scheduled auto-continue timestamp (epoch ms) after a rate-limit reset; null when not scheduled. */
    val continuesAt: Double? = null,
) {
    @Serializable(with = LastTurnReasonSerializer::class)
    enum class Reason(val rawValue: String) {
        END_TURN("end_turn"),
        MAX_TOKENS("max_tokens"),
        MAX_TURN_REQUESTS("max_turn_requests"),
        REFUSAL("refusal"),
        CANCELLED("cancelled"),
        FAILED("failed"),
        LIMIT("limit"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Reason =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    /** 导致 `limit` 停止的套餐限额窗口信息。 */
    @Serializable
    data class Limit(
        /** 例如 `5h` 或 `7d`。 */
        val window: String,
        /** 人类可读窗口名，例如 "5-hour"。 */
        val label: String,
        /** 账号名或 Agent 名。 */
        val account: String,
        /** 窗口重置时间戳（毫秒）；未知为 null。 */
        val resetsAt: Double? = null,
    )
}

private object LastTurnReasonSerializer : KSerializer<LastTurn.Reason> {
    override val descriptor = PrimitiveSerialDescriptor("LastTurnReason", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: LastTurn.Reason) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): LastTurn.Reason = LastTurn.Reason.fromRaw(decoder.decodeString())
}

/** Worktree 准备失败信息。 */
@Serializable
data class WorktreeFailure(
    /** `copy` 或 `setup`。 */
    val stage: String,
    /** 命令异常退出时的退出码。 */
    val exitCode: Int? = null,
    val message: String,
)

/** 会话所使用的 Worktree 状态摘要。 */
@Serializable
data class SessionWorktree(
    val path: String,
    val branch: String,
    /** 切出该分支时使用的基准引用名。 */
    val base: String,
    val baseOid: String,
    /** 例如 `ready`、`setup`、`setup-failed`、`missing`、`removed`、`gone`。 */
    val state: String,
    val failure: WorktreeFailure? = null,
    /** The repositories the last removal left on disk, and why; null when it left none. */
    val kept: List<WorktreeKeptRepository>? = null,
    /** The commits its removal left no branch for; null when there are none and from older hosts. */
    val saved: List<WorktreeSavedCommits>? = null,
) {
    /** Worktree 是否仍存活在磁盘上。 */
    val isLive: Boolean get() = path.isNotEmpty() && state != "removed" && state != "gone"

    /** 会话菜单是否允许执行“移除 Worktree”。 */
    val canRemove: Boolean get() = isLive && state in setOf("ready", "setup-failed", "missing")
}

/** 会话最新 Plan 的执行进度摘要。 */
@Serializable
data class PlanProgress(
    val done: Int,
    val total: Int,
    val current: Step? = null,
) {
    @Serializable
    data class Step(
        /** 从 0 开始的步骤下标。 */
        val index: Int,
        /** 当前步骤首行文本。 */
        val text: String,
    )
}

/** 预热会话（Prepared Session）携带的初始选项与可用斜杠命令信息。 */
@Serializable
data class PreparedInfo(
    val config: List<ConfigOption> = emptyList(),
    val openedAt: Double,
    /** 预热会话已上报的 Agent 可用斜杠命令与 Skill 列表（旧宿主省略时默认为空）。 */
    val commands: List<SlashCommand> = emptyList(),
)

/** Persisted metadata describing a running session interrupted by a host restart, update, or crash. */
@Serializable
data class SessionInterrupted(
    /** Epoch ms when the interruption was recorded (shutdown time or last active heartbeat). */
    @Serializable(with = FlexibleLongSerializer::class)
    val at: Long? = null,
    /** What interrupted the turn: `"update"`, `"restart"`, `"crash"`, or a future host reason. */
    val reason: String? = null,
    /** True when the turn was waiting for user approval or input when interrupted. */
    val waitingForUser: Boolean? = null,
    /** True when the session was waiting on background tasks, timers, or subagents when interrupted. */
    val waitingBackground: Boolean? = null,
    /** Previous host app version when interrupted by an update restart. */
    val fromVersion: String? = null,
)

/** Reads a summary's `phase` down to whether it is `waiting_background`. */
internal object WaitsOnBackgroundSerializer : KSerializer<Boolean> {
    private const val WAITING_BACKGROUND = "waiting_background"
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("WaitsOnBackground", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: Boolean) =
        encoder.encodeString(if (value) WAITING_BACKGROUND else "")

    override fun deserialize(decoder: Decoder): Boolean {
        val element = (decoder as? JsonDecoder)?.decodeJsonElement() ?: return decoder.decodeString() == WAITING_BACKGROUND
        return (element as? JsonPrimitive)?.content == WAITING_BACKGROUND
    }
}

/**
 * Backward- and forward-compatible serializer for `interrupted` fields on session models:
 * - `JsonObject` -> decoded into [SessionInterrupted] while tolerating missing, malformed, or unknown future keys;
 * - legacy cached `JsonPrimitive(true)` -> empty [SessionInterrupted];
 * - `JsonPrimitive(false)`, `JsonNull`, or other unexpected elements -> `null`;
 * - non-null values serialize cleanly as a JSON object for local cache round-trips.
 */
object SessionInterruptedSerializer : KSerializer<SessionInterrupted?> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SessionInterrupted").nullable

    override fun serialize(encoder: Encoder, value: SessionInterrupted?) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SessionInterrupted only supports JSON encoding")
        if (value == null) {
            jsonEncoder.encodeJsonElement(JsonNull)
            return
        }
        val obj = buildJsonObject {
            value.at?.let { put("at", it) }
            value.reason?.let { put("reason", it) }
            value.waitingForUser?.let { put("waitingForUser", it) }
            value.waitingBackground?.let { put("waitingBackground", it) }
            value.fromVersion?.let { put("fromVersion", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SessionInterrupted? {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SessionInterrupted only supports JSON decoding")
        return when (val element = jsonDecoder.decodeJsonElement()) {
            is JsonNull -> null
            is JsonObject -> SessionInterrupted(
                at = element.flexLong("at"),
                reason = element.str("reason"),
                waitingForUser = element.bool("waitingForUser"),
                waitingBackground = element.bool("waitingBackground"),
                fromVersion = element.str("fromVersion"),
            )
            is JsonPrimitive -> if (!element.isString && element.booleanOrNull == true) {
                SessionInterrupted()
            } else {
                null
            }
            else -> null
        }
    }
}

/** 会话列表中的单条会话摘要。 */
@Serializable
data class SessionSummary(
    val id: String,
    val agentId: String,
    val projectPath: String,
    /** Primary project path when [projectPath] is an additional source folder of a multi-folder project. */
    val projectOwner: String? = null,
    val scratch: Boolean = false,
    val title: String? = null,
    val status: SessionStatus,
    val attention: SessionAttention = SessionAttention.NONE,
    val permissionCount: Int = 0,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val parentId: String? = null,
    val origin: SessionOrigin = SessionOrigin.USER,
    /** Workflow 步骤会话所属任务引用。 */
    val task: SessionTaskRef? = null,
    val description: String? = null,
    val missing: Boolean = false,
    val branch: String? = null,
    val pr: PullRequestRef? = null,
    /** 会话相关的全部 PR 列表；`pr` 为其中首个。 */
    val prs: List<SessionPullRequest>? = null,
    /** 底层 Harness 自己的会话 ID，用于 CLI 恢复。 */
    val acpSessionId: String? = null,
    val model: String? = null,
    val provider: SessionProviderView? = null,
    val pinnedAt: Double? = null,
    @Serializable(with = PinScopeNullableSerializer::class)
    val pinScope: PinScope? = null,
    val archivedAt: Double? = null,
    /** 预热会话信息（首条消息发送前不展示在普通列表中）。 */
    val prepared: PreparedInfo? = null,
    /** 会话未关闭前的最新计划进度。 */
    val plan: PlanProgress? = null,
    /** 当前运行轮次开始时间（毫秒）。 */
    val turnStartedAt: Double? = null,
    /** 若会话运行在 Worktree 中则非空。 */
    val worktree: SessionWorktree? = null,
    /** 上一轮结束原因（限额/出错/取消/正常完成等）。 */
    val lastTurn: LastTurn? = null,
    /** 可选子 Agent 计数（部分聚合视图或未来主机提供）。 */
    val subagentCount: Int? = null,
    /** Bot ownership metadata for `bot_main` and `bot_work` sessions; null on older hosts. */
    val bot: BotSessionRef? = null,
    /** Main thread's prompt cache snapshot as its last turn or request left it; null on older hosts. */
    val cache: PromptCache? = null,
    /** Lightweight Swarm badge summary when this session coordinates a Swarm; null otherwise. */
    val swarm: SwarmBadgeSummary? = null,
    /** Persisted interruption metadata when a running turn was interrupted by a host restart, update, or crash. */
    @Serializable(with = SessionInterruptedSerializer::class)
    val interrupted: SessionInterrupted? = null,
    /**
     * True while the running turn only waits on background work. Every other phase reads as false,
     * so that a turn's many phase changes do not make a new summary of it.
     */
    @SerialName("phase")
    @Serializable(with = WaitsOnBackgroundSerializer::class)
    val waitsOnBackground: Boolean = false,
    /** What runs in the background; null when the host is too old to tell. */
    @Serializable(with = StillRunningSerializer::class)
    val stillRunning: StillRunning? = null,
) {
    /** 实际工作目录：有 Worktree 时为其目录，否则为项目目录。 */
    val folder: String get() = worktree?.path ?: projectPath

    /** 是否已置顶。 */
    val isPinned: Boolean get() = pinnedAt != null

    /** Effective pin place when pinned (absent or unknown reads as on its computer). */
    val effectivePinScope: PinScope? get() = if (pinnedAt != null) (pinScope ?: PinScope.GLOBAL) else null

    /** True when pinned globally in the top Pinned section. */
    val isPinnedGlobally: Boolean get() = pinnedAt != null && pinScope == PinScope.SIDEBAR

    /** True when pinned on its computer (absent or `"global"`). */
    val isPinnedOnComputer: Boolean get() = pinnedAt != null && (pinScope == null || pinScope == PinScope.GLOBAL)

    /** True when pinned at the top of its project (or No project). */
    val isPinnedInProject: Boolean get() = pinnedAt != null && pinScope == PinScope.PROJECT

    /** 是否处于未读状态。 */
    val isUnread: Boolean get() = attention == SessionAttention.UNREAD

    /** True when this session was interrupted by a host restart, update, or crash and can be resumed. */
    val isInterrupted: Boolean get() = interrupted != null

    /** 上一轮结束原因便捷访问属性。 */
    val endedReason: LastTurn.Reason? get() = lastTurn?.reason

    /** True for a Bot coordinator main session (`bot_main`). */
    val isBotMain: Boolean get() = origin == SessionOrigin.BOT_MAIN || bot?.role == BotSessionRef.Role.MAIN

    /** True for a Bot dispatched work session (`bot_work`). */
    val isBotWork: Boolean get() = origin == SessionOrigin.BOT_WORK || bot?.role == BotSessionRef.Role.WORK

    /** True when this session belongs to a Bot and must stay hidden from normal active project lists (D9). */
    val isHiddenFromNormalProjectList: Boolean
        get() = isBotMain || (isBotWork && archivedAt == null)
}

/** 优先使用列表摘要中的标题（包含用户重命名），尚未入列表前使用会话视图标题。 */
fun sessionTitle(summary: SessionSummary?, session: SessionView?): String? =
    if (summary != null) summary.title else session?.title

// ============================================================================
// Agent、套餐限额、模型评分与选项配置（对照 HostTypes.swift / ModelMenu.swift）
// ============================================================================

/** Agent 套餐限额窗口。 */
@Serializable
data class PlanLimit(
    val window: String,
    val label: String,
    val usedPercent: Double? = null,
    val resetsAt: Double? = null,
    val state: State = State.OK,
    val observedAt: Double = 0.0,
    /** Models counted by a group window, as reported by the agent; null for whole-plan windows or older hosts. */
    val models: List<String>? = null,
) {
    @Serializable(with = PlanLimitStateSerializer::class)
    enum class State(val rawValue: String) {
        OK("ok"),
        WARNING("warning"),
        REACHED("reached");

        companion object {
            fun fromRaw(raw: String?): State =
                entries.firstOrNull { it.rawValue == raw } ?: OK
        }
    }
}

private object PlanLimitStateSerializer : KSerializer<PlanLimit.State> {
    override val descriptor = PrimitiveSerialDescriptor("PlanLimitState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PlanLimit.State) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): PlanLimit.State = PlanLimit.State.fromRaw(decoder.decodeString())
}

/** 模型供应商余额。 */
@Serializable
data class ProviderBalance(
    val label: String,
    val amount: Double,
    val currency: String,
)

/** Harness 自行登录的供应商及其提供的模型数。 */
@Serializable
data class ModelProvider(
    val id: String,
    val models: Int,
)

/** 账号持有的速率限制重置额度（Reset Credits）。 */
@Serializable
data class PlanResets(
    val count: Int,
    /** 按最快过期时间排序；无法读取明细时为 null。 */
    val each: List<Credit>? = null,
    val observedAt: Double = 0.0,
) {
    @Serializable
    data class Credit(
        val id: String,
        /** 过期时间（毫秒）；永不过期为 null。 */
        val until: Double? = null,
    )
}

/** OpenCode 等多供应商 Agent 下的单个供应商状态。 */
@Serializable
data class AgentProvider(
    val id: String,
    val name: String,
    val usage: Usage? = null,
    val methods: List<Method>? = null,
    val accounts: List<Account>? = null,
    /** 通过套餐登录的终端命令。 */
    val loginCommand: String? = null,
) {
    @Serializable
    data class Usage(
        /** `ready`、`unsupported` 或 `error`。 */
        val state: String,
        val limits: List<PlanLimit> = emptyList(),
        val balances: List<ProviderBalance> = emptyList(),
        val observedAt: Double = 0.0,
        val error: String? = null,
    )

    /** 供应商登录方式：`key`、`oauth`、`command`、`external` 或 `env`。 */
    @Serializable
    data class Method(
        val type: String,
        val label: String,
    )

    /** 供应商已保存的凭据条目。 */
    @Serializable
    data class Account(
        /** 环境变量凭据无 id，不可选择或删除。 */
        val id: String? = null,
        val label: String,
        /** `key`、`oauth`、`external` 或 `env`。 */
        val method: String,
        val needsAuth: Boolean = false,
        val active: Boolean? = null,
    )

    /** 当前激活的凭据。 */
    val activeAccount: Account? get() = accounts?.firstOrNull { it.active == true }

    /** 是否支持在移动端填入 API Key。 */
    val takesKey: Boolean get() = methods?.any { it.type == "key" } == true
}

/** Agent 账号信息。 */
@Serializable
data class AgentAccount(
    val kind: String,
    val label: String,
    val email: String? = null,
    val tier: String? = null,
)

/** 主机上单个 Agent 的完整运行与安装状态。 */
@Serializable
data class AgentStatus(
    val id: String,
    val name: String,
    val state: String,
    val version: String? = null,
    val account: AgentAccount? = null,
    val limits: List<PlanLimit> = emptyList(),
    val hidden: Boolean? = null,
    @SerialName("package")
    val pkg: Package? = null,
    val cli: Cli? = null,
    val harnessId: String? = null,
    val harnessName: String? = null,
    val isDefault: Boolean? = null,
    val registered: Boolean? = null,
    val uninstalled: Boolean? = null,
    val disabled: Boolean? = null,
    /** `unknown`、`signed-in` 或 `required`。 */
    val signIn: String? = null,
    val canLogout: Boolean? = null,
    val binaryOverride: String? = null,
    val binaryCommand: String? = null,
    val binaryPath: String? = null,
    val reason: Reason? = null,
    val update: Update? = null,
    val task: AgentTask? = null,
    val installMethods: List<InstallMethod>? = null,
    val installUrl: String? = null,
    val configDir: ConfigDir? = null,
    val capabilities: Capabilities? = null,
    val providers: List<AgentProvider>? = null,
    val providersError: String? = null,
    val apiKey: ApiKey? = null,
    val color: String? = null,
    val uninstallCommand: String? = null,
    val updateCheckedAt: Double? = null,
    val updateSkipped: Boolean? = null,
    val detail: String? = null,
    val progress: List<String>? = null,
    val modelProviders: List<ModelProvider>? = null,
    val balance: AgentProvider.Usage? = null,
    val balances: List<ProviderBalance>? = null,
    val resets: PlanResets? = null,
    val resetsError: String? = null,
    val program: Program? = null,
    val release: Release? = null,
    val unusedProgram: UnusedProgram? = null,
    val automatic: Automatic? = null,
) {
    @Serializable
    data class Package(
        val installed: Boolean,
        val isSdk: Boolean? = null,
        val name: String? = null,
        val version: String? = null,
        val isCli: Boolean? = null,
    )

    @Serializable
    data class Cli(
        val command: String,
        val installed: Installed? = null,
        val method: String? = null,
        val update: Update? = null,
    ) {
        @Serializable
        data class Installed(
            val path: String,
            val version: String? = null,
        )

        @Serializable
        data class Update(
            val version: String,
            val command: String,
        )
    }

    @Serializable
    data class Update(
        val adapterVersion: String,
        val cliVersion: String? = null,
    )

    @Serializable
    data class AgentTask(
        /** `install` 或 `update`。 */
        val kind: String,
        /** `running` 或 `failed`。 */
        val state: String,
        val command: String,
        val error: String? = null,
        val method: String? = null,
        val progress: List<String>? = null,
    )

    @Serializable
    data class InstallMethod(
        val id: String,
        val label: String,
        val command: String,
        val available: Boolean,
    )

    @Serializable
    data class ConfigDir(
        val runs: String,
        val created: Boolean,
    )

    @Serializable
    data class Capabilities(
        val reports: Boolean? = null,
        val listSessions: Boolean? = null,
        val forkSession: Boolean? = null,
        val forkAtMessage: Boolean? = null,
        /** Whether the agent accepts a steered message into a running turn. */
        val steering: Boolean? = null,
        /** Whether the agent can cut its conversation before a turn for Edit from here. */
        val rewind: Boolean? = null,
        /** Whether rewinding also reverts files changed by the agent since that turn. */
        val rewindFiles: Boolean? = null,
        /** Whether the agent supports HTTP MCP (required for Bot coordinator tools). */
        val mcpHttp: Boolean? = null,
    )

    /** `agents.setApiKey` 交给 Harness 的 API Key 元数据（不含密钥本身）。 */
    @Serializable
    data class ApiKey(
        val set: Boolean,
        val providers: Boolean = false,
    )

    @Serializable
    data class Reason(
        val kind: String,
    )

    @Serializable
    data class Program(
        val command: String,
        val onPath: Boolean,
    )

    @Serializable
    data class Release(
        val version: String,
        val registry: Boolean,
    )

    @Serializable
    data class UnusedProgram(
        val command: String,
        val path: String,
        val version: String? = null,
        val why: Why,
    ) {
        @Serializable
        data class Why(
            val kind: String,
            val range: String? = null,
            val detail: String? = null,
        )
    }

    @Serializable
    data class Automatic(
        val on: Boolean,
        val moved: Move? = null,
        val back: Boolean = false,
        val backReason: String? = null,
        val follows: String? = null,
        val noChecksum: Boolean? = null,
    ) {
        @Serializable
        data class Move(
            val from: String,
            val to: String,
            val at: Double,
            val withdrawn: Boolean,
            val reason: String? = null,
        )
    }

    private val isMissing: Boolean
        get() = state in setOf("not-installed", "node-missing", "node-outdated")

    private val awaitsPackage: Boolean
        get() {
            val p = pkg ?: return false
            return !p.installed && state == "available" && !(p.isSdk == true && cli?.installed != null)
        }

    private fun resolvedReasonKind(): String? {
        if (uninstalled == true) return "not-installed"
        if (isMissing) {
            reason?.kind?.takeIf { it.isNotEmpty() }?.let { return it }
            return if (state == "not-installed") "not-installed" else "needs-node"
        }
        return if (awaitsPackage) "not-installed" else null
    }

    /** Harness identifier for this agent, falling back to the prefix before `~`. */
    val harnessKey: String get() = harnessId ?: id.substringBefore('~')

    /**
     * Unified harness install-state check matching desktop's `isHarnessInstalled` / `programHere`:
     * true only when an installed package, CLI, release, resolved binary, or custom binaryOverride
     * is present on disk and the harness is not marked uninstalled.
     */
    val isInstalledHarness: Boolean
        get() {
            if (uninstalled == true) return false
            if (!binaryOverride.isNullOrBlank()) return true
            if (awaitsPackage) return false
            if (cli?.installed != null) return true

            val kind = resolvedReasonKind()
            val p = pkg
            if (p != null) {
                if (!p.installed) {
                    return release != null && kind != "not-installed" && kind != "no-version"
                }
                if (!isMissing) return true
                return kind != null && kind != "not-installed" && kind != "no-version"
            }

            if (!isMissing) {
                if (!binaryCommand.isNullOrEmpty() && binaryPath == null && release == null) return false
                return true
            }
            return release != null && kind != null && kind != "not-installed" && kind != "no-version"
        }

    /** 是否已安装可直接运行。 */
    val listedInstalled: Boolean get() = uninstalled != true && !isMissing && pkg?.installed != false

    /** 新建会话时是否可启动该 Agent。 */
    val canStart: Boolean get() = uninstalled != true && !isMissing && (pkg?.installed != false || cli != null)

    /** 是否应当在主界面与菜单中列出。 */
    val isListed: Boolean get() = registered != false && disabled != true

    /** 跨主机识别同一订阅账号的唯一键（harness + email + label + tier）。 */
    val accountKey: String?
        get() {
            val acc = account ?: return null
            if (acc.kind != "account") return null
            val email = acc.email?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
            val harness = harnessId ?: id.substringBefore('~')
            return listOf(harness, email, acc.label, acc.tier ?: "").joinToString("\n")
        }

    /** 最近一次读取套餐限额的时间（毫秒）。 */
    val limitsReadAt: Double? get() = limits.maxOfOrNull { it.observedAt }

    companion object {
        /** 额外添加的 Agent 可选圆点颜色，顺序与桌面端一致。 */
        val COLORS: List<String> = listOf("teal", "violet", "amber", "rose", "green", "slate")
    }
}

/** `AgentStatus` 的领域别名。 */
typealias AgentSummary = AgentStatus

/** 过滤出应展示在页面中的 Agent 列表。 */
fun List<AgentStatus>.listedAgents(): List<AgentStatus> = filter { it.isListed }

/** 过滤并排序新建会话菜单中的可选 Agent（已安装优先）。 */
fun List<AgentStatus>.menuAgents(): List<AgentStatus> {
    val listed = filter { it.isListed && it.canStart && it.hidden != true }
    return listed.filter { it.listedInstalled } + listed.filter { !it.listedInstalled }
}

/** 配置项值：字符串或布尔开关。 */
@Serializable(with = ConfigValueSerializer::class)
sealed class ConfigValue {
    data class Text(val value: String) : ConfigValue()
    data class Bool(val value: Boolean) : ConfigValue()

    fun toJsonElement(): JsonElement = when (this) {
        is Text -> JsonPrimitive(value)
        is Bool -> JsonPrimitive(value)
    }

    companion object {
        fun string(value: String): ConfigValue = Text(value)
        fun bool(value: Boolean): ConfigValue = Bool(value)
    }
}

private object ConfigValueSerializer : KSerializer<ConfigValue> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("ConfigValue", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ConfigValue) {
        val jsonEncoder = encoder as? JsonEncoder
        if (jsonEncoder != null) {
            jsonEncoder.encodeJsonElement(value.toJsonElement())
        } else {
            when (value) {
                is ConfigValue.Text -> encoder.encodeString(value.value)
                is ConfigValue.Bool -> encoder.encodeBoolean(value.value)
            }
        }
    }

    override fun deserialize(decoder: Decoder): ConfigValue {
        val jsonDecoder = decoder as? JsonDecoder
            ?: return ConfigValue.Text(decoder.decodeString())
        val element = jsonDecoder.decodeJsonElement()
        val prim = element as? JsonPrimitive
            ?: throw SerializationException("ConfigValue 必须是字符串或布尔值")
        if (!prim.isString) {
            prim.booleanOrNull?.let { return ConfigValue.Bool(it) }
        }
        return ConfigValue.Text(prim.content)
    }
}

/**
 * An active non-standard speed tier on a session's configuration, whether driven by a multi-tier
 * `service-tier` select option or a legacy boolean `fast` / `fast-mode` switch.
 */
data class ActiveSpeed(
    val tier: Tier,
    /**
     * Display label from the host (active choice name for `service-tier`, or switch name for
     * boolean `fast`), suitable for trigger badges and accessibility descriptions.
     */
    val label: String,
    /** True when driven by a multi-tier `service-tier` select rather than a boolean fast toggle. */
    val isSelect: Boolean = false,
) {
    enum class Tier {
        FAST,
        ULTRAFAST,
    }

    val isUltrafast: Boolean get() = tier == Tier.ULTRAFAST
}

/** Configurable option exposed by an agent (model, permission mode, reasoning effort, speed tier, toggles). */
@Serializable
data class ConfigOption(
    val id: String,
    val name: String,
    val description: String? = null,
    val category: Category = Category.OTHER,
    val type: String,
    val value: ConfigValue,
    val choices: List<Choice>? = null,
    val idleOnly: Boolean? = null,
    /** Inherited value of a boolean switch when `value` is `"default"`; null until resolved. */
    val defaultValue: Boolean? = null,
    /** Scheduled value change waiting on the current turn, background work, or process restart. */
    val pending: Pending? = null,
) {
    @Serializable(with = PendingConfigWaitSerializer::class)
    enum class PendingWait(val rawValue: String) {
        TURN("turn"),
        BACKGROUND("background"),
        RESTARTING("restarting");

        companion object {
            fun fromRaw(raw: String?): PendingWait {
                val trimmed = raw?.trim()?.lowercase(Locale.ROOT) ?: return TURN
                return entries.firstOrNull { it.rawValue == trimmed } ?: TURN
            }
        }
    }

    /** Target value scheduled on the host while waiting for the current turn, background work, or restart. */
    @Serializable
    data class Pending(
        val value: String,
        val wait: PendingWait = PendingWait.TURN,
    )
    @Serializable(with = ConfigCategorySerializer::class)
    enum class Category(val rawValue: String) {
        MODE("mode"),
        MODEL("model"),
        MODEL_CONFIG("model_config"),
        THOUGHT_LEVEL("thought_level"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Category {
                val trimmed = raw?.trim()?.lowercase(Locale.ROOT) ?: return OTHER
                entries.firstOrNull { it.rawValue == trimmed }?.let { return it }
                return when (trimmed) {
                    "model-config", "speed", "service_tier", "service-tier" -> MODEL_CONFIG
                    else -> OTHER
                }
            }
        }
    }

    @Serializable
    data class Choice(
        val value: String,
        val name: String,
        val description: String? = null,
        val group: String? = null,
        /** Canonical model identifier this choice represents, when reported by the host. */
        val modelId: String? = null,
        /** The value of the choice a menu shows in place of this one, when it is another name for it. */
        val shownAs: String? = null,
    )

    /** Selected string value when this option holds a text/select choice. */
    val stringValue: String? get() = (value as? ConfigValue.Text)?.value

    /** True when this option is a boolean switch. */
    val isBoolean: Boolean get() = type == "boolean"

    /** Effective value of a boolean switch, resolving `"default"` through [defaultValue]. */
    val booleanValue: Boolean?
        get() = when (value) {
            is ConfigValue.Bool -> value.value
            is ConfigValue.Text -> if (value.value == "default") defaultValue else null
        }

    /** True when a boolean switch is effectively on. */
    val isBooleanOn: Boolean get() = booleanValue == true

    /** True when this option is a select with at least one available choice. */
    val isSelect: Boolean get() = type == "select" && !choices.isNullOrEmpty()

    /** True when this option is a model-configuration select, such as Codex's `service-tier`. */
    val isModelConfigSelect: Boolean get() = category == Category.MODEL_CONFIG && isSelect

    /** True when this option is a legacy boolean fast-mode toggle (`fast`, `fast-mode`). */
    val isFast: Boolean get() = isBoolean && id.contains("fast", ignoreCase = true)

    /**
     * True when this option is a multi-tier speed / service-tier selector (such as Codex's
     * `service-tier`, or adapter variants like `service_tier`, `serviceTier`, `speed`, `speed-tier`,
     * or legacy select `fast-mode`), emitted instead of a boolean fast toggle.
     */
    val isSpeedSelect: Boolean
        get() = isSelect &&
            category != Category.MODEL &&
            category != Category.MODE &&
            category != Category.THOUGHT_LEVEL &&
            isSpeedSelectId(id)

    /** True when this option controls processing speed as either a multi-tier select or fast toggle. */
    val isSpeedOption: Boolean get() = isSpeedSelect || isFast

    /** Currently selected choice entry when this option's string value matches one of [choices]. */
    val activeChoice: Choice?
        get() = stringValue?.let { selected -> choices?.firstOrNull { it.value == selected } }

    /**
     * Active non-standard speed tier on this option, or null when standard/off or not a speed
     * option.
     */
    val activeSpeed: ActiveSpeed?
        get() {
            if (isSpeedSelect) {
                val selected = stringValue ?: return null
                if (isStandardSpeed(selected)) return null
                val choice = activeChoice
                val label = choice?.name?.takeIf { it.isNotBlank() } ?: selected
                val ultrafast = isUltrafastSpeed(selected) ||
                    (choice != null && isUltrafastSpeed(choice.name))
                return ActiveSpeed(
                    tier = if (ultrafast) ActiveSpeed.Tier.ULTRAFAST else ActiveSpeed.Tier.FAST,
                    label = label,
                    isSelect = true,
                )
            }
            if (isFast && isBooleanOn) {
                return ActiveSpeed(
                    tier = ActiveSpeed.Tier.FAST,
                    label = name,
                    isSelect = false,
                )
            }
            return null
        }

    /** Validates whether [candidate] is accepted by this option. */
    fun takes(candidate: ConfigValue): Boolean = when (candidate) {
        is ConfigValue.Bool -> isBoolean
        is ConfigValue.Text -> !isBoolean && choices?.any { it.value == candidate.value } == true
    }

    /** Human-readable display name for [choiceValue], falling back to the raw value. */
    fun choiceName(choiceValue: String): String =
        choices?.firstOrNull { it.value == choiceValue }?.name ?: choiceValue

    /** Human-readable display name for the scheduled [pending] value, or null when none is pending. */
    val pendingValueName: String?
        get() = pending?.let { choiceName(it.value) }

    /** True when [candidate] matches the host's currently scheduled [pending] value. */
    fun matchesPending(candidate: ConfigValue): Boolean =
        candidate is ConfigValue.Text && pending?.value == candidate.value

    /** Human-readable display name for the active value. */
    val valueName: String
        get() {
            if (isBoolean) {
                booleanValue?.let { return if (it) "On" else "Off" }
            }
            return when (value) {
                is ConfigValue.Bool -> if (value.value) "On" else "Off"
                is ConfigValue.Text -> choiceName(value.value)
            }
        }

    companion object {
        const val SERVICE_TIER_ID = "service-tier"
        const val FAST_MODE_ID = "fast-mode"

        private val OPTION_KEY_SEPARATOR_REGEX = Regex("""[\s_-]+""")
        private val SPEED_SELECT_KEYS = setOf("servicetier", "speed", "speedtier", "fastmode", "fast")
        private val STANDARD_SPEED_ALIASES = setOf("default", "standard", "off", "normal")
        private val FAST_SPEED_ALIASES = setOf("fast", "priority", "on")
        private val ULTRAFAST_SPEED_REGEX = Regex("""ultra[\s_-]*fast""", RegexOption.IGNORE_CASE)

        /** Normalizes an option identifier for case- and separator-insensitive matching. */
        internal fun normalizeOptionKey(id: String): String =
            id.trim().lowercase(Locale.ROOT).replace(OPTION_KEY_SEPARATOR_REGEX, "")

        /** True when [id] names a multi-tier speed or service-tier selector. */
        fun isSpeedSelectId(id: String): Boolean = normalizeOptionKey(id) in SPEED_SELECT_KEYS

        /** True when [id] names either a speed selector or a boolean fast toggle. */
        fun isSpeedOptionId(id: String): Boolean =
            isSpeedSelectId(id) || id.contains("fast", ignoreCase = true)

        /** True when a speed-tier value represents the standard (non-accelerated) tier. */
        fun isStandardSpeed(value: String): Boolean {
            val normalized = value.trim().lowercase(Locale.ROOT)
            return normalized.isEmpty() || normalized in STANDARD_SPEED_ALIASES
        }

        /** True when a speed-tier value or label represents the Fast / Priority tier. */
        fun isFastSpeedAlias(value: String): Boolean =
            value.trim().lowercase(Locale.ROOT) in FAST_SPEED_ALIASES

        /** True when a speed-tier value or choice label represents an ultrafast tier. */
        fun isUltrafastSpeed(value: String): Boolean = ULTRAFAST_SPEED_REGEX.containsMatchIn(value)

        /**
         * Builds a model option focused on [value], falling back to a synthetic select option when
         * cached model choices are not loaded yet so model-pool filtering still runs.
         */
        fun modelOption(option: ConfigOption?, value: String?): ConfigOption? {
            if (value == null || value.trim().isEmpty()) return null
            if (option != null) {
                return option.copy(value = ConfigValue.Text(value))
            }
            return ConfigOption(
                id = "model",
                name = "Model",
                description = null,
                category = Category.MODEL,
                type = "select",
                value = ConfigValue.Text(value),
                choices = emptyList(),
                idleOnly = null,
            )
        }
    }
}

private object ConfigCategorySerializer : KSerializer<ConfigOption.Category> {
    override val descriptor = PrimitiveSerialDescriptor("ConfigOptionCategory", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ConfigOption.Category) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ConfigOption.Category =
        ConfigOption.Category.fromRaw(decoder.decodeString())
}

private object PendingConfigWaitSerializer : KSerializer<ConfigOption.PendingWait> {
    override val descriptor = PrimitiveSerialDescriptor("ConfigOptionPendingWait", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ConfigOption.PendingWait) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ConfigOption.PendingWait =
        ConfigOption.PendingWait.fromRaw(decoder.decodeString())
}

/** Returns all boolean toggle options rendered as switches in the model menu. */
fun List<ConfigOption>.switches(): List<ConfigOption> = filter { it.isBoolean }

/**
 * Returns model-configuration select options (such as Codex's `service-tier` speed picker)
 * rendered as segmented controls in the model menu.
 */
fun List<ConfigOption>.modelConfigSelects(): List<ConfigOption> =
    filter { it.isModelConfigSelect || it.isSpeedSelect }

/** Returns the primary speed control option, preferring a multi-tier selector over a fast toggle. */
fun List<ConfigOption>.speedOption(): ConfigOption? =
    firstOrNull { it.isSpeedSelect } ?: firstOrNull { it.isFast }

/**
 * Returns the active non-standard speed tier across these options, preferring a multi-tier
 * `service-tier` select over a legacy boolean fast switch.
 */
fun List<ConfigOption>.activeSpeed(): ActiveSpeed? =
    firstOrNull { it.isSpeedSelect }?.activeSpeed ?: firstOrNull { it.isFast }?.activeSpeed

/** True when any accelerated speed tier (select or legacy boolean fast mode) is active. */
fun List<ConfigOption>.isFastOn(): Boolean = activeSpeed() != null

/**
 * Translates a speed pick across single-tier (`fast-mode` / `fast` boolean) and multi-tier
 * (`service-tier` / `service_tier` / `speed` select) forms when [option]'s own id is not in [picks]
 * but a peer speed option id is. Returns null when no equivalent value exists on [option]
 * (for example `ultrafast` or `flex` on a Fast-only boolean toggle).
 */
fun resolveCrossSpeedPick(
    option: ConfigOption,
    picks: Map<String, ConfigValue>,
): ConfigValue? {
    if (!option.isSpeedOption || option.id in picks) return null
    val peerEntry = picks.entries.lastOrNull { (peerId, _) ->
        peerId != option.id && ConfigOption.isSpeedOptionId(peerId)
    } ?: return null
    val peerValue = peerEntry.value
    if (option.isFast) {
        return when (peerValue) {
            is ConfigValue.Bool -> peerValue
            is ConfigValue.Text -> when {
                ConfigOption.isStandardSpeed(peerValue.value) -> ConfigValue.Bool(false)
                ConfigOption.isFastSpeedAlias(peerValue.value) -> ConfigValue.Bool(true)
                else -> null
            }
        }
    }
    if (option.isSpeedSelect) {
        val choices = option.choices.orEmpty()
        if (choices.isEmpty()) return null
        return when (peerValue) {
            is ConfigValue.Bool -> {
                val choice = if (peerValue.value) {
                    choices.firstOrNull {
                        ConfigOption.isFastSpeedAlias(it.value) || ConfigOption.isFastSpeedAlias(it.name)
                    }
                } else {
                    choices.firstOrNull { ConfigOption.isStandardSpeed(it.value) }
                }
                choice?.let { ConfigValue.Text(it.value) }
            }
            is ConfigValue.Text -> {
                val raw = peerValue.value.trim()
                val matched = choices.firstOrNull { it.value.equals(raw, ignoreCase = true) }
                    ?: when {
                        ConfigOption.isStandardSpeed(raw) ->
                            choices.firstOrNull { ConfigOption.isStandardSpeed(it.value) }
                        ConfigOption.isFastSpeedAlias(raw) ->
                            choices.firstOrNull {
                                ConfigOption.isFastSpeedAlias(it.value) || ConfigOption.isFastSpeedAlias(it.name)
                            }
                        ConfigOption.isUltrafastSpeed(raw) ->
                            choices.firstOrNull {
                                ConfigOption.isUltrafastSpeed(it.value) || ConfigOption.isUltrafastSpeed(it.name)
                            }
                        else -> null
                    }
                matched?.let { ConfigValue.Text(it.value) }
            }
        }
    }
    return null
}

/**
 * Applies a single user option pick onto [picks], keeping peer speed keys mutually exclusive and
 * carrying or clearing `thought_level` picks when switching models so unsupported effort levels are
 * not sent to the target model.
 */
fun applyConfigOptionPick(
    picks: Map<String, ConfigValue>,
    options: List<ConfigOption>,
    levels: Map<String, ConfigOption> = emptyMap(),
    optionId: String,
    value: ConfigValue,
    noLevels: List<String> = emptyList(),
): Map<String, ConfigValue> {
    val next = LinkedHashMap(picks)
    val pickedOption = options.firstOrNull { it.id == optionId }
    val isSpeedPick = pickedOption?.isSpeedOption == true || ConfigOption.isSpeedOptionId(optionId)
    if (isSpeedPick) {
        val staleSpeedIds = next.keys.filter { key ->
            key != optionId && (
                options.any { it.id == key && it.isSpeedOption } || ConfigOption.isSpeedOptionId(key)
                )
        }
        staleSpeedIds.forEach { next.remove(it) }
    }
    next[optionId] = value

    val isModelPick = pickedOption?.category == ConfigOption.Category.MODEL && !pickedOption.isBoolean
    if (isModelPick && value is ConfigValue.Text) {
        val currentBaseModel = pickedOption?.stringValue
        val targetLevel = if (value.value in noLevels) {
            null
        } else {
            levels[value.value]
                ?: if (currentBaseModel == value.value) {
                    options.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
                } else {
                    null
                }
        }
        val effortIds = buildSet {
            options.filter { it.category == ConfigOption.Category.THOUGHT_LEVEL }.forEach { add(it.id) }
            levels.values.filter { it.category == ConfigOption.Category.THOUGHT_LEVEL }.forEach { add(it.id) }
        }
        for (effortId in effortIds) {
            val prev = next[effortId] ?: continue
            val carried = if (targetLevel?.id == effortId && prev is ConfigValue.Text) {
                carriedLevel(targetLevel, prev.value)?.let { ConfigValue.Text(it) }
            } else {
                null
            }
            if (carried == null) {
                next.remove(effortId)
            } else {
                next[effortId] = carried
            }
        }
    }
    return next
}

/**
 * Orders option ids for sequential host application: model first (its choices govern effort and
 * speed options), then model_config / speed options, thought_level, other options, and mode last.
 */
fun orderStartOptionIds(
    config: List<ConfigOption>,
    ids: Collection<String>,
): List<String> {
    fun rank(optionId: String): Int {
        val option = config.firstOrNull { it.id == optionId }
        return when {
            option?.category == ConfigOption.Category.MODEL -> 0
            option?.category == ConfigOption.Category.MODEL_CONFIG ||
                option?.isSpeedOption == true ||
                ConfigOption.isSpeedOptionId(optionId) -> 1
            option?.category == ConfigOption.Category.THOUGHT_LEVEL -> 2
            option?.category == ConfigOption.Category.MODE || optionId == "mode" -> 4
            else -> 3
        }
    }
    return ids.sortedBy(::rank)
}

/**
 * Overlays pending local picks onto current options and aligns per-model effort levels and cross-form
 * speed picks. While another model is picked, the level is the one that model offered when last seen;
 * for the model in use these options hold the host's own answer, which [levels] and [noLevels], long
 * out of date as they may be, never replace.
 */
fun List<ConfigOption>.showing(
    picks: Map<String, ConfigValue>,
    levels: Map<String, ConfigOption> = emptyMap(),
    noLevels: List<String> = emptyList(),
): List<ConfigOption> {
    val modelOption = firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    val pickedModel = modelOption?.let { opt ->
        val chosen = picks[opt.id] as? ConfigValue.Text
        chosen?.value?.takeIf { it != opt.stringValue && opt.takes(chosen) }
    }
    val hidesLevel = pickedModel != null && pickedModel in noLevels
    val hasLevel = any { it.category == ConfigOption.Category.THOUGHT_LEVEL }
    val addedLevel = if (!hasLevel && !hidesLevel && pickedModel != null) levels[pickedModel] else null

    fun applyPick(raw: ConfigOption): ConfigOption {
        val directPick = picks[raw.id]
        val resolvedPick = when {
            directPick != null && raw.takes(directPick) -> directPick
            directPick is ConfigValue.Text && raw.category == ConfigOption.Category.THOUGHT_LEVEL ->
                carriedLevel(raw, directPick.value)?.let { ConfigValue.Text(it) }
            directPick == null && raw.isSpeedOption ->
                resolveCrossSpeedPick(raw, picks)?.takeIf { raw.takes(it) }
            else -> null
        }
        if (resolvedPick == null) return raw
        if (raw.matchesPending(resolvedPick)) return raw
        return raw.copy(value = resolvedPick, pending = null)
    }

    val resolved = ArrayList<ConfigOption>(size + if (addedLevel != null) 1 else 0)
    for (raw in this) {
        var option = raw
        if (option.category == ConfigOption.Category.THOUGHT_LEVEL) {
            // Hide thought_level when the picked model is known not to offer effort levels.
            if (hidesLevel) continue
            if (pickedModel != null) {
                levels[pickedModel]?.let { option = it }
            }
        }
        resolved.add(applyPick(option))
    }

    if (addedLevel != null) {
        // Restore thought_level when switching from a no-level default model to one that supports levels.
        val extra = applyPick(addedLevel)
        val modelIndex = resolved.indexOfFirst { it.category == ConfigOption.Category.MODEL }
        val insertAt = if (modelIndex >= 0) modelIndex + 1 else resolved.size
        resolved.add(insertAt, extra)
    }
    return resolved
}

/** Builds the initial option map sent to `sessions.create`. */
fun List<ConfigOption>.startValues(picks: Map<String, ConfigValue>): Map<String, ConfigValue> {
    val values = LinkedHashMap<String, ConfigValue>()
    for (option in this) {
        val directPick = picks[option.id]?.takeIf { option.takes(it) }
        val pick = directPick ?: if (option.id !in picks && option.isSpeedOption) {
            resolveCrossSpeedPick(option, picks)?.takeIf { option.takes(it) }
        } else {
            null
        }
        if (option.category == ConfigOption.Category.OTHER && !option.isSpeedOption) {
            if (pick != null) values[option.id] = pick
        } else {
            values[option.id] = pick ?: option.value
        }
    }
    return values
}

/** Snapshot of an agent's cached and remembered config options before a session starts. */
@Serializable
data class AgentOptions(
    val agentId: String,
    val config: List<ConfigOption> = emptyList(),
    /** Last observed `thought_level` option per model choice value. */
    val levels: Map<String, ConfigOption>? = null,
    /** Models observed not to offer a `thought_level` option, preventing fallback to default model levels. */
    val noLevels: List<String>? = null,
    val remembered: Map<String, ConfigValue> = emptyMap(),
    val observedAt: Double = 0.0,
    /** Host-configured default permission mode for new sessions of this agent. */
    val startMode: String? = null,
) {
    /** Returns true when [model] has been observed not to offer a `thought_level` option. */
    fun hasNoLevels(model: String?): Boolean = model != null && noLevels?.contains(model) == true

    /**
     * Resolves the `thought_level` option for [model]; returns null when [model] is known to have
     * no effort levels, otherwise prefers the per-model cached level option over the default config.
     */
    fun effortOption(model: String?): ConfigOption? {
        if (hasNoLevels(model)) return null
        val own = model?.let { levels?.get(it) }
        val option = own ?: config.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
        return option?.takeIf { !it.choices.isNullOrEmpty() }
    }

    /** All `thought_level` option IDs observed across the default config and per-model cached levels. */
    val thoughtLevelIds: Set<String>
        get() = buildSet {
            config.filter { it.category == ConfigOption.Category.THOUGHT_LEVEL }.forEach { add(it.id) }
            levels?.values?.filter { it.category == ConfigOption.Category.THOUGHT_LEVEL }?.forEach { add(it.id) }
        }

    /** Merges agent defaults, remembered selections, configured start mode, and local picks. */
    fun startConfig(picks: Map<String, ConfigValue> = emptyMap()): List<ConfigOption> {
        val carriedIds = config.filter {
            it.category in setOf(
                ConfigOption.Category.MODEL,
                ConfigOption.Category.MODEL_CONFIG,
                ConfigOption.Category.THOUGHT_LEVEL,
            ) || it.isSpeedOption
        }.map { it.id }.toSet() + thoughtLevelIds
        val hasSpeedOption = config.any { it.isSpeedOption }
        val explicitSpeedPicked = picks.keys.any { key ->
            config.any { it.id == key && it.isSpeedOption } || ConfigOption.isSpeedOptionId(key)
        }
        val values = LinkedHashMap<String, ConfigValue>()
        for ((id, value) in remembered) {
            val isPeerSpeed = hasSpeedOption && ConfigOption.isSpeedOptionId(id)
            if (id in carriedIds || isPeerSpeed) {
                if (explicitSpeedPicked && (isPeerSpeed || config.any { it.id == id && it.isSpeedOption })) {
                    continue
                }
                values[id] = value
            }
        }
        if (startMode != null) {
            val modeOpt = config.firstOrNull { it.category == ConfigOption.Category.MODE && !it.isBoolean }
            if (modeOpt != null) values[modeOpt.id] = ConfigValue.Text(startMode)
        }
        values.putAll(picks)
        return config.showing(picks = values, levels = levels ?: emptyMap(), noLevels = noLevels.orEmpty())
    }
}

/** 模型的速度、质量、成本五格评分（1-5），规则 1:1 对照 iOS `ModelMenu.swift`。 */
@Serializable
data class ModelRating(
    val speed: Int,
    val quality: Int,
    val cost: Int,
) {
    companion object {
        private val LONG_CONTEXT_REGEX = Regex("""(?i)\b1m\b|1m context|\[1m\]""")

        private val FAMILIES: List<Pair<Regex, ModelRating>> = listOf(
            Regex("(?i)fable") to ModelRating(speed = 1, quality = 5, cost = 5),
            Regex("(?i)opus") to ModelRating(speed = 2, quality = 5, cost = 4),
            Regex("(?i)sonnet") to ModelRating(speed = 4, quality = 4, cost = 3),
            Regex("(?i)haiku") to ModelRating(speed = 5, quality = 3, cost = 1),
            Regex("""(?i)\bsol\b|-sol\b""") to ModelRating(speed = 2, quality = 5, cost = 4),
            Regex("(?i)astra") to ModelRating(speed = 1, quality = 5, cost = 5),
            Regex("(?i)terra") to ModelRating(speed = 3, quality = 4, cost = 3),
            Regex("(?i)luna") to ModelRating(speed = 5, quality = 3, cost = 2),
            // 快速档位（如 Gemini Flash）优先于所属厂商基础行匹配
            Regex("(?i)flash|lite|turbo") to ModelRating(speed = 5, quality = 3, cost = 1),
            // Gemini 优先于 mini 行匹配（防止 MiniMax 被 mini 误判）
            Regex("(?i)gemini") to ModelRating(speed = 3, quality = 5, cost = 3),
            Regex("(?i)minimax") to ModelRating(speed = 3, quality = 4, cost = 1),
            Regex("(?i)nano") to ModelRating(speed = 5, quality = 2, cost = 1),
            Regex("(?i)mini") to ModelRating(speed = 5, quality = 3, cost = 1),
            Regex("(?i)deepseek") to ModelRating(speed = 3, quality = 4, cost = 1),
            Regex("""(?i)kimi|\bk2\b""") to ModelRating(speed = 3, quality = 4, cost = 2),
            Regex("(?i)qwen") to ModelRating(speed = 3, quality = 4, cost = 2),
            Regex("(?i)glm") to ModelRating(speed = 3, quality = 4, cost = 2),
            Regex("(?i)grok") to ModelRating(speed = 3, quality = 4, cost = 3),
            Regex("(?i)gpt-?oss") to ModelRating(speed = 4, quality = 3, cost = 1),
            Regex("(?i)codex") to ModelRating(speed = 3, quality = 4, cost = 3),
            Regex("""(?i)gpt-?\d""") to ModelRating(speed = 3, quality = 4, cost = 3),
            Regex("""(?i)\bo[134]\b""") to ModelRating(speed = 2, quality = 5, cost = 4),
        )

        /** 计算列表行对应的评分；Default 项取其 description 所指模型的评分。 */
        fun ofRow(choice: ConfigOption.Choice): ModelRating? {
            val isDefault = choice.value.equals("default", ignoreCase = true) ||
                choice.name.lowercase().startsWith("default")
            if (!isDefault) return of(choice)
            val desc = choice.description ?: return null
            return of(ConfigOption.Choice(value = desc, name = desc))
        }

        /** 按模型家族给出五格评分；旧版本质量降一格，1M 长上下文成本升一格。 */
        fun of(choice: ConfigOption.Choice): ModelRating? {
            val text = "${choice.value} ${choice.name}"
            val found = FAMILIES.firstOrNull { it.first.containsMatchIn(text) }?.second ?: return null
            val older = choice.group?.contains("older", ignoreCase = true) == true
            val longContext = LONG_CONTEXT_REGEX.containsMatchIn(text)
            return ModelRating(
                speed = found.speed,
                quality = (found.quality - if (older) 1 else 0).coerceIn(1, 5),
                cost = (found.cost + if (longContext) 1 else 0).coerceIn(1, 5),
            )
        }
    }
}

/** 模型展示信息：整合选项定义、五格评分与可选推理档位。 */
@Serializable
data class ModelInfo(
    val id: String,
    val name: String,
    val description: String? = null,
    val group: String? = null,
    val rating: ModelRating? = null,
    /** 该模型支持的推理档位列表（如 low/medium/high/max）。 */
    val reasoningLevels: List<ConfigOption.Choice> = emptyList(),
    /** 当前默认或选中的推理档位值。 */
    val defaultReasoningLevel: String? = null,
) {
    companion object {
        /** 从 ConfigOption.Choice 与可选推理档位配置构建 ModelInfo。 */
        fun fromChoice(choice: ConfigOption.Choice, levelOption: ConfigOption? = null): ModelInfo =
            ModelInfo(
                id = choice.value,
                name = choice.name,
                description = choice.description,
                group = choice.group,
                rating = ModelRating.ofRow(choice),
                reasoningLevels = levelOption?.choices ?: emptyList(),
                defaultReasoningLevel = (levelOption?.value as? ConfigValue.Text)?.value,
            )
    }
}

/** Kettu-synthesized option id for session-scoped "Always allow in this session". */
const val KETTU_ALLOW_SESSION_OPTION_ID: String = "__kettu_allow_session__"

/** Kettu-synthesized option id for Bot-scoped persistent MCP tool authorization ("Always allow for this Bot"). */
const val KETTU_ALLOW_BOT_MCP_OPTION_ID: String = "__kettu_allow_bot_mcp__"

/** 权限选项类型。 */
@Serializable(with = PermissionKindSerializer::class)
enum class PermissionKind(val rawValue: String) {
    ALLOW_ONCE("allow_once"),
    ALLOW_ALWAYS("allow_always"),
    REJECT_ONCE("reject_once"),
    REJECT_ALWAYS("reject_always");

    /** 该选项是否表示允许执行。 */
    val allows: Boolean get() = this == ALLOW_ONCE || this == ALLOW_ALWAYS

    companion object {
        fun fromRaw(raw: String?): PermissionKind =
            entries.firstOrNull { it.rawValue == raw } ?: REJECT_ONCE
    }
}

private object PermissionKindSerializer : KSerializer<PermissionKind> {
    override val descriptor = PrimitiveSerialDescriptor("PermissionKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PermissionKind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): PermissionKind = PermissionKind.fromRaw(decoder.decodeString())
}

/** 会话权限模式（对应 ConfigOption.Category.MODE 中的常见模式及自定义模式）。 */
@Serializable
data class PermissionMode(
    val id: String,
    val name: String,
    val description: String? = null,
) {
    companion object {
        const val DEFAULT: String = "default"
        const val PLAN: String = "plan"
        const val ACCEPT_EDITS: String = "acceptEdits"
        const val DONT_ASK: String = "dontAsk"
        const val BYPASS_PERMISSIONS: String = "bypassPermissions"

        fun fromChoice(choice: ConfigOption.Choice): PermissionMode =
            PermissionMode(id = choice.value, name = choice.name, description = choice.description)
    }
}

/** 轮次停止原因。 */
@Serializable(with = StopReasonSerializer::class)
enum class StopReason(val rawValue: String) {
    END_TURN("end_turn"),
    MAX_TOKENS("max_tokens"),
    MAX_TURN_REQUESTS("max_turn_requests"),
    REFUSAL("refusal"),
    CANCELLED("cancelled");

    companion object {
        fun fromRaw(raw: String?): StopReason =
            entries.firstOrNull { it.rawValue == raw } ?: END_TURN
    }
}

private object StopReasonSerializer : KSerializer<StopReason> {
    override val descriptor = PrimitiveSerialDescriptor("StopReason", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: StopReason) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): StopReason = StopReason.fromRaw(decoder.decodeString())
}

// ============================================================================
// 会话内容、附件、计划与上下文用量（对照 Session.swift / PlanDiff.swift）
// ============================================================================

/** 斜杠命令定义。 */
@Serializable
data class SlashCommand(
    val name: String,
    val description: String,
    val inputHint: String? = null,
    val source: CommandSource? = null,
    /** 命令类别：`"skill"` 表示可堆叠的内联 Skill，`"command"` 或省略表示独占前导命令。 */
    val kind: String? = null,
) {
    /** 当前条目是否为可内联插入并堆叠的 Skill。 */
    val isSkill: Boolean
        get() = kind.equals("skill", ignoreCase = true)
}

/** 用户发送消息的一段内容（纯文本、展开的斜杠命令或引用）。 */
@Serializable(with = UserContentSerializer::class)
sealed class UserContent {
    data class Text(val text: String) : UserContent()
    /** 文本以 Kettu 命令开头，主机已将其展开；`text` 仍保留用户输入原文。 */
    data class Command(val text: String, val command: CommandRun) : UserContent()
    data class Ref(val ref: ContentRef) : UserContent()
}

private object UserContentSerializer : KSerializer<UserContent> {
    override val descriptor = buildClassSerialDescriptor("UserContent")

    override fun serialize(encoder: Encoder, value: UserContent) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("UserContent 仅支持 JSON 编码")
        val obj = when (value) {
            is UserContent.Text -> buildJsonObject {
                put("type", "text")
                put("text", value.text)
            }
            is UserContent.Command -> buildJsonObject {
                put("type", "text")
                put("text", value.text)
            }
            is UserContent.Ref -> buildJsonObject {
                put("type", "ref")
                put("ref", ModelJson.encodeToJsonElement(value.ref))
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): UserContent {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("UserContent 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("UserContent 必须是 JSON 对象")
        return when (obj.str("type")) {
            "ref" -> {
                val refEl = obj["ref"] ?: throw SerializationException("UserContent(ref) 缺少 ref 字段")
                UserContent.Ref(ModelJson.decodeFromJsonElement<ContentRef>(refEl))
            }
            else -> {
                val text = obj.str("text") ?: ""
                val run = obj["command"]?.takeIf { it !is JsonNull }?.let {
                    runCatching { ModelJson.decodeFromJsonElement<CommandRun>(it) }.getOrNull()
                }
                if (run != null) UserContent.Command(text, run) else UserContent.Text(text)
            }
        }
    }
}

/** 将用户消息中的所有文本段落以换行符拼接。 */
fun List<UserContent>.plainText(): String = mapNotNull {
    when (it) {
        is UserContent.Text -> it.text
        is UserContent.Command -> it.text
        is UserContent.Ref -> null
    }
}.joinToString("\n")

/** 返回消息中展开的 Kettu 斜杠命令（若有）。 */
fun List<UserContent>.commandRun(): CommandRun? =
    firstNotNullOfOrNull { (it as? UserContent.Command)?.command }

/** 附件元数据。 */
@Serializable
data class Attachment(
    val id: String,
    val type: String,
    val name: String,
    val uri: String? = null,
    val mimeType: String? = null,
    val size: Int? = null,
    val sent: String? = null,
    val thumb: String? = null,
    val blob: String? = null,
)

/** 消息或工具内容中的非文本引用（图片、音视频、链接、附件、终端、网页标签、设备、插件引用等）。 */
@Serializable(with = ContentRefSerializer::class)
sealed class ContentRef {
    data class Image(val mimeType: String, val data: String? = null, val blob: String? = null) : ContentRef()
    data class Audio(val mimeType: String, val data: String = "", val size: Int = 0, val name: String? = null, val blob: String? = null) : ContentRef()
    data class Video(val mimeType: String, val data: String = "", val size: Int = 0, val name: String? = null, val blob: String? = null) : ContentRef()
    data class Link(val uri: String, val name: String) : ContentRef()
    data class AttachmentRef(val attachment: Attachment) : ContentRef()
    data class Terminal(val id: String, val name: String) : ContentRef()
    data class Page(val tabId: String, val name: String) : ContentRef()
    data class Device(val id: String, val name: String) : ContentRef()
    data class Plugin(val mention: PluginMentionRef) : ContentRef()
    data class Unsupported(val label: String) : ContentRef()
}

private object ContentRefSerializer : KSerializer<ContentRef> {
    override val descriptor = buildClassSerialDescriptor("ContentRef")

    override fun serialize(encoder: Encoder, value: ContentRef) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("ContentRef 仅支持 JSON 编码")
        val obj = when (value) {
            is ContentRef.Image -> buildJsonObject {
                put("kind", "image")
                put("mimeType", value.mimeType)
                value.data?.let { put("data", it) }
                value.blob?.let { put("blob", it) }
            }
            is ContentRef.Audio -> buildJsonObject {
                put("kind", "audio")
                put("mimeType", value.mimeType)
                if (value.data.isNotEmpty()) put("data", value.data)
                value.blob?.let { put("blob", it) }
                put("size", value.size)
                value.name?.let { put("name", it) }
            }
            is ContentRef.Video -> buildJsonObject {
                put("kind", "video")
                put("mimeType", value.mimeType)
                if (value.data.isNotEmpty()) put("data", value.data)
                value.blob?.let { put("blob", it) }
                put("size", value.size)
                value.name?.let { put("name", it) }
            }
            is ContentRef.Link -> buildJsonObject {
                put("kind", "link")
                put("uri", value.uri)
                put("name", value.name)
            }
            is ContentRef.AttachmentRef -> buildJsonObject {
                put("kind", "attachment")
                put("attachment", ModelJson.encodeToJsonElement(value.attachment))
            }
            is ContentRef.Terminal -> buildJsonObject {
                put("kind", "terminal")
                put("terminalId", value.id)
                put("name", value.name)
            }
            is ContentRef.Page -> buildJsonObject {
                put("kind", "page")
                put("tabId", value.tabId)
                put("name", value.name)
            }
            is ContentRef.Device -> buildJsonObject {
                put("kind", "device")
                put("deviceId", value.id)
                put("name", value.name)
            }
            is ContentRef.Plugin -> buildJsonObject {
                put("kind", "plugin")
                put("pluginId", value.mention.pluginId)
                put("source", value.mention.source)
                put("item", value.mention.item)
                put("word", value.mention.word)
                put("name", value.mention.name)
            }
            is ContentRef.Unsupported -> buildJsonObject {
                put("kind", "unsupported")
                put("label", value.label)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ContentRef {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ContentRef 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ContentRef 必须是 JSON 对象")
        val kind = obj.str("kind") ?: ""
        return when (kind) {
            "image" -> ContentRef.Image(
                mimeType = obj.str("mimeType") ?: "image/png",
                data = obj.str("data"),
                blob = obj.str("blob"),
            )
            "audio" -> ContentRef.Audio(
                mimeType = obj.str("mimeType") ?: "audio/mpeg",
                data = obj.str("data") ?: "",
                size = obj["size"]?.let { (it as? JsonPrimitive)?.intOrNull } ?: 0,
                name = obj.str("name"),
                blob = obj.str("blob"),
            )
            "video" -> ContentRef.Video(
                mimeType = obj.str("mimeType") ?: "video/mp4",
                data = obj.str("data") ?: "",
                size = obj["size"]?.let { (it as? JsonPrimitive)?.intOrNull } ?: 0,
                name = obj.str("name"),
                blob = obj.str("blob"),
            )
            "link" -> ContentRef.Link(
                uri = obj.str("uri") ?: "",
                name = obj.str("name") ?: "",
            )
            "attachment" -> {
                val attEl = obj["attachment"]
                val decoded = attEl?.let {
                    runCatching { ModelJson.decodeFromJsonElement<Attachment>(it) }.getOrNull()
                }
                if (decoded != null) {
                    ContentRef.AttachmentRef(decoded)
                } else {
                    ContentRef.Unsupported(label = obj.str("label") ?: obj.str("name") ?: "attachment")
                }
            }
            "terminal" -> ContentRef.Terminal(
                id = obj.str("terminalId") ?: "",
                name = obj.str("name") ?: "",
            )
            "page" -> ContentRef.Page(
                tabId = obj.str("tabId") ?: "",
                name = obj.str("name") ?: "",
            )
            "device" -> ContentRef.Device(
                id = obj.str("deviceId") ?: "",
                name = obj.str("name") ?: "",
            )
            "plugin" -> ContentRef.Plugin(
                PluginMentionRef(
                    pluginId = obj.str("pluginId") ?: "",
                    source = obj.str("source") ?: "",
                    item = obj.str("item") ?: "",
                    word = obj.str("word") ?: "",
                    name = obj.str("name") ?: "",
                ),
            )
            else -> ContentRef.Unsupported(label = obj.str("label") ?: kind)
        }
    }
}

/** 计划条目的单个待办项。 */
@Serializable
data class PlanItem(
    val content: String,
    val priority: String = "medium",
    val status: Status = Status.PENDING,
) {
    @Serializable(with = PlanItemStatusSerializer::class)
    enum class Status(val rawValue: String) {
        PENDING("pending"),
        IN_PROGRESS("in_progress"),
        COMPLETED("completed");

        companion object {
            fun fromRaw(raw: String?): Status =
                entries.firstOrNull { it.rawValue == raw } ?: PENDING
        }
    }
}

private object PlanItemStatusSerializer : KSerializer<PlanItem.Status> {
    override val descriptor = PrimitiveSerialDescriptor("PlanItemStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PlanItem.Status) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): PlanItem.Status = PlanItem.Status.fromRaw(decoder.decodeString())
}

/** 会话当前计划的聚合视图状态（汇总步骤项与完成数）。 */
@Serializable
data class PlanState(
    val items: List<PlanItem> = emptyList(),
) {
    val done: Int get() = items.count { it.status == PlanItem.Status.COMPLETED }
    val total: Int get() = items.size
    val current: PlanItem? get() = items.firstOrNull { it.status == PlanItem.Status.IN_PROGRESS }
    val progress: PlanProgress?
        get() = if (items.isEmpty()) null else PlanProgress(
            done = done,
            total = total,
            current = items.indexOfFirst { it.status == PlanItem.Status.IN_PROGRESS }
                .takeIf { it >= 0 }
                ?.let { idx -> PlanProgress.Step(idx, items[idx].content.lineSequence().firstOrNull().orEmpty()) },
        )
}

/** 计划前后版本对比单行结果。 */
sealed class PlanLine {
    data class Same(val count: Int) : PlanLine()
    data class Removed(val text: String) : PlanLine()
    data class Added(val text: String) : PlanLine()
}

/** Plan 审批卡片的逐行 LCS 对比工具（1:1 对照 PlanDiff.swift）。 */
object PlanDiff {
    private val HEADING_REGEX = Regex("""^#{1,6}\s+""")
    private val INLINE_MARK_REGEX = Regex("""(\*\*|__|`)(.+?)\1""")

    /** 对比 `previous` 与 `next`，输出最小删除/新增差异并将连续相同行折叠为数量。 */
    fun lines(from: String, to: String): List<PlanLine> {
        val a = plain(from)
        val b = plain(to)
        val width = b.size + 1
        val table = IntArray((a.size + 1) * width)
        for (i in a.size - 1 downTo 0) {
            for (j in b.size - 1 downTo 0) {
                table[i * width + j] = if (a[i] == b[j]) {
                    table[(i + 1) * width + j + 1] + 1
                } else {
                    maxOf(table[(i + 1) * width + j], table[i * width + j + 1])
                }
            }
        }
        val out = ArrayList<PlanLine>()
        fun appendSame() {
            val last = out.lastOrNull()
            if (last is PlanLine.Same) {
                out[out.lastIndex] = PlanLine.Same(last.count + 1)
            } else {
                out.add(PlanLine.Same(1))
            }
        }
        var i = 0
        var j = 0
        while (i < a.size && j < b.size) {
            when {
                a[i] == b[j] -> {
                    appendSame(); i++; j++
                }
                table[(i + 1) * width + j] >= table[i * width + j + 1] -> {
                    out.add(PlanLine.Removed(a[i])); i++
                }
                else -> {
                    out.add(PlanLine.Added(b[j])); j++
                }
            }
        }
        while (i < a.size) {
            out.add(PlanLine.Removed(a[i])); i++
        }
        while (j < b.size) {
            out.add(PlanLine.Added(b[j])); j++
        }
        return out
    }

    /** 去除 Markdown 标题井号、加粗和行内代码反引号并过滤空行。 */
    fun plain(markdown: String): List<String> =
        markdown.split('\n').map { line ->
            line.trim()
                .replace(HEADING_REGEX, "")
                .replace(INLINE_MARK_REGEX, "$2")
        }.filter { it.isNotEmpty() }
}

/** 队列中的单条批注评论汇总信息。 */
@Serializable
data class QueuedComments(
    val count: Int,
    val text: String,
) {
    companion object {
        const val MAX_TEXT: Int = 500
    }
}

/** Bot attribution carried when a Bot writes into one of the user's own sessions. */
@Serializable
data class FromBot(
    val id: String,
    val name: String,
    val avatar: BotAvatar? = null,
    val level: BotGrantLevel = BotGrantLevel.READ,
)

/** File returned alongside a Bot handoff result, relative to the Bot's space root. */
@Serializable
data class FromHandoffFile(
    val name: String,
    val path: String,
    val bytes: Long = 0L,
)

/** Result of a job handed to a Bot, rendered as a handoff card in the calling session. */
@Serializable
data class FromHandoff(
    val id: String,
    val botId: String,
    val name: String,
    val avatar: BotAvatar? = null,
    val title: String,
    val status: String = "completed",
    val result: String? = null,
    val tookMs: Double = 0.0,
    val files: List<FromHandoffFile>? = null,
)

/** Channel origin metadata attached to a user message received from an external Bot channel. */
@Serializable
data class FromChannel(
    val channelKey: String,
    val title: String,
    val chatTitle: String? = null,
    val senderLabel: String? = null,
    val messageId: String? = null,
    val topicId: String? = null,
    val deliveryId: String? = null,
    val quoted: Quoted? = null,
) {
    @Serializable
    data class Quoted(
        val authorLabel: String,
        val text: String,
    )
}

/** Sender metadata for an inter-session message or turn-completion report. */
@Serializable
data class FromSession(
    val sessionId: String,
    val title: String? = null,
    val hostId: String? = null,
    val hostName: String? = null,
    val report: Boolean? = null,
    val ended: Ended? = null,
    val bot: FromBot? = null,
    val handoff: FromHandoff? = null,
) {
    @Serializable
    data class Ended(
        val agent: String,
        val stopReason: StopReason? = null,
        @Serializable(with = FlexibleIntSerializer::class)
        val round: Int? = null,
        val completedAt: Double? = null,
        val entryId: String? = null,
        @Serializable(with = FlexibleIntSerializer::class)
        val pos: Int? = null,
    )
}

/** 触发该操作的配对设备标识。 */
@Serializable
data class FromDevice(
    val id: String,
    val name: String,
)

/** 排队等待发送的消息。 */
@Serializable
data class QueuedPrompt(
    val id: String,
    val content: List<UserContent> = emptyList(),
    val at: Double = 0.0,
    val from: FromSession? = null,
    val device: FromDevice? = null,
    val approval: Boolean? = null,
    val kettu: Boolean? = null,
    val comments: QueuedComments? = null,
)

/** `QueuedPrompt` 的别名。 */
typealias QueuedMessage = QueuedPrompt

/** Prompt 缓存状态。 */
@Serializable
data class PromptCache(
    val lastRequestAt: Double,
    val ttl: Double? = null,
)

/** Measured prompt cache hit-rate drop observed after a completed turn compared with the prior baseline. */
@Serializable
data class PromptCacheDrop(
    val at: Double,
    val baselineShare: Double,
    val currentShare: Double,
    @Serializable(with = FlexibleLongSerializer::class)
    val baselineCacheRead: Long,
    @Serializable(with = FlexibleLongSerializer::class)
    val currentCacheRead: Long,
    @Serializable(with = FlexibleLongSerializer::class)
    val currentTotalInput: Long,
    @Serializable(with = FlexibleLongSerializer::class)
    val missedTokens: Long,
    val reason: Reason? = null,
    val extraCostUsd: Double? = null,
) {
    @Serializable(with = PromptCacheDropReasonSerializer::class)
    enum class Reason(val rawValue: String) {
        MODEL_CHANGED("model_changed"),
        COMPACTED("compacted"),
        EXPIRED("expired"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Reason =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }
}

private object PromptCacheDropReasonSerializer : KSerializer<PromptCacheDrop.Reason> {
    override val descriptor = PrimitiveSerialDescriptor("PromptCacheDropReason", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PromptCacheDrop.Reason) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): PromptCacheDrop.Reason =
        PromptCacheDrop.Reason.fromRaw(decoder.decodeString())
}

/** Cumulative token totals reported for a session (64-bit to avoid overflow on long sessions). */
@Serializable
data class TokenTotals(
    @Serializable(with = FlexibleLongSerializer::class)
    val total: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val input: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val output: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val thought: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheRead: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheWrite: Long? = null,
)

/** Context window usage and cost totals for a session. */
@Serializable
data class SessionUsage(
    @Serializable(with = FlexibleIntSerializer::class)
    val used: Int,
    @Serializable(with = FlexibleIntSerializer::class)
    val size: Int,
    val cost: Cost? = null,
    val tokens: TokenTotals? = null,
    val cache: PromptCache? = null,
    /** True right after compaction while waiting for the next model request's fresh count. */
    val pending: Boolean? = null,
) {
    @Serializable
    data class Cost(
        val amount: Double,
        val currency: String,
    )

    /** 上下文占用比例（0-1）。 */
    val share: Double get() = if (size > 0) (used.toDouble() / size).coerceIn(0.0, 1.0) else 0.0
}

/** `SessionUsage` 的别名。 */
typealias ContextUsage = SessionUsage

/** 子 Agent 运行状态信息。 */
@Serializable
data class SubagentInfo(
    val description: String? = null,
    val canCancel: Boolean = false,
    val stateKnown: Boolean = false,
    val stopReason: String? = null,
    /** Swarm member ownership metadata when this sub-agent belongs to a Swarm. */
    val swarmMember: SwarmMemberInfo? = null,
    /** The id of the model it runs on; null when its agent does not say, and on older hosts. */
    val model: String? = null,
    /** The id of its reasoning effort; null for a model without one, and on older hosts. */
    val effort: String? = null,
)

/** 会话错误信息。 */
@Serializable
data class SessionError(
    val message: String,
    val detail: String? = null,
)

/** Agent 在轮次旁运行的后台命令或监控任务。 */
@Serializable
data class BackgroundTask(
    val id: String,
    /** `shell`、`monitor`、`workflow` 或 `other`。 */
    val kind: String,
    val title: String,
    val command: String? = null,
    val status: Status = Status.RUNNING,
    val startedAt: Double = 0.0,
    val endedAt: Double? = null,
    val summary: String? = null,
) {
    @Serializable(with = BackgroundTaskStatusSerializer::class)
    enum class Status(val rawValue: String) {
        RUNNING("running"),
        COMPLETED("completed"),
        FAILED("failed"),
        STOPPED("stopped"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Status =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }
}

private object BackgroundTaskStatusSerializer : KSerializer<BackgroundTask.Status> {
    override val descriptor = PrimitiveSerialDescriptor("BackgroundTaskStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: BackgroundTask.Status) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): BackgroundTask.Status = BackgroundTask.Status.fromRaw(decoder.decodeString())
}

/** 会话对主机电脑的控制占用状态。 */
@Serializable
data class ComputerUse(
    val app: String? = null,
    /** `read` 或 `act`。 */
    val action: String? = null,
    /** `agent` 或 `you`。 */
    val control: String? = null,
) {
    /** 用户是否已在主机接管应用控制权。 */
    val heldByYou: Boolean get() = control == "you"
}

/** Set-aside turns held by an in-progress Edit from here until the next send or Put back. */
@Serializable
data class RewoundView(
    /** Number of user turns set aside, which Put back returns to the thread. */
    @Serializable(with = FlexibleIntSerializer::class)
    val turns: Int,
)

/** Full session view returned by `sessions.open` / `sessions.snapshot` and updated via `session.update` patches. */
@Serializable(with = SessionViewSerializer::class)
data class SessionView(
    val id: String,
    val agentId: String,
    val projectPath: String,
    val status: SessionStatus,
    val title: String? = null,
    val config: List<ConfigOption> = emptyList(),
    val commands: List<SlashCommand> = emptyList(),
    val usage: SessionUsage? = null,
    val error: SessionError? = null,
    val turnStartedAt: Double? = null,
    val turnStartUsed: Int? = null,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val parentId: String? = null,
    val origin: SessionOrigin = SessionOrigin.USER,
    val subagent: SubagentInfo? = null,
    val routine: RoutineRef? = null,
    /** Bot ownership metadata for `bot_main` and `bot_work` sessions; null on older hosts. */
    val bot: BotSessionRef? = null,
    val queue: List<QueuedPrompt> = emptyList(),
    val queuePaused: Boolean = false,
    val background: List<BackgroundTask>? = null,
    val computer: ComputerUse? = null,
    val speed: OutputSpeed? = null,
    val lastRequest: LastRequest? = null,
    val sideChat: SideChatView? = null,
    val heldOutside: Boolean? = null,
    /** Set while an edit from a message holds set-aside turns until the next send or Put back. */
    val rewound: RewoundView? = null,
    /** True when the agent reported this conversation cannot be cut (for example legacy Codex threads). */
    val noRewind: Boolean? = null,
    /** Ephemeral prompt cache hit drop observed after the latest completed turn; null when none occurred. */
    val cacheDrop: PromptCacheDrop? = null,
    /** True when the turn itself is idle and waiting only for a background task to report back. */
    val waitingBackground: Boolean? = null,
    /** Predicted next user message from the host; null when absent or disabled. */
    val suggestion: String? = null,
    /** Library MCP servers added or changed since the agent attached, by display name. */
    val mcpChanged: List<String>? = null,
    /** Active custom model provider for this session; null when using official account. */
    val provider: SessionProviderView? = null,
    /** Queued provider switch scheduled while a turn is running; null when idle or none queued. */
    val pendingProvider: PendingSessionProvider? = null,
    /** Full live Swarm snapshot when this session coordinates a Swarm. */
    val swarm: SwarmSnapshot? = null,
    /** Persisted interruption metadata when a running turn was interrupted by a host restart, update, or crash. */
    @Serializable(with = SessionInterruptedSerializer::class)
    val interrupted: SessionInterrupted? = null,
) {
    /** True when this session was interrupted by a host restart, update, or crash and can be resumed. */
    val isInterrupted: Boolean get() = interrupted != null

    /** Waiting only on a background task rather than actively generating. */
    val isWaitingBackground: Boolean
        get() = status == SessionStatus.RUNNING && waitingBackground == true

    /** Actively running a turn (not merely waiting on a background task). */
    val isActivelyRunning: Boolean
        get() = status.isRunning && !isWaitingBackground

    /** Turn-level run state used to decide when closing turn items (changes card, worked-for footer) may settle. */
    val turnRunState: TurnRunState
        get() = when {
            isWaitingBackground -> TurnRunState.WAITING_BACKGROUND
            isActivelyRunning -> TurnRunState.RUNNING
            else -> TurnRunState.IDLE
        }
}

/**
 * Resilient serializer for [SessionView]: malformed or evolved optional sub-objects degrade safely
 * to null or empty lists instead of breaking `sessions.open` / `sessions.snapshot` / `session.update`.
 */
private object SessionViewSerializer : KSerializer<SessionView> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SessionView")

    private inline fun <reified T> decodeOptional(obj: JsonObject, key: String): T? {
        val el = obj[key] ?: return null
        if (el is JsonNull) return null
        return runCatching { ModelJson.decodeFromJsonElement<T>(el) }.getOrNull()
    }

    private inline fun <reified T> decodeListLenient(obj: JsonObject, key: String): List<T> {
        val arr = obj[key] as? JsonArray ?: return emptyList()
        return arr.mapNotNull { item ->
            if (item is JsonNull) null else runCatching { ModelJson.decodeFromJsonElement<T>(item) }.getOrNull()
        }
    }

    private inline fun <reified T> decodeNullableListLenient(obj: JsonObject, key: String): List<T>? {
        val el = obj[key] ?: return null
        if (el is JsonNull) return null
        val arr = el as? JsonArray ?: return null
        return arr.mapNotNull { item ->
            if (item is JsonNull) null else runCatching { ModelJson.decodeFromJsonElement<T>(item) }.getOrNull()
        }
    }

    override fun serialize(encoder: Encoder, value: SessionView) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SessionView only supports JSON encoding")
        val map = LinkedHashMap<String, JsonElement>()
        map["id"] = JsonPrimitive(value.id)
        map["agentId"] = JsonPrimitive(value.agentId)
        map["projectPath"] = JsonPrimitive(value.projectPath)
        map["status"] = JsonPrimitive(value.status.rawValue)
        value.title?.let { map["title"] = JsonPrimitive(it) }
        map["config"] = ModelJson.encodeToJsonElement(value.config)
        map["commands"] = ModelJson.encodeToJsonElement(value.commands)
        value.usage?.let { map["usage"] = ModelJson.encodeToJsonElement(it) }
        value.error?.let { map["error"] = ModelJson.encodeToJsonElement(it) }
        value.turnStartedAt?.let { map["turnStartedAt"] = JsonPrimitive(it) }
        value.turnStartUsed?.let { map["turnStartUsed"] = JsonPrimitive(it) }
        map["createdAt"] = JsonPrimitive(value.createdAt)
        map["updatedAt"] = JsonPrimitive(value.updatedAt)
        value.parentId?.let { map["parentId"] = JsonPrimitive(it) }
        map["origin"] = JsonPrimitive(value.origin.rawValue)
        value.subagent?.let { map["subagent"] = ModelJson.encodeToJsonElement(it) }
        value.routine?.let { map["routine"] = ModelJson.encodeToJsonElement(it) }
        value.bot?.let { map["bot"] = ModelJson.encodeToJsonElement(it) }
        map["queue"] = ModelJson.encodeToJsonElement(value.queue)
        map["queuePaused"] = JsonPrimitive(value.queuePaused)
        value.background?.let { map["background"] = ModelJson.encodeToJsonElement(it) }
        value.computer?.let { map["computer"] = ModelJson.encodeToJsonElement(it) }
        value.speed?.let { map["speed"] = ModelJson.encodeToJsonElement(it) }
        value.lastRequest?.let { map["lastRequest"] = ModelJson.encodeToJsonElement(it) }
        value.sideChat?.let { map["sideChat"] = ModelJson.encodeToJsonElement(it) }
        value.heldOutside?.let { map["heldOutside"] = JsonPrimitive(it) }
        value.rewound?.let { map["rewound"] = ModelJson.encodeToJsonElement(it) }
        value.noRewind?.let { map["noRewind"] = JsonPrimitive(it) }
        value.cacheDrop?.let { map["cacheDrop"] = ModelJson.encodeToJsonElement(it) }
        value.waitingBackground?.let { map["waitingBackground"] = JsonPrimitive(it) }
        value.suggestion?.let { map["suggestion"] = JsonPrimitive(it) }
        value.mcpChanged?.let { map["mcpChanged"] = JsonArray(it.map { name -> JsonPrimitive(name) }) }
        value.provider?.let { map["provider"] = ModelJson.encodeToJsonElement(it) }
        value.pendingProvider?.let { map["pendingProvider"] = ModelJson.encodeToJsonElement(it) }
        value.swarm?.let { map["swarm"] = ModelJson.encodeToJsonElement(it) }
        value.interrupted?.let { map["interrupted"] = ModelJson.encodeToJsonElement(SessionInterruptedSerializer, it) }
        jsonEncoder.encodeJsonElement(JsonObject(map))
    }

    override fun deserialize(decoder: Decoder): SessionView {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SessionView only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SessionView must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("SessionView missing id")
        val agentId = obj.str("agentId") ?: throw SerializationException("SessionView missing agentId")
        val projectPath = obj.str("projectPath") ?: ""
        val status = SessionStatus.fromRaw(obj.str("status"))
        return SessionView(
            id = id,
            agentId = agentId,
            projectPath = projectPath,
            status = status,
            title = obj.str("title"),
            config = decodeListLenient(obj, "config"),
            commands = decodeListLenient(obj, "commands"),
            usage = decodeOptional(obj, "usage"),
            error = decodeOptional(obj, "error"),
            turnStartedAt = obj.double("turnStartedAt"),
            turnStartUsed = obj.flexInt("turnStartUsed"),
            createdAt = obj.double("createdAt") ?: 0.0,
            updatedAt = obj.double("updatedAt") ?: 0.0,
            parentId = obj.str("parentId"),
            origin = obj.str("origin")?.let { SessionOrigin.fromRaw(it) } ?: SessionOrigin.USER,
            subagent = decodeOptional(obj, "subagent"),
            routine = decodeOptional(obj, "routine"),
            bot = decodeOptional(obj, "bot"),
            queue = decodeListLenient(obj, "queue"),
            queuePaused = obj.bool("queuePaused") ?: false,
            background = decodeNullableListLenient(obj, "background"),
            computer = decodeOptional(obj, "computer"),
            speed = decodeOptional(obj, "speed"),
            lastRequest = decodeOptional(obj, "lastRequest"),
            sideChat = decodeOptional(obj, "sideChat"),
            heldOutside = obj.bool("heldOutside"),
            rewound = decodeOptional(obj, "rewound"),
            noRewind = obj.bool("noRewind"),
            cacheDrop = decodeOptional(obj, "cacheDrop"),
            waitingBackground = obj.bool("waitingBackground"),
            suggestion = obj.str("suggestion"),
            mcpChanged = decodeNullableListLenient(obj, "mcpChanged"),
            provider = decodeOptional(obj, "provider"),
            pendingProvider = decodeOptional(obj, "pendingProvider"),
            swarm = decodeOptional(obj, "swarm"),
            interrupted = obj["interrupted"]?.let { el ->
                runCatching { ModelJson.decodeFromJsonElement(SessionInterruptedSerializer, el) }.getOrNull()
            },
        )
    }
}

// ============================================================================
// Output speed, model request inspection, and side chat
// ============================================================================

/** Model output speed statistics. */
@Serializable
data class OutputSpeed(
    val last: Sample,
    /** Up to the 12 most recent request speeds, oldest first. */
    val recent: List<Reading> = emptyList(),
    val turn: Totals,
    val session: Totals,
) {
    @Serializable
    data class Sample(
        @Serializable(with = FlexibleLongSerializer::class)
        val tokens: Long,
        val ms: Double,
        val approx: Boolean = false,
        val firstTokenMs: Double? = null,
    )

    @Serializable
    data class Reading(
        /** Tokens per second. */
        val rate: Double,
        val approx: Boolean = false,
    )

    @Serializable
    data class Totals(
        @Serializable(with = FlexibleLongSerializer::class)
        val tokens: Long,
        val ms: Double,
        @Serializable(with = FlexibleLongSerializer::class)
        val requests: Long,
        @Serializable(with = FlexibleLongSerializer::class)
        val approx: Long = 0L,
        val since: Double? = null,
    ) {
        val rate: Double get() = if (ms > 0.0) tokens.toDouble() * 1000.0 / ms else 0.0
    }
}

/** Latest main-thread model request statistics. */
@Serializable
data class LastRequest(
    val at: Double,
    @Serializable(with = FlexibleLongSerializer::class)
    val input: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheRead: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheWrite: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val output: Long? = null,
    val ms: Double? = null,
)

/** Per-request token breakdown. */
@Serializable
data class RequestTokens(
    @Serializable(with = FlexibleLongSerializer::class)
    val input: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheRead: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheWrite: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheWrite1h: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val output: Long? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val reasoning: Long? = null,
) {
    /** Total input tokens including cache reads and writes, or null when none are reported. */
    val inputTotal: Long?
        get() = if (input == null && cacheRead == null && cacheWrite == null) null
        else (input ?: 0L) + (cacheRead ?: 0L) + (cacheWrite ?: 0L)
}

/** 会话发往模型的一次请求记录。 */
@Serializable
data class ModelRequest(
    val id: String,
    val turnId: String,
    val sentAt: Double? = null,
    val endedAt: Double? = null,
    val model: String? = null,
    val params: List<Param> = emptyList(),
    val requestId: String? = null,
    val stop: String? = null,
    val tokens: RequestTokens = RequestTokens(),
    val actions: List<Action> = emptyList(),
    val sent: List<Part> = emptyList(),
    val received: List<Part> = emptyList(),
    val kept: Int? = null,
    val added: Int? = null,
    val status: Status = Status.DONE,
    val error: String? = null,
    val records: Int = 0,
    val raw: String = "",
) {
    @Serializable(with = ModelRequestStatusSerializer::class)
    enum class Status(val rawValue: String) {
        DONE("done"),
        RUNNING("running"),
        FAILED("failed"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Status =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    @Serializable
    data class Action(
        val kind: String,
        val label: String,
        val count: Int,
    )

    @Serializable
    data class Part(
        val kind: String,
        val label: String,
        val preview: String,
        val bytes: Int? = null,
        val error: Boolean? = null,
        val count: Int? = null,
    )

    @Serializable
    data class Param(
        val name: String,
        val value: String,
    )
}

private object ModelRequestStatusSerializer : KSerializer<ModelRequest.Status> {
    override val descriptor = PrimitiveSerialDescriptor("ModelRequestStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ModelRequest.Status) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ModelRequest.Status = ModelRequest.Status.fromRaw(decoder.decodeString())
}

/** 模型请求按轮次分组。 */
@Serializable
data class RequestTurn(
    val id: String,
    val index: Int? = null,
    val prompt: String = "",
    val startedAt: Double? = null,
    val requests: List<ModelRequest> = emptyList(),
)

/** 每次请求共用的系统提示词与工具集概览。 */
@Serializable
data class RequestsSystem(
    /** `system` 或 `instructions`。 */
    val kind: String,
    val blocks: List<Block> = emptyList(),
    val groups: List<ToolGroup> = emptyList(),
    val toolCount: Int? = null,
    val changes: List<ToolChange> = emptyList(),
) {
    @Serializable
    data class Block(val preview: String, val chars: Int)

    @Serializable
    data class ToolGroup(val kind: String, val name: String, val tools: List<String> = emptyList())

    @Serializable
    data class ToolChange(
        val at: Double? = null,
        val added: List<String> = emptyList(),
        val removed: List<String> = emptyList(),
    )
}

/** 模型请求分页结果。 */
@Serializable
data class ModelRequestsPage(
    val source: String,
    val turns: List<RequestTurn> = emptyList(),
    val before: String? = null,
)

/** 模型请求整会话概览。 */
@Serializable
data class ModelRequestsOverview(
    val source: String,
    val requests: Int? = null,
    val costUsd: Double? = null,
    val tokens: RequestTokens? = null,
    val system: RequestsSystem? = null,
    val turns: Map<String, Int>? = null,
)

/** 单次模型请求的原始底层日志记录。 */
@Serializable
data class ModelRequestRaw(
    val records: List<JsonElement> = emptyList(),
    val folded: Boolean = false,
)

/** 侧边问答路由方式。 */
@Serializable(with = SideChatRouteSerializer::class)
enum class SideChatRoute(val rawValue: String) {
    CLAUDE("claude"),
    CODEX("codex"),
    FORK("fork"),
    HIDDEN("hidden"),
    NONE("none"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SideChatRoute =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SideChatRouteSerializer : KSerializer<SideChatRoute> {
    override val descriptor = PrimitiveSerialDescriptor("SideChatRoute", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SideChatRoute) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SideChatRoute = SideChatRoute.fromRaw(decoder.decodeString())
}

/** 会话侧边问答视图。 */
@Serializable
data class SideChatView(
    val route: SideChatRoute,
    val answerAgent: String? = null,
    val entries: List<SideChatEntry> = emptyList(),
)

/** 侧边问答的一条问答记录。 */
@Serializable
data class SideChatEntry(
    val id: String,
    val question: String,
    val quote: String? = null,
    val agentId: String,
    val route: SideChatRoute,
    val status: Status,
    val answer: String = "",
    val steps: List<Step> = emptyList(),
    val saw: Saw? = null,
    val error: String? = null,
    val askedAt: Double = 0.0,
    val answeredAt: Double? = null,
) {
    @Serializable(with = SideChatStatusSerializer::class)
    enum class Status(val rawValue: String) {
        ANSWERING("answering"),
        ANSWERED("answered"),
        FAILED("failed"),
        STOPPED("stopped"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Status =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    @Serializable
    data class Step(val kind: String, val title: String)

    @Serializable
    data class Saw(
        val source: String,
        @Serializable(with = FlexibleIntSerializer::class)
        val compacted: Int = 0,
        val copy: Copy? = null,
        val fellBackFrom: String? = null,
    ) {
        @Serializable
        data class Copy(
            @Serializable(with = FlexibleIntSerializer::class)
            val turns: Int,
            @Serializable(with = FlexibleIntSerializer::class)
            val total: Int,
            val first: Boolean,
            @Serializable(with = FlexibleIntSerializer::class)
            val bytes: Int,
        )
    }
}

private object SideChatStatusSerializer : KSerializer<SideChatEntry.Status> {
    override val descriptor = PrimitiveSerialDescriptor("SideChatStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SideChatEntry.Status) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SideChatEntry.Status = SideChatEntry.Status.fromRaw(decoder.decodeString())
}

/** 可用来回答侧边问题的 Agent 候选。 */
@Serializable
data class SideChatAgent(
    val agentId: String,
    val name: String,
) {
    val id: String get() = agentId
}

// ============================================================================
// 会话辅助操作、搜索、大纲、接管与屏幕观察（对照 SessionActions.swift / HostClient+Sessions.swift）
// ============================================================================

/** Agent 可驱动表面（终端、设备、浏览器或桌面应用）的控制权状态。 */
@Serializable(with = SurfaceControlSerializer::class)
sealed class SurfaceControl {
    data object Idle : SurfaceControl()
    data class Agent(val acting: Boolean) : SurfaceControl()
    data class You(val since: Double) : SurfaceControl()
    data object Asks : SurfaceControl()
    data class Other(val kind: String) : SurfaceControl()

    val heldByAgent: Boolean get() = this is Agent
    val heldByYou: Boolean get() = this is You
}

private object SurfaceControlSerializer : KSerializer<SurfaceControl> {
    override val descriptor = buildClassSerialDescriptor("SurfaceControl")

    override fun serialize(encoder: Encoder, value: SurfaceControl) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("SurfaceControl 仅支持 JSON 编码")
        val obj = when (value) {
            SurfaceControl.Idle -> buildJsonObject { put("kind", "idle") }
            is SurfaceControl.Agent -> buildJsonObject {
                put("kind", "agent")
                put("acting", value.acting)
            }
            is SurfaceControl.You -> buildJsonObject {
                put("kind", "you")
                put("since", value.since)
            }
            SurfaceControl.Asks -> buildJsonObject { put("kind", "asks") }
            is SurfaceControl.Other -> buildJsonObject { put("kind", value.kind) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SurfaceControl {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("SurfaceControl 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SurfaceControl 必须是 JSON 对象")
        return when (val kind = obj.str("kind") ?: "") {
            "idle" -> SurfaceControl.Idle
            "agent" -> SurfaceControl.Agent(acting = obj.bool("acting") ?: false)
            "you" -> SurfaceControl.You(since = obj.double("since") ?: 0.0)
            "asks" -> SurfaceControl.Asks
            else -> SurfaceControl.Other(kind)
        }
    }
}

/** 终端的所属 Agent 与会话信息。 */
@Serializable
data class TerminalOwner(
    val agentId: String,
    val sessionId: String,
    val fromReply: Boolean? = null,
)

/** 正在查看同一会话的其他客户端（主机窗口或配对设备）。 */
@Serializable
data class SessionViewer(
    /** `host` 或 `device`。 */
    val kind: String,
    val id: String? = null,
    val name: String? = null,
) {
    companion object {
        /** 从 `session.viewers` 事件中解析会话 ID 与查看者列表。 */
        fun fromEvent(json: JsonElement?): Pair<String, List<SessionViewer>>? {
            if (json.str("type") != "session.viewers") return null
            val sessionId = json.str("sessionId") ?: return null
            val arr = (json as? JsonObject)?.get("viewers") as? JsonArray ?: return null
            val viewers = arr.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<SessionViewer>(it) }.getOrNull() }
            return sessionId to viewers
        }
    }
}

/** 会话大纲条目（对应一条用户消息）。 */
@Serializable
data class OutlineEntry(
    val pos: Int,
    val entryId: String,
    val text: String,
    val title: String? = null,
    /** Full text indexed for outline filtering; omitted by older hosts. */
    val body: String? = null,
    /** Send timestamp (epoch ms); omitted when unavailable or on older hosts. */
    val at: Double? = null,
)

/** One compressed segment of an agent's native conversation tree inside a single session (e.g. Pi). */
@Serializable
data class SessionBranchNode(
    val id: String,
    val parentId: String? = null,
    val label: String? = null,
    val preview: String = "",
    val previewRole: String = "user",
    val timestamp: Double? = null,
    val turnCount: Int = 0,
    val depth: Int = 0,
    val isLeaf: Boolean = false,
    val isCurrent: Boolean = false,
    val onActivePath: Boolean = false,
)

/** Native branches inside a single session, returned by `sessions.branches` and `sessions.switchBranch`. */
@Serializable
data class SessionBranchesResult(
    val activeLeafId: String? = null,
    val branchCount: Int = 0,
    val hasBranches: Boolean = false,
    val nodes: List<SessionBranchNode> = emptyList(),
)

/** Permission mode available for a delegated child session. */
@Serializable
data class DelegateModeOption(
    val id: String,
    val name: String,
    val description: String? = null,
)

/** Agent on the session's host eligible for manual task delegation (`sessions.delegateAgents`). */
@Serializable
data class DelegateTargetAgent(
    val id: String,
    val name: String = id,
    val harnessId: String = "",
    val harnessName: String = "",
    val isCurrent: Boolean = false,
    val status: String = "ready",
    val modes: List<DelegateModeOption> = emptyList(),
    val inheritedMode: InheritedMode? = null,
) {
    @Serializable
    data class InheritedMode(
        val id: String,
        val name: String,
    )
}

/** Available delegation targets and eligibility returned by `sessions.delegateAgents`. */
@Serializable
data class DelegateAgentsResult(
    val canDelegate: Boolean = false,
    val reason: String? = null,
    val agents: List<DelegateTargetAgent> = emptyList(),
)

/** Worktree mode for `sessions.fork`. */
enum class ForkWorktreeMode(val rawValue: String) {
    NEW("new"),
    SAME("same"),
}

/** Parameters for `sessions.recordRemoteDelegation`. */
data class RemoteDelegationRecord(
    val sessionId: String,
    val delegationId: String,
    val phase: String = "started",
    val targetHostId: String?,
    val targetHostName: String,
    val targetHostPlatform: String? = null,
    val targetSessionId: String,
    val targetProjectPath: String?,
    val targetProjectName: String?,
    val targetAgentId: String,
    val targetAgentName: String,
    val targetTitle: String,
    val promptPreview: String? = null,
    val at: Double? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("sessionId", sessionId)
        put("delegationId", delegationId)
        put("phase", phase)
        if (targetHostId != null) put("targetHostId", targetHostId) else put("targetHostId", JsonNull)
        put("targetHostName", targetHostName)
        targetHostPlatform?.let { put("targetHostPlatform", it) }
        put("targetSessionId", targetSessionId)
        if (targetProjectPath != null) put("targetProjectPath", targetProjectPath) else put("targetProjectPath", JsonNull)
        if (targetProjectName != null) put("targetProjectName", targetProjectName) else put("targetProjectName", JsonNull)
        put("targetAgentId", targetAgentId)
        put("targetAgentName", targetAgentName)
        put("targetTitle", targetTitle)
        promptPreview?.let { put("promptPreview", it) }
        at?.let { put("at", it) }
    }
}

/** 模型为大纲消息生成的标题。 */
@Serializable
data class OutlineTitle(
    val pos: Int,
    val title: String,
)

/** 全局对话搜索命中项。 */
@Serializable
data class ConversationHit(
    val sessionId: String,
    val pos: Int,
    val entryId: String,
    val role: Role,
    val snippet: String,
    val matches: Int? = null,
) {
    @Serializable
    enum class Role {
        @SerialName("user") USER,
        @SerialName("agent") AGENT,
    }
}

/** 单会话内搜索命中项。 */
@Serializable
data class SessionFindMatch(
    val pos: Int,
    val entryId: String,
    val role: ConversationHit.Role,
)

/** 搜索索引构建进度。 */
@Serializable
data class SearchIndexing(
    val done: Int,
    val total: Int,
)

/** 跨会话搜索响应。 */
@Serializable
data class ConversationSearch(
    val hits: List<ConversationHit> = emptyList(),
    val indexing: SearchIndexing? = null,
)

/** 单会话内搜索响应。 */
@Serializable
data class SessionFind(
    val matches: List<SessionFindMatch> = emptyList(),
    val capped: Boolean = false,
    val indexing: SearchIndexing? = null,
)

/** 会话中全部待用户回答的请求（供通知与待办栏聚合）。 */
@Serializable
data class OpenRequests(
    val entries: List<JsonObject> = emptyList(),
    val askedAt: Map<String, Double>? = null,
    val suggestions: List<WorkflowSuggestion>? = null,
)

/** 结束会话将会中断的运行中工作摘要。 */
@Serializable
data class RunningWork(
    val sessionId: String,
    val agentId: String,
    val title: String? = null,
    val turn: Boolean = false,
    val waiting: Int = 0,
    val commands: List<String> = emptyList(),
    val tasks: List<String> = emptyList(),
    val subagents: List<String> = emptyList(),
    val scheduled: Int = 0,
    val unnamed: Boolean = false,
) {
    val id: String get() = sessionId
}

/** 主机当前空闲 Claude Code 会话释放策略状态。 */
@Serializable
data class IdleReleaseState(
    val memory: String,
    val rule: Rule? = null,
    val fallback: List<String> = emptyList(),
) {
    @Serializable
    data class Rule(
        val outOfView: Double,
        val inView: Double,
        val limit: Int? = null,
        val now: Boolean = false,
    )
}

/** 会话 Skills 与 MCP Servers 上下文 Token 占用估算。 */
@Serializable
data class ContextEstimates(
    val skills: List<Item>? = null,
    val mcpServers: List<Item>? = null,
) {
    @Serializable
    data class Item(
        val name: String,
        val tokens: Int? = null,
    )
}

// ============================================================================
// 连接关闭原因、屏幕观察状态与主机事件枚举（对照 RemoteProtocol.swift / SessionScreens.swift / HostTypes.swift）
// ============================================================================

/** 主机主动关闭连接的原因。 */
@Serializable(with = ClosingReasonSerializer::class)
enum class ClosingReason(val rawValue: String) {
    UPDATE_CLIENT("update_client"),
    UPDATE_HOST("update_host"),
    INVALID("invalid"),
    REMOVED("removed"),
    REJECTED("rejected"),
    REMOTE_OFF("remote_off"),
    STOPPING("stopping"),
    UNAVAILABLE("unavailable"),
    OTHER_ACCOUNT("other_account");

    /** 无需用户干预即可自动重连。 */
    val reconnects: Boolean
        get() = this == REMOTE_OFF || this == STOPPING || this == UNAVAILABLE

    /** 主机已移除或拒绝本设备，需要清除本地缓存。 */
    val forgetsDevice: Boolean
        get() = this == REMOVED || this == REJECTED

    companion object {
        fun fromRaw(raw: String?): ClosingReason? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object ClosingReasonSerializer : KSerializer<ClosingReason> {
    override val descriptor = PrimitiveSerialDescriptor("ClosingReason", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ClosingReason) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ClosingReason =
        ClosingReason.fromRaw(decoder.decodeString())
            ?: throw SerializationException("未知 ClosingReason")
}

/** 屏幕观察状态机发出的主机请求指令。 */
sealed class ScreenRequest {
    data class Watch(val sessionId: String) : ScreenRequest()
    data class Unwatch(val sessionId: String) : ScreenRequest()
    data class Show(val sessionIds: List<String>) : ScreenRequest()
}

/**
 * 追踪当前屏幕上打开的会话集合以及最近离开的保留会话（1:1 对照 SessionScreens.swift）。
 * 离开后最多保留 3 个会话 5 分钟，切回时无需重新拉取完整快照。
 */
class ScreenClaims {
    companion object {
        const val KEPT_COUNT: Int = 3
        const val KEPT_FOR_MS: Long = 300_000L
    }

    private val claims = LinkedHashMap<UUID, String>()
    private val kept = ArrayList<Pair<String, Long>>()

    val sessionIds: Set<String> get() = claims.values.toSet()

    fun isOnScreen(sessionId: String): Boolean = claims.values.contains(sessionId)

    fun isWatched(sessionId: String): Boolean =
        isOnScreen(sessionId) || kept.any { it.first == sessionId }

    val nextExpiryMillis: Long? get() = kept.minOfOrNull { it.second }

    fun appear(screen: UUID, sessionId: String): List<ScreenRequest> {
        claims[screen] = sessionId
        kept.removeAll { it.first == sessionId }
        return listOf(ScreenRequest.Show(sessionIds.sorted()))
    }

    fun disappear(screen: UUID, nowMillis: Long): List<ScreenRequest> {
        val sessionId = claims.remove(screen) ?: return emptyList()
        val requests = ArrayList<ScreenRequest>()
        if (!isOnScreen(sessionId)) {
            kept.removeAll { it.first == sessionId }
            kept.add(sessionId to (nowMillis + KEPT_FOR_MS))
            while (kept.size > KEPT_COUNT) {
                requests.add(ScreenRequest.Unwatch(kept.removeAt(0).first))
            }
        }
        requests.add(ScreenRequest.Show(sessionIds.sorted()))
        return requests
    }

    fun expire(nowMillis: Long): List<ScreenRequest> {
        val expired = kept.filter { it.second <= nowMillis }
        kept.removeAll { it.second <= nowMillis }
        return expired.map { ScreenRequest.Unwatch(it.first) }
    }

    fun releaseKept(): List<ScreenRequest> {
        val list = kept.map { ScreenRequest.Unwatch(it.first) }
        kept.clear()
        return list
    }

    fun reconnected(): List<ScreenRequest> {
        kept.clear()
        val ids = sessionIds.sorted()
        if (ids.isEmpty()) return emptyList()
        return ids.map { ScreenRequest.Watch(it) } + ScreenRequest.Show(ids)
    }
}

/** 主机推送的强类型领域事件（由 `core.HostEvent` 解析而来）。 */
sealed class HostEventMessage {
    data class SessionPatches(val batch: PatchBatch) : HostEventMessage()
    /** 会话摘要更新事件；支持 `session-list-delta` 的主机附带单调递增的 [rev] 修订号。 */
    data class SessionSummaryUpdated(val summary: SessionSummary, val rev: Long? = null) : HostEventMessage()
    /** 会话删除事件；支持 `session-list-delta` 的主机附带单调递增的 [rev] 修订号。 */
    data class SessionRemoved(val sessionId: String, val rev: Long? = null) : HostEventMessage()
    data class AgentStatusUpdated(val status: AgentStatus) : HostEventMessage()
    data class AgentRemoved(val agentId: String) : HostEventMessage()
    data class AgentOptionsUpdated(val options: AgentOptions) : HostEventMessage()
    data class ProjectsChanged(
        val projects: List<Project>,
        val noProject: NoProject? = null,
    ) : HostEventMessage()
    data class TaskChanged(val task: TaskSummary) : HostEventMessage()
    data class TaskRemoved(val taskId: String) : HostEventMessage()
    /** A Bot definition, role, channels, or aggregate status changed. */
    data class BotChanged(val bot: BotView) : HostEventMessage()
    data class BotRemoved(val botId: String) : HostEventMessage()
    /** A dispatched Bot work request or offline pending item changed. */
    data class BotRequestUpdated(val request: BotRequest) : HostEventMessage()
    /** Plugin-provided Bot channel states or host-level configuration changed. */
    data class BotChannelsChanged(val channels: List<BotChannelView>) : HostEventMessage()
    /** Host-side Bot groups or Bot pin state changed (`bot.groupsChanged`). */
    data class BotGroupsChanged(val state: BotGroupsState) : HostEventMessage()
    /** Pending external-channel Bot memory write proposals updated for a Bot. */
    data class BotMemoryProposals(val botId: String, val proposals: List<BotMemoryProposal>) : HostEventMessage()
    /** Available cross-computer Bot targets changed (paired host came online, projects changed, etc.). */
    data object BotTargetsChanged : HostEventMessage()
    /** A paired computer came back online with pending Bot requests ready to drain. */
    data class BotHostOnline(
        val hostId: String,
        val hostName: String,
        val pendingCount: Int,
        val botIds: List<String>,
    ) : HostEventMessage()
    /** Managed SSH vault snapshot changed on the host. */
    data class SshVaultChanged(val snapshot: SshVaultSnapshot) : HostEventMessage()
    /** 主机推送的当前活跃托管 SSH 访问租约列表变更事件（`ssh.leases`）。 */
    data class SshLeases(val leases: List<SshAccessLease>) : HostEventMessage()
    /** Open browser tabs attached to a session changed on the desktop host. */
    data class BrowserTabs(val sessionId: String, val tabs: List<SessionBrowserTab>) : HostEventMessage()
    /** A library MCP server's health check updated on the host (`market.mcpCheckChanged`). */
    data class McpCheckChanged(val serverId: String, val check: SessionMcpCheckState?) : HostEventMessage()
    /** An MCP server's held or changed tool list updated (`market.mcpToolsChanged`). */
    data class McpToolsChanged(val serverId: String, val changes: SessionMcpToolChanges?) : HostEventMessage()
    /** An MCP server's OAuth connection state changed (`market.connectionChanged`). */
    data class MarketConnectionChanged(val change: MarketConnectionChange) : HostEventMessage()
    /** Model provider definitions changed (`providers.changed`). */
    data object ProvidersChanged : HostEventMessage()
    /** One agent's model provider bindings or default selection changed (`agentProviders.changed`). */
    data class AgentProvidersChanged(val agentId: String) : HostEventMessage()
    /** Non-blocking Agent inbox item created, updated, removed, or all marked read (`agentInbox.changed`). */
    data class AgentInboxChanged(val payload: AgentInboxChangedPayload) : HostEventMessage()
    data class Other(val type: String, val json: JsonElement?) : HostEventMessage()

    companion object {
        /** 解析主机事件 JSON；兼容事件外层与直接载荷两种形态。 */
        fun fromJson(json: JsonElement?, eventName: String? = null): HostEventMessage {
            val type = json.str("type") ?: eventName ?: ""
            val obj = json as? JsonObject
            return when (type) {
                "session.patches" -> SessionPatches(
                    ModelJson.decodeFromJsonElement<PatchBatch>(obj?.get("batch") ?: JsonNull),
                )
                "session.summary" -> SessionSummaryUpdated(
                    summary = ModelJson.decodeFromJsonElement<SessionSummary>(obj?.get("summary") ?: JsonNull),
                    rev = obj.long("rev"),
                )
                "session.removed" -> SessionRemoved(
                    sessionId = obj.str("sessionId") ?: "",
                    rev = obj.long("rev"),
                )
                "agent.status" -> AgentStatusUpdated(
                    ModelJson.decodeFromJsonElement<AgentStatus>(obj?.get("status") ?: JsonNull),
                )
                "agent.removed" -> AgentRemoved(obj.str("agentId") ?: "")
                "agent.options" -> AgentOptionsUpdated(
                    ModelJson.decodeFromJsonElement<AgentOptions>(obj?.get("options") ?: JsonNull),
                )
                "projects.changed" -> ProjectsChanged(
                    projects = ModelJson.decodeFromJsonElement<List<Project>>(obj?.get("projects") ?: JsonArray(emptyList())),
                    noProject = obj?.get("noProject")?.takeIf { it !is JsonNull }?.let {
                        runCatching { ModelJson.decodeFromJsonElement<NoProject>(it) }.getOrNull()
                    },
                )
                "task.changed" -> TaskChanged(
                    ModelJson.decodeFromJsonElement<TaskSummary>(obj?.get("task") ?: JsonNull),
                )
                "task.removed" -> TaskRemoved(obj.str("taskId") ?: "")
                "bot.changed" -> BotChanged(
                    ModelJson.decodeFromJsonElement<BotView>(obj?.get("bot") ?: JsonNull),
                )
                "bot.removed" -> BotRemoved(obj.str("botId") ?: "")
                "bot.request" -> BotRequestUpdated(
                    ModelJson.decodeFromJsonElement<BotRequest>(obj?.get("request") ?: JsonNull),
                )
                "bot.channelsChanged" -> BotChannelsChanged(
                    ModelJson.decodeFromJsonElement<List<BotChannelView>>(
                        obj?.get("channels") ?: JsonArray(emptyList()),
                    ),
                )
                "bot.groupsChanged" -> {
                    val stateObj = (obj?.get("state") as? JsonObject)
                        ?: (obj?.get("botGroups") as? JsonObject)
                        ?: obj
                        ?: JsonObject(emptyMap())
                    BotGroupsChanged(BotGroupsState.fromJson(stateObj))
                }
                "bot.memoryProposals" -> BotMemoryProposals(
                    botId = obj.str("botId") ?: "",
                    proposals = ModelJson.decodeFromJsonElement<List<BotMemoryProposal>>(
                        obj?.get("proposals") ?: JsonArray(emptyList()),
                    ),
                )
                "bot.targetsChanged" -> BotTargetsChanged
                "bot.hostOnline" -> BotHostOnline(
                    hostId = obj.str("hostId") ?: "",
                    hostName = obj.str("hostName") ?: "",
                    pendingCount = obj.int("pendingCount") ?: 0,
                    botIds = (obj?.get("botIds") as? JsonArray)?.mapNotNull { it.strVal() } ?: emptyList(),
                )
                "sshVault.changed" -> SshVaultChanged(
                    ModelJson.decodeFromJsonElement<SshVaultSnapshot>(
                        obj?.get("snapshot") ?: JsonObject(emptyMap()),
                    ),
                )
                "ssh.leases" -> {
                    val arr = obj?.get("leases") as? JsonArray ?: JsonArray(emptyList())
                    val leases = arr.mapNotNull { item ->
                        runCatching { ModelJson.decodeFromJsonElement<SshAccessLease>(item) }.getOrNull()
                    }
                    SshLeases(leases = leases)
                }
                "browser.tabs" -> {
                    val sid = obj.str("sessionId") ?: ""
                    val arr = obj?.get("tabs") as? JsonArray ?: JsonArray(emptyList())
                    val tabs = arr.mapNotNull { item ->
                        runCatching { ModelJson.decodeFromJsonElement<SessionBrowserTab>(item) }.getOrNull()
                    }
                    BrowserTabs(sessionId = sid, tabs = tabs)
                }
                "market.mcpCheckChanged" -> {
                    val serverId = obj.str("serverId") ?: ""
                    val check = obj?.get("check")?.takeIf { it !is JsonNull }?.let {
                        runCatching { ModelJson.decodeFromJsonElement<SessionMcpCheckState>(it) }.getOrNull()
                    }
                    McpCheckChanged(serverId = serverId, check = check)
                }
                "market.mcpToolsChanged" -> {
                    val parsed = SessionMcpToolsChange.fromEvent(obj)
                    if (parsed != null) {
                        McpToolsChanged(serverId = parsed.serverId, changes = parsed.changes)
                    } else {
                        Other(type, json)
                    }
                }
                "market.connectionChanged" -> {
                    val parsed = obj?.let { MarketConnectionChange.fromEvent(it) }
                    if (parsed != null) {
                        MarketConnectionChanged(parsed)
                    } else {
                        Other(type, json)
                    }
                }
                "providers.changed" -> ProvidersChanged
                "agentProviders.changed" -> AgentProvidersChanged(agentId = obj.str("agentId") ?: "")
                "agentInbox.changed" -> {
                    val payload = obj?.let {
                        runCatching { ModelJson.decodeFromJsonElement<AgentInboxChangedPayload>(it) }.getOrNull()
                    }
                    if (payload != null) AgentInboxChanged(payload) else Other(type, json)
                }
                else -> Other(type, json)
            }
        }

        /**
         * 容错解析主机事件：单条事件字段不兼容或格式异常时返回 null，
         * 避免抛出未捕获异常中断整个主机的实时事件订阅循环。
         */
        fun fromJsonOrNull(json: JsonElement?, eventName: String? = null): HostEventMessage? =
            runCatching { fromJson(json, eventName) }.getOrNull()
    }
}
