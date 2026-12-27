package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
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
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import kotlin.math.floor
import kotlin.math.min

// ============================================================================
// Routine 定时任务与本地时区调度器（1:1 对照 RoutineTypes.swift / Schedule.swift）
// ============================================================================

/** Routine 运行计划，按本地时区计算（时间戳单位：毫秒）。 */
@Serializable(with = ScheduleSerializer::class)
sealed class Schedule {
    open val timeZone: String? get() = null

    /** 指定单次运行的本地日期时间，格式 `"YYYY-MM-DDTHH:mm"`。 */
    data class Once(val at: String, override val timeZone: String? = null) : Schedule()

    /** 从起始瞬间起每隔固定分钟数执行。 */
    data class Every(val minutes: Int, val from: Double) : Schedule()

    /** 按周几执行：`days` 中 0 表示周日，`time` 格式 `"HH:mm"`。 */
    data class Weekly(val days: List<Int>, val time: String, override val timeZone: String? = null) : Schedule()

    /** 标准五段式 Cron 表达式（支持 `@daily`/`@hourly` 等宏）。 */
    data class CronExpr(val expression: String, override val timeZone: String? = null) : Schedule()

    /** 当前版本未知的未来计划类型。 */
    data class Unknown(val kind: String) : Schedule()

    /** 计算在 `after` 之后的接下来若干次运行时间（默认最多 1 次，支持 DST 跳变与重叠处理）。 */
    fun nextRuns(
        after: Double,
        count: Int = 1,
        until: Double = Double.POSITIVE_INFINITY,
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): List<ScheduledRun> {
        if (count <= 0 || !after.isFinite() || until <= after) return emptyList()
        val effectiveZone = if (timeZone != null) {
            parseIanaZoneOrNull(timeZone) ?: return emptyList()
        } else {
            zoneId
        }
        return when (this) {
            is Once -> {
                val time = onceCivil(at) ?: return emptyList()
                val run = resolve(effectiveZone, time)
                if (run.at > after && run.at <= until) listOf(run) else emptyList()
            }
            is Every -> {
                val step = minutes.toDouble() * MINUTE_MS
                if (step <= 0.0 || !from.isFinite()) return emptyList()
                var index = maxOf(0.0, floor((after - from) / step) + 1.0)
                val runs = ArrayList<ScheduledRun>(count)
                while (runs.size < count) {
                    val at = from + index * step
                    index += 1.0
                    if (at <= after) continue
                    if (at > until) break
                    runs.add(ScheduledRun(at = at, shift = null))
                }
                runs
            }
            is Weekly -> {
                val clock = clockCivil(time) ?: return emptyList()
                if (days.isEmpty()) return emptyList()
                val wanted = days.toSet()
                val startDay = localDay(effectiveZone, after)
                val endDay = localDay(effectiveZone, min(until, after + HORIZON_MS))
                val runs = ArrayList<ScheduledRun>(count)
                var day = startDay
                while (day <= endDay && runs.size < count) {
                    val curDay = day
                    day++
                    if (weekdayOfDay(curDay) !in wanted) continue
                    val run = resolve(effectiveZone, CivilTime(civilOfDay(curDay), clock.first, clock.second))
                    if (run.at <= after || run.at > until) continue
                    runs.add(run)
                }
                runs
            }
            is CronExpr -> {
                val cron = runCatching { Cron.parse(expression) }.getOrNull() ?: return emptyList()
                val startDay = localDay(effectiveZone, after)
                val endDay = localDay(effectiveZone, min(until, after + HORIZON_MS))
                val afterWall = wall(effectiveZone, after)
                val runs = ArrayList<ScheduledRun>(count)
                for (day in startDay..endDay) {
                    val date = civilOfDay(day)
                    if (!cron.matches(date, day)) continue
                    for (hour in cron.hours) {
                        for (minute in cron.minutes) {
                            val t = CivilTime(date, hour, minute)
                            if (utcMillis(t) < afterWall - 3.0 * 3_600_000.0) continue
                            val run = resolve(effectiveZone, t)
                            if (run.at <= after) continue
                            if (run.at > until) return runs
                            runs.add(run)
                            if (runs.size >= count) return runs
                        }
                    }
                }
                runs
            }
            is Unknown -> emptyList()
        }
    }

    /** 便捷计算接下来三次运行时间（Routine 编辑器展示用）。 */
    fun nextThreeRuns(after: Double, zoneId: ZoneId = ZoneId.systemDefault()): List<ScheduledRun> =
        nextRuns(after = after, count = 3, zoneId = zoneId)

    /** 校验计划是否合法；合法返回 null，不合法返回具体字段与原因。 */
    fun problem(now: Double, zoneId: ZoneId = ZoneId.systemDefault()): ScheduleProblem? {
        val effectiveZone = if (timeZone != null) {
            parseIanaZoneOrNull(timeZone)
                ?: return ScheduleProblem(ScheduleProblem.Reason.Format("valid IANA time zone"), ScheduleField.TIME)
        } else {
            zoneId
        }
        return when (this) {
            is Once -> {
                val time = onceCivil(at)
                if (time == null) {
                    val badTime = at.length > 11 && onceCivil(at.take(11) + "00:00") != null
                    if (badTime) ScheduleProblem(ScheduleProblem.Reason.Format("use HH:mm"), ScheduleField.TIME)
                    else ScheduleProblem(ScheduleProblem.Reason.Format("choose a date"), ScheduleField.DATE)
                } else if (resolve(effectiveZone, time).at > now) {
                    null
                } else {
                    val today = civilOfDay(localDay(effectiveZone, now))
                    ScheduleProblem(ScheduleProblem.Reason.Past, if (today == time.civil) ScheduleField.TIME else ScheduleField.DATE)
                }
            }
            is Every -> when {
                minutes !in EVERY_RANGE -> ScheduleProblem(
                    ScheduleProblem.Reason.Range("$minutes", EVERY_RANGE.first, EVERY_RANGE.last),
                    ScheduleField.EVERY,
                )
                !from.isFinite() || from < 0.0 -> ScheduleProblem(ScheduleProblem.Reason.Format("a start time"), ScheduleField.EVERY)
                nextRuns(after = now, until = now + HORIZON_MS, zoneId = effectiveZone).isEmpty() ->
                    ScheduleProblem(ScheduleProblem.Reason.Never, ScheduleField.EVERY)
                else -> null
            }
            is Weekly -> when {
                days.isEmpty() -> ScheduleProblem(ScheduleProblem.Reason.Empty, ScheduleField.DAYS)
                days.toSet().size != days.size -> ScheduleProblem(ScheduleProblem.Reason.Format("each day once"), ScheduleField.DAYS)
                days.any { it !in 0..6 } -> {
                    val bad = days.first { it !in 0..6 }
                    ScheduleProblem(ScheduleProblem.Reason.Range("$bad", 0, 6), ScheduleField.DAYS)
                }
                clockCivil(time) == null -> ScheduleProblem(ScheduleProblem.Reason.Format("use HH:mm"), ScheduleField.TIME)
                else -> null
            }
            is CronExpr -> {
                val cron = try {
                    Cron.parse(expression)
                } catch (e: ScheduleProblem) {
                    return e
                }
                val runs = nextRuns(after = now, count = 200, until = now + HORIZON_MS, zoneId = effectiveZone)
                if (runs.isEmpty()) {
                    ScheduleProblem(ScheduleProblem.Reason.Never, ScheduleField.EXPRESSION)
                } else {
                    val tooClose = (1 until runs.size).any { runs[it].at - runs[it - 1].at < MIN_GAP_MS }
                    if (tooClose) ScheduleProblem(ScheduleProblem.Reason.Frequent, cron.frequentField) else null
                }
            }
            is Unknown -> ScheduleProblem(ScheduleProblem.Reason.Format("an unknown kind of schedule"), ScheduleField.EXPRESSION)
        }
    }

