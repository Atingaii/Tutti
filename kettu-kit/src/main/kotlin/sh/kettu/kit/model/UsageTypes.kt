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
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.time.temporal.WeekFields
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round

// ============================================================================
// 用量统计、套餐限额窗口与趋势热力图算法（1:1 对照 UsageTypes.swift / PlanReadings.swift）
// ============================================================================

/** 用量页面统计口径：优先读取整台电脑的 Agent 日志，或仅统计 Kettu 记录。 */
@Serializable
enum class UsageScope(val rawValue: String) {
    @SerialName("computer")
    COMPUTER("computer"),

    @SerialName("kettu")
    KETTU("kettu"),
}

/** 单个 Agent 用量数据的来源。 */
@Serializable(with = UsageSourceSerializer::class)
sealed class UsageSource {
    data object Kettu : UsageSource()
    data object Log : UsageSource()
    data class Other(val value: String) : UsageSource()

    val rawValue: String
        get() = when (this) {
            Kettu -> "kettu"
            Log -> "log"
            is Other -> value
        }
}

private object UsageSourceSerializer : KSerializer<UsageSource> {
    override val descriptor = PrimitiveSerialDescriptor("UsageSource", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: UsageSource) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): UsageSource = when (val raw = decoder.decodeString()) {
        "kettu" -> UsageSource.Kettu
        "log" -> UsageSource.Log
        else -> UsageSource.Other(raw)
    }
}

/** Token counts and attached request/turn/cost/cache-savings metrics (64-bit to avoid 90d/1y/All overflow). */
@Serializable
data class TokenParts(
    @Serializable(with = FlexibleLongSerializer::class)
    val input: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val output: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val reasoning: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheRead: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val cacheWrite: Long = 0L,
    /** Accumulated rows: request count in computer-log mode, turn rows in Kettu mode. */
    @Serializable(with = FlexibleLongSerializer::class)
    val requests: Long = 0L,
    /** Kettu conversation turns; 0 for imported external logs. */
    @Serializable(with = FlexibleLongSerializer::class)
    val turns: Long = 0L,
    /** Estimated cost in USD for priced models; null when no model is priced. */
    val cost: Double? = null,
    /** Total tokens from models without pricing metadata. */
    @Serializable(with = FlexibleLongSerializer::class)
    val unpricedTokens: Long = 0L,
    /** Estimated USD saved by prompt cache reads. */
    val cacheSaved: Double = 0.0,
) {
    /** Total tokens (including `reasoning` only when reported separately). */
    val total: Long get() = input + output + reasoning + cacheRead + cacheWrite

    /** Accumulates another [TokenParts] into a new instance. */
    operator fun plus(other: TokenParts): TokenParts = TokenParts(
        input = input + other.input,
        output = output + other.output,
        reasoning = reasoning + other.reasoning,
        cacheRead = cacheRead + other.cacheRead,
        cacheWrite = cacheWrite + other.cacheWrite,
        requests = requests + other.requests,
        turns = turns + other.turns,
        cost = when {
            cost != null && other.cost != null -> cost + other.cost
            cost != null -> cost
            else -> other.cost
        },
        unpricedTokens = unpricedTokens + other.unpricedTokens,
        cacheSaved = cacheSaved + other.cacheSaved,
    )

    internal companion object {
        private fun JsonObject.longValue(key: String): Long =
            parseFlexibleLong(this[key] as? JsonPrimitive) ?: 0L

        fun decodeFromObject(obj: JsonObject): TokenParts = TokenParts(
            input = obj.longValue("input"),
            output = obj.longValue("output"),
            reasoning = obj.longValue("reasoning"),
            cacheRead = obj.longValue("cacheRead"),
            cacheWrite = obj.longValue("cacheWrite"),
            requests = obj.longValue("requests"),
            turns = obj.longValue("turns"),
            cost = obj.double("cost"),
            unpricedTokens = obj.longValue("unpricedTokens"),
            cacheSaved = obj.double("cacheSaved") ?: 0.0,
        )

        fun putInto(builder: MutableMap<String, kotlinx.serialization.json.JsonElement>, parts: TokenParts) {
            builder["input"] = JsonPrimitive(parts.input)
            builder["output"] = JsonPrimitive(parts.output)
            builder["reasoning"] = JsonPrimitive(parts.reasoning)
            builder["cacheRead"] = JsonPrimitive(parts.cacheRead)
            builder["cacheWrite"] = JsonPrimitive(parts.cacheWrite)
            builder["requests"] = JsonPrimitive(parts.requests)
            builder["turns"] = JsonPrimitive(parts.turns)
            builder["cost"] = parts.cost?.let { JsonPrimitive(it) } ?: JsonNull
            builder["unpricedTokens"] = JsonPrimitive(parts.unpricedTokens)
            builder["cacheSaved"] = JsonPrimitive(parts.cacheSaved)
        }
    }
}

/** 按天（或按小时）聚合的单 Agent 用量行，JSON 与 [TokenParts] 扁平展开在同一对象中。 */
@Serializable(with = DayUsageSerializer::class)
data class DayUsage(
    /** 对应请求 `dayStarts` 数组中的索引。 */
    val day: Int,
    val agentId: String,
    val parts: TokenParts = TokenParts(),
)

private object DayUsageSerializer : KSerializer<DayUsage> {
    override val descriptor = buildClassSerialDescriptor("DayUsage")
    override fun serialize(encoder: Encoder, value: DayUsage) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("DayUsage 仅支持 JSON 编码")
        val map = linkedMapOf<String, kotlinx.serialization.json.JsonElement>()
        TokenParts.putInto(map, value.parts)
        map["day"] = JsonPrimitive(value.day)
        map["agentId"] = JsonPrimitive(value.agentId)
        jsonEncoder.encodeJsonElement(JsonObject(map))
    }

    override fun deserialize(decoder: Decoder): DayUsage {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("DayUsage 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("DayUsage 必须是 JSON 对象")
        return DayUsage(
            day = obj.flexInt("day") ?: throw SerializationException("DayUsage missing day"),
            agentId = obj.str("agentId") ?: throw SerializationException("DayUsage missing agentId"),
            parts = TokenParts.decodeFromObject(obj),
        )
    }
}

/** 按模型聚合的用量行（JSON 扁平展开）。 */
@Serializable(with = ModelUsageSerializer::class)
data class ModelUsage(
    val agentId: String,
    val model: String,
    val parts: TokenParts = TokenParts(),
)

private object ModelUsageSerializer : KSerializer<ModelUsage> {
    override val descriptor = buildClassSerialDescriptor("ModelUsage")
    override fun serialize(encoder: Encoder, value: ModelUsage) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("ModelUsage 仅支持 JSON 编码")
        val map = linkedMapOf<String, kotlinx.serialization.json.JsonElement>()
        TokenParts.putInto(map, value.parts)
        map["agentId"] = JsonPrimitive(value.agentId)
        map["model"] = JsonPrimitive(value.model)
        jsonEncoder.encodeJsonElement(JsonObject(map))
    }

    override fun deserialize(decoder: Decoder): ModelUsage {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ModelUsage 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("ModelUsage 必须是 JSON 对象")
        return ModelUsage(
            agentId = obj.str("agentId") ?: throw SerializationException("ModelUsage missing agentId"),
            model = obj.str("model") ?: "",
            parts = TokenParts.decodeFromObject(obj),
        )
    }
}

/** 按项目目录聚合的用量行（JSON 扁平展开）。 */
@Serializable(with = ProjectUsageSerializer::class)
data class ProjectUsage(
    val agentId: String,
    /** 工作目录；Agent 未记录时为 null。 */
    val project: String? = null,
    /** 是否属于 Kettu 的“无项目”临时目录。 */
    val scratch: Boolean = false,
    val parts: TokenParts = TokenParts(),
)

private object ProjectUsageSerializer : KSerializer<ProjectUsage> {
    override val descriptor = buildClassSerialDescriptor("ProjectUsage")
    override fun serialize(encoder: Encoder, value: ProjectUsage) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("ProjectUsage 仅支持 JSON 编码")
        val map = linkedMapOf<String, kotlinx.serialization.json.JsonElement>()
        TokenParts.putInto(map, value.parts)
        map["agentId"] = JsonPrimitive(value.agentId)
        map["project"] = value.project?.let { JsonPrimitive(it) } ?: JsonNull
        map["scratch"] = JsonPrimitive(value.scratch)
        jsonEncoder.encodeJsonElement(JsonObject(map))
    }

    override fun deserialize(decoder: Decoder): ProjectUsage {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ProjectUsage 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("ProjectUsage 必须是 JSON 对象")
        return ProjectUsage(
            agentId = obj.str("agentId") ?: throw SerializationException("ProjectUsage 缺少 agentId"),
            project = obj.str("project"),
            scratch = obj.bool("scratch") ?: false,
            parts = TokenParts.decodeFromObject(obj),
        )
    }
}

/** 某一时段内的设备 UTC 偏移区间（分钟为单位，东区为正，15 分钟整数倍）。 */
@Serializable
data class ClockZone(
    val from: Double,
    val offset: Int,
)

/** 向主机请求按本地小时（0~23）聚合用量的时段与时区表。 */
@Serializable
data class ClockRequest(
    val from: Double,
    val to: Double,
    val zones: List<ClockZone>,
)

/** 单个 Agent 在某本地小时（0~23）内的聚合用量（JSON 扁平展开）。 */
@Serializable(with = HourUsageSerializer::class)
data class HourUsage(
    val hour: Int,
    val agentId: String,
    val parts: TokenParts = TokenParts(),
)

private object HourUsageSerializer : KSerializer<HourUsage> {
    override val descriptor = buildClassSerialDescriptor("HourUsage")
    override fun serialize(encoder: Encoder, value: HourUsage) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("HourUsage 仅支持 JSON 编码")
        val map = linkedMapOf<String, kotlinx.serialization.json.JsonElement>()
        TokenParts.putInto(map, value.parts)
        map["hour"] = JsonPrimitive(value.hour)
        map["agentId"] = JsonPrimitive(value.agentId)
        jsonEncoder.encodeJsonElement(JsonObject(map))
    }

    override fun deserialize(decoder: Decoder): HourUsage {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("HourUsage 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("HourUsage 必须是 JSON 对象")
        return HourUsage(
            hour = obj.flexInt("hour") ?: throw SerializationException("HourUsage missing hour"),
            agentId = obj.str("agentId") ?: throw SerializationException("HourUsage missing agentId"),
            parts = TokenParts.decodeFromObject(obj),
        )
    }
}

/** `usage.summary` 响应：所查日期范围内的按天行、按小时分布、模型与项目明细。 */
@Serializable
data class UsageSummary(
    val days: List<DayUsage> = emptyList(),
    val clock: List<HourUsage> = emptyList(),
    val models: List<ModelUsage> = emptyList(),
    val projects: List<ProjectUsage> = emptyList(),
    val sources: Map<String, UsageSource> = emptyMap(),
    /** 最早一条记录所在 15 分钟刻度的毫秒时间戳；无数据时为 null。 */
    val first: Double? = null,
    val agents: List<String> = emptyList(),
    /** 计价表生效日期。 */
    val pricesAsOf: String = "",
)

