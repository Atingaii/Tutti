package sh.kettu.kit.model

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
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
import sh.kettu.kit.core.str

// ============================================================================
// 对话流补丁与增量合并状态机（1:1 对照 ThreadState.swift / StreamBuffer.swift / ToolTimes.swift）
// ============================================================================

/** 对话流增量补丁操作。 */
@Serializable(with = PatchSerializer::class)
sealed class Patch {
    data class EntryAdd(val entry: JsonObject) : Patch()
    data class EntryAppendText(val id: String, val text: String) : Patch()
    /** 流式命令输出的增量追加片段（对应 `entry.appendOutput`）。 */
    data class EntryAppendOutput(val id: String, val text: String) : Patch()
    data class EntryUpdate(val id: String, val changes: JsonObject) : Patch()
    data class SessionUpdate(val changes: JsonObject) : Patch()
    data object ThreadReset : Patch()
    /** 删除指定条目及其之后的所有条目（用于从某条消息重新编辑）。 */
    data class ThreadTruncate(val id: String) : Patch()

    /** 将补丁序列化为主机原始 JSON 格式。 */
    fun toJson(): JsonObject = when (this) {
        is EntryAdd -> buildJsonObject {
            put("op", "entry.add")
            put("entry", entry)
        }
        is EntryAppendText -> buildJsonObject {
            put("op", "entry.appendText")
            put("id", id)
            put("text", text)
        }
        is EntryAppendOutput -> buildJsonObject {
            put("op", "entry.appendOutput")
            put("id", id)
            put("text", text)
        }
        is EntryUpdate -> buildJsonObject {
            put("op", "entry.update")
            put("id", id)
            put("changes", changes)
        }
        is SessionUpdate -> buildJsonObject {
            put("op", "session.update")
            put("changes", changes)
        }
        ThreadReset -> buildJsonObject {
            put("op", "thread.reset")
        }
        is ThreadTruncate -> buildJsonObject {
            put("op", "thread.truncate")
            put("id", id)
        }
    }
}

private object PatchSerializer : KSerializer<Patch> {
    override val descriptor = buildClassSerialDescriptor("Patch")

    override fun serialize(encoder: Encoder, value: Patch) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("Patch 仅支持 JSON 编码")
        jsonEncoder.encodeJsonElement(value.toJson())
    }

    override fun deserialize(decoder: Decoder): Patch {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("Patch 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Patch 必须是 JSON 对象")
        return when (val op = obj.str("op")) {
            "entry.add" -> Patch.EntryAdd(
                obj["entry"] as? JsonObject ?: throw SerializationException("entry.add 缺少 entry"),
            )
            "entry.appendText" -> Patch.EntryAppendText(
                id = obj.str("id") ?: throw SerializationException("entry.appendText 缺少 id"),
                text = obj.str("text") ?: throw SerializationException("entry.appendText 缺少 text"),
            )
            "entry.appendOutput" -> Patch.EntryAppendOutput(
                id = obj.str("id") ?: throw SerializationException("entry.appendOutput 缺少 id"),
                text = obj.str("text") ?: throw SerializationException("entry.appendOutput 缺少 text"),
            )
            "entry.update" -> Patch.EntryUpdate(
                id = obj.str("id") ?: throw SerializationException("entry.update 缺少 id"),
                changes = obj["changes"] as? JsonObject ?: throw SerializationException("entry.update 缺少 changes"),
            )
            "session.update" -> Patch.SessionUpdate(
                changes = obj["changes"] as? JsonObject ?: throw SerializationException("session.update 缺少 changes"),
            )
            "thread.reset" -> Patch.ThreadReset
            "thread.truncate" -> Patch.ThreadTruncate(
                id = obj.str("id") ?: throw SerializationException("thread.truncate 缺少 id"),
            )
            else -> throw SerializationException("未知补丁操作: $op")
        }
    }
}

/** Ordered batch of thread patches pushed by the host. */
@Serializable
data class PatchBatch(
    val sessionId: String,
    @Serializable(with = FlexibleIntSerializer::class)
    val seq: Int,
    /** First seq covered when this batch was coalesced from consecutive batches on the host. */
    @Serializable(with = FlexibleIntSerializer::class)
    val from: Int? = null,
    val patches: List<Patch> = emptyList(),
) {
    /** Starting sequence number covered by this batch. */
    val first: Int get() = from ?: seq
}