    /** 生成人类可读的计划描述文案（支持简体中文与英文）。 */
    fun describe(locale: Locale = Locale.SIMPLIFIED_CHINESE): String {
        val zh = locale.language.startsWith("zh")
        return when (this) {
            is Once -> {
                val formatted = at.replace('T', ' ')
                if (zh) "单次 · $formatted" else "Once · $formatted"
            }
            is Every -> {
                val interval = when {
                    minutes % 60 == 0 -> {
                        val h = minutes / 60
                        if (zh) if (h == 1) "每小时" else "每 $h 小时" else if (h == 1) "Every hour" else "Every $h hours"
                    }
                    else -> if (zh) "每 $minutes 分钟" else "Every $minutes minutes"
                }
                interval
            }
            is Weekly -> {
                val sorted = days.distinct().sorted()
                val dayDesc = when {
                    sorted.size == 7 -> if (zh) "每天" else "Daily"
                    sorted == listOf(1, 2, 3, 4, 5) -> if (zh) "工作日" else "Weekdays"
                    sorted == listOf(0, 6) -> if (zh) "周末" else "Weekends"
                    else -> {
                        val names = if (zh) listOf("周日", "周一", "周二", "周三", "周四", "周五", "周六")
                        else listOf("Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat")
                        sorted.mapNotNull { names.getOrNull(it) }.joinToString(if (zh) "、" else ", ")
                    }
                }
                if (zh) "$dayDesc $time" else "$dayDesc at $time"
            }
            is CronExpr -> {
                val trimmed = expression.trim()
                if (zh) "Cron · $trimmed" else "Cron · $trimmed"
            }
            is Unknown -> if (zh) "未知计划 ($kind)" else "Unknown schedule ($kind)"
        }
    }

    companion object {
        const val MINUTE_MS: Double = 60_000.0
        const val DAY_MS: Double = 24.0 * 60.0 * MINUTE_MS
        const val MIN_GAP_MS: Double = 5.0 * MINUTE_MS
        const val HORIZON_MS: Double = 5.0 * 366.0 * DAY_MS
        val EVERY_RANGE: IntRange = 5..720
        val STANDARD: Schedule = Weekly(days = listOf(1, 2, 3, 4, 5), time = "09:00")
    }
}

private object ScheduleSerializer : KSerializer<Schedule> {
    override val descriptor = buildClassSerialDescriptor("Schedule")