/** Response for `usage.total`: cumulative 64-bit token counts and per-agent breakdown. */
@Serializable
data class UsageTotal(
    @Serializable(with = FlexibleLongSerializer::class)
    val total: Long = 0L,
    val byAgent: Map<String, @Serializable(with = FlexibleLongSerializer::class) Long> = emptyMap(),
    @Serializable(with = FlexibleLongSerializer::class)
    val requests: Long = 0L,
    @Serializable(with = FlexibleLongSerializer::class)
    val turns: Long = 0L,
    val cost: Double? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val unpricedTokens: Long = 0L,
    val cacheSaved: Double = 0.0,
)

/** Log scanning progress counters. */
@Serializable
data class ScanProgress(
    @Serializable(with = FlexibleIntSerializer::class)
    val files: Int,
    @Serializable(with = FlexibleLongSerializer::class)
    val bytes: Long,
    @Serializable(with = FlexibleIntSerializer::class)
    val doneFiles: Int,
    @Serializable(with = FlexibleLongSerializer::class)
    val doneBytes: Long,
)

/** Per-agent local log scanning status. */
@Serializable
data class UsageLogStatus(
    val agentId: String,
    val locations: List<String> = emptyList(),
    val found: Boolean? = null,
    @Serializable(with = FlexibleLongSerializer::class)
    val rows: Long = 0L,
    val first: Double? = null,
    val last: Double? = null,
    val syncedAt: Double? = null,
    val error: String? = null,
)

/** 主机用量扫描器与数据库整体状态。 */
@Serializable
data class UsageStatus(
    val fromComputer: Boolean = false,
    val scanning: ScanProgress? = null,
    val recordSince: Double? = null,
    val logs: List<UsageLogStatus> = emptyList(),
    val unavailable: Boolean = false,
) {
    /** 最近一次任意 Agent 日志完成同步的时间（毫秒）。 */
    val syncedAt: Double? get() = logs.mapNotNull { it.syncedAt }.maxOrNull()
}

/** 会话上下文占用分类明细（来自 Agent 自身的 `/context` 报告）。 */
@Serializable
data class ContextBreakdown(
    val model: String? = null,
    val used: Int,
    val size: Int,
    val categories: List<Category> = emptyList(),
    val lists: List<ContextList> = emptyList(),
    val observedAt: Double = 0.0,
) {
    @Serializable
    data class Category(
        val name: String,
        val tokens: Int,
        val share: Double? = null,
    )

    /** 排除空闲空间与自动压缩缓冲后的实际占用来源。 */
    val sources: List<Category>
        get() = categories.filter {
            val lower = it.name.lowercase(Locale.ROOT)
            lower != "free space" && lower != "autocompact buffer"
        }

    /** 自动压缩保留缓冲区的 Token 数。 */
    val buffer: Int
        get() = categories.firstOrNull { it.name.equals("autocompact buffer", ignoreCase = true) }?.tokens ?: 0

    /** 查找与分类名匹配的细项列表（如 MCP 工具、记忆文件、技能）。 */
    fun listFor(category: Category): ContextList? =
        lists.firstOrNull { it.name.equals(category.name, ignoreCase = true) && it.items.isNotEmpty() }
}

/** 上下文明细中的可展开条目清单。 */
@Serializable
data class ContextList(
    val name: String,
    val items: List<Item> = emptyList(),
) {
    @Serializable
    data class Item(
        val name: String,
        val detail: String? = null,
        /** 如 `"~310"`。 */
        val tokens: String,
    )
}

// ============================================================================
// 套餐限额窗口分级、归并排序与跨主机最新读数（PlanLimit / PlanReadings）
// ============================================================================

/** 限额窗口水位告警等级（与桌面端阈值一致：<70% 正常，70~89% 警告，>=90% 或耗尽危险）。 */
enum class PlanLimitLevel {
    OK,
    WARN,
    BAD,
}

/** 限额窗口当前的水位等级。 */
val PlanLimit.level: PlanLimitLevel
    get() {
        if (state == PlanLimit.State.REACHED) return PlanLimitLevel.BAD
        val used = round(usedPercent ?: 0.0)
        return when {
            used >= 90.0 -> PlanLimitLevel.BAD
            used >= 70.0 -> PlanLimitLevel.WARN
            else -> PlanLimitLevel.OK
        }
    }

/** 重置时间是否落在 24 小时之内（适合显示剩余倒计时）。 */
fun PlanLimit.resetsSoon(now: Double): Boolean {
    val reset = resetsAt ?: return false
    val left = reset - now
    return left > 0.0 && left < 86_400_000.0
}

/** 重置时间是否已过（窗口已重新开始）。 */
fun PlanLimit.isStale(now: Double): Boolean = resetsAt?.let { it <= now } ?: false

/** 当前窗口是否已耗尽且尚未重置。 */
fun PlanLimit.isReached(now: Double): Boolean {
    if (resetsAt == null || isStale(now)) return false
    return state == PlanLimit.State.REACHED || round(usedPercent ?: 0.0) >= 100.0
}

/** 限额窗口的时长（毫秒），用于排序；无法识别时返回 null。 */
val PlanLimit.lengthMs: Double?
    get() {
        val minute = 60_000.0
        val hour = 60.0 * minute
        val day = 24.0 * hour
        return when {
            window == "five_hour" || window == "rolling" -> 5.0 * hour
            window == "seven_day" || window == "weekly" -> 7.0 * day
            window == "monthly" -> 30.0 * day
            window == "annual" -> 365.0 * day
            window.startsWith("seven_day_") -> 7.0 * day
            window.startsWith("five_hour_") -> 5.0 * hour
            else -> {
                val parts = window.split('_')
                if (parts.size != 2) return null
                val n = parts[0].toDoubleOrNull() ?: return null
                when (parts[1]) {
                    "minute" -> n * minute
                    "hour" -> n * hour
                    "day" -> n * day
                    else -> null
                }
            }
        }
    }

/** 若该窗口仅针对单个模型或模型组（如 `seven_day_opus`），返回其后缀标识；否则返回 null。 */
val PlanLimit.model: String?
    get() {
        for (prefix in listOf("seven_day_", "five_hour_")) {
            if (window.startsWith(prefix)) return window.removePrefix(prefix)
        }
        return null
    }

private val TRAILING_MODEL_VERSION_REGEX = Regex("""\s+\d+(?:\.\d+)*$""")
private val WHOLE_PLAN_LENGTH_REGEX = Regex("""^\d+_(?:minute|hour|day)$""")
private val LEADING_PERIOD_PREFIX_REGEX = Regex("""^(?:five_hour|seven_day)_""")
private val LEADING_PERIOD_LABEL_REGEX = Regex("""^(?:Weekly|5-hour) (.+)$""")
private val TRAILING_PERIOD_SUFFIX_REGEX = Regex("""_(five_hour|seven_day|monthly|annual|\d+_(?:minute|hour|day))$""")
private val WHOLE_PLAN_LENGTHS: Set<String> = setOf(
    "five_hour", "rolling", "seven_day", "weekly", "daily", "1_day", "monthly", "annual",
)

private fun isWholePlanLength(id: String): Boolean =
    id in WHOLE_PLAN_LENGTHS || WHOLE_PLAN_LENGTH_REGEX.matches(id)

/** 限额窗口对应的展示模型名（如 `"Opus"`、`"Gemini"`）；全套餐窗口返回 null。 */
val PlanLimit.scope: String?
    get() {
        val modelKey = model ?: return null
        val parts = label.split(" · ")
        var name = if (parts.size > 1) parts.drop(1).joinToString(" · ") else modelKey.replace('_', ' ')
        if (name.endsWith(" models", ignoreCase = true)) {
            name = name.dropLast(" models".length)
        }
        name = name.replace(TRAILING_MODEL_VERSION_REGEX, "")
        return if (name.isEmpty()) name else name.substring(0, 1).uppercase(Locale.ROOT) + name.substring(1)
    }

/**
 * The model, model group, or pool scope parsed from `window` and `label` in parity with desktop's
 * `windowParts(limit).scope`; null for whole-plan or non-model windows.
 */
internal val PlanLimit.matchingScope: String?
    get() {
        val separator = " · "
        var id = window
        var currentLabel = label
        val colonIndex = id.indexOf(':')
        if (colonIndex >= 0) {
            id = id.substring(colonIndex + 1)
            val splitIndex = currentLabel.indexOf(separator)
            if (splitIndex >= 0) {
                currentLabel = currentLabel.substring(splitIndex + separator.length)
            }
        }

        val dotIndex = currentLabel.indexOf(separator)
        val named = if (dotIndex >= 0) currentLabel.substring(dotIndex + separator.length) else null

        if (isWholePlanLength(id)) return null

        val leading = LEADING_PERIOD_PREFIX_REGEX.find(id)
        if (leading != null) {
            if (named != null) return named
            val labelMatch = LEADING_PERIOD_LABEL_REGEX.matchEntire(currentLabel)
            if (labelMatch != null) return labelMatch.groupValues[1]
            val suffix = id.substring(leading.range.last + 1)
            return suffix.split('_')
                .filter { it.isNotEmpty() }
                .joinToString(" ") { word ->
                    word.substring(0, 1).uppercase(Locale.ROOT) + word.substring(1)
                }
        }

        if (named != null) {
            val ending = TRAILING_PERIOD_SUFFIX_REGEX.find(id)
            if (ending != null && isWholePlanLength(ending.groupValues[1])) {
                return named
            }
        }

        return null
    }

/**
 * Whether plan limits display the share used or the share left, matching desktop's `usage.limits`.
 */
@Serializable
enum class PlanLimitDisplayMode(val rawValue: String) {
    /** Shows the percentage used in each plan window (0% empty to 100% full). */
    @SerialName("used")
    USED("used"),

    /** Shows the percentage left in each plan window (100% full to 0% empty). */
    @SerialName("left")
    LEFT("left");

    /** Whether rings and bars fill with the remaining share rather than the used share. */
    val showsRemaining: Boolean get() = this == LEFT

    /** Whole percentage (0..100) shown for a window's used percentage; used and left sum to 100. */
    fun shownPercent(usedPercent: Int, reached: Boolean = false): Int {
        val used = if (reached) 100 else usedPercent.coerceIn(0, 100)
        return if (this == LEFT) max(0, 100 - used) else used
    }

    /** Normalized fill fraction (0.0..1.0) drawn by rings and progress bars under this mode. */
    fun shownShare(usedPercent: Int, reached: Boolean = false): Double =
        shownPercent(usedPercent = usedPercent, reached = reached) / 100.0

    /** Formatted whole percentage text (for example, `"72%"` or `"28%"`). */
    fun formattedPercent(usedPercent: Int, reached: Boolean = false): String =
        "${shownPercent(usedPercent = usedPercent, reached = reached)}%"

    companion object {
        /** SharedPreferences / DataStore key for this device's plan-limit display mode. */
        const val STORAGE_KEY: String = "planLimitDisplayMode"

        /** Resolves a stored raw value, falling back to [USED] when absent or unrecognized. */
        fun resolve(rawValue: String?): PlanLimitDisplayMode =
            entries.firstOrNull { it.rawValue == rawValue } ?: USED
    }
}

