package cn.sparkon.tutti.ui.composer

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import sh.kettu.kit.model.SlashCommand

/**
 * 程序化改写草稿后用于更新输入框的 [TextFieldValue] 协调结果。
 *
 * @property value 本帧应交给 [androidx.compose.foundation.text.BasicTextField] 的编辑状态。
 * @property shouldCommit 是否需要在组合提交阶段将该值回写到本地 `textFieldValue` 状态。
 */
internal data class ComposerDraftSyncResult(
    val value: TextFieldValue,
    val shouldCommit: Boolean,
)

/**
 * 光标处处于活跃状态的 `/` 斜杠命令触发词段。
 *
 * @property start 触发 `/` 在草稿中的字符下标。
 * @property end 该触发词段结束下标（不含），覆盖到词尾空白或文本末尾。
 * @property query 紧跟在 `/` 之后的过滤查询词。
 */
internal data class SlashTrigger(
    val start: Int,
    val end: Int,
    val query: String,
)

/**
 * 构造程序化改写草稿后的编辑状态：清空 IME 拼写区间（composing）并将光标折叠到指定位置（默认文本末尾）。
 */
internal fun programmaticDraftValue(
    text: String,
    cursor: Int = text.length,
): TextFieldValue {
    val clamped = cursor.coerceIn(0, text.length)
    return TextFieldValue(
        text = text,
        selection = TextRange(clamped),
        composition = null,
    )
}

/**
 * 构造点选斜杠命令 / Skill 候选后的完整补全文本（包含前导 `/` 与尾随空格）。
 */
internal fun slashCommandDraftText(commandName: String): String =
    "/${commandName.removePrefix("/")} "

/**
 * 判断位于 [at] 的 `/` 是否处于斜杠触发词边界：
 * - 位于文本开头、空白字符之后，或非 ASCII 字符（如中文正文）之后返回 true；
 * - 紧跟在 ASCII 字母/数字/符号之后（例如 `src/main`、`https://`）返回 false，避免误触发候选。
 */
internal fun startsSlashWord(text: String, at: Int): Boolean {
    if (at !in text.indices) return false
    if (at == 0) return true
    val prev = text[at - 1]
    return prev.isWhitespace() || prev.code > 0x7F
}

/**
 * 识别当前输入框光标处是否处于活跃的 `/` 命令或 Skill 触发词段：
 * - 仅在光标折叠时触发，避免用户框选文本期间误弹候选；
 * - 向左扫描当前词内最近的边界 `/`，向右扫描至词尾空白或文本末尾；
 * - 若光标恰好停在已完成且后接空白的精确命令/Skill 末尾（例如 `/code-review| `），则抑制重复弹出。
 */
internal fun findActiveSlashTrigger(
    value: TextFieldValue,
    commands: List<SlashCommand> = emptyList(),
): SlashTrigger? {
    if (!value.selection.collapsed) return null
    val text = value.text
    val caret = value.selection.end.coerceIn(0, text.length)
    var at = caret - 1
    while (at >= 0 && !text[at].isWhitespace()) {
        if (text[at] == '/' && startsSlashWord(text, at)) {
            var end = caret
            while (end < text.length && !text[end].isWhitespace()) {
                end += 1
            }
            val query = text.substring(at + 1, end)
            if (caret == end && end < text.length && text[end].isWhitespace()) {
                val exact = commands.firstOrNull { it.name.removePrefix("/") == query }
                if (exact != null && (exact.isSkill || at == 0)) {
                    return null
                }
            }
            return SlashTrigger(start = at, end = end, query = query)
        }
        at -= 1
    }
    return null
}

/**
 * 按前缀优先、名称包含次之、描述包含再次之的顺序过滤斜杠命令与 Skill 候选列表，并保持原相对顺序。
 */
internal fun filterSlashCommands(
    commands: List<SlashCommand>,
    query: String,
    limit: Int? = null,
): List<SlashCommand> {
    if (commands.isEmpty()) return emptyList()
    val needle = query.trim().removePrefix("/")
    if (needle.isEmpty()) {
        return if (limit != null) commands.take(limit) else commands
    }
    val starts = ArrayList<SlashCommand>()
    val contains = ArrayList<SlashCommand>()
    val byDescription = ArrayList<SlashCommand>()
    for (cmd in commands) {
        val cleanName = cmd.name.removePrefix("/")
        when {
            cleanName.startsWith(needle, ignoreCase = true) -> starts.add(cmd)
            cleanName.contains(needle, ignoreCase = true) -> contains.add(cmd)
            cmd.description.contains(needle, ignoreCase = true) -> byDescription.add(cmd)
        }
    }
    val merged = ArrayList<SlashCommand>(starts.size + contains.size + byDescription.size).apply {
        addAll(starts)
        addAll(contains)
        addAll(byDescription)
    }
    return if (limit != null) merged.take(limit) else merged
}

/**
 * 返回文本开头已存在的已知独占前导命令长度（包含前导 `/`），未命中时返回 0。
 */
private fun leadingExclusiveCommandLength(
    text: String,
    exclusiveNames: Set<String>,
): Int {
    if (!text.startsWith("/") || exclusiveNames.isEmpty()) return 0
    var end = 1
    while (end < text.length && !text[end].isWhitespace()) {
        end += 1
    }
    if (end <= 1) return 0
    val name = text.substring(1, end)
    return if (name in exclusiveNames) end else 0
}