    override fun serialize(encoder: Encoder, value: Schedule) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("Schedule 仅支持 JSON")
        val obj = when (value) {
            is Schedule.Once -> buildJsonObject {
                put("kind", "once")
                put("at", value.at)
                value.timeZone?.let { put("timeZone", it) }
            }
            is Schedule.Every -> buildJsonObject {
                put("kind", "every"); put("minutes", value.minutes); put("from", value.from)
            }
            is Schedule.Weekly -> buildJsonObject {
                put("kind", "weekly")
                put("days", JsonArray(value.days.map { JsonPrimitive(it) }))
                put("time", value.time)
                value.timeZone?.let { put("timeZone", it) }
            }
            is Schedule.CronExpr -> buildJsonObject {
                put("kind", "cron")
                put("expression", value.expression)
                value.timeZone?.let { put("timeZone", it) }
            }
            is Schedule.Unknown -> buildJsonObject { put("kind", value.kind) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): Schedule {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("Schedule 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Schedule 必须是 JSON 对象")
        val tz = obj.str("timeZone")
        return when (val kind = obj.str("kind") ?: "") {
            "once" -> Schedule.Once(
                at = obj.str("at") ?: throw SerializationException("once 缺少 at"),
                timeZone = tz,
            )
            "every" -> Schedule.Every(
                minutes = obj.int("minutes") ?: throw SerializationException("every 缺少 minutes"),
                from = obj.double("from") ?: throw SerializationException("every 缺少 from"),
            )
            "weekly" -> {
                val days = (obj["days"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content?.toIntOrNull() }
                    ?: throw SerializationException("weekly 缺少 days")
                Schedule.Weekly(
                    days = days,
                    time = obj.str("time") ?: throw SerializationException("weekly 缺少 time"),
                    timeZone = tz,
                )
            }
            "cron" -> Schedule.CronExpr(
                expression = obj.str("expression") ?: throw SerializationException("cron 缺少 expression"),
                timeZone = tz,
            )
            else -> Schedule.Unknown(kind)
        }
    }
}

enum class ScheduleField(val rawValue: String) {
    DATE("date"),
    TIME("time"),
    EVERY("every"),
    DAYS("days"),
    EXPRESSION("expression"),
    MINUTE("minute"),
    HOUR("hour"),
    DAY_OF_MONTH("dayOfMonth"),
    MONTH("month"),
    DAY_OF_WEEK("dayOfWeek"),
}

/** 计划校验失败异常（带字段定位与原因）。 */
data class ScheduleProblem(
    val reason: Reason,
    val field: ScheduleField,
) : Exception("Schedule problem in ${field.rawValue}: $reason") {
    sealed class Reason {
        data class Format(val detail: String) : Reason()
        data class Range(val value: String, val min: Int, val max: Int) : Reason()
        data object Past : Reason()
        data object Never : Reason()
        data object Frequent : Reason()
        data object Empty : Reason()
    }
}

/** 计划推算出的单次触发时间点（含夏令时跳变/重叠标记）。 */
data class ScheduledRun(
    val at: Double,
    val shift: Shift? = null,
) {
    enum class Shift { GAP, OVERLAP }
}

// ============================================================================
// 内部格里高利历法与夏令时解析（1:1 复刻 Schedule.swift）
// ============================================================================

internal data class Civil(val year: Int, val month: Int, val day: Int)
internal data class CivilTime(val civil: Civil, val hour: Int, val minute: Int)

private fun dayNumber(civil: Civil): Int {
    val y = if (civil.month <= 2) civil.year - 1 else civil.year
    val era = (if (y >= 0) y else y - 399) / 400
    val yoe = y - era * 400
    val mp = (civil.month + 9) % 12
    val doy = (153 * mp + 2) / 5 + civil.day - 1
    val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146_097 + doe - 719_468
}

private fun civilOfDay(number: Int): Civil {
    val z = number + 719_468
    val era = (if (z >= 0) z else z - 146_096) / 146_097
    val doe = z - era * 146_097
    val yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
    val doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    val mp = (5 * doy + 2) / 153
    val day = doy - (153 * mp + 2) / 5 + 1
    val month = if (mp < 10) mp + 3 else mp - 9
    return Civil(yoe + era * 400 + if (month <= 2) 1 else 0, month, day)
}

private fun weekdayOfDay(number: Int): Int = (((number + 4) % 7) + 7) % 7

private fun daysInMonth(year: Int, month: Int): Int {
    val next = if (month == 12) Civil(year + 1, 1, 1) else Civil(year, month + 1, 1)
    return dayNumber(next) - dayNumber(Civil(year, month, 1))
}

private fun utcMillis(time: CivilTime): Double =
    dayNumber(time.civil).toDouble() * Schedule.DAY_MS +
        time.hour.toDouble() * 3_600_000.0 +
        time.minute.toDouble() * Schedule.MINUTE_MS

private fun onceCivil(at: String): CivilTime? {
    if (at.length != 16 || at[4] != '-' || at[7] != '-' || at[10] != 'T' || at[13] != ':') return null
    val parts = listOf(at.substring(0, 4), at.substring(5, 7), at.substring(8, 10), at.substring(11, 13), at.substring(14, 16))
    if (parts.any { p -> !p.all { it in '0'..'9' } }) return null
    val year = parts[0].toIntOrNull() ?: return null
    val month = parts[1].toIntOrNull() ?: return null
    val day = parts[2].toIntOrNull() ?: return null
    val hour = parts[3].toIntOrNull() ?: return null
    val minute = parts[4].toIntOrNull() ?: return null
    if (month !in 1..12 || day < 1 || day > daysInMonth(year, month) || hour > 23 || minute > 59) return null
    return CivilTime(Civil(year, month, day), hour, minute)
}

private fun clockCivil(time: String): Pair<Int, Int>? {
    val parts = time.split(':')
    if (parts.size != 2) return null
    if (parts.any { p -> p.length != 2 || !p.all { it in '0'..'9' } }) return null
    val hour = parts[0].toIntOrNull() ?: return null
    val minute = parts[1].toIntOrNull() ?: return null
    if (hour > 23 || minute > 59) return null
    return hour to minute
}

private fun offsetMillis(zoneId: ZoneId, atMillis: Double): Double =
    zoneId.rules.getOffset(Instant.ofEpochMilli(atMillis.toLong())).totalSeconds.toDouble() * 1000.0

private fun wall(zoneId: ZoneId, atMillis: Double): Double =
    floor(atMillis / 1000.0) * 1000.0 + offsetMillis(zoneId, atMillis)

private fun localDay(zoneId: ZoneId, atMillis: Double): Int =
    floor(wall(zoneId, atMillis) / Schedule.DAY_MS).toInt()

private fun resolve(zoneId: ZoneId, time: CivilTime): ScheduledRun {
    val nominal = utcMillis(time)
    val offsets = HashSet<Double>()
    for (hours in doubleArrayOf(-48.0, -24.0, -12.0, 0.0, 12.0, 24.0, 48.0)) {
        offsets.add(offsetMillis(zoneId, nominal + hours * 3_600_000.0))
    }
    val instants = offsets.map { nominal - it }.filter { wall(zoneId, it) == nominal }
    val first = instants.minOrNull()
    if (first != null) {
        return ScheduledRun(at = first, shift = if (instants.toSet().size > 1) ScheduledRun.Shift.OVERLAP else null)
    }
    val candidates = offsets.map { nominal - it }.sorted()
    var low = candidates.first()
    var high = candidates.last()
    if (wall(zoneId, low) >= nominal) low = nominal - 48.0 * 3_600_000.0
    var steps = 0
    while (steps < 40 && high - low > 1.0) {
        val mid = floor((low + high) / 2.0)
        if (wall(zoneId, mid) >= nominal) high = mid else low = mid
        steps++
    }
    return ScheduledRun(at = high, shift = ScheduledRun.Shift.GAP)
}

/** 已解析的五段式 Cron 表达式。 */
data class Cron(
    val minutes: List<Int>,
    val hours: List<Int>,
    val daysOfMonth: List<Int>,
    val months: List<Int>,
    val daysOfWeek: List<Int>,
    val domStar: Boolean,
    val dowStar: Boolean,
) {
    internal fun matches(civil: Civil, day: Int): Boolean {
        if (civil.month !in months) return false
        val dom = civil.day in daysOfMonth
        val dow = weekdayOfDay(day) in daysOfWeek
        return if (domStar || dowStar) dom && dow else dom || dow
    }

    internal val frequentField: ScheduleField
        get() {
            val close = (1 until minutes.size).any { minutes[it] - minutes[it - 1] < 5 }
            val consecutive = (1 until hours.size).any { hours[it] - hours[it - 1] == 1 } ||
                (hours.size > 1 && hours.first() == 0 && hours.last() == 23)
            val across = 60 - (minutes.lastOrNull() ?: 0) + (minutes.firstOrNull() ?: 0)
            return if (close || (consecutive && across < 5)) ScheduleField.MINUTE else ScheduleField.EXPRESSION
        }

    companion object {
        private val MACROS = mapOf(
            "@yearly" to "0 0 1 1 *",
            "@annually" to "0 0 1 1 *",
            "@monthly" to "0 0 1 * *",
            "@weekly" to "0 0 * * 0",
            "@daily" to "0 0 * * *",
            "@midnight" to "0 0 * * *",
            "@hourly" to "0 * * * *",
        )
        private val MONTH_NAMES = mapOf(
            "jan" to 1, "feb" to 2, "mar" to 3, "apr" to 4, "may" to 5, "jun" to 6,
            "jul" to 7, "aug" to 8, "sep" to 9, "oct" to 10, "nov" to 11, "dec" to 12,
        )
        private val DAY_NAMES = mapOf(
            "sun" to 0, "mon" to 1, "tue" to 2, "wed" to 3, "thu" to 4, "fri" to 5, "sat" to 6,
        )

        private data class Spec(
            val field: ScheduleField,
            val min: Int,
            val max: Int,
            val names: Map<String, Int>? = null,
        )

        private val SPECS = listOf(
            Spec(ScheduleField.MINUTE, 0, 59),
            Spec(ScheduleField.HOUR, 0, 23),
            Spec(ScheduleField.DAY_OF_MONTH, 1, 31),
            Spec(ScheduleField.MONTH, 1, 12, MONTH_NAMES),
            Spec(ScheduleField.DAY_OF_WEEK, 0, 7, DAY_NAMES),
        )

        fun parse(expression: String): Cron {
            val trimmed = expression.trim()
            val expanded = MACROS[trimmed.lowercase()] ?: trimmed
            if (expanded.startsWith("@")) {
                throw ScheduleProblem(ScheduleProblem.Reason.Format("\"$trimmed\" is not a cron macro"), ScheduleField.EXPRESSION)
            }
            val fields = expanded.split(Regex("""\s+""")).filter { it.isNotEmpty() }
            if (fields.size != 5) {
                throw ScheduleProblem(ScheduleProblem.Reason.Format("use five fields"), ScheduleField.EXPRESSION)
            }
            val parsed = SPECS.mapIndexed { idx, spec -> parseField(fields[idx], spec) }
            return Cron(
                minutes = parsed[0],
                hours = parsed[1],
                daysOfMonth = parsed[2],
                months = parsed[3],
                daysOfWeek = parsed[4],
                domStar = '*' in fields[2],
                dowStar = '*' in fields[4],
            )
        }

        private fun badTerm(term: String, spec: Spec) =
            ScheduleProblem(ScheduleProblem.Reason.Format("\"$term\" is not a number, name, range or step"), spec.field)

        private fun parseValue(raw: String, spec: Spec): Int {
            spec.names?.get(raw.lowercase())?.let { return it }
            if (raw.isEmpty() || !raw.all { it in '0'..'9' }) throw badTerm(raw, spec)
            // Any all-digit literal overflowing Int exceeds spec.max and reports Range, matching desktop.
            val value = raw.toIntOrNull()
            if (value == null || value !in spec.min..spec.max) {
                throw ScheduleProblem(ScheduleProblem.Reason.Range("\"$raw\"", spec.min, spec.max), spec.field)
            }
            return value
        }

        private fun rangeValues(from: Int, to: Int, step: Int): List<Int> {
            if (from > to || step < 1) return emptyList()
            val out = ArrayList<Int>()
            var cur = from.toLong()
            val limit = to.toLong()
            val stride = step.toLong()
            while (cur <= limit) {
                out.add(cur.toInt())
                cur += stride
            }
            return out
        }

        private fun parseStep(rawStep: String, term: String, spec: Spec): Int {
            if (rawStep.isEmpty() || !rawStep.all { it in '0'..'9' } || rawStep.all { it == '0' }) {
                throw badTerm(term, spec)
            }
            // Any step >= (max - min + 1) visits only `from`, matching desktop's JS Number arithmetic
            // while preventing 32-bit integer overflow in range stepping.
            val maxEffectiveStep = spec.max - spec.min + 1
            val parsed = rawStep.toIntOrNull()
            return if (parsed == null || parsed > maxEffectiveStep) maxEffectiveStep else parsed
        }

        private fun parseTerm(term: String, spec: Spec): List<Int> {
            val parts = term.split('/')
            if (parts.size > 2) throw badTerm(term, spec)
            val body = parts[0]
            val step = if (parts.size == 2) parseStep(parts[1], term, spec) else 1
            if (body == "*") return rangeValues(spec.min, spec.max, step)
            val range = body.split('-')
            if (range.size > 2) throw badTerm(term, spec)
            if (range.size == 2) {
                val from = parseValue(range[0], spec)
                val to = parseValue(range[1], spec)
                if (from > to) {
                    throw ScheduleProblem(ScheduleProblem.Reason.Format("\"$term\" ends before it starts"), spec.field)
                }
                return rangeValues(from, to, step)
            }
            val single = parseValue(body, spec)
            return if (parts.size == 2) rangeValues(single, spec.max, step) else listOf(single)
        }

        private fun parseField(text: String, spec: Spec): List<Int> {
            val found = HashSet<Int>()
            for (item in text.split(',')) {
                if (item.isEmpty()) {
                    throw ScheduleProblem(ScheduleProblem.Reason.Format("\"$text\" has an empty item"), spec.field)
                }
                for (v in parseTerm(item, spec)) {
                    require(v in spec.min..spec.max) { "Cron value $v out of bounds ${spec.min}..${spec.max}" }
                    found.add(if (spec.field == ScheduleField.DAY_OF_WEEK && v == 7) 0 else v)
                }
            }
            return found.sorted()
        }
    }
}

// ============================================================================
// Routine 实体、运行记录、列表与草稿（对照 RoutineTypes.swift）
// ============================================================================

@Serializable(with = RunTriggerSerializer::class)
sealed class RunTrigger {
    data object ScheduleTrigger : RunTrigger()
    data object CatchUp : RunTrigger()
    data object Manual : RunTrigger()
    data class Other(val value: String) : RunTrigger()

    val rawValue: String
        get() = when (this) {
            ScheduleTrigger -> "schedule"
            CatchUp -> "catch-up"
            Manual -> "manual"
            is Other -> value
        }
}

private object RunTriggerSerializer : KSerializer<RunTrigger> {
    override val descriptor = PrimitiveSerialDescriptor("RunTrigger", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: RunTrigger) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): RunTrigger = when (val v = decoder.decodeString()) {
        "schedule" -> RunTrigger.ScheduleTrigger
        "catch-up" -> RunTrigger.CatchUp
        "manual" -> RunTrigger.Manual
        else -> RunTrigger.Other(v)
    }
}

@Serializable
data class PermissionScope(
    val level: Level = Level.READ,
    val web: Boolean = false,
) {
    @Serializable(with = PermissionScopeLevelSerializer::class)
    enum class Level(val rawValue: String) {
        READ("read"),
        EDIT("edit"),
        COMMANDS("commands");

        companion object {
            fun fromRaw(raw: String?): Level = entries.firstOrNull { it.rawValue == raw } ?: READ
        }
    }

    companion object {
        val STANDARD: PermissionScope = PermissionScope(Level.READ, false)
    }
}

private object PermissionScopeLevelSerializer : KSerializer<PermissionScope.Level> {
    override val descriptor = PrimitiveSerialDescriptor("PermissionScopeLevel", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PermissionScope.Level) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): PermissionScope.Level =
        PermissionScope.Level.fromRaw(decoder.decodeString())
}