/** Session snapshot containing raw SessionView JSON and the latest page of thread entries. */
@Serializable
data class SessionSnapshot(
    val session: JsonObject,
    val entries: List<JsonObject> = emptyList(),
    @Serializable(with = FlexibleIntSerializer::class)
    val seq: Int,
    /** Cursor for fetching the next older page via `sessions.page`; null when at thread start. */
    @Serializable(with = FlexibleIntSerializer::class)
    val older: Int? = null,
    /** Latest plan entry when it falls before the current page. */
    val plan: JsonObject? = null,
)

/** One older page of historical thread entries returned by `sessions.page`. */
@Serializable
data class OlderPage(
    val entries: List<JsonObject> = emptyList(),
    @Serializable(with = FlexibleIntSerializer::class)
    val older: Int? = null,
)

/** 补丁引用的条目 ID 在当前线程中不存在。 */
class UnknownEntryException(val entryId: String) : Exception("找不到对话条目: $entryId") {
    override fun equals(other: Any?): Boolean = other is UnknownEntryException && other.entryId == entryId
    override fun hashCode(): Int = entryId.hashCode()
}

/** 补丁结构不合法或对不支持的条目类型追加文本。 */
class PatchException(override val message: String) : Exception(message) {
    override fun equals(other: Any?): Boolean = other is PatchException && other.message == message
    override fun hashCode(): Int = message.hashCode()
}

/** 补丁批次序号不连续（存在缺失批次或重叠合并批次），需触发重新拉取快照。 */
class PatchGapException(val after: Int, val seq: Int) : Exception("补丁序号断层: 期望 ${after + 1}，收到 $seq") {
    override fun equals(other: Any?): Boolean =
        other is PatchGapException && other.after == after && other.seq == seq

    override fun hashCode(): Int = 31 * after + seq
}

/** 流式命令输出在线程中保留的最大字符数（64 KiB），超出后仅保留末尾窗口并在开头加省略行。 */
const val TOOL_OUTPUT_LIMIT: Int = 64 * 1024

/** 按 64 KiB 滑窗截断命令输出文本，超长时在开头加 `…\n`（与主机 `src/shared/thread.ts` 逐字符一致）。 */
fun cutToolOutput(text: String): String =
    if (text.length > TOOL_OUTPUT_LIMIT) "…\n" + text.takeLast(TOOL_OUTPUT_LIMIT) else text

/**
 * 裁剪单条 `entry.appendOutput` 的增量文本至 `TOOL_OUTPUT_LIMIT + 1` 字符，
 * 确保应用到任意已有输出后都会触发 64 KiB 截断并得到逐字节等价的末尾窗口。
 */
fun trimToolOutputDelta(text: String): String {
    val cap = TOOL_OUTPUT_LIMIT + 1
    return if (text.length > cap) text.takeLast(cap) else text
}

/** 将命令输出包装成围栏代码块，围栏反引号数严格大于正文每行开头（允许前导空白）最长的连续反引号。 */
fun fenceToolOutput(text: String): String {
    var longest = 2
    var i = 0
    val n = text.length
    while (i < n) {
        // 跳过行首水平空白（不含换行符）
        while (i < n && text[i] != '\n' && text[i].isWhitespace()) i++
        var ticks = 0
        while (i < n && text[i] == '`') {
            ticks++
            i++
        }
        if (ticks >= 3 && ticks > longest) {
            longest = ticks
        }
        // 跳到下一行行首
        while (i < n && text[i] != '\n') i++
        if (i < n && text[i] == '\n') i++
    }
    val fence = "`".repeat(longest + 1)
    return "$fence\n${text.removeSuffix("\n")}\n$fence"
}

/** 从围栏代码块还原原始正文；若不是完整围栏结构则原样返回（与主机 `unwrapFencedOutput` 逐字符一致）。 */
fun unwrapFencedOutput(markdown: String): String {
    var ticks = 0
    while (ticks < markdown.length && markdown[ticks] == '`') ticks++
    if (ticks < 3 || ticks >= markdown.length || markdown[ticks] != '\n') return markdown
    val openLen = ticks + 1
    val suffix = "\n" + "`".repeat(ticks)
    if (!markdown.endsWith(suffix) || markdown.length < openLen + suffix.length) {
        return markdown
    }
    return markdown.substring(openLen, markdown.length - suffix.length)
}