/** 卡片上渲染的单个限额窗口（已处理过期归零与取整）。 */
data class CardWindow(
    val limit: PlanLimit,
    val percent: Int,
    val level: PlanLimitLevel,
    val reached: Boolean,
) {
    /** Whole percentage (0..100) displayed for this window under [mode]. */
    fun shownPercent(mode: PlanLimitDisplayMode): Int =
        mode.shownPercent(usedPercent = percent, reached = reached)

    /** Normalized fill fraction (0.0..1.0) drawn by rings and progress bars under [mode]. */
    fun shownShare(mode: PlanLimitDisplayMode): Double =
        mode.shownShare(usedPercent = percent, reached = reached)

    /** Formatted whole percentage text (for example, `"72%"` or `"28%"`) under [mode]. */
    fun formattedPercent(mode: PlanLimitDisplayMode): String =
        mode.formattedPercent(usedPercent = percent, reached = reached)
}

/** 按作用范围分组的限额窗口集合（全套餐窗口组 `scope == null` 排在最前）。 */
data class CardGroup(
    val scope: String?,
    val windows: List<CardWindow>,
)

/** Input item for ordering plan-limit windows from outermost ring / top row downward. */
data class PlanWindowOrderEntry<T>(
    val item: T,
    /** The model or model group this window scopes; null for a plan-wide window. */
    val scope: String?,
    /** Duration rank where larger values sit further out (outermost first); -1.0 when unknown. */
    val length: Double,
    /** Whether the window narrows a per-model slice of a plan window (defaults to scope != null). */
    val perModel: Boolean = !scope.isNullOrBlank(),
)

private data class IndexedPlanWindowOrderEntry<T>(
    val item: T,
    val scopeKey: String?,
    val length: Double,
    val perModel: Boolean,
    val index: Int,
)

/**
 * Orders plan-limit windows for display (top-to-bottom list and outermost-to-innermost rings).
 *
 * When a card has no timed plan-wide base pool and contains at least one multi-window model group
 * (such as Google Antigravity's Gemini Models and Claude and GPT models), windows are grouped in
 * upstream first-seen model-group order with longer periods before shorter ones inside each group
 * (e.g. Weekly before 5-hour), leaving any untimed unscoped entries (e.g. overage) at the end.
 *
 * Otherwise (single base-pool accounts such as Codex, Claude Code, or OpenCode), windows are
 * ordered from longest period to shortest, with plan-wide windows outside per-model windows of
 * the same length, preserving upstream order on ties.
 */
fun <T> orderPlanWindows(entries: List<PlanWindowOrderEntry<T>>): List<T> {
    if (entries.isEmpty()) return emptyList()
    val indexed = entries.mapIndexed { index, entry ->
        val scopeKey = entry.scope?.trim()?.lowercase(Locale.ROOT)?.ifEmpty { null }
        IndexedPlanWindowOrderEntry(
            item = entry.item,
            scopeKey = scopeKey,
            length = entry.length,
            perModel = entry.perModel,
            index = index,
        )
    }

    val scopeCounts = HashMap<String, Int>()
    var hasBasePool = false
    for (entry in indexed) {
        if (entry.scopeKey != null) {
            scopeCounts[entry.scopeKey] = (scopeCounts[entry.scopeKey] ?: 0) + 1
        } else if (entry.length >= 0.0) {
            hasBasePool = true
        }
    }

    val hasMultiWindowGroup = scopeCounts.values.any { it > 1 }
    if (!hasBasePool && hasMultiWindowGroup) {
        val groupOrder = HashMap<String, Int>()
        for (entry in indexed) {
            if (entry.scopeKey != null && !groupOrder.containsKey(entry.scopeKey)) {
                groupOrder[entry.scopeKey] = groupOrder.size
            }
        }
        val unscopedRank = groupOrder.size
        return indexed
            .sortedWith { a, b ->
                val ra = a.scopeKey?.let { groupOrder.getValue(it) } ?: unscopedRank
                val rb = b.scopeKey?.let { groupOrder.getValue(it) } ?: unscopedRank
                if (ra != rb) return@sortedWith ra.compareTo(rb)
                if (a.length != b.length) return@sortedWith b.length.compareTo(a.length)
                a.index.compareTo(b.index)
            }
            .map { it.item }
    }

    return indexed
        .sortedWith { a, b ->
            if (a.length != b.length) return@sortedWith b.length.compareTo(a.length)
            val pa = if (a.perModel) 1 else 0
            val pb = if (b.perModel) 1 else 0
            if (pa != pb) return@sortedWith pa.compareTo(pb)
            a.index.compareTo(b.index)
        }
        .map { it.item }
}

/**
 * Filters and orders plan-limit windows for display using [orderPlanWindows], resetting expired
 * windows to 0% / [PlanLimitLevel.OK].
 */
fun List<PlanLimit>.cardWindows(now: Double): List<CardWindow> {
    val ordered = orderPlanWindows(
        filter { it.usedPercent != null }.map { limit ->
            PlanWindowOrderEntry(
                item = limit,
                scope = limit.scope,
                length = limit.lengthMs ?: -1.0,
                perModel = limit.model != null,
            )
        },
    )
    return ordered.map { limit ->
        val stale = limit.isStale(now)
        CardWindow(
            limit = limit,
            percent = if (stale) 0 else round(limit.usedPercent ?: 0.0).toInt(),
            level = if (stale) PlanLimitLevel.OK else limit.level,
            reached = limit.isReached(now),
        )
    }
}

/**
 * Groups ordered plan-limit windows by normalized scope. When a timed plan-wide base pool exists,
 * the plan-wide group leads; otherwise groups follow [cardWindows] order so multi-window model
 * pools keep upstream group order with any trailing untimed unscoped entries (e.g. overage) last.
 */
fun List<PlanLimit>.cardGroups(now: Double): List<CardGroup> {
    val windows = cardWindows(now)
    if (windows.isEmpty()) return emptyList()

    val firstSeenScope = HashMap<String, String>()
    for (limit in this) {
        if (limit.usedPercent == null) continue
        val display = limit.scope ?: continue
        val key = display.trim().lowercase(Locale.ROOT)
        if (key.isEmpty()) continue
        firstSeenScope.putIfAbsent(key, display)
    }

    val hasTimedBasePool = windows.any { it.limit.scope == null && (it.limit.lengthMs ?: -1.0) >= 0.0 }
    val ordered = if (hasTimedBasePool) {
        windows.filter { it.limit.scope == null } + windows.filter { it.limit.scope != null }
    } else {
        windows
    }

    data class GroupBucket(
        val key: String?,
        val displayScope: String?,
        val windows: MutableList<CardWindow>,
    )

    val groups = mutableListOf<GroupBucket>()
    for (window in ordered) {
        val rawScope = window.limit.scope
        val key = rawScope?.trim()?.lowercase(Locale.ROOT)?.ifEmpty { null }
        val existing = groups.firstOrNull { it.key == key }
        if (existing != null) {
            existing.windows.add(window)
        } else {
            val displayScope = key?.let { firstSeenScope[it] } ?: rawScope
            groups.add(GroupBucket(key, displayScope, mutableListOf(window)))
        }
    }
    return groups.map { CardGroup(it.displayScope, it.windows) }
}

/** Returns true when these groups contain a timed plan-wide base pool (`scope == null` with a known period). */
fun List<CardGroup>.hasTimedBasePool(): Boolean = any { group ->
    group.scope == null && group.windows.any { (it.limit.lengthMs ?: -1.0) >= 0.0 }
}

/**
 * Returns true when these groups represent a multi-group model pool without a timed plan-wide
 * base pool (such as Google Antigravity's Gemini and Claude and GPT pools).
 */
fun List<CardGroup>.isModelGroupPool(): Boolean =
    !hasTimedBasePool() && count { it.scope != null } > 1

/**
 * Returns true when any scoped model group owns multiple windows (for example Weekly and 5-hour
 * limits for the same model group).
 */
fun List<CardGroup>.hasMultiWindowModelGroups(): Boolean =
    any { it.scope != null && it.windows.size > 1 }

/**
 * Returns true when UI surfaces should present windows as titled model groups rather than a
 * single primary base pool with flat per-model slices.
 */
fun List<CardGroup>.usesModelGroupPresentation(): Boolean =
    isModelGroupPool() || hasMultiWindowModelGroups()

/** 返回最紧张的窗口（已耗尽者优先，否则百分比最高者）。 */
fun List<PlanLimit>.tightest(now: Double): CardWindow? =
    cardWindows(now).maxWithOrNull { a, b ->
        if (a.reached != b.reached) {
            if (a.reached) 1 else -1
        } else {
            a.percent.compareTo(b.percent)
        }
    }

/** 返回指定窗口时长下最紧张的窗口。 */
fun List<PlanLimit>.tightest(now: Double, lengthMs: Double): CardWindow? =
    cardWindows(now)
        .filter { it.limit.lengthMs == lengthMs }
        .maxWithOrNull { a, b ->
            if (a.reached != b.reached) {
                if (a.reached) 1 else -1
            } else {
                a.percent.compareTo(b.percent)
            }
        }

private enum class PlanModelFamily {
    GEMINI,
    CLAUDE,
    GPT,
}

private data class AnalyzedPlanLimit(
    val limit: PlanLimit,
    val isGrouped: Boolean,
    val isScoped: Boolean,
    val exactModel: Boolean,
    val exactScope: Boolean,
    val familyPool: Boolean,
    val sameFamily: Boolean,
    val disjointFamily: Boolean,
)

private val EFFORT_WORDS: Set<String> = setOf(
    "low", "medium", "high", "xhigh", "minimal", "max", "thinking",
)
private val ORCHESTRATOR_CODENAMES: List<String> = listOf("neon", "carbon", "argon", "hydrogen")
private val PURE_FAMILY_BRANCH: Map<String, PlanModelFamily> = mapOf(
    "gemini" to PlanModelFamily.GEMINI,
    "claude" to PlanModelFamily.CLAUDE,
    "gpt" to PlanModelFamily.GPT,
    "chatgpt" to PlanModelFamily.GPT,
    "openai" to PlanModelFamily.GPT,
)
private val VERSION_ZERO_REGEX = Regex("""(\d+)\.0(?=$|[^0-9])""")
private val EFFORT_VALUE_SUFFIX_REGEX = Regex(
    """(?i)(?:\s*\(\s*(?:low|medium|high|xhigh|minimal|max|thinking)\s*\)|[-_\s]+(?:low|medium|high|xhigh|minimal|max|thinking))+$""",
)
private val SCOPE_TRAILING_MODELS_REGEX = Regex("""(?i)\s+models?$""")
private val SCOPE_BRANCH_SPLIT_REGEX = Regex("""(?i)\s*(?:,|/|&|\band\b|\bor\b)\s*""")

/**
 * Filters plan-limit windows that constrain a session on the model selected in [option].
 *
 * A per-model window counts only on a model that names it; a window naming none of the menu's
 * models or families counts for all of them, and so does every window when the model is unknown.
 * Model-pool windows (such as Gemini Models vs Claude and GPT models) match by explicit model list,
 * scope branch, or model family, and never fall back across disjoint model families.
 */