@Serializable
data class RoutineOption(
    val id: String,
    val value: ConfigValue,
)

@Serializable
data class RoutineRef(
    val routineId: String,
    val runId: String,
    val trigger: RunTrigger,
    val scheduledFor: Double? = null,
)

@Serializable
data class RoutineTrigger(
    val kind: String = "schedule",
    val schedule: Schedule,
)

@Serializable(with = RunStatusSerializer::class)
sealed class RunStatus {
    data object Queued : RunStatus()
    data object Starting : RunStatus()
    data object Running : RunStatus()
    data object Waiting : RunStatus()
    data object Succeeded : RunStatus()
    data object Failed : RunStatus()
    data object TimedOut : RunStatus()
    data object Cancelled : RunStatus()
    data object Interrupted : RunStatus()
    data object Skipped : RunStatus()
    data class Other(val value: String) : RunStatus()

    val rawValue: String
        get() = when (this) {
            Queued -> "queued"
            Starting -> "starting"
            Running -> "running"
            Waiting -> "waiting"
            Succeeded -> "succeeded"
            Failed -> "failed"
            TimedOut -> "timed_out"
            Cancelled -> "cancelled"
            Interrupted -> "interrupted"
            Skipped -> "skipped"
            is Other -> value
        }

    val isActive: Boolean get() = this == Queued || this == Starting || this == Running || this == Waiting
    val isFailed: Boolean get() = this == Failed || this == TimedOut
}