/** 将增量命令输出片段追加到工具条目的最后一个 markdown 围栏块，维护 64 KiB 尾窗。 */
fun appendToolOutput(entry: JsonObject, text: String): JsonObject {
    val kind = entry.str("kind")
    if (kind != "tool") {
        throw PatchException("entry.appendOutput does not apply to ${kind ?: "unknown"} entries")
    }
    if (text.isEmpty()) return entry

    val existingContent = (entry["content"] as? JsonArray)?.toList() ?: emptyList()
    val last = existingContent.lastOrNull() as? JsonObject
    val nextContent: List<JsonElement> = if (last != null && last.str("type") == "markdown") {
        val lastMarkdown = last.str("markdown") ?: ""
        val hadTrailingNewline = last.bool("trailingNewline") == true
        val prev = unwrapFencedOutput(lastMarkdown) + if (hadTrailingNewline) "\n" else ""
        val next = cutToolOutput(prev + text)
        val updatedItem = buildJsonObject {
            put("type", "markdown")
            put("markdown", fenceToolOutput(next))
            if (next.endsWith("\n")) put("trailingNewline", true)
        }
        existingContent.dropLast(1) + updatedItem
    } else {
        val next = cutToolOutput(text)
        val newItem = buildJsonObject {
            put("type", "markdown")
            put("markdown", fenceToolOutput(next))
            if (next.endsWith("\n")) put("trailingNewline", true)
        }
        existingContent + newItem
    }

    val map = LinkedHashMap(entry)
    map["content"] = JsonArray(nextContent)
    return JsonObject(map)
}

/** 合并相邻且针对同一条目 ID 的 `entry.appendText` 与 `entry.appendOutput` 补丁，与主机刷盘策略一致。 */
fun coalesce(patches: List<Patch>): List<Patch> {
    val out = ArrayList<Patch>(patches.size)
    for (patch in patches) {
        val last = out.lastOrNull()
        if (patch is Patch.EntryAppendText && last is Patch.EntryAppendText && last.id == patch.id) {
            out[out.lastIndex] = Patch.EntryAppendText(id = patch.id, text = last.text + patch.text)
        } else if (patch is Patch.EntryAppendOutput && last is Patch.EntryAppendOutput && last.id == patch.id) {
            out[out.lastIndex] = Patch.EntryAppendOutput(
                id = patch.id,
                text = trimToolOutputDelta(last.text + patch.text),
            )
        } else {
            out.add(patch)
        }
    }
    return out
}

/** 对 JsonObject 执行浅合并（`{ ...this, ...changes }`），保留未识别的未来字段。 */
internal fun JsonObject.mergingChanges(changes: JsonObject): JsonObject {
    val map = LinkedHashMap<String, JsonElement>(this.size + changes.size)
    map.putAll(this)
    map.putAll(changes)
    return JsonObject(map)
}

/**
 * 会话对话流的实时状态机。
 * 底层完整保留主机原始 JSON 对象，保证增量补丁合并与桌面端 100% 字节级一致（未知字段不丢失），
 * 同时维护已解码的 [ThreadEntry] 映射供 UI 高效渲染。
 */