fun List<PlanLimit>.holding(option: ConfigOption?): List<PlanLimit> {
    val selected = (option?.value as? ConfigValue.Text)?.value?.trim() ?: return this
    if (selected.isEmpty()) return this

    val choices = option.choices.orEmpty()
    val baseValue = stripEffortValue(selected).lowercase(Locale.ROOT)
    val current = choices.firstOrNull { it.value == selected }
        ?: choices.firstOrNull { it.modelId == selected }
        ?: choices.firstOrNull {
            it.value.lowercase(Locale.ROOT) == baseValue ||
                it.modelId?.lowercase(Locale.ROOT) == baseValue
        }

    val known = extractWords(
        listOf<String?>(selected) + choices.flatMap { listOf(it.value, it.name, it.modelId) },
    )
    val ownIdentity = if (current != null) {
        extractWords(listOf(selected, current.value, current.name, current.modelId))
    } else {
        extractWords(listOf(selected))
    }
    // Only inspect choice description when the model's own id and name do not establish its family
    // (e.g. a "Default" alias whose description names the resolved model).
    val own = if (modelFamilies(ownIdentity).isEmpty() && !current?.description.isNullOrEmpty()) {
        extractWords(listOf(selected, current?.value, current?.name, current?.modelId, current?.description))
    } else {
        ownIdentity
    }
    val ownFamilies = modelFamilies(own)

    val analyzed = map { limit ->
        val listed = limit.models.orEmpty().map { it.trim() }.filter { it.isNotEmpty() }
        val scope = limit.matchingScope
        val branches = scope?.let(::scopeBranches).orEmpty()
        val families = modelFamilies(extractWords(listed + listOf(scope)))
        val poolFamilies = familyPoolFamilies(branches)
        val scopeKnown = branches.isNotEmpty() && branches.any { branch -> branch.all { it in known } }
        val isGrouped = listed.isNotEmpty()
        val isScoped = isGrouped || (scope != null && (families.isNotEmpty() || scopeKnown))
        val exactModel = isGrouped && listed.any { matchesModelName(own, it) }
        val exactScope = branches.isNotEmpty() && matchesScopeBranches(own, branches)
        val familyPool = hasFamilyOverlap(ownFamilies, poolFamilies)
        val sameFamily = hasFamilyOverlap(ownFamilies, families)
        val disjointFamily = ownFamilies.isNotEmpty() && families.isNotEmpty() && !sameFamily
        AnalyzedPlanLimit(
            limit = limit,
            isGrouped = isGrouped,
            isScoped = isScoped,
            exactModel = exactModel,
            exactScope = exactScope,
            familyPool = familyPool,
            sameFamily = sameFamily,
            disjointFamily = disjointFamily,
        )
    }

    val hasExactGroupedModel = analyzed.any { it.isGrouped && it.exactModel }
    val hasExactGroupedScope = !hasExactGroupedModel && analyzed.any { it.isGrouped && it.exactScope }
    val hasFamilyGrouped = !hasExactGroupedModel &&
        !hasExactGroupedScope &&
        analyzed.any { it.isGrouped && (it.familyPool || it.sameFamily) }

    return analyzed.mapNotNull { entry ->
        if (!entry.isScoped) return@mapNotNull entry.limit
        if (entry.isGrouped) {
            if (hasExactGroupedModel) return@mapNotNull if (entry.exactModel) entry.limit else null
            if (hasExactGroupedScope) return@mapNotNull if (entry.exactScope) entry.limit else null
            if (hasFamilyGrouped) return@mapNotNull if (entry.familyPool || entry.sameFamily) entry.limit else null
            if (entry.disjointFamily) return@mapNotNull null
            return@mapNotNull if (ownFamilies.isEmpty()) entry.limit else null
        }
        if (entry.exactScope || entry.familyPool) entry.limit else null
    }
}

private fun normalizeVersion(text: String): String =
    VERSION_ZERO_REGEX.replace(text) { it.groupValues[1] }

private fun extractWordList(texts: List<String?>): List<String> {
    val joined = texts.mapNotNull { it?.let(::normalizeVersion) }
        .joinToString(" ")
        .lowercase(Locale.ROOT)
    val result = ArrayList<String>()
    val sb = StringBuilder()
    for (ch in joined) {
        if ((ch in 'a'..'z') || (ch in '0'..'9')) {
            sb.append(ch)
        } else if (sb.isNotEmpty()) {
            result.add(sb.toString())
            sb.setLength(0)
        }
    }
    if (sb.isNotEmpty()) result.add(sb.toString())
    return result
}

private fun extractWords(texts: List<String?>): Set<String> = extractWordList(texts).toHashSet()

private fun stripEffortTokens(tokens: List<String>): List<String> {
    var end = tokens.size
    while (end > 0 && tokens[end - 1] in EFFORT_WORDS) {
        end--
    }
    if (end == 0 || end == tokens.size) return tokens
    val core = tokens.subList(0, end)
    return if (core.any { word -> !word.all { it in '0'..'9' } }) core else tokens
}

private fun stripEffortValue(value: String): String =
    EFFORT_VALUE_SUFFIX_REGEX.replace(value, "").trim()

private fun matchesModelName(own: Set<String>, name: String): Boolean {
    val tokens = extractWordList(listOf(name))
    if (tokens.isEmpty()) return false
    if (tokens.all { it in own }) return true
    val core = stripEffortTokens(tokens)
    return core.size < tokens.size && core.all { it in own }
}

private fun modelFamilies(tokens: Set<String>): Set<PlanModelFamily> {
    val families = HashSet<PlanModelFamily>()
    if ("gemini" in tokens ||
        ("orchestrator" in tokens && ORCHESTRATOR_CODENAMES.any { it in tokens })
    ) {
        families.add(PlanModelFamily.GEMINI)
    }
    if ("claude" in tokens || "opus" in tokens || "sonnet" in tokens ||
        "haiku" in tokens || "fable" in tokens
    ) {
        families.add(PlanModelFamily.CLAUDE)
    }
    if ("gpt" in tokens || "chatgpt" in tokens || "openai" in tokens ||
        "codex" in tokens || "o1" in tokens || "o3" in tokens || "o4" in tokens ||
        tokens.any { word -> word.startsWith("gpt") && word.length > 3 && word[3] in '0'..'9' }
    ) {
        families.add(PlanModelFamily.GPT)
    }
    return families
}

private fun hasFamilyOverlap(a: Set<PlanModelFamily>, b: Set<PlanModelFamily>): Boolean =
    a.isNotEmpty() && b.isNotEmpty() && a.any { it in b }

private fun scopeBranches(scope: String): List<List<String>> {
    val stripped = SCOPE_TRAILING_MODELS_REGEX.replace(scope, "")
    return SCOPE_BRANCH_SPLIT_REGEX.split(stripped)
        .map { part ->
            val cleaned = SCOPE_TRAILING_MODELS_REGEX.replace(part, "")
            extractWordList(listOf(cleaned))
        }
        .filter { it.isNotEmpty() }
}

private fun familyPoolFamilies(branches: List<List<String>>): Set<PlanModelFamily> {
    val families = HashSet<PlanModelFamily>()
    for (branch in branches) {
        if (branch.size == 1) {
            PURE_FAMILY_BRANCH[branch[0]]?.let(families::add)
        }
    }
    return families
}

private fun matchesScopeBranches(own: Set<String>, branches: List<List<String>>): Boolean =
    branches.any { branch -> branch.isNotEmpty() && branch.all { it in own } }

/** 供应商多钱包汇总（以首个钱包的币种汇总相同币种金额）。 */
data class BalanceTotal(
    val amount: Double,
    val currency: String,
    val wallets: List<ProviderBalance>,
)

/** 计算供应商余额汇总；无钱包时返回 null。 */
val List<ProviderBalance>.total: BalanceTotal?
    get() {
        val first = firstOrNull() ?: return null
        val amount = filter { it.currency == first.currency }.sumOf { it.amount }
        return BalanceTotal(amount = amount, currency = first.currency, wallets = this)
    }

/** 账号维度的速率重置额度（Reset Credits）最新读数。 */
data class AccountResets(
    val count: Int,
    val each: List<PlanResets.Credit>? = null,
    val error: String? = null,
    val observedAt: Double,
    val hostId: String,
    val agentId: String,
) {
    /** 是否有明确可消耗的额度（未读取到过期明细前不可消耗）。 */
    val spendable: Boolean get() = count > 0 && !each.isNullOrEmpty()

    companion object {
        fun from(agent: AgentStatus, hostId: String): AccountResets? {
            val held = agent.resets?.takeIf { it.count > 0 }
            if (held == null && agent.resetsError == null) return null
            return AccountResets(
                count = held?.count ?: 0,
                each = held?.each,
                error = agent.resetsError,
                observedAt = held?.observedAt ?: 0.0,
                hostId = hostId,
                agentId = agent.id,
            )
        }

        fun newer(a: AccountResets?, b: AccountResets?): AccountResets? = when {
            a == null -> b
            b == null -> a
            b.observedAt > a.observedAt -> b
            else -> a
        }
    }
}

private val MAX_TIER_REGEX = Regex("""(?i)(.*\b)max(?:\s+(\d+x))?""")
private val ULTRA_PLAN_REGEX = Regex("""(?i).*\bultra""")

/** 订阅套餐短等级名（不含品牌前缀，如 `"Max"`、`"Ultra"`、`"Plus"`）。 */
val AgentAccount.planTier: String?
    get() {
        if (kind != "account") return null
        val parts = label.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (parts.size <= 1) return null
        val plan = parts.drop(1).joinToString(" ")
        return joinPlanAndTier(plan, tier)
    }

/** 完整订阅套餐名（品牌 + 等级，如 `"Claude Max"`、`"ChatGPT Pro"`）。 */
val AgentAccount.planName: String?
    get() {
        val tierName = planTier ?: return null
        val brand = label.trim().split(Regex("\\s+")).firstOrNull()?.takeIf { it.isNotEmpty() } ?: return null
        return "$brand $tierName"
    }

internal fun joinPlanAndTier(plan: String, tier: String?): String {
    val extra = tier?.trim()
    val names = mapOf("5x" to "Max", "10x" to "Ultra", "20x" to "Ultra")
    val match = MAX_TIER_REGEX.matchEntire(plan)
    if (match != null) {
        val multiplier = (match.groupValues[2].takeIf { it.isNotEmpty() } ?: extra.orEmpty()).lowercase(Locale.ROOT)
        val named = names[multiplier]
        if (named != null) {
            return "${match.groupValues[1]}$named"
        }
    }
    if (extra.isNullOrEmpty() || plan.contains(extra, ignoreCase = true) || ULTRA_PLAN_REGEX.matches(plan)) {
        return plan
    }
    return "$plan $extra"
}

/** 返回在用量页面需要展示的 Agent（有限额窗口或有过用量的 Agent）。 */
fun List<AgentStatus>.planAgents(used: List<String>): List<AgentStatus> =
    filter { it.limits.isNotEmpty() || it.id in used }