private object RunStatusSerializer : KSerializer<RunStatus> {
    override val descriptor = PrimitiveSerialDescriptor("RunStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: RunStatus) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): RunStatus = when (val v = decoder.decodeString()) {
        "queued" -> RunStatus.Queued
        "starting" -> RunStatus.Starting
        "running" -> RunStatus.Running
        "waiting" -> RunStatus.Waiting
        "succeeded" -> RunStatus.Succeeded
        "failed" -> RunStatus.Failed
        "timed_out" -> RunStatus.TimedOut
        "cancelled" -> RunStatus.Cancelled
        "interrupted" -> RunStatus.Interrupted
        "skipped" -> RunStatus.Skipped
        else -> RunStatus.Other(v)
    }
}

@Serializable
data class RoutineRun(
    val id: String,
    val routineId: String,
    val trigger: RunTrigger,
    val scheduledFor: Double? = null,
    val count: Int = 1,
    val status: RunStatus,
    val reason: String? = null,
    val sessionId: String? = null,
    val startedAt: Double? = null,
    val endedAt: Double? = null,
    val workingMs: Double = 0.0,
    val stopReason: String? = null,
    val error: RunError? = null,
    val output: String? = null,
    val usage: TokenTotals? = null,
    val changedFiles: List<String> = emptyList(),
    val seen: Boolean = true,
) {
    @Serializable
    data class RunError(
        val message: String,
        val detail: String? = null,
    )

    val time: Double? get() = if (trigger == RunTrigger.Manual) startedAt else scheduledFor ?: startedAt
}