/**
 * 将用户点选的斜杠命令或 Skill 合并进当前草稿，完整保留用户已输入的未发送正文：
 * - 若所选为可堆叠 Skill（[SlashCommand.isSkill] == true）：
 *   - 命中 [trigger] 时，仅替换 `[trigger.start, trigger.end)` 触发段并在其后保持单个尾随空格；
 *   - 未命中 [trigger]（如通过底部列表手动点选）时，在当前光标处就地插入（必要时自动补前导/尾随空格），
 *     前后正文与其他已选 Skill/命令均完整保留；
 * - 若所选为独占前导命令（[SlashCommand.isSkill] == false）：
 *   - 命中开头触发段时仅替换该词段，保留后方全部正文；
 *   - 命中正文内触发段或手动点选时，移除触发段（若有）并将 `/name ` 置于草稿开头，仅替换开头已有的其他独占命令，
 *     完整保留全部正文与已堆叠 Skill，并将光标保持在原正文对应位置。
 */
internal fun applySlashCommandSelection(
    current: TextFieldValue,
    chosen: SlashCommand,
    availableCommands: List<SlashCommand>,
    trigger: SlashTrigger? = findActiveSlashTrigger(current, availableCommands),
): TextFieldValue {
    val cleanName = chosen.name.removePrefix("/")
    val text = current.text
    if (chosen.isSkill) {
        if (trigger != null) {
            val prefix = text.substring(0, trigger.start) + "/$cleanName"
            val after = text.substring(trigger.end)
            val nextText = if (after.startsWith(' ')) prefix + after else "$prefix $after"
            return programmaticDraftValue(nextText, cursor = prefix.length + 1)
        }
        val caret = current.selection.end.coerceIn(0, text.length)
        val before = text.substring(0, caret)
        val after = text.substring(caret)
        val leadingSpace = if (before.isEmpty() || before.last().isWhitespace()) "" else " "
        val inserted = "$before$leadingSpace/$cleanName"
        val nextText = if (after.startsWith(' ')) inserted + after else "$inserted $after"
        return programmaticDraftValue(nextText, cursor = inserted.length + 1)
    }

    val head = "/$cleanName "
    val exclusiveNames = availableCommands
        .filterNot { it.isSkill }
        .mapTo(HashSet()) { it.name.removePrefix("/") }
        .apply { add(cleanName) }

    if (trigger != null && trigger.start == 0) {
        val after = text.substring(trigger.end)
        val trimmedAfter = if (after.startsWith(' ')) after.substring(1) else after
        return programmaticDraftValue(head + trimmedAfter, cursor = head.length)
    }

    var rest: String
    var rawCaret: Int
    if (trigger != null) {
        val before = text.substring(0, trigger.start)
        val after = text.substring(trigger.end)
        when {
            before.endsWith(' ') && after.startsWith(' ') -> {
                rest = before + after.substring(1)
                rawCaret = before.length
            }
            after.isEmpty() && before.endsWith(' ') -> {
                rest = before.dropLast(1)
                rawCaret = rest.length
            }
            else -> {
                rest = before + after
                rawCaret = before.length
            }
        }
    } else {
        rest = text
        rawCaret = current.selection.end.coerceIn(0, text.length)
    }

    val led = leadingExclusiveCommandLength(rest, exclusiveNames)
    if (led > 0) {
        val drop = if (led < rest.length && rest[led] == ' ') led + 1 else led
        rest = rest.substring(drop)
        rawCaret -= drop
    }
    val blank = rest.indexOfFirst { !it.isWhitespace() }.let { if (it < 0) rest.length else it }
    val nextText = head + rest.substring(blank)
    val nextCaret = head.length + (rawCaret - blank).coerceAtLeast(0)
    return programmaticDraftValue(nextText, cursor = nextCaret)
}

/**
 * 在当前草稿末尾追加文件 `@` 引用文本（必要时自动补前导空格，且始终带尾随空格）。
 */
internal fun appendFileMentionDraftText(currentDraft: String, path: String): String {
    val suffix = if (currentDraft.isBlank() || currentDraft.endsWith(" ") || currentDraft.endsWith("\n")) {
        "@$path "
    } else {
        " @$path "
    }
    return currentDraft + suffix
}

/**
 * 将草稿末尾的 `@query`（兼容全角 `＠`）替换为完整提及文本；若未命中尾部 `@` 则直接追加。
 */
internal fun replaceTrailingAtQuery(draft: String, replacement: String): String {
    val idx = draft.lastIndexOfAny(charArrayOf('@', '\uFF20'))
    if (idx < 0) return draft + replacement
    return draft.substring(0, idx) + replacement
}

/**
 * 协调本地 [TextFieldValue]（含选区与 IME composing）与 [cn.sparkon.tutti.app.SessionModel] 草稿的同步：
 * - 正常用户输入、光标移动、IME 拼写与程序化点选都会同步更新本地 [current] 与模型草稿 [latestModelDraft]；
 * - 只有当 [composedDraft] 已追平最新的 [latestModelDraft] 且文本不同于 [current] 时（例如发送后清空、
 *   编辑排队/离线消息、回退草稿或外部分享追加），才将编辑框重置为光标位于末尾的新 [TextFieldValue]；
 * - 当 [composedDraft] 仍是尚未追平 [latestModelDraft] 的旧帧时，保持 [current] 不动，防止回退或光标跳动。
 */
internal fun reconcileComposerDraft(
    current: TextFieldValue,
    composedDraft: String,
    latestModelDraft: String,
): ComposerDraftSyncResult {
    if (composedDraft == current.text) {
        return ComposerDraftSyncResult(value = current, shouldCommit = false)
    }
    if (composedDraft != latestModelDraft) {
        return ComposerDraftSyncResult(value = current, shouldCommit = false)
    }
    return ComposerDraftSyncResult(
        value = programmaticDraftValue(composedDraft),
        shouldCommit = true,
    )
}