/** 跨多台主机按账号归并最新的完整限额读数（整组替换，避免新旧窗口混用）。 */
class PlanReadings(hosts: List<Pair<String, List<AgentStatus>>>) {
    data class Reading(
        val hostId: String,
        val agentId: String,
        val limits: List<PlanLimit>,
        val readAt: Double,
    )

    private val byAccount: Map<String, Reading>

    init {
        val map = linkedMapOf<String, Reading>()
        for ((hostId, agents) in hosts) {
            for (agent in agents) {
                val key = agent.accountKey ?: continue
                val readAt = agent.limitsReadAt ?: continue
                val kept = map[key]
                if (kept != null && kept.readAt >= readAt) continue
                map[key] = Reading(hostId = hostId, agentId = agent.id, limits = agent.limits, readAt = readAt)
            }
        }
        byAccount = map
    }

    fun reading(accountKey: String): Reading? = byAccount[accountKey]

    /** 返回该 Agent 所属账号在全网最新采集的限额列表，无法识别账号时回退至自身限额。 */
    fun limitsOf(agent: AgentStatus): List<PlanLimit> =
        agent.accountKey?.let { byAccount[it]?.limits } ?: agent.limits
}

/** 参与套餐限额汇总的单台主机智能体快照。 */
data class HostPlanSnapshot(
    val hostId: String,
    val agents: List<AgentStatus>,
)

/**
 * 跨主机归并后的单个套餐限额来源（同订阅账号合并为一条，同时包含多供应商 Agent 下的 Provider）。
 * 用量页套餐卡片与设置页「用量」行尾预览共享同一归并结果，确保展示口径严格一致。
 */
data class PlanLimitSource(
    val cardKey: String,
    val agentId: String,
    val title: String,
    /** 设置页行尾预览展示的简短名称（常规 Agent 优先套餐档位，否则取名称；供应商取供应商名称）。 */
    val previewLabel: String,
    val subtitle: String?,
    val planTier: String?,
    val limits: List<PlanLimit>,
    val balances: List<ProviderBalance>,
    val resets: AccountResets?,
    val readAt: Double?,
    val primaryHostId: String,
    val hostAgentRefs: List<Pair<String, String>>,
)

/** One limit pool of a plan, by the window of it that is used the most. */
data class PlanPool(
    /** The models or the provider the pool is for, such as `"Claude/GPT"`; null for the plan's own limit. */
    val name: String?,
    val window: CardWindow,
)

/** What a plan's limits come to in one line: a ring for each pool, and whether nothing is left. */
data class PlanLimitSummary(
    /** The pools to show, the fullest first: one, or [MAX_POOLS] when the plan has independent ones. */
    val pools: List<PlanPool>,
    /** Whether the whole plan is known to be used up, and not only one of its pools. */
    val usedUp: Boolean,
) {
    val lead: PlanPool get() = pools.first()

    companion object {
        const val MAX_POOLS: Int = 2
    }
}

private val TRAILING_MODELS_REGEX = Regex("""\s+models?$""", RegexOption.IGNORE_CASE)
private val AND_REGEX = Regex("""\s+and\s+""", RegexOption.IGNORE_CASE)
private val FULLEST_WINDOW = compareBy<CardWindow>({ it.reached }, { it.percent })

/** The pool a window counts for: null for the plan's own windows. */
private data class PoolId(val key: String, val name: String)

private val PlanLimit.isPlansOwn: Boolean
    get() = scope == null && (isWholePlanLength(window) || lengthMs != null)

private fun PlanLimit.poolId(): PoolId? {
    if (isPlansOwn) return null
    val named = scope ?: matchingScope?.replace(TRAILING_MODELS_REGEX, "")
    // An agent with several providers sends each one's windows as `<provider>:<window>`.
    val provider = window.substringBefore(':', "").takeIf { it.isNotEmpty() }
    // Without a scope or a provider a window, such as extra usage, is counted on its own.
    val name = named ?: if (provider != null) label.substringBefore(" · ") else label
    val key = "${provider.orEmpty()}:${named ?: if (provider != null) "" else window}"
    return PoolId(key.lowercase(Locale.ROOT), name.replace(AND_REGEX, "/"))
}

/**
 * Sums a plan up by its pools. When the plan has a limit of its own, that one decides whether it is
 * used up, and a model's narrower limit is only named. When it has none, its pools are independent:
 * it is used up once every one of them is known to be, so a pool without a reading keeps it open.
 * Null without any reading.
 */
fun List<PlanLimit>.planSummary(now: Double): PlanLimitSummary? {
    val all = map { it.poolId() }.distinctBy { it?.key }
    val windows = cardWindows(now).groupBy { it.limit.poolId()?.key }
    // Kept in upstream order, which decides between pools that are as full.
    val pools = all
        .mapNotNull { id -> windows[id?.key]?.let { PlanPool(name = id?.name, window = it.maxWith(FULLEST_WINDOW)) } }
        .sortedWith(compareByDescending(FULLEST_WINDOW) { it.window })
    if (pools.isEmpty()) return null
    if (null in all) {
        val usedUp = pools.firstOrNull { it.name == null && it.window.reached }
        return PlanLimitSummary(pools = listOf(usedUp ?: pools.first()), usedUp = usedUp != null)
    }
    if (all.size == 1) {
        // A model's pool may be one of several, the others not reported; a lone window is the plan.
        val sole = pools.single()
        val isPlan = none { it.scope != null || it.matchingScope != null }
        return PlanLimitSummary(
            pools = listOf(if (isPlan) sole.copy(name = null) else sole),
            usedUp = isPlan && sole.window.reached,
        )
    }
    return PlanLimitSummary(
        pools = pools.take(PlanLimitSummary.MAX_POOLS),
        usedUp = pools.size == all.size && pools.all { it.window.reached },
    )
}

/** The plan among all sources that is the most used up, by [planSummary]. */
data class FullestPlanLimit(
    val label: String,
    val summary: PlanLimitSummary,
)

/**
 * 按与用量页一致的口径汇总筛选主机内的全部套餐限额来源：
 * 1. 若指定 [hostFilter]，仅统计该主机；
 * 2. 仅纳入 [listedAgents]（过滤未启用/隐藏 Agent）；
 * 3. 多主机同订阅账号通过 [PlanReadings] 合并为一条，取最新 `limitsReadAt` 的整组读数；
 * 4. 纳入多供应商 Agent 下 `usage.state == "ready"` 的单个供应商限额与余额。
 */
fun summarizePlanLimitSources(
    hosts: List<HostPlanSnapshot>,
    hostFilter: String? = null,
): List<PlanLimitSource> {
    val scopedHosts = if (hostFilter == null) {
        hosts
    } else {
        hosts.filter { it.hostId == hostFilter }
    }
    val listedHosts = scopedHosts.map { it.hostId to it.agents.listedAgents() }
    val readings = PlanReadings(listedHosts)
    val byKey = LinkedHashMap<String, PlanLimitSource>()

    for ((hostId, listed) in listedHosts) {
        for (agent in listed) {
            val accKey = agent.accountKey
            val resolvedLimits = readings.limitsOf(agent)
            val resolvedResets = AccountResets.from(agent, hostId)
            val resolvedBalances = agent.balances.orEmpty().ifEmpty { agent.balance?.balances.orEmpty() }

            // 1. 常规 Agent（带限额、余额或 Reset Credits）
            if (resolvedLimits.isNotEmpty() || resolvedBalances.isNotEmpty() || resolvedResets != null) {
                val cardKey = if (accKey != null) "account:$accKey" else "agent:$hostId:${agent.id}"
                val hostAgentRef = hostId to agent.id
                val existing = byKey[cardKey]
                if (existing != null) {
                    val mergedRefs = if (hostAgentRef in existing.hostAgentRefs) {
                        existing.hostAgentRefs
                    } else {
                        existing.hostAgentRefs + hostAgentRef
                    }
                    val newerRead = maxOf(existing.readAt ?: 0.0, agent.limitsReadAt ?: 0.0)
                    val primary = readings.reading(accKey.orEmpty())?.hostId ?: existing.primaryHostId
                    byKey[cardKey] = existing.copy(
                        limits = if (resolvedLimits.isNotEmpty()) resolvedLimits else existing.limits,
                        balances = existing.balances.ifEmpty { resolvedBalances },
                        resets = AccountResets.newer(existing.resets, resolvedResets),
                        readAt = newerRead.takeIf { it > 0.0 },
                        primaryHostId = primary,
                        hostAgentRefs = mergedRefs,
                    )
                } else {
                    val reading = accKey?.let { readings.reading(it) }
                    val previewLabel = agent.account?.tier?.takeIf { it.isNotBlank() } ?: agent.name
                    byKey[cardKey] = PlanLimitSource(
                        cardKey = cardKey,
                        agentId = reading?.agentId ?: agent.id,
                        title = agent.name,
                        previewLabel = previewLabel,
                        subtitle = agent.account?.email ?: agent.account?.label?.takeIf { it != agent.name },
                        planTier = agent.account?.planTier ?: agent.account?.tier,
                        limits = resolvedLimits,
                        balances = resolvedBalances,
                        resets = resolvedResets,
                        readAt = reading?.readAt ?: agent.limitsReadAt,
                        primaryHostId = reading?.hostId ?: hostId,
                        hostAgentRefs = listOf(hostAgentRef),
                    )
                }
            }

            // 2. OpenCode 等多供应商 Agent 下的单个供应商限额与余额
            for (provider in agent.providers.orEmpty()) {
                val usage = provider.usage ?: continue
                if (usage.state != "ready") continue
                if (usage.limits.isEmpty() && usage.balances.isEmpty()) continue
                val pKey = "provider:$hostId:${agent.id}:${provider.id}"
                byKey[pKey] = PlanLimitSource(
                    cardKey = pKey,
                    agentId = agent.id,
                    title = provider.name,
                    previewLabel = provider.name,
                    subtitle = provider.activeAccount?.label ?: agent.name,
                    planTier = null,
                    limits = usage.limits,
                    balances = usage.balances,
                    resets = null,
                    readAt = usage.observedAt.takeIf { it > 0.0 },
                    primaryHostId = hostId,
                    hostAgentRefs = listOf(hostId to agent.id),
                )
            }
        }
    }

    return byKey.values.toList()
}

/** Picks the plan closest to its limit from [summarizePlanLimitSources]: one that is used up, then the fullest pool. */
fun pickFullestPlanLimit(
    hosts: List<HostPlanSnapshot>,
    nowMs: Double,
    hostFilter: String? = null,
): FullestPlanLimit? =
    summarizePlanLimitSources(hosts = hosts, hostFilter = hostFilter)
        .mapNotNull { source -> source.limits.planSummary(nowMs)?.let { FullestPlanLimit(source.previewLabel, it) } }
        .maxWithOrNull(
            compareBy<FullestPlanLimit> { it.summary.usedUp }.thenBy(FULLEST_WINDOW) { it.summary.lead.window },
        )

// ============================================================================
// 日期范围、指标、趋势柱状图、热力图与连续活跃天数（UsageCalendar）
// ============================================================================

/** 用量页可选时间范围。 */
sealed class UsageRange {
    data class Days(val count: Int) : UsageRange()
    data object All : UsageRange()
    /** 本地自然日起点（毫秒），两端均包含。 */
    data class Custom(val from: Double, val to: Double) : UsageRange()