@Serializable
data class Routine(
    val id: String,
    val name: String,
    val prompt: String,
    val agentId: String,
    val projectPath: String? = null,
    val botId: String? = null,
    val options: List<RoutineOption> = emptyList(),
    val trigger: RoutineTrigger,
    val scope: PermissionScope = PermissionScope.STANDARD,
    val timeLimitMinutes: Int = 60,
    val enabled: Boolean = true,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val checkedThrough: Double = 0.0,
    val state: State = State.ON,
    val nextRunAt: Double? = null,
    val pause: Pause? = null,
    val activeRun: RoutineRun? = null,
    val lastRun: RoutineRun? = null,
    val unseen: Unseen = Unseen(0, 0),
    val sessions: Int = 0,
) {
    @Serializable(with = RoutineStateSerializer::class)
    sealed class State {
        data object On : State()
        data object Off : State()
        data object Done : State()
        data object Paused : State()
        data class Other(val value: String) : State()

        val rawValue: String
            get() = when (this) {
                On -> "on"
                Off -> "off"
                Done -> "done"
                Paused -> "paused"
                is Other -> value
            }

        companion object {
            val ON: State = On
        }
    }

    @Serializable
    data class Pause(
        val agentId: String,
        val window: String,
        val usedPercent: Double? = null,
        val resetsAt: Double? = null,
    )

    @Serializable
    data class Unseen(
        val failed: Int = 0,
        val ended: Int = 0,
    )

    sealed class Activity {
        data class Waiting(val since: Double?) : Activity()
        data object Starting : Activity()
        data class Running(val since: Double?) : Activity()
        data object Queued : Activity()
        data object Off : Activity()
        data object Done : Activity()
        data object On : Activity()
        data class Paused(val pause: Pause?) : Activity()
        data class Next(val at: Double) : Activity()
    }

    sealed class RowStatus {
        data class Waiting(val since: Double?) : RowStatus()
        data object Starting : RowStatus()
        data object Queued : RowStatus()
        data class Running(val since: Double?) : RowStatus()
        data class Failed(val at: Double?) : RowStatus()
        data class Paused(val reached: Boolean) : RowStatus()
        data class Next(val at: Double) : RowStatus()
        data class Last(val at: Double?) : RowStatus()
    }

    val schedule: Schedule get() = trigger.schedule
    val failedUnseen: Boolean get() = unseen.failed > 0

    val activity: Activity
        get() {
            activeRun?.let { run ->
                when (run.status) {
                    RunStatus.Waiting -> return Activity.Waiting(run.startedAt?.let { it + run.workingMs })
                    RunStatus.Starting -> return Activity.Starting
                    RunStatus.Running -> return Activity.Running(run.startedAt)
                    RunStatus.Queued -> return Activity.Queued
                    else -> Unit
                }
            }
            return when (state) {
                State.Off -> Activity.Off
                State.Done -> Activity.Done
                State.Paused -> Activity.Paused(pause)
                else -> nextRunAt?.let { Activity.Next(it) } ?: Activity.On
            }
        }

    val rowStatus: RowStatus
        get() {
            when (val a = activity) {
                is Activity.Waiting -> return RowStatus.Waiting(a.since)
                Activity.Starting -> return RowStatus.Starting
                Activity.Queued -> return RowStatus.Queued
                is Activity.Running -> return RowStatus.Running(a.since)
                else -> Unit
            }
            if (failedUnseen) return RowStatus.Failed(lastRun?.time)
            return when (val a = activity) {
                is Activity.Paused -> RowStatus.Paused(reached = a.pause != null && a.pause.usedPercent == null)
                is Activity.Next -> RowStatus.Next(a.at)
                else -> RowStatus.Last(lastRun?.time)
            }
        }

    private val urgency: Int
        get() = when (activeRun?.status) {
            RunStatus.Waiting -> 0
            RunStatus.Starting, RunStatus.Running, RunStatus.Queued -> 1
            else -> 2
        }

    companion object {
        val TIME_LIMITS: List<Int> = listOf(15, 30, 60, 120, 240)
        const val KEPT_RUN_SESSIONS: Int = 100
        /** How many runs can work at once across all routines. */
        const val WORKING_RUNS: Int = 2
        val AGENTS: List<String> = listOf("claude-code", "codex")

        fun next(routines: List<Routine>): Routine? =
            routines.filter { it.enabled && it.state == State.On && it.nextRunAt != null }
                .minWithOrNull(compareBy<Routine> { it.nextRunAt ?: Double.POSITIVE_INFINITY }.thenBy { it.name })

        fun on(routines: List<Routine>): List<Routine> =
            routines.filter { it.state != State.Off && it.state != State.Done }
                .sortedWith(
                    compareBy<Routine> { it.urgency }
                        .thenBy { it.nextRunAt ?: Double.POSITIVE_INFINITY }
                        .thenBy(String.CASE_INSENSITIVE_ORDER) { it.name },
                )

        fun off(routines: List<Routine>): List<Routine> =
            routines.filter { it.state == State.Off || it.state == State.Done }
                .sortedWith(
                    compareBy<Routine> { if (it.state == State.Done) 1 else 0 }
                        .thenBy(String.CASE_INSENSITIVE_ORDER) { it.name },
                )
    }
}

private object RoutineStateSerializer : KSerializer<Routine.State> {
    override val descriptor = PrimitiveSerialDescriptor("RoutineState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Routine.State) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): Routine.State = when (val v = decoder.decodeString()) {
        "on" -> Routine.State.On
        "off" -> Routine.State.Off
        "done" -> Routine.State.Done
        "paused" -> Routine.State.Paused
        else -> Routine.State.Other(v)
    }
}

@Serializable
data class RoutineList(
    val routines: List<Routine> = emptyList(),
    val problem: Problem? = null,
    val timeZone: String? = null,
) {
    @Serializable
    data class Problem(
        val reason: String,
        val backup: String? = null,
    )
}

enum class ScheduleZoneSource {
    SCHEDULE,
    HOST,
    PHONE_FALLBACK,
}

data class ResolvedScheduleZone(
    val zoneId: ZoneId,
    val source: ScheduleZoneSource,
)

fun parseIanaZoneOrNull(raw: String?): ZoneId? {
    val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    return runCatching { ZoneId.of(trimmed) }.getOrNull()
}

/**
 * Resolves the IANA time zone used to preview, validate expiry, and evaluate DST for a routine
 * schedule: explicit `schedule.timeZone` wins, then the computer's `routines.list` `timeZone`,
 * falling back to [phoneZone] only when older hosts omit it.
 */
fun resolveScheduleEvaluationZone(
    scheduleTimeZone: String? = null,
    hostTimeZone: String? = null,
    phoneZone: ZoneId = ZoneId.systemDefault(),
): ResolvedScheduleZone {
    parseIanaZoneOrNull(scheduleTimeZone)?.let {
        return ResolvedScheduleZone(it, ScheduleZoneSource.SCHEDULE)
    }
    parseIanaZoneOrNull(hostTimeZone)?.let {
        return ResolvedScheduleZone(it, ScheduleZoneSource.HOST)
    }
    return ResolvedScheduleZone(phoneZone, ScheduleZoneSource.PHONE_FALLBACK)
}

@Serializable
data class RunPage(
    val runs: List<RoutineRun> = emptyList(),
    val older: Double? = null,
)

