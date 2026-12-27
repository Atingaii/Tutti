package sh.kettu.kit.terminal

import sh.kettu.kit.model.TerminalFlow

// ============================================================================
// 单终端数据流协调器：Attach/Early 去重竞态、16ms 合批、DEC 2026 防撕裂与 Resize 去重
// ============================================================================

/** `completeAttach` / `failAttach` 的执行结果。 */
data class TerminalAttachResult(
    /** 本次 attach 是否仍然是最新的有效代次（旧并发请求会被丢弃）。 */
    val applied: Boolean,
    /** 合并回放期间早到的实时数据后，若达到流控阈值则需要上报的 ack 字符数。 */
    val ackChars: Int,
    /** 是否应立即通知 UI 重绘最新画面。 */
    val publishFrame: Boolean,
)

/** `flushPending` 的执行结果。 */
data class TerminalFlushResult(
    /** 本次达到 `TerminalFlow.ACK_CHARS` 阈值后需要发送给主机的 ack 字符数（0 表示暂不发送）。 */
    val ackChars: Int,
    /** 是否应立即提交一帧给 UI 重绘（在 `DEC 2026` 同步更新块内会暂缓）。 */
    val publishFrame: Boolean,
    /** 若当前因 `DEC 2026` 暂缓渲染，建议在这么多毫秒后兜底再刷一次，0 表示无需兜底定时器。 */
    val syncFallbackDelayMs: Long,
)

/**
 * 单个远程终端会话的流状态协调器（纯 Kotlin，便于独立 JVM 单元测试）。
 *
 * 解决以下多类高发竞态与渲染缺陷：
 * 1. **Attach 与实时流竞态**：应答开始之前到达的 `terminal.data` 已在 `replay` 中，直接丢弃；之后到达的
 *    （包括大回放分段传输期间）按原序接在回放之后。规则见 `docs/terminals.md`；
 * 2. **并发重复 Attach**：通过单调递增 `attachGeneration` 淘汰过期回放，并防止首屏重复发 attach；
 * 3. **高频 TUI 帧合批与流控**：把高频 `terminal.data` 合并为帧批（约 16ms）喂入 [TerminalEmulator]，
 *    并在收到 `terminal.replay` 时按协议清零 `unackedChars`；
 * 4. **DEC 2026 同步输出防撕裂**：在 Claude Code 等 TUI 发送 `CSI ? 2026 h` 到 `CSI ? 2026 l` 之间
 *    暂缓提交中间半帧（带 150ms 超时兜底），彻底消除清行/重绘中间态闪烁与行重叠；
 * 5. **Resize 去重与 DECCKM 方向键编码**：记录已上报主机的 `(cols, rows)` 避免无效 SIGWINCH。
 */