    companion object {
        val presets: List<UsageRange> = listOf(Days(1), Days(7), Days(30), Days(90), Days(365), All)
        /** The six quick ranges filling the Usage range bar (`Today · 7d · 30d · 90d · 1y · All`). */
        val segments: List<UsageRange> = listOf(Days(1), Days(7), Days(30), Days(90), Days(365), All)
    }
}

/** 本地半开区间 `[from, to)`（均为本地零点毫秒时间戳）。 */
data class DayRange(
    val from: Double,
    val to: Double,
)

/** 用量统计指标。 */
enum class UsageMetric(val rawValue: String) {
    TOKENS("tokens"),
    REQUESTS("requests"),
    COST("cost");

    enum class Kind { TOKENS, REQUESTS, TURNS, COST }

    /** 在指定统计口径下的实际含义：Kettu 口径中 requests 对应对话轮次 turns。 */
    fun kind(scope: UsageScope): Kind = when (this) {
        TOKENS -> Kind.TOKENS
        REQUESTS -> if (scope == UsageScope.KETTU) Kind.TURNS else Kind.REQUESTS
        COST -> Kind.COST
    }

    /** 读取一组统计在该指标下的数值；费用缺失时返回 null。 */
    fun value(parts: TokenParts, scope: UsageScope): Double? = when (kind(scope)) {
        Kind.TOKENS -> parts.total.toDouble()
        Kind.REQUESTS -> parts.requests.toDouble()
        Kind.TURNS -> parts.turns.toDouble()
        Kind.COST -> parts.cost
    }
}

/** 日历快捷预设区间（两端包含）。 */
data class UsagePreset(
    val period: Period,
    val from: Double,
    val to: Double,
) {
    enum class Period { YESTERDAY, THIS_WEEK, LAST_WEEK, THIS_MONTH, LAST_MONTH, THIS_YEAR }
}

/** Summary row for a single local calendar day (or hour). */
data class DayTotal(
    val day: Double,
    val total: Long = 0L,
    val parts: TokenParts = TokenParts(),
    val byAgent: Map<String, Long> = emptyMap(),
    val agentParts: Map<String, TokenParts> = emptyMap(),
)

/** Overview summary metrics for a selected range. */
data class UsageFigures(
    val total: Double = 0.0,
    val tokens: Long = 0L,
    val parts: TokenParts = TokenParts(),
    val days: Int = 0,
    val activeDays: Int = 0,
    val average: Double? = null,
    val peak: Peak? = null,
    val cacheShare: Double? = null,
    val priced: Boolean = false,
) {
    data class Peak(
        val day: Double,
        val total: Double,
    )
}

/** 趋势图中的单根柱子。 */
data class TrendBar(
    val from: Double,
    val to: Double,
    val total: Double = 0.0,
    val byAgent: Map<String, Double> = emptyMap(),
)

/** 趋势图横轴粒度。 */
enum class TrendUnit { HOUR, DAY, WEEK, MONTH }

/** 趋势结果：横轴粒度与柱子列表。 */
data class TrendSeries(
    val unit: TrendUnit,
    val bars: List<TrendBar>,
)

/** Single breakdown row (by agent, model, or project). */
data class BreakdownRow(
    val key: String,
    val name: String? = null,
    val path: String? = null,
    val total: Long = 0L,
    val value: Double? = null,
) {
    val id: String get() = key
}

/** Folded remainder row summarizing remaining items beyond the top rows. */
data class RestRow(
    val count: Int,
    val total: Long,
    val value: Double? = null,
)

/** 明细折叠结果。 */
data class FoldedBreakdown(
    val rows: List<BreakdownRow>,
    val rest: RestRow?,
)

/** 连续活跃天数统计。 */
data class Streaks(
    val current: Int = 0,
    val longest: Run? = null,
) {
    data class Run(
        val days: Int,
        val from: Double,
        val to: Double,
    )
}