/** 创建新 Routine 的表单草稿。 */
data class RoutineDraft(
    val name: String = "",
    val prompt: String = "",
    val agentId: String = "claude-code",
    val projectPath: String? = null,
    val options: List<RoutineOption> = emptyList(),
    val schedule: Schedule = Schedule.STANDARD,
    val scope: PermissionScope = PermissionScope.STANDARD,
    val timeLimitMinutes: Int = 60,
) {
    fun toJson(): JsonObject = jsonObjNullable(
        "name" to name,
        "prompt" to prompt,
        "agentId" to agentId,
        "projectPath" to projectPath,
        "options" to ModelJson.encodeToJsonElement(options),
        "trigger" to ModelJson.encodeToJsonElement(RoutineTrigger(schedule = schedule)),
        "scope" to ModelJson.encodeToJsonElement(scope),
        "timeLimitMinutes" to timeLimitMinutes,
    )
}

/** 更新 Routine 的增量修改项。 */
sealed class RoutineChange {
    data class Name(val name: String) : RoutineChange()
    data class Prompt(val prompt: String) : RoutineChange()
    data class Agent(val agentId: String, val options: List<RoutineOption>) : RoutineChange()
    data class ProjectPath(val path: String?) : RoutineChange()
    data class Options(val options: List<RoutineOption>) : RoutineChange()
    data class ScheduleChange(val schedule: Schedule) : RoutineChange()
    data class Scope(val scope: PermissionScope) : RoutineChange()
    data class TimeLimitMinutes(val minutes: Int) : RoutineChange()
    data class Enabled(val enabled: Boolean) : RoutineChange()

    fun toJsonFields(): Map<String, JsonElement> = when (this) {
        is Name -> mapOf("name" to JsonPrimitive(name))
        is Prompt -> mapOf("prompt" to JsonPrimitive(prompt))
        is Agent -> mapOf("agentId" to JsonPrimitive(agentId), "options" to ModelJson.encodeToJsonElement(options))
        is ProjectPath -> mapOf("projectPath" to (path?.let(::JsonPrimitive) ?: kotlinx.serialization.json.JsonNull))
        is Options -> mapOf("options" to ModelJson.encodeToJsonElement(options))
        is ScheduleChange -> mapOf("trigger" to ModelJson.encodeToJsonElement(RoutineTrigger(schedule = schedule)))
        is Scope -> mapOf("scope" to ModelJson.encodeToJsonElement(scope))
        is TimeLimitMinutes -> mapOf("timeLimitMinutes" to JsonPrimitive(minutes))
        is Enabled -> mapOf("enabled" to JsonPrimitive(enabled))
    }
}

/**
 * An agent's creation, change, deletion, or run of a routine: a confirmation card while it waits
 * for the user (`outcome == null`), then the settled line it leaves. Every one asks, in Full access too.
 */
@Serializable(with = RoutineChangeEntrySerializer::class)
data class RoutineChangeEntry(
    val id: String,
    val action: Action,
    /** Target routine ID; null when proposing a new routine. */
    val routineId: String? = null,
    /** The routine as it is to be: created, changed, deleted, or run. */
    val routine: CardFields,
    /** Snapshot prior to modification so update cards list only what differs; else null. */
    val before: CardFields? = null,
    /** Number of run sessions deleted with the routine (delete action only); else null. */
    val sessions: Int? = null,
    /** Expiry timestamp (ms) after which an unanswered card counts as declined. */
    val expiresAt: Double = 0.0,
    val outcome: Outcome? = null,
    /** Set when a paired device answered; null when the host's own window did. */
    val device: FromDevice? = null,
    val after: String? = null,
) {
    @Serializable(with = RoutineChangeActionSerializer::class)
    enum class Action(val rawValue: String) {
        CREATE("create"),
        UPDATE("update"),
        DELETE("delete"),
        RUN("run");

        companion object {
            fun fromRawOrNull(raw: String?): Action? =
                entries.firstOrNull { it.rawValue == raw }
        }
    }

    enum class Decision(val rawValue: String) {
        CONFIRM("confirm"),
        DECLINE("decline"),
    }

    /** Cross-harness session permission preset optionally applied to a routine's runs. */
    @Serializable(with = RoutinePermissionModeSerializer::class)
    sealed class PermissionMode {
        data object Ask : PermissionMode()
        data object AcceptEdits : PermissionMode()
        data object Auto : PermissionMode()
        data object FullAccess : PermissionMode()
        data class Other(val value: String) : PermissionMode()

        val rawValue: String
            get() = when (this) {
                Ask -> "ask"
                AcceptEdits -> "accept-edits"
                Auto -> "auto"
                FullAccess -> "full-access"
                is Other -> value
            }

        companion object {
            fun fromRaw(raw: String): PermissionMode = when (raw) {
                "ask" -> Ask
                "accept-edits" -> AcceptEdits
                "auto" -> Auto
                "full-access" -> FullAccess
                else -> Other(raw)
            }
        }
    }

    /** A routine's settings as its confirmation card shows them. */
    @Serializable
    data class CardFields(
        val name: String = "",
        val prompt: String = "",
        val schedule: Schedule = Schedule.STANDARD,
        /** Null for the routine's own scratch folder. */
        val projectPath: String? = null,
        val agentId: String = "claude-code",
        /** The model's and effort's display names; null for the agent's own default. */
        val model: String? = null,
        val effort: String? = null,
        val scope: PermissionScope = PermissionScope.STANDARD,
        val permissionMode: PermissionMode? = null,
        val allowSubsessions: Boolean? = null,
        val timeLimitMinutes: Int = 60,
        val enabled: Boolean = true,
    )

    /** What became of a routine card once answered, timed out, or ended. */
    @Serializable(with = RoutineChangeOutcomeSerializer::class)
    sealed class Outcome {
        data class Done(val routineId: String) : Outcome()
        data object Declined : Outcome()
        data object Expired : Outcome()
        data object Ended : Outcome()
        data class Failed(val message: String) : Outcome()
    }
}

private object RoutineChangeActionSerializer : KSerializer<RoutineChangeEntry.Action> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("RoutineChangeAction", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: RoutineChangeEntry.Action) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): RoutineChangeEntry.Action {
        val raw = decoder.decodeString()
        return RoutineChangeEntry.Action.fromRawOrNull(raw)
            ?: throw SerializationException("Unknown RoutineChangeEntry.Action: $raw")
    }
}