class ThreadState private constructor(
    sessionJson: JsonObject,
    session: SessionView,
    order: MutableList<String>,
    raw: MutableMap<String, JsonObject>,
    byId: MutableMap<String, ThreadEntry>,
    seq: Int = 0,
    older: Int? = null,
    planJson: JsonObject? = null,
) {
    private var _sessionJson: JsonObject = sessionJson
    private var _session: SessionView = session
    private val _order: MutableList<String> = order
    private val _raw: MutableMap<String, JsonObject> = raw
    private val _byId: MutableMap<String, ThreadEntry> = byId
    private var _seq: Int = seq
    private var _older: Int? = older
    private var _planJson: JsonObject? = planJson
    private var _revision: Long = 0L
    private var _cachedEntries: List<ThreadEntry>? = null
    private var _planEntryCached: Boolean = false
    private var _cachedPlanEntry: PlanEntry? = null
    private var _swarmReceiptCached: Boolean = false
    private var _cachedSwarmReceipt: ThreadSwarmReceipt? = null

    val sessionJson: JsonObject get() = _sessionJson
    val session: SessionView get() = _session
    val order: List<String> get() = _order.toList()
    val raw: Map<String, JsonObject> get() = _raw.toMap()
    val byId: Map<String, ThreadEntry> get() = _byId.toMap()
    val seq: Int get() = _seq
    val older: Int? get() = _older
    /** 每次状态发生实质变更递增的修订号，用于 UI 层在原地应用补丁后感知变化。 */
    val revision: Long get() = _revision
    val planEntry: PlanEntry?
        get() {
            if (!_planEntryCached) {
                _cachedPlanEntry = _planJson?.let { runCatching { ModelJson.decodeFromJsonElement<PlanEntry>(it) }.getOrNull() }
                _planEntryCached = true
            }
            return _cachedPlanEntry
        }

    /** Lightweight Swarm receipt decoded from `session.swarm` when this session coordinates a Swarm. */
    val swarmReceipt: ThreadSwarmReceipt?
        get() {
            if (!_swarmReceiptCached) {
                val rawSwarm = _sessionJson["swarm"] as? JsonObject
                _cachedSwarmReceipt = rawSwarm?.let { ThreadSwarmReceipt.fromJson(it) }
                _swarmReceiptCached = true
            }
            return _cachedSwarmReceipt
        }

    /** 内部零拷贝访问入口，供同模块读路径避免整表复制。 */
    internal val orderView: List<String> get() = _order
    internal fun rawEntry(id: String): JsonObject? = _raw[id]
    internal fun entryById(id: String): ThreadEntry? = _byId[id]

    /** 按对话先后顺序排列的已解码不可变条目快照（缓存直至下次状态变更）。 */
    val entries: List<ThreadEntry>
        get() {
            _cachedEntries?.let { return it }
            val built = ArrayList<ThreadEntry>(_order.size)
            for (id in _order) {
                _byId[id]?.let { built.add(it) }
            }
            _cachedEntries = built
            return built
        }

    /**
     * 仅提取离线磁盘缓存所需的轻量不可变快照（最多截取末尾 [maxEntries] 条原始 JSON 引用），
     * 避免在主线程为写盘深拷贝整张 `_order` / `_raw` / `_byId` 映射表。
     */
    internal fun cacheSnapshot(maxEntries: Int): ThreadCacheSnapshot {
        val count = minOf(_order.size, maxEntries.coerceAtLeast(0))
        val newestFirst = ArrayList<Pair<String, JsonObject>>(count)
        var idx = _order.size - 1
        var realCount = 0
        while (idx >= 0) {
            val id = _order[idx]
            if (!id.startsWith(OPTIMISTIC_ENTRY_PREFIX)) {
                realCount++
                if (newestFirst.size < count) {
                    val rawEntry = _raw[id]
                    if (rawEntry != null) {
                        newestFirst.add(id to rawEntry)
                    }
                }
            }
            idx--
        }
        return ThreadCacheSnapshot(
            sessionId = _session.id,
            sessionJson = _sessionJson,
            entriesNewestFirst = newestFirst,
            totalEntries = realCount,
        )
    }

    /** 创建独立深拷贝快照（用于事务性回滚或 UI 不可变引用）。 */
    fun copy(): ThreadState = ThreadState(
        sessionJson = _sessionJson,
        session = _session,
        order = ArrayList(_order),
        raw = LinkedHashMap(_raw),
        byId = LinkedHashMap(_byId),
        seq = _seq,
        older = _older,
        planJson = _planJson,
    ).also {
        it._revision = _revision
        it._cachedEntries = _cachedEntries
        it._planEntryCached = _planEntryCached
        it._cachedPlanEntry = _cachedPlanEntry
        it._swarmReceiptCached = _swarmReceiptCached
        it._cachedSwarmReceipt = _cachedSwarmReceipt
    }

    /** 用全新快照整体替换当前状态（例如重连或 seq 断层恢复）。 */
    fun applySnapshot(snapshot: SessionSnapshot) {
        val next = fromSnapshot(snapshot)
        adopt(next)
    }

    /** 向前拼接更早一页的历史条目并更新 `older` 游标，自动跳过已存在的 ID。 */
    fun applyPage(page: OlderPage) {
        val beforeRev = _revision
        prepend(page.entries)
        if (_older != page.older) {
            _older = page.older
            if (_revision == beforeRev) _revision += 1L
        }
    }

    /**
     * Preserves already-loaded older history entries from [previous] when a fresh single-page
     * snapshot overlaps with it. Returns true when at least one older entry is prepended.
     */
    fun preserveOlderPrefixFrom(previous: ThreadState): Boolean {
        if (_older == null) return false
        if (previous._session.id != _session.id) return false
        val firstSnapId = _order.firstOrNull { !it.startsWith(OPTIMISTIC_ENTRY_PREFIX) } ?: return false
        val overlapIndex = previous._order.indexOf(firstSnapId)
        if (overlapIndex <= 0) return false
        val prefix = ArrayList<JsonObject>(overlapIndex)
        for (i in 0 until overlapIndex) {
            val id = previous._order[i]
            if (id.startsWith(OPTIMISTIC_ENTRY_PREFIX)) continue
            val rawEntry = previous._raw[id] ?: continue
            prefix.add(rawEntry)
        }
        if (prefix.isEmpty()) return false
        prepend(prefix)
        if (_older != previous._older) {
            _older = previous._older
            markMutated()
        }
        return true
    }

    /** 将更早的条目插入到列表头部，跳过已存在的条目 ID。 */
    fun prepend(entries: List<JsonObject>) {
        val added = ArrayList<String>()
        for (entry in entries) {
            val id = entry.str("id") ?: continue
            if (id in _raw) continue
            added.add(id)
            put(id, entry)
        }
        if (added.isNotEmpty()) {
            _order.addAll(0, added)
            markMutated()
        }
    }

    /** 用完整条目替换已有占位条目（如展开 `isDigested` 工具条目后替换原位置）。 */
    fun replace(entry: JsonObject) {
        val id = entry.str("id") ?: return
        if (id !in _raw) return
        put(id, entry)
        markMutated()
    }

    /** 在线程末尾插入一条本地乐观条目（ID 需带 `optimistic:` 前缀）；若已存在则移至末尾并更新。 */
    fun appendOptimistic(entryJson: JsonObject) {
        val id = entryJson.str("id") ?: return
        if (id in _raw) {
            _order.remove(id)
        }
        _order.add(id)
        put(id, entryJson)
        markMutated()
    }

    /** 移除指定 ID 的本地乐观条目；确实移除时返回 true。 */
    fun removeOptimistic(id: String): Boolean {
        if (id !in _raw) return false
        _order.remove(id)
        _raw.remove(id)
        _byId.remove(id)
        markMutated()
        return true
    }

    /**
     * 结算乐观条目集合：
     * - 移除已匹配真实回声的 [settledIds]；
     * - 将仍待确认的 [remaining] 按发送顺序固定在线程末尾，避免被其他实时条目插到后面造成错序。
     */
    fun syncOptimisticTail(settledIds: List<String>, remaining: List<OptimisticMessage>) {
        var changed = false
        for (id in settledIds) {
            if (id in _raw) {
                _order.remove(id)
                _raw.remove(id)
                _byId.remove(id)
                changed = true
            }
        }
        if (remaining.isNotEmpty()) {
            val remainingIds = remaining.map { it.id }.toSet()
            val tailAlreadyAligned = _order.size >= remaining.size &&
                remaining.indices.all { offset ->
                    val id = remaining[offset].id
                    _order[_order.size - remaining.size + offset] == id && id in _raw
                }
            if (!tailAlreadyAligned) {
                _order.removeAll { it in remainingIds }
                for (item in remaining) {
                    _order.add(item.id)
                    if (item.id !in _raw) {
                        put(item.id, item.toEntryJson())
                    }
                }
                changed = true
            }
        }
        if (changed) {
            markMutated()
        }
    }

    /**
     * 按顺序事务性地应用一组补丁。
     * 当 [partial] 为 true 时，针对尚未加载的旧页条目的 `entry.appendText`/`entry.update` 会被静默跳过；
     * 但 `thread.truncate` 若找不到目标条目无论是否 partial 都会抛出 [UnknownEntryException]。
     * 任一补丁失败都会完整回滚，不污染当前状态。
     *
     * 对不包含 `thread.reset`/`thread.truncate` 的常规增量补丁使用轻量撤销日志原地应用，
     * 避免流式吐字期间每批深拷贝整张条目表。
     */
    fun apply(patches: List<Patch>, partial: Boolean = false) {
        if (patches.isEmpty()) return
        val needsFullCopy = patches.any { it is Patch.ThreadReset || it is Patch.ThreadTruncate }
        if (needsFullCopy) {
            val staged = copy()
            staged.applyInPlace(patches, partial)
            adopt(staged)
            return
        }
        val savedSessionJson = _sessionJson
        val savedSession = _session
        val savedOrderSize = _order.size
        val undoRaw = LinkedHashMap<String, JsonObject?>(patches.size)
        val undoById = LinkedHashMap<String, ThreadEntry?>(patches.size)
        var mutated = false
        try {
            for (patch in patches) {
                when (patch) {
                    is Patch.EntryAdd -> {
                        val id = patch.entry.str("id") ?: throw PatchException("entry.add without an id")
                        if (id !in undoRaw) {
                            undoRaw[id] = _raw[id]
                            undoById[id] = _byId[id]
                        }
                        if (id !in _raw) _order.add(id)
                        put(id, patch.entry)
                        mutated = true
                    }
                    is Patch.EntryAppendText -> {
                        val existing = _raw[patch.id]
                        if (existing == null) {
                            if (partial) continue
                            throw UnknownEntryException(patch.id)
                        }
                        val updated = appendText(existing, patch.text)
                        if (patch.id !in undoRaw) {
                            undoRaw[patch.id] = existing
                            undoById[patch.id] = _byId[patch.id]
                        }
                        put(patch.id, updated)
                        mutated = true
                    }
                    is Patch.EntryAppendOutput -> {
                        val existing = _raw[patch.id]
                        if (existing == null) {
                            if (partial) continue
                            throw UnknownEntryException(patch.id)
                        }
                        val updated = appendToolOutput(existing, patch.text)
                        if (updated !== existing) {
                            if (patch.id !in undoRaw) {
                                undoRaw[patch.id] = existing
                                undoById[patch.id] = _byId[patch.id]
                            }
                            put(patch.id, updated)
                            mutated = true
                        }
                    }
                    is Patch.EntryUpdate -> {
                        val existing = _raw[patch.id]
                        if (existing == null) {
                            if (partial) continue
                            throw UnknownEntryException(patch.id)
                        }
                        val updated = existing.mergingChanges(patch.changes)
                        if (patch.id !in undoRaw) {
                            undoRaw[patch.id] = existing
                            undoById[patch.id] = _byId[patch.id]
                        }
                        put(patch.id, updated)
                        mutated = true
                    }
                    is Patch.SessionUpdate -> {
                        val merged = _sessionJson.mergingChanges(patch.changes)
                        _session = ModelJson.decodeFromJsonElement<SessionView>(merged)
                        _sessionJson = merged
                        _swarmReceiptCached = false
                        _cachedSwarmReceipt = null
                        mutated = true
                    }
                    Patch.ThreadReset, is Patch.ThreadTruncate -> Unit
                }
            }
        } catch (err: Throwable) {
            _sessionJson = savedSessionJson
            _session = savedSession
            _swarmReceiptCached = false
            _cachedSwarmReceipt = null
            if (_order.size > savedOrderSize) {
                _order.subList(savedOrderSize, _order.size).clear()
            }
            for ((id, oldRaw) in undoRaw) {
                if (oldRaw == null) {
                    _raw.remove(id)
                    _byId.remove(id)
                } else {
                    _raw[id] = oldRaw
                    val oldEntry = undoById[id]
                    if (oldEntry != null) _byId[id] = oldEntry else _byId.remove(id)
                }
            }
            throw err
        }
        if (mutated) {
            markMutated()
        }
    }

    /** 单条或单批补丁便捷入口。 */
    fun applyPatch(patch: Patch, partial: Boolean = false) = apply(listOf(patch), partial)

    /**
     * 批量按序号应用补丁批次，自动跳过 `seq <= after` 的已应用批次，
     * 将连续批次的相邻文本追加合并后一次性应用，返回最新已应用的 `seq`。
     * 遇到断层或重叠合并批次时抛出 [PatchGapException] 并保持原状态不变。
     */
    fun apply(batches: List<PatchBatch>, after: Int = _seq, partial: Boolean = false): Int {
        var last = after
        val collected = ArrayList<Patch>()
        for (batch in batches) {
            if (batch.seq <= last) continue
            if (batch.first != last + 1) {
                throw PatchGapException(after = last, seq = batch.first)
            }
            collected.addAll(batch.patches)
            last = batch.seq
        }
        if (collected.isNotEmpty()) {
            apply(coalesce(collected), partial = partial)
        }
        _seq = last
        return last
    }

    /** 单批次补丁便捷应用方法。 */
    fun applyPatch(batch: PatchBatch, partial: Boolean = false): Int =
        apply(listOf(batch), after = _seq, partial = partial)

    private fun applyInPlace(patches: List<Patch>, partial: Boolean) {
        for (patch in patches) {
            when (patch) {
                is Patch.EntryAdd -> {
                    val id = patch.entry.str("id") ?: throw PatchException("entry.add without an id")
                    if (id !in _raw) _order.add(id)
                    put(id, patch.entry)
                }
                is Patch.EntryAppendText -> {
                    val existing = _raw[patch.id]
                    if (existing == null) {
                        if (partial) continue
                        throw UnknownEntryException(patch.id)
                    }
                    put(patch.id, appendText(existing, patch.text))
                }
                is Patch.EntryAppendOutput -> {
                    val existing = _raw[patch.id]
                    if (existing == null) {
                        if (partial) continue
                        throw UnknownEntryException(patch.id)
                    }
                    val updated = appendToolOutput(existing, patch.text)
                    if (updated !== existing) {
                        put(patch.id, updated)
                    }
                }
                is Patch.EntryUpdate -> {
                    val existing = _raw[patch.id]
                    if (existing == null) {
                        if (partial) continue
                        throw UnknownEntryException(patch.id)
                    }
                    put(patch.id, existing.mergingChanges(patch.changes))
                }
                is Patch.SessionUpdate -> {
                    val merged = _sessionJson.mergingChanges(patch.changes)
                    _session = ModelJson.decodeFromJsonElement<SessionView>(merged)
                    _sessionJson = merged
                    _swarmReceiptCached = false
                    _cachedSwarmReceipt = null
                }
                Patch.ThreadReset -> {
                    _order.clear()
                    _raw.clear()
                    _byId.clear()
                }
                is Patch.ThreadTruncate -> {
                    val idx = if (patch.id in _raw) _order.indexOf(patch.id) else -1
                    if (idx < 0) throw UnknownEntryException(patch.id)
                    for (i in idx until _order.size) {
                        val dropped = _order[i]
                        _raw.remove(dropped)
                        _byId.remove(dropped)
                    }
                    _order.subList(idx, _order.size).clear()
                }
            }
        }
    }

    private fun put(id: String, entry: JsonObject) {
        _raw[id] = entry
        _byId[id] = ThreadEntry.fromJson(entry)
    }

    private fun markMutated() {
        _cachedEntries = null
        _revision += 1L
    }

    private fun adopt(other: ThreadState) {
        _sessionJson = other._sessionJson
        _session = other._session
        _order.clear()
        _order.addAll(other._order)
        _raw.clear()
        _raw.putAll(other._raw)
        _byId.clear()
        _byId.putAll(other._byId)
        _seq = other._seq
        _older = other._older
        _planJson = other._planJson
        _planEntryCached = false
        _cachedPlanEntry = null
        _swarmReceiptCached = false
        _cachedSwarmReceipt = null
        markMutated()
    }

    companion object {
        /** 从主机返回的 [SessionSnapshot] 构建线程状态。 */
        fun fromSnapshot(snapshot: SessionSnapshot): ThreadState {
            val session = ModelJson.decodeFromJsonElement<SessionView>(snapshot.session)
            val order = ArrayList<String>(snapshot.entries.size)
            val raw = LinkedHashMap<String, JsonObject>(snapshot.entries.size)
            val byId = LinkedHashMap<String, ThreadEntry>(snapshot.entries.size)
            for (entry in snapshot.entries) {
                val id = entry.str("id") ?: continue
                if (id !in raw) order.add(id)
                raw[id] = entry
                byId[id] = ThreadEntry.fromJson(entry)
            }
            return ThreadState(
                sessionJson = snapshot.session,
                session = session,
                order = order,
                raw = raw,
                byId = byId,
                seq = snapshot.seq,
                older = snapshot.older,
                planJson = snapshot.plan,
            )
        }

        /** 为刚刚本地新建并发送首条消息的会话构造乐观初始状态，直到主机快照抵达。 */
        fun fromStarted(
            summary: SessionSummary,
            config: List<ConfigOption>,
            prompt: List<UserContent>,
            atMillis: Double = System.currentTimeMillis().toDouble(),
        ): ThreadState {
            val sessionObj = buildJsonObject {
                put("id", summary.id)
                put("agentId", summary.agentId)
                put("projectPath", summary.projectPath)
                put("status", summary.status.rawValue)
                if (summary.title != null) put("title", summary.title) else put("title", JsonNull)
                put("config", ModelJson.encodeToJsonElement(config))
                put("commands", JsonArray(emptyList()))
                put("usage", JsonNull)
                put("error", JsonNull)
                if (summary.status.isRunning) put("turnStartedAt", atMillis) else put("turnStartedAt", JsonNull)
                put("turnStartUsed", JsonNull)
                put("createdAt", summary.createdAt)
                put("updatedAt", summary.updatedAt)
                if (summary.parentId != null) put("parentId", summary.parentId) else put("parentId", JsonNull)
                put("origin", summary.origin.rawValue)
                put("subagent", JsonNull)
                put("queue", JsonArray(emptyList()))
                put("queuePaused", false)
            }
            val firstEntry = buildJsonObject {
                put("kind", "user")
                put("id", "started:prompt")
                put("content", ModelJson.encodeToJsonElement(prompt))
                put("at", atMillis)
            }
            return fromSnapshot(SessionSnapshot(session = sessionObj, entries = listOf(firstEntry), seq = 0))
        }

        /** 从离线本地缓存 [CachedThread] 恢复线程状态。 */
        fun fromCached(cached: CachedThread): ThreadState =
            fromSnapshot(SessionSnapshot(session = cached.session, entries = cached.entries, seq = 0))

        private fun appendText(entry: JsonObject, text: String): JsonObject {
            val field = when (val kind = entry.str("kind")) {
                "agent", "thought" -> "markdown"
                "compaction" -> "summary"
                else -> throw PatchException("entry.appendText does not apply to ${kind ?: "unknown"} entries")
            }
            val current = entry.str(field) ?: ""
            val map = LinkedHashMap(entry)
            map[field] = JsonPrimitive(current + text)
            return JsonObject(map)
        }
    }
}