/** 用量页面本地日期运算引擎（完整处理夏令时跳变、按小时/按天/按周/按月趋势、热力图分位数和明细汇总）。 */
class UsageCalendar(
    val zoneId: ZoneId = ZoneId.systemDefault(),
    /** 一周起始日（0 表示周日，1 表示周一，依此类推）。 */
    val firstWeekday: Int = defaultFirstWeekday(),
) {
    companion object {
        const val HEATMAP_WEEKS = 53
        /** 不超过该天数时趋势图按天展示，超出则按周。 */
        const val DAILY_BARS = 92
        /** 不超过该天数时按周展示，超出则按月。 */
        const val WEEKLY_DAYS = 731
        const val BREAKDOWN_ROWS = 5
        /** 仅看 1 天时，按小时分布图回溯最近 30 天。 */
        const val CLOCK_DAYS = 30

        private fun defaultFirstWeekday(): Int {
            val dow = WeekFields.of(Locale.getDefault()).firstDayOfWeek
            return if (dow == DayOfWeek.SUNDAY) 0 else dow.value
        }

        /** 将每日数值映射为 0~4 热力图色阶（四分位数，防止极端峰值冲淡其余日期）。 */
        fun heatLevels(totals: List<Double>): List<Int> {
            val used = totals.filter { it > 0.0 }.sorted()
            if (used.isEmpty()) return List(totals.size) { 0 }
            fun at(share: Double): Double =
                used[min(used.size - 1, floor(used.size * share).toInt())]
            val q1 = at(0.25)
            val q2 = at(0.5)
            val q3 = at(0.75)
            return totals.map { v ->
                when {
                    v <= 0.0 -> 0
                    v <= q1 -> 1
                    v <= q2 -> 2
                    v <= q3 -> 3
                    else -> 4
                }
            }
        }

        /** 计算 0~23 各本地小时的指标数值。 */
        fun hourValues(
            clock: List<HourUsage>,
            agent: String?,
            metric: UsageMetric = UsageMetric.TOKENS,
            scope: UsageScope = UsageScope.COMPUTER,
        ): List<Double> {
            val values = DoubleArray(24)
            for (row in clock) {
                if ((agent == null || row.agentId == agent) && row.hour in 0 until 24) {
                    values[row.hour] += metric.value(row.parts, scope) ?: 0.0
                }
            }
            return values.toList()
        }

        /** 查找连续 `length` 小时内最活跃的时段（支持跨午夜）及其占比。 */
        fun busiestHours(values: List<Double>, length: Int = 9): Pair<Int, Double>? {
            val total = values.sum()
            if (total <= 0.0 || values.isEmpty()) return null
            var bestFrom = 0
            var bestSum = -1.0
            for (from in values.indices) {
                var sum = 0.0
                for (offset in 0 until length) {
                    sum += values[(from + offset) % values.size]
                }
                if (sum > bestSum) {
                    bestFrom = from
                    bestSum = sum
                }
            }
            return bestFrom to (bestSum / total).coerceIn(0.0, 1.0)
        }

        /** 按主机顺序返回趋势图中实际有数据的 Agent 系列列表。 */
        fun series(bars: List<TrendBar>, order: List<String>): List<String> {
            val used = bars.flatMap { bar -> bar.byAgent.filterValues { it > 0.0 }.keys }.toSet()
            return order.filter { it in used } + (used - order.toSet()).sorted()
        }

        /** 按 Agent 汇总并降序排列。 */
        fun agentRows(
            summary: UsageSummary,
            agent: String?,
            metric: UsageMetric = UsageMetric.TOKENS,
            scope: UsageScope = UsageScope.COMPUTER,
        ): List<BreakdownRow> {
            val rows = linkedMapOf<String, BreakdownRow>()
            for (row in summary.models) {
                if (agent == null || row.agentId == agent) {
                    accumulateRow(rows, key = row.agentId, name = null, path = null, row.parts, metric, scope)
                }
            }
            return rankRows(rows)
        }

        /** 保留前 `shown` 行，其余超过 1 行时折叠为 [RestRow]。 */
        fun fold(rows: List<BreakdownRow>, shown: Int = BREAKDOWN_ROWS): FoldedBreakdown {
            if (rows.size <= shown + 1) return FoldedBreakdown(rows, null)
            val others = rows.subList(shown, rows.size)
            val priced = others.mapNotNull { it.value }
            return FoldedBreakdown(
                rows = rows.take(shown),
                rest = RestRow(
                    count = others.size,
                    total = others.sumOf { it.total },
                    value = if (priced.isEmpty()) null else priced.sum(),
                ),
            )
        }

        /** 按模型汇总并降序排列。 */
        fun modelRows(
            summary: UsageSummary,
            agent: String?,
            metric: UsageMetric = UsageMetric.TOKENS,
            scope: UsageScope = UsageScope.COMPUTER,
        ): List<BreakdownRow> {
            val rows = linkedMapOf<String, BreakdownRow>()
            for (row in summary.models) {
                if (agent == null || row.agentId == agent) {
                    accumulateRow(
                        rows,
                        key = row.model,
                        name = row.model.takeIf { it.isNotEmpty() },
                        path = null,
                        parts = row.parts,
                        metric = metric,
                        scope = scope,
                    )
                }
            }
            return rankRows(rows)
        }

        /** 按项目目录汇总；“无项目”临时目录与未知目录合并为一条无名行。 */
        fun projectRows(
            summary: UsageSummary,
            agent: String?,
            metric: UsageMetric = UsageMetric.TOKENS,
            scope: UsageScope = UsageScope.COMPUTER,
        ): List<BreakdownRow> {
            val rows = linkedMapOf<String, BreakdownRow>()
            for (row in summary.projects) {
                if (agent == null || row.agentId == agent) {
                    val named = row.project != null && !row.scratch
                    val path = if (named) row.project else null
                    val folderName = path?.trimEnd('/', '\\')?.substringAfterLast('/')?.substringAfterLast('\\')
                    accumulateRow(
                        rows,
                        key = path ?: "",
                        name = folderName,
                        path = path,
                        parts = row.parts,
                        metric = metric,
                        scope = scope,
                    )
                }
            }
            return rankRows(rows)
        }

        private fun accumulateRow(
            rows: MutableMap<String, BreakdownRow>,
            key: String,
            name: String?,
            path: String?,
            parts: TokenParts,
            metric: UsageMetric,
            scope: UsageScope,
        ) {
            val isCost = metric.kind(scope) == UsageMetric.Kind.COST
            val existing = rows[key] ?: BreakdownRow(key = key, name = name, path = path, value = if (isCost) null else 0.0)
            val nextValue = if (isCost) {
                if (parts.cost != null) (existing.value ?: 0.0) + parts.cost else existing.value
            } else {
                (existing.value ?: 0.0) + (metric.value(parts, scope) ?: 0.0)
            }
            rows[key] = existing.copy(total = existing.total + parts.total, value = nextValue)
        }

        private fun rankRows(rows: Map<String, BreakdownRow>): List<BreakdownRow> =
            rows.values
                .filter { it.total > 0 }
                .sortedWith { a, b ->
                    val va = a.value ?: -1.0
                    val vb = b.value ?: -1.0
                    if (va != vb) return@sortedWith vb.compareTo(va)
                    if (a.total != b.total) return@sortedWith b.total.compareTo(a.total)
                    a.key.compareTo(b.key)
                }
    }

    private fun localDate(at: Double): LocalDate =
        Instant.ofEpochMilli(at.toLong()).atZone(zoneId).toLocalDate()

    private fun startOfDayMillis(date: LocalDate): Double =
        date.atStartOfDay(zoneId).toInstant().toEpochMilli().toDouble()

    /** 返回时间戳 `at` 所属本地自然日的零点（毫秒）。 */
    fun day(of: Double): Double = startOfDayMillis(localDate(of))

    /** 在本地自然日基础上增减 `n` 天（正确跨越夏令时）。 */
    fun addDays(n: Int, to: Double): Double = startOfDayMillis(localDate(to).plusDays(n.toLong()))

    /** 返回该日所在本地周的起始零点（毫秒）。 */
    fun weekStart(of: Double): Double {
        val dow = localDate(of).dayOfWeek
        val weekday = if (dow == DayOfWeek.SUNDAY) 0 else dow.value
        val back = (weekday - firstWeekday + 7) % 7
        return addDays(-back, of)
    }

    /** 返回该日所在自然月的 1 日零点（毫秒）。 */
    fun monthStart(of: Double): Double = startOfDayMillis(localDate(of).withDayOfMonth(1))

    /** 返回该日所在自然年的 1 月 1 日零点（毫秒）。 */
    fun yearStart(of: Double): Double = startOfDayMillis(localDate(of).withDayOfYear(1))

    /** Computes whole local calendar days between two start-of-day timestamps (DST-safe). */
    fun days(from: Double, to: Double): Int =
        ChronoUnit.DAYS.between(localDate(from), localDate(to)).toInt()

    /** Resolves a [UsageRange] into a concrete local half-open `[from, to)` day range. */
    fun range(choice: UsageRange, today: Double, first: Double?): DayRange {
        val to = addDays(1, today)
        return when (choice) {
            is UsageRange.Custom -> {
                val startDay = day(min(choice.from, choice.to))
                val endDay = day(max(choice.from, choice.to))
                DayRange(from = startDay, to = addDays(1, endDay))
            }
            UsageRange.All -> {
                val earliest = first?.takeIf { it.isFinite() && it > 0.0 }?.let { min(day(it), today) } ?: today
                DayRange(from = earliest, to = to)
            }
            is UsageRange.Days -> {
                val n = max(1, choice.count)
                DayRange(from = addDays(1 - n, today), to = to)
            }
        }
    }

    /** 生成 53 周热力图区间（最后一列为本周）。 */
    fun heatmapRange(today: Double): DayRange =
        DayRange(from = addDays(-(HEATMAP_WEEKS - 1) * 7, weekStart(today)), to = addDays(1, today))

    /** 生成区间内所有自然日起点及右边界 `to`（N 天共 N + 1 个值）。 */
    fun dayStarts(range: DayRange): List<Double> {
        val starts = mutableListOf<Double>()
        var current = range.from
        while (current < range.to) {
            starts.add(current)
            current = addDays(1, current)
        }
        starts.add(range.to)
        return starts
    }

    /** 判断区间是否恰好为单个自然日（用于切换按小时趋势）。 */
    fun isOneDay(range: DayRange): Boolean = addDays(1, range.from) == range.to

    /** 生成单日区间内各本地整点起点及右边界 `to`（夏令时切换日可能为 23 或 25 小时）。 */
    fun hourStarts(range: DayRange): List<Double> {
        val hourMs = 3_600_000.0
        val baseDate = localDate(range.from)
        val starts = mutableListOf(range.from)
        var last = range.from
        var n = 1
        while (last < range.to) {
            val wall = LocalDateTime.of(baseDate.year, baseDate.monthValue, baseDate.dayOfMonth, 0, 0).plusHours(n.toLong())
            val next = min(wall.atZone(zoneId).toInstant().toEpochMilli().toDouble(), range.to)
            while (next - last > hourMs) {
                last += hourMs
                starts.add(last)
            }
            if (next > last) {
                starts.add(next)
                last = next
            }
            n += 1
        }
        return starts
    }

    /** Maps [UsageSummary.days] into per-slot [DayTotal] entries. */
    fun dayTotals(summary: UsageSummary, starts: List<Double>, agent: String?): List<DayTotal> {
        if (starts.size <= 1) return emptyList()
        val count = starts.size - 1
        val totals = LongArray(count)
        val parts = Array(count) { TokenParts() }
        val byAgent = Array(count) { linkedMapOf<String, Long>() }
        val agentParts = Array(count) { linkedMapOf<String, TokenParts>() }
        for (row in summary.days) {
            if (agent != null && row.agentId != agent) continue
            if (row.day !in 0 until count) continue
            val t = row.parts.total
            totals[row.day] += t
            byAgent[row.day][row.agentId] = (byAgent[row.day][row.agentId] ?: 0L) + t
            agentParts[row.day][row.agentId] = (agentParts[row.day][row.agentId] ?: TokenParts()) + row.parts
            parts[row.day] = parts[row.day] + row.parts
        }
        return List(count) { i ->
            DayTotal(
                day = starts[i],
                total = totals[i],
                parts = parts[i],
                byAgent = byAgent[i],
                agentParts = agentParts[i],
            )
        }
    }

    /** Computes overview card summary figures for [range]. */
    fun figures(
        days: List<DayTotal>,
        range: DayRange,
        metric: UsageMetric = UsageMetric.TOKENS,
        scope: UsageScope = UsageScope.COMPUTER,
    ): UsageFigures {
        var total = 0.0
        var tokens = 0L
        var parts = TokenParts()
        var dayCount = 0
        var activeDays = 0
        var priced = false
        var peak: UsageFigures.Peak? = null
        for (day in days) {
            if (day.day < range.from || day.day >= range.to) continue
            dayCount += 1
            if (day.total <= 0L) continue
            activeDays += 1
            tokens += day.total
            parts += day.parts
            if (day.parts.cost != null) priced = true
            val v = metric.value(day.parts, scope) ?: 0.0
            total += v
            if (v > 0.0 && v > (peak?.total ?: 0.0)) {
                peak = UsageFigures.Peak(day = day.day, total = v)
            }
        }
        val safeInput = parts.input.coerceAtLeast(0L)
        val safeCacheRead = parts.cacheRead.coerceAtLeast(0L)
        val safeCacheWrite = parts.cacheWrite.coerceAtLeast(0L)
        val inputSide = safeInput + safeCacheRead + safeCacheWrite
        return UsageFigures(
            total = total,
            tokens = tokens,
            parts = parts,
            days = dayCount,
            activeDays = activeDays,
            average = if (activeDays > 0) total / activeDays else null,
            peak = peak,
            cacheShare = if (inputSide > 0L) (safeCacheRead.toDouble() / inputSide.toDouble()).coerceIn(0.0, 1.0) else null,
            priced = priced,
        )
    }

    /** 根据区间天数自动选择按天/按周/按月聚合趋势柱状图。 */
    fun trend(
        days: List<DayTotal>,
        range: DayRange,
        metric: UsageMetric = UsageMetric.TOKENS,
        scope: UsageScope = UsageScope.COMPUTER,
    ): TrendSeries {
        val inRange = days.filter { it.day >= range.from && it.day < range.to }
        val unit = when {
            inRange.size > WEEKLY_DAYS -> TrendUnit.MONTH
            inRange.size > DAILY_BARS -> TrendUnit.WEEK
            else -> TrendUnit.DAY
        }
        val bars = mutableListOf<TrendBar>()
        for (day in inRange) {
            val start = when (unit) {
                TrendUnit.WEEK -> max(weekStart(day.day), range.from)
                TrendUnit.MONTH -> max(monthStart(day.day), range.from)
                else -> day.day
            }
            if (bars.lastOrNull()?.from != start) {
                bars.add(TrendBar(from = start, to = start))
            }
            val last = bars.last()
            val mergedAgents = last.byAgent.toMutableMap()
            for ((agentId, agentPart) in day.agentParts) {
                mergedAgents[agentId] = (mergedAgents[agentId] ?: 0.0) + (metric.value(agentPart, scope) ?: 0.0)
            }
            bars[bars.lastIndex] = last.copy(
                to = addDays(1, day.day),
                total = last.total + (metric.value(day.parts, scope) ?: 0.0),
                byAgent = mergedAgents,
            )
        }
        return TrendSeries(unit = unit, bars = bars)
    }

    /** 将按小时的 [DayTotal] 转换为按小时趋势柱子。 */
    fun hourBars(
        hours: List<DayTotal>,
        starts: List<Double>,
        metric: UsageMetric = UsageMetric.TOKENS,
        scope: UsageScope = UsageScope.COMPUTER,
    ): List<TrendBar> = hours.mapIndexed { index, hour ->
        TrendBar(
            from = hour.day,
            to = starts[index + 1],
            total = metric.value(hour.parts, scope) ?: 0.0,
            byAgent = hour.agentParts.mapValues { metric.value(it.value, scope) ?: 0.0 },
        )
    }

    /** 按小时分布图对应的日期范围：单日模式扩展至最近 30 天。 */
    fun clockRange(range: DayRange): DayRange =
        if (isOneDay(range)) DayRange(from = addDays(-CLOCK_DAYS, range.to), to = range.to) else range

    /** 计算区间内设备的 UTC 偏移变化点（精确到 15 分钟刻度）。 */
    fun clockZones(from: Double, to: Double): List<ClockZone> {
        val quarter = 900_000.0
        fun offset(at: Double): Int =
            zoneId.rules.getOffset(Instant.ofEpochMilli(at.toLong())).totalSeconds / 60

        val start = floor(from / quarter) * quarter
        val zones = mutableListOf(ClockZone(from = start, offset = offset(start)))
        var at = from
        while (at < to) {
            val next = min(at + 86_400_000.0, to)
            val current = zones.last().offset
            if (offset(next) != current) {
                var low = floor(at / quarter)
                var high = ceil(next / quarter)
                while (high - low > 1.0) {
                    val mid = floor((low + high) / 2.0)
                    if (offset(mid * quarter) == current) low = mid else high = mid
                }
                val changeAt = high * quarter
                zones.add(ClockZone(from = changeAt, offset = offset(changeAt)))
            }
            at = next
        }
        return zones
    }

    /** 返回单日区间内截至 `now` 已开始的小时范围。 */
    fun hoursSoFar(starts: List<Double>, now: Double): DayRange {
        val end = starts.drop(1).firstOrNull { it > now } ?: starts.last()
        return DayRange(from = starts.first(), to = end)
    }

    /** 计算区间内的最长连续活跃天数及截至今天（含昨日延续）的当前连胜天数。 */
    fun streaks(days: List<DayTotal>, range: DayRange, today: Double): Streaks {
        val inRange = days.filter { it.day >= range.from && it.day < range.to }
        var run = 0
        var start = 0.0
        var longest: Streaks.Run? = null
        for (day in inRange) {
            if (day.total <= 0) {
                run = 0
                continue
            }
            if (run == 0) start = day.day
            run += 1
            if (run > (longest?.days ?: 0)) {
                longest = Streaks.Run(days = run, from = start, to = day.day)
            }
        }
        var current = 0
        var last = inRange.lastIndex
        if (last >= 0 && inRange[last].day == today && inRange[last].total <= 0) {
            last -= 1
        }
        while (last >= 0 && inRange[last].total > 0) {
            current += 1
            last -= 1
        }
        return Streaks(current = current, longest = longest)
    }

    /** 计算区间内最繁忙的星期几（0=周日）及其占比。 */
    fun busiestWeekday(
        days: List<DayTotal>,
        range: DayRange,
        metric: UsageMetric = UsageMetric.TOKENS,
        scope: UsageScope = UsageScope.COMPUTER,
    ): Pair<Int, Double>? {
        val sums = DoubleArray(7)
        var total = 0.0
        for (day in days) {
            if (day.day < range.from || day.day >= range.to) continue
            val value = metric.value(day.parts, scope) ?: 0.0
            val dow = localDate(day.day).dayOfWeek
            val weekday = if (dow == DayOfWeek.SUNDAY) 0 else dow.value
            sums[weekday] += value
            total += value
        }
        if (total <= 0.0) return null
        var best = firstWeekday
        for (i in 1 until 7) {
            val weekday = (firstWeekday + i) % 7
            if (sums[weekday] > sums[best]) best = weekday
        }
        return best to (sums[best] / total).coerceIn(0.0, 1.0)
    }

    /** 生成日历选择器预设项列表。 */
    fun presets(today: Double): List<UsagePreset> {
        val week = weekStart(today)
        val month = monthStart(today)
        val lastMonth = monthStart(addDays(-1, month))
        return listOf(
            UsagePreset(UsagePreset.Period.YESTERDAY, addDays(-1, today), addDays(-1, today)),
            UsagePreset(UsagePreset.Period.THIS_WEEK, week, today),
            UsagePreset(UsagePreset.Period.LAST_WEEK, addDays(-7, week), addDays(-1, week)),
            UsagePreset(UsagePreset.Period.THIS_MONTH, month, today),
            UsagePreset(UsagePreset.Period.LAST_MONTH, lastMonth, addDays(-1, month)),
            UsagePreset(UsagePreset.Period.THIS_YEAR, yearStart(today), today),
        )
    }
}