private object RoutinePermissionModeSerializer : KSerializer<RoutineChangeEntry.PermissionMode> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("RoutinePermissionMode", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: RoutineChangeEntry.PermissionMode) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): RoutineChangeEntry.PermissionMode =
        RoutineChangeEntry.PermissionMode.fromRaw(decoder.decodeString())
}

private object RoutineChangeOutcomeSerializer : KSerializer<RoutineChangeEntry.Outcome> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("RoutineChangeOutcome")

    override fun serialize(encoder: Encoder, value: RoutineChangeEntry.Outcome) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("RoutineChangeOutcome supports JSON encoding only")
        val obj = when (value) {
            is RoutineChangeEntry.Outcome.Done -> buildJsonObject {
                put("kind", "done")
                put("routineId", value.routineId)
            }
            RoutineChangeEntry.Outcome.Declined -> buildJsonObject { put("kind", "declined") }
            RoutineChangeEntry.Outcome.Expired -> buildJsonObject { put("kind", "expired") }
            RoutineChangeEntry.Outcome.Ended -> buildJsonObject { put("kind", "ended") }
            is RoutineChangeEntry.Outcome.Failed -> buildJsonObject {
                put("kind", "failed")
                put("message", value.message)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): RoutineChangeEntry.Outcome {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("RoutineChangeOutcome supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("RoutineChangeOutcome must be a JSON object")
        return when (obj.str("kind")) {
            "done" -> RoutineChangeEntry.Outcome.Done(routineId = obj.str("routineId") ?: "")
            "declined" -> RoutineChangeEntry.Outcome.Declined
            "expired" -> RoutineChangeEntry.Outcome.Expired
            "ended" -> RoutineChangeEntry.Outcome.Ended
            "failed" -> RoutineChangeEntry.Outcome.Failed(message = obj.str("message") ?: "")
            else -> RoutineChangeEntry.Outcome.Ended
        }
    }
}

private object RoutineChangeEntrySerializer : KSerializer<RoutineChangeEntry> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("RoutineChangeEntry")

    override fun serialize(encoder: Encoder, value: RoutineChangeEntry) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("RoutineChangeEntry supports JSON encoding only")
        val obj = buildJsonObject {
            put("id", value.id)
            put("action", value.action.rawValue)
            put("routineId", value.routineId?.let(::JsonPrimitive) ?: JsonNull)
            put("routine", ModelJson.encodeToJsonElement(value.routine))
            put("before", value.before?.let { ModelJson.encodeToJsonElement(it) } ?: JsonNull)
            put("sessions", value.sessions?.let(::JsonPrimitive) ?: JsonNull)
            put("expiresAt", value.expiresAt)
            put("outcome", value.outcome?.let { ModelJson.encodeToJsonElement(it) } ?: JsonNull)
            value.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
            put("after", value.after?.let(::JsonPrimitive) ?: JsonNull)
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): RoutineChangeEntry {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("RoutineChangeEntry supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("RoutineChangeEntry must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("Missing routine_change id")
        val actionRaw = obj.str("action")
        val action = RoutineChangeEntry.Action.fromRawOrNull(actionRaw)
            ?: throw SerializationException("Unknown routine_change action: $actionRaw")
        val routineId = obj.str("routineId")
        val routineObj = obj.obj("routine")
            ?: throw SerializationException("Missing routine_change routine")
        val routine = decodeCardFields(routineObj)
        val before = obj["before"]?.takeIf { it !is JsonNull }?.let { raw ->
            val beforeObj = raw as? JsonObject
                ?: throw SerializationException("routine_change before must be a JSON object")
            decodeCardFields(beforeObj)
        }
        val sessions = obj.int("sessions")
        val expiresAt = obj.double("expiresAt") ?: 0.0
        val device = obj["device"]?.takeIf { it !is JsonNull }
            ?.let { ModelJson.decodeFromJsonElement<FromDevice>(it) }
        val after = obj.str("after")
        val outcome = obj["outcome"]?.takeIf { it !is JsonNull }?.let { raw ->
            val outObj = raw as? JsonObject
                ?: throw SerializationException("routine_change outcome must be a JSON object")
            when (outObj.str("kind")) {
                "done" -> RoutineChangeEntry.Outcome.Done(
                    routineId = outObj.str("routineId") ?: routineId ?: "",
                )
                "declined" -> RoutineChangeEntry.Outcome.Declined
                "expired" -> RoutineChangeEntry.Outcome.Expired
                "ended" -> RoutineChangeEntry.Outcome.Ended
                "failed" -> RoutineChangeEntry.Outcome.Failed(message = outObj.str("message") ?: "")
                else -> RoutineChangeEntry.Outcome.Ended
            }
        }
        return RoutineChangeEntry(
            id = id,
            action = action,
            routineId = routineId,
            routine = routine,
            before = before,
            sessions = sessions,
            expiresAt = expiresAt,
            outcome = outcome,
            device = device,
            after = after,
        )
    }

    private fun decodeCardFields(obj: JsonObject): RoutineChangeEntry.CardFields {
        val scheduleEl = obj["schedule"]?.takeIf { it !is JsonNull }
            ?: throw SerializationException("Missing routine_change schedule")
        val schedule = ModelJson.decodeFromJsonElement<Schedule>(scheduleEl)
        val scope = obj["scope"]?.takeIf { it !is JsonNull }
            ?.let { ModelJson.decodeFromJsonElement<PermissionScope>(it) }
            ?: PermissionScope.STANDARD
        val permissionMode = obj.str("permissionMode")
            ?.let { RoutineChangeEntry.PermissionMode.fromRaw(it) }
        return RoutineChangeEntry.CardFields(
            name = obj.str("name") ?: "",
            prompt = obj.str("prompt") ?: "",
            schedule = schedule,
            projectPath = obj.str("projectPath"),
            agentId = obj.str("agentId") ?: "claude-code",
            model = obj.str("model"),
            effort = obj.str("effort"),
            scope = scope,
            permissionMode = permissionMode,
            allowSubsessions = obj.bool("allowSubsessions"),
            timeLimitMinutes = obj.int("timeLimitMinutes") ?: 60,
            enabled = obj.bool("enabled") ?: true,
        )
    }
}