/** 供 [DeviceCache] 异步裁剪与落盘使用的轻快照（仅持有末尾条目的不可变原始 JSON 引用）。 */
internal data class ThreadCacheSnapshot(
    val sessionId: String,
    val sessionJson: JsonObject,
    val entriesNewestFirst: List<Pair<String, JsonObject>>,
    val totalEntries: Int,
)

// ============================================================================
// 流式事件批处理缓冲区（对照 StreamBuffer.swift）
// ============================================================================

/**
 * 协程安全的高频事件批处理缓冲区。
 * 消费者落后时自动把积压的所有元素合并为单个批次一次性交付，避免 UI 逐条刷新卡顿。
 */
class StreamBuffer<T> {
    private val mutex = Mutex()
    private val pending = ArrayDeque<T>()
    private var finished = false
    private val signal = Channel<Unit>(Channel.CONFLATED)

    /** 生产端追加一个元素。 */
    suspend fun append(element: T) {
        mutex.withLock {
            if (finished) return
            pending.addLast(element)
        }
        signal.trySend(Unit)
    }

    /** 生产端宣告结束；消费端取完剩余元素后收到 null。 */
    suspend fun finish() {
        mutex.withLock {
            finished = true
        }
        signal.trySend(Unit)
    }

    /** 取出当前所有已积压元素；若为空则挂起等待下一批，流结束且清空后返回 null。 */
    suspend fun next(): List<T>? {
        while (true) {
            val batch = mutex.withLock {
                if (pending.isNotEmpty()) {
                    val out = ArrayList<T>(pending.size)
                    while (pending.isNotEmpty()) out.add(pending.removeFirst())
                    out
                } else if (finished) {
                    return null
                } else {
                    null
                }
            }
            if (batch != null) return batch
            signal.receive()
        }
    }
}