// ============================================================================
// Atomic UsagePageSnapshot, Multi-Host Timestamp Merge & Offline Re-Slicing
// ============================================================================

/** Hourly breakdown accompanying a single-day [UsagePageSnapshot]. */
data class HourlyUsageSnapshot(
    val starts: List<Double>,
    val summary: UsageSummary,
)

/**
 * Atomic snapshot of a host's (or merged hosts') usage data where [starts] is always
 * consistent with [summary].days indices, preventing index mismatches across range switches
 * or offline re-slicing.
 */
data class UsagePageSnapshot(
    val calendar: UsageCalendar,
    val todayMs: Double,
    val starts: List<Double>,
    val range: DayRange,
    val summary: UsageSummary,
    val hourly: HourlyUsageSnapshot? = null,
    val clockRange: DayRange = calendar.clockRange(range),
) {
    /** Daily totals aligned to [starts], optionally filtered to one agent. */
    fun dayTotals(agent: String?): List<DayTotal> = calendar.dayTotals(summary, starts, agent)

    /** Hourly totals for a single-day range when [hourly] was fetched. */
    fun hourTotals(agent: String?): List<DayTotal>? = hourly?.let { calendar.dayTotals(it.summary, it.starts, agent) }
}

/**
 * Re-slices a cached [UsagePageSnapshot]'s 53-week daily array for offline fallback.
 *
 * When [fallbackTodayToSevenDays] is true (every selected computer is offline),
 * [UsageRange.Days] (1 day / Today) falls back to 7 days so yesterday's figures are never
 * presented as "Today". When false (combining an offline host with live online hosts),
 * [requestedRange] is preserved so the offline cache never widens the online hosts' range.
 *
 * Whenever the re-sliced [DayRange] differs from [saved.range], range-scoped breakdowns
 * (`models`, `projects`) are cleared rather than presenting stale totals from another range,
 * and `clock` is cleared when [clockRange] changes.
 */
fun offlineCachedUsagePage(
    saved: UsagePageSnapshot,
    requestedRange: UsageRange,
    fallbackTodayToSevenDays: Boolean = true,
    todayMs: Double = saved.todayMs,
): UsagePageSnapshot {
    val effective = if (fallbackTodayToSevenDays && requestedRange == UsageRange.Days(1)) {
        UsageRange.Days(7)
    } else {
        requestedRange
    }
    val sliced = saved.calendar.range(effective, todayMs, saved.summary.first)
    val nextClockRange = saved.calendar.clockRange(sliced)
    val rangeChanged = sliced != saved.range
    val clockChanged = nextClockRange != saved.clockRange
    val slicedSummary = if (rangeChanged || clockChanged) {
        saved.summary.copy(
            clock = if (clockChanged) emptyList() else saved.summary.clock,
            models = if (rangeChanged) emptyList() else saved.summary.models,
            projects = if (rangeChanged) emptyList() else saved.summary.projects,
        )
    } else {
        saved.summary
    }
    return saved.copy(
        todayMs = todayMs,
        range = sliced,
        summary = slicedSummary,
        hourly = null,
        clockRange = nextClockRange,
    )
}

/**
 * Merges multiple per-host [UsagePageSnapshot] instances into one combined snapshot, aligning
 * daily rows by their actual local start-of-day timestamp rather than raw array index so hosts
 * covering different history spans (such as `All`) merge accurately.
 *
 * When [targetRange] is provided for a fixed range (`Today`, `7d`, `30d`, `90d`, `1y`, `Custom`),
 * the merged snapshot preserves [targetRange] instead of widening to the union of input ranges.
 */
fun mergeUsagePageSnapshots(
    pages: List<UsagePageSnapshot>,
    calendar: UsageCalendar = UsageCalendar(),
    targetRange: DayRange? = null,
): UsagePageSnapshot? {
    if (pages.isEmpty()) return null
    if (pages.size == 1) {
        val single = pages.first()
        if (targetRange == null || single.range == targetRange) return single
        val nextClockRange = calendar.clockRange(targetRange)
        val clockChanged = nextClockRange != single.clockRange
        return single.copy(
            range = targetRange,
            summary = single.summary.copy(
                clock = if (clockChanged) emptyList() else single.summary.clock,
                models = emptyList(),
                projects = emptyList(),
            ),
            hourly = single.hourly.takeIf { calendar.isOneDay(targetRange) },
            clockRange = nextClockRange,
        )
    }

    val validStarts = pages.filter { it.starts.size >= 2 }
    val minStart = validStarts.minOfOrNull { it.starts.first() } ?: pages.minOf { it.range.from }
    val maxEnd = validStarts.maxOfOrNull { it.starts.last() } ?: pages.maxOf { it.range.to }
    val mergedStarts = calendar.dayStarts(DayRange(from = minStart, to = maxEnd))
    val startIndexByDay = HashMap<Double, Int>(mergedStarts.size)
    for (i in 0 until mergedStarts.lastIndex) {
        startIndexByDay[mergedStarts[i]] = i
    }

    val daysMap = LinkedHashMap<Pair<Int, String>, TokenParts>()
    val clockMap = LinkedHashMap<Pair<Int, String>, TokenParts>()
    val modelsMap = LinkedHashMap<Pair<String, String>, TokenParts>()
    val projectsMap = LinkedHashMap<Triple<String, String?, Boolean>, TokenParts>()
    val sources = LinkedHashMap<String, UsageSource>()
    val agents = LinkedHashSet<String>()
    var earliestFirst: Double? = null
    var pricesAsOf = ""

    for (page in pages) {
        val s = page.summary
        for (d in s.days) {
            val ts = page.starts.getOrNull(d.day) ?: continue
            val mappedIdx = startIndexByDay[ts] ?: continue
            val k = mappedIdx to d.agentId
            daysMap[k] = (daysMap[k] ?: TokenParts()) + d.parts
        }
        for (h in s.clock) {
            val k = h.hour to h.agentId
            clockMap[k] = (clockMap[k] ?: TokenParts()) + h.parts
        }
        for (m in s.models) {
            val k = m.agentId to m.model
            modelsMap[k] = (modelsMap[k] ?: TokenParts()) + m.parts
        }
        for (p in s.projects) {
            val k = Triple(p.agentId, p.project, p.scratch)
            projectsMap[k] = (projectsMap[k] ?: TokenParts()) + p.parts
        }
        sources.putAll(s.sources)
        agents.addAll(s.agents)
        val sf = s.first?.takeIf { it.isFinite() && it > 0.0 }
        if (sf != null && (earliestFirst == null || sf < earliestFirst!!)) {
            earliestFirst = sf
        }
        if (s.pricesAsOf > pricesAsOf) pricesAsOf = s.pricesAsOf
    }

    val mergedSummary = UsageSummary(
        days = daysMap.map { (k, v) -> DayUsage(day = k.first, agentId = k.second, parts = v) },
        clock = clockMap.map { (k, v) -> HourUsage(hour = k.first, agentId = k.second, parts = v) },
        models = modelsMap.map { (k, v) -> ModelUsage(agentId = k.first, model = k.second, parts = v) },
        projects = projectsMap.map { (k, v) ->
            ProjectUsage(agentId = k.first, project = k.second, scratch = k.third, parts = v)
        },
        sources = sources,
        first = earliestFirst,
        agents = agents.toList(),
        pricesAsOf = pricesAsOf,
    )

    val mergedRange = targetRange ?: DayRange(
        from = pages.minOf { it.range.from },
        to = pages.maxOf { it.range.to },
    )
    val mergedToday = pages.maxOf { it.todayMs }

    val hourlyPages = pages.mapNotNull { it.hourly }.filter { it.starts.size >= 2 }
    val mergedHourly = if (hourlyPages.isNotEmpty() && calendar.isOneDay(mergedRange)) {
        val baseStarts = hourlyPages.first().starts
        val hourIndexByTs = HashMap<Double, Int>(baseStarts.size)
        for (i in 0 until baseStarts.lastIndex) {
            hourIndexByTs[baseStarts[i]] = i
        }
        val hourDaysMap = LinkedHashMap<Pair<Int, String>, TokenParts>()
        for (hp in hourlyPages) {
            for (d in hp.summary.days) {
                val ts = hp.starts.getOrNull(d.day) ?: continue
                val idx = hourIndexByTs[ts] ?: continue
                val k = idx to d.agentId
                hourDaysMap[k] = (hourDaysMap[k] ?: TokenParts()) + d.parts
            }
        }
        HourlyUsageSnapshot(
            starts = baseStarts,
            summary = UsageSummary(
                days = hourDaysMap.map { (k, v) -> DayUsage(day = k.first, agentId = k.second, parts = v) },
                agents = agents.toList(),
                pricesAsOf = pricesAsOf,
            ),
        )
    } else {
        null
    }

    return UsagePageSnapshot(
        calendar = calendar,
        todayMs = mergedToday,
        starts = mergedStarts,
        range = mergedRange,
        summary = mergedSummary,
        hourly = mergedHourly,
        clockRange = calendar.clockRange(mergedRange),
    )
}