class TerminalStreamCoordinator(
    initialCols: Int = TerminalEmulator.DEFAULT_COLS,
    initialRows: Int = TerminalEmulator.DEFAULT_ROWS,
    maxScrollback: Int = TerminalFlow.SCROLLBACK,
) {
    val emulator: TerminalEmulator = TerminalEmulator(
        initialCols = initialCols,
        initialRows = initialRows,
        maxScrollback = maxScrollback,
    )

    private var attachGeneration: Int = 0
    private var attachInFlight: Boolean = false
    private var replayed: Boolean = false

    /** What came while an attach is on its way, with its place among the channel's events. */
    private class Early(val order: Long, val text: String, val isReplay: Boolean)

    private val earlyChunks = ArrayDeque<Early>()
    private var earlyChars: Int = 0

    /** Where the last attach was answered: output up to there is in its replay. */
    private var answerPlace: Long = -1L
    private val pendingOutput = StringBuilder()

    private var unackedChars: Int = 0
    private var dirtyUnpublished: Boolean = false
    private var syncHoldStartedAtMs: Long? = null
    private var syncHoldBlockGen: Long = -1L

    private var lastSentCols: Int = 0
    private var lastSentRows: Int = 0

    /** 当前是否已完成首次或最近一次 attach 回放。 */
    @get:Synchronized
    val isReplayed: Boolean
        get() = replayed

    /** 当前累计尚未向主机 ack 的实时输出字符数（仅供诊断与单测）。 */
    @get:Synchronized
    val currentUnackedChars: Int
        get() = unackedChars

    /**
     * 若当前尚未附着且未在附着中，开启一次新附着并返回其代次号；否则返回 `null` 避免重复附着。
     */
    @Synchronized
    fun tryBeginAttach(): Int? {
        if (replayed || attachInFlight) return null
        return beginReattach()
    }

    /**
     * 强制发起重新附着（用于终端重启或连接恢复后的完整重同步）。
     */
    @Synchronized
    fun beginReattach(): Int {
        attachGeneration++
        attachInFlight = true
        replayed = false
        clearEarly()
        pendingOutput.clear()
        unackedChars = 0
        dirtyUnpublished = false
        syncHoldStartedAtMs = null
        syncHoldBlockGen = -1L
        lastSentCols = 0
        lastSentRows = 0
        return attachGeneration
    }

    /**
     * Resets the attachment state (for example after `terminals.restarted` or a non-resume
     * reconnect) while preserving the rendered emulator screen so the next use calls
     * `terminals.attach` again.
     */
    @Synchronized
    fun invalidateAttach() {
        attachGeneration++
        attachInFlight = false
        replayed = false
        clearEarly()
        pendingOutput.clear()
        unackedChars = 0
        dirtyUnpublished = false
        syncHoldStartedAtMs = null
        syncHoldBlockGen = -1L
        lastSentCols = 0
        lastSentRows = 0
    }

    /**
     * Draws the replay an attach was answered with, then the output that came after [place], where
     * the answer started. Output up to there is in the replay already: it is neither drawn nor
     * acknowledged. Without a [place] the answer's place is taken to be now.
     */
    @Synchronized
    fun completeAttach(
        generation: Int,
        replay: String,
        place: Long? = null,
        nowMs: Long = System.currentTimeMillis(),
    ): TerminalAttachResult {
        if (generation != attachGeneration) {
            return TerminalAttachResult(applied = false, ackChars = 0, publishFrame = false)
        }
        attachInFlight = false
        answerPlace = place ?: -1L
        val since = if (place == null) emptyList() else earlyChunks.filter { it.order > place }
        clearEarly()
        // A `terminal.replay` after the answer is newer than the attach's own.
        val newer = since.indexOfLast { it.isReplay }
        val screen = if (newer < 0) replay else since[newer].text
        emulator.reset()
        if (screen.isNotEmpty()) {
            emulator.feed(screen)
        }
        replayed = true

        var ackToSend = 0
        val output = since.drop(newer + 1).joinToString("") { it.text }
        if (output.isNotEmpty()) {
            emulator.feed(output)
            ackToSend = accumulateAck(output)
        }

        dirtyUnpublished = false
        syncHoldStartedAtMs = if (emulator.isSynchronizedOutput) nowMs else null
        syncHoldBlockGen = if (emulator.isSynchronizedOutput) emulator.syncBlockGeneration else -1L
        return TerminalAttachResult(applied = true, ackChars = ackToSend, publishFrame = true)
    }

    /**
     * Releases the in-flight attach lock when `terminals.attach` fails.
     *
     * When [retryable] is `true` (for example `host_restarted` or coroutine cancellation),
     * `replayed` stays `false` so a later use can call `tryBeginAttach` again.
     */
    @Synchronized
    fun failAttach(generation: Int, retryable: Boolean = false): TerminalAttachResult {
        if (generation != attachGeneration) {
            return TerminalAttachResult(applied = false, ackChars = 0, publishFrame = false)
        }
        attachInFlight = false
        if (retryable) {
            replayed = false
            clearEarly()
            return TerminalAttachResult(applied = true, ackChars = 0, publishFrame = false)
        }
        // No replay holds what came, so all of it is drawn.
        replayed = true
        answerPlace = -1L
        val output = earlyChunks.filter { !it.isReplay }.joinToString("") { it.text }
        clearEarly()
        var ackToSend = 0
        val hadData = output.isNotEmpty()
        if (hadData) {
            emulator.feed(output)
            ackToSend = accumulateAck(output)
        }
        return TerminalAttachResult(applied = true, ackChars = ackToSend, publishFrame = hadData)
    }

    /**
     * 接收主机推送的实时 `terminal.data` 块；[order] 为其在通道事件中的本地序号（`HostEvent.order`）。
     *
     * @return 当需要调度帧刷入（`flushPending`）时返回 `true`；若尚在 attach 等待回放则返回 `false`。
     */
    @Synchronized
    fun enqueueData(data: String, order: Long = 0L): Boolean {
        if (data.isEmpty()) return false
        if (!replayed) {
            hold(Early(order, data, isReplay = false))
            return false
        }
        // Read before the answer and handled only now: the replay holds it.
        if (order in 1..answerPlace) return false
        pendingOutput.append(data)
        return true
    }

    /**
     * 处理主机推送的 `terminal.replay`（客户端落后后由主机发回的新全量回放）。
     *
     * 按 Kettu 协议：replay 不计入 ack，且会清空待刷队列并归零 `unackedChars`；
     * 若当前正等待 `terminals.attach` 自身回放，则暂存，由 [completeAttach] 按先后决定用哪一份。
     */
    @Synchronized
    fun applyReplay(replay: String, order: Long = 0L): Boolean {
        if (!replayed) {
            hold(Early(order, replay, isReplay = true))
            return false
        }
        if (order in 1..answerPlace) return false
        pendingOutput.clear()
        unackedChars = 0
        dirtyUnpublished = false
        syncHoldStartedAtMs = null
        syncHoldBlockGen = -1L
        emulator.reset()
        if (replay.isNotEmpty()) {
            emulator.feed(replay)
        }
        return true
    }

    /**
     * 将合批缓冲的 `pendingOutput` 一次性喂入终端仿真器，并返回 ack 与帧发布决策。
     */
    @Synchronized
    fun flushPending(nowMs: Long = System.currentTimeMillis()): TerminalFlushResult {
        var ackToSend = 0
        if (pendingOutput.isNotEmpty()) {
            val chunk = pendingOutput.toString()
            pendingOutput.setLength(0)
            emulator.feed(chunk)
            ackToSend = accumulateAck(chunk)
            dirtyUnpublished = true
        }

        if (!dirtyUnpublished) {
            return TerminalFlushResult(ackChars = ackToSend, publishFrame = false, syncFallbackDelayMs = 0L)
        }

        if (emulator.isSynchronizedOutput) {
            val blockGen = emulator.syncBlockGeneration
            if (syncHoldBlockGen != blockGen || syncHoldStartedAtMs == null) {
                syncHoldBlockGen = blockGen
                syncHoldStartedAtMs = nowMs
            }
            val started = syncHoldStartedAtMs!!
            val elapsed = (nowMs - started).coerceAtLeast(0L)
            if (elapsed >= SYNC_OUTPUT_MAX_HOLD_MS) {
                // 超时兜底：避免异常程序漏发 `?2026l` 导致终端画面假死
                syncHoldStartedAtMs = null
                dirtyUnpublished = false
                return TerminalFlushResult(ackChars = ackToSend, publishFrame = true, syncFallbackDelayMs = 0L)
            }
            val remaining = (SYNC_OUTPUT_MAX_HOLD_MS - elapsed).coerceAtLeast(1L)
            return TerminalFlushResult(ackChars = ackToSend, publishFrame = false, syncFallbackDelayMs = remaining)
        }

        syncHoldStartedAtMs = null
        syncHoldBlockGen = -1L
        dirtyUnpublished = false
        return TerminalFlushResult(ackChars = ackToSend, publishFrame = true, syncFallbackDelayMs = 0L)
    }

    /** 清空终端显示与回滚（工具栏清屏按钮）。 */
    @Synchronized
    fun clearDisplay() {
        emulator.clearDisplay()
        dirtyUnpublished = false
        syncHoldStartedAtMs = null
        syncHoldBlockGen = -1L
    }

    /** 仅调整本地仿真器尺寸；若行列发生变化返回 `true`。 */
    @Synchronized
    fun resizeLocal(cols: Int, rows: Int): Boolean {
        val c = TerminalEmulator.clampCols(cols)
        val r = TerminalEmulator.clampRows(rows)
        if (emulator.cols == c && emulator.rows == r) return false
        emulator.resize(c, r)
        return true
    }

    /** 判断指定 `(cols, rows)` 是否尚未向主机上报过 `terminals.resize`。 */
    @Synchronized
    fun needsRemoteResize(cols: Int, rows: Int): Boolean {
        val c = TerminalEmulator.clampCols(cols)
        val r = TerminalEmulator.clampRows(rows)
        return lastSentCols != c || lastSentRows != r
    }

    /** 记录已向主机发送的最新尺寸。 */
    @Synchronized
    fun markRemoteResizeSent(cols: Int, rows: Int) {
        lastSentCols = TerminalEmulator.clampCols(cols)
        lastSentRows = TerminalEmulator.clampRows(rows)
    }

    /** 若远端 resize RPC 失败，清除已发送记录以便下次重试。 */
    @Synchronized
    fun invalidateRemoteResize(cols: Int, rows: Int) {
        val c = TerminalEmulator.clampCols(cols)
        val r = TerminalEmulator.clampRows(rows)
        if (lastSentCols == c && lastSentRows == r) {
            lastSentCols = 0
            lastSentRows = 0
        }
    }

    /** 依据当前 DECCKM（应用光标键模式）编码方向键序列（`A`=上 `B`=下 `C`=右 `D`=左）。 */
    fun encodeArrowKey(direction: Char): String {
        val prefix = if (emulator.applicationCursorKeys) "\u001BO" else "\u001B["
        return "$prefix$direction"
    }

    private fun hold(early: Early) {
        earlyChunks.addLast(early)
        earlyChars += early.text.length
        // 极端异常网络卡顿时保护内存，避免无限堆积
        while (earlyChars > MAX_EARLY_BUFFER_CHARS && earlyChunks.size > 1) {
            earlyChars -= earlyChunks.removeFirst().text.length
        }
    }

    private fun clearEarly() {
        earlyChunks.clear()
        earlyChars = 0
    }

    private fun accumulateAck(data: String): Int {
        unackedChars += TerminalFlow.count(data)
        if (unackedChars >= TerminalFlow.ACK_CHARS) {
            val out = unackedChars
            unackedChars = 0
            return out
        }
        return 0
    }

    companion object {
        /** 高频流帧合批间隔（约 60fps 单帧周期）。 */
        const val OUTPUT_BATCH_MS: Long = 16L

        /** 键盘升降或字号变化时的远端 resize 防抖时长（与 iOS/HarmonyOS 对齐）。 */
        const val RESIZE_DEBOUNCE_MS: Long = 120L

        /** `DEC 2026` 同步输出块的最大渲染暂缓兜底时长（毫秒）。 */
        const val SYNC_OUTPUT_MAX_HOLD_MS: Long = 150L

        private const val MAX_EARLY_BUFFER_CHARS: Int = 2 * 1024 * 1024
    }
}