/** 将高频 Flow 转换为按消费速度自动合批的 Flow<List<T>>。 */
fun <T> Flow<T>.batched(): Flow<List<T>> = channelFlow {
    val buffer = StreamBuffer<T>()
    val producer = launch {
        try {
            collect { element -> buffer.append(element) }
        } finally {
            buffer.finish()
        }
    }
    try {
        while (true) {
            val batch = buffer.next() ?: break
            send(batch)
        }
    } finally {
        producer.cancel()
    }
}

// ============================================================================
// 工具调用客户端观测耗时追踪（对照 ToolTimes.swift）
// ============================================================================

/**
 * 记录客户端观测到的每个工具调用的开始与结束时间，供工具行展示精确执行时长。
 * 线程协议本身不传输工具耗时，因此首次加载时已经运行或已完成的工具不作猜测（返回 null）。
 */
class ToolTimes {
    private data class Seen(
        var running: Boolean,
        var startMillis: Long? = null,
        var endMillis: Long? = null,
    )

    companion object {
        /** 每次增量更新最多回看末尾 64 条，避免长对话全量扫描。 */
        private const val LOOKBACK: Int = 64
    }

    private val seen = LinkedHashMap<String, Seen>()
    private var read: Boolean = false

    /** 观测最新线程状态，记录新开始与刚结束的工具调用时间戳。 */
    fun observe(thread: ThreadState, nowMillis: Long = System.currentTimeMillis()) {
        val order = thread.orderView
        val from = if (read) maxOf(0, order.size - LOOKBACK) else 0
        for (i in from until order.size) {
            val id = order[i]
            val tool = (thread.entryById(id) as? ThreadEntry.Tool)?.entry ?: continue
            // 等待用户审批的工具尚未真正开始执行
            val running = (tool.status == ToolEntry.Status.PENDING || tool.status == ToolEntry.Status.IN_PROGRESS) &&
                tool.permission == null
            if (!read) {
                seen[id] = Seen(running = running)
                continue
            }
            val known = seen[id]
            if (known == null) {
                seen[id] = Seen(running = running, startMillis = if (running) nowMillis else null)
                continue
            }
            if (known.running == running) continue
            if (running && known.startMillis == null) known.startMillis = nowMillis
            if (!running && known.startMillis != null) known.endMillis = nowMillis
            known.running = running
        }
        read = true
    }

    /** 若客户端完整观测到了该工具的开始与结束，返回其耗时（毫秒）。 */
    fun durationMillis(id: String): Long? {
        val known = seen[id] ?: return null
        val start = known.startMillis ?: return null
        val end = known.endMillis ?: return null
        return end - start
    }

    /** 若工具正在运行且客户端观测到了其启动时间，返回开始时间戳（毫秒）。 */
    fun startMillis(id: String): Long? {
        val known = seen[id] ?: return null
        if (known.endMillis != null) return null
        return known.startMillis
    }
}
