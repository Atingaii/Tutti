package sh.kettu.kit.terminal

// What a shell block of a reply copies and runs, by the desktop app's rule (`command.ts` and
// `console-transcript.ts`). A `console` block shows a terminal: what follows a `$ ` prompt was
// typed, with the lines that carry it on, and the rest is output. A line that could be either
// makes the whole block one that is not told apart.

/** What Copy takes from a block, and what Run and Put in terminal take: null when they are not offered. */
data class ShellBlock(val copy: String, val run: String?) {
    companion object {
        private val TRANSCRIPTS = setOf("console", "shell-session", "shellsession")
        private val COMMANDS = setOf("sh", "bash", "zsh", "shell") + TRANSCRIPTS

        /** Whether a fence of this language holds commands. */
        fun isCommand(language: String): Boolean = language.lowercase() in COMMANDS

        /** Whether the block is a transcript, whose `$ ` lines are the commands and the rest output. */
        fun isTranscript(language: String): Boolean = language.lowercase() in TRANSCRIPTS

        fun of(code: String, language: String): ShellBlock {
            if (!isTranscript(language)) return ShellBlock(copy = code, run = code.trim())
            val text = if (code.endsWith("\r\n")) code.dropLast(2) else code.removeSuffix("\n")
            val commands = transcriptCommands(text)
            if (commands == null || commands.text.all { it.isShellSpace() }) return ShellBlock(copy = text, run = null)
            return ShellBlock(copy = commands.text, run = commands.text.takeIf { commands.complete })
        }
    }
}

internal data class TranscriptCommands(
    /** The commands without their prompts, a line each and more for one that goes on. */
    val text: String,
    /** Whether every command is there to its end, so that it may run. */
    val complete: Boolean,
)

private val LINE_END = Regex("\r?\n")

private fun String.hasPrompt(prompt: Char): Boolean =
    firstOrNull() == prompt && (length == 1 || this[1] == ' ')

private fun Char.isWordChar(): Boolean = this in 'a'..'z' || this in 'A'..'Z' || this in '0'..'9' || this == '_'

private fun String.skipSpaces(from: Int): Int {
    var i = from
    while (i < length && this[i].isShellSpace()) i++
    return i
}

/**
 * Other prompts, whose commands would be taken for output: root's `# `, which a comment looks
 * like too, an indented one, and one that names an environment, a user or a folder.
 */
private fun String.hasOtherPrompt(): Boolean {
    if (startsWith('#') && getOrNull(1)?.isShellSpace() == true) return true
    val start = skipSpaces(0)
    if (start > 0) return startsWith("$ ", start)
    // One pass over the places a part of the prompt can end at, so that a long line takes no time.
    val ends = BooleanArray(length + 1).also { it[0] = true }
    // Up to here every place is one already, after a user or a folder, which end anywhere.
    var filled = 0
    for (i in indices) {
        if (!ends[i]) continue
        val char = this[i]
        if (i > 0 && char in "$#%" && getOrNull(i + 1) == ' ') return true
        if (char == '(' || char == '[') {
            val close = indexOf(if (char == '(') ')' else ']', i + 1)
            if (close > i + 1) ends.fill(true, close + 1, skipSpaces(close + 1) + 1)
        } else if (i >= filled) {
            var from = i + 1
            if (char != '~' && char != '/') {
                var at = i
                while (at < length && (this[at].isWordChar() || this[at] in ".-")) at++
                val host = getOrNull(at + 1)
                if (at == i || getOrNull(at) != '@' || host == null || !(host.isWordChar() || host in ".-")) continue
                from = at + 2
            }
            var end = from
            while (end < length && !this[end].isShellSpace()) end++
            filled = skipSpaces(end)
            ends.fill(true, from, filled + 1)
        }
    }
    return false
}

/** A backslash that a space after it keeps from carrying the line on, as it was meant to. */
private fun String.isSpoiled(): Boolean {
    val text = trimEnd(' ', '\t')
    return text.length < length && text.endsWith('\\')
}

/** An option, a pipe or an operator that starts a line belongs to a command, not to output. */
private fun String.looksContinued(): Boolean {
    val start = skipSpaces(0)
    if (start == 0) return false
    val option = if (startsWith("--", start)) start + 2 else start + 1
    return getOrNull(start) == '|' || startsWith("&&", start) ||
        (getOrNull(start) == '-' && getOrNull(option)?.isWordChar() == true)
}

/** Yarn 1 prints the script it runs after a `$ ` of its own. */
private fun String.printsPrompts(): Boolean =
    startsWith("yarn run v") && getOrNull("yarn run v".length)?.let { it in '0'..'9' } == true

/** The commands of a transcript, or null when there are none or they cannot be told from output. */
internal fun transcriptCommands(code: String): TranscriptCommands? {
    val commands = mutableListOf<String>()
    // The command the line before belongs to; null once its output began.
    var typed: String? = null
    var printsPrompts = false
    for (line in code.trimEnd { it.isShellSpace() }.split(LINE_END)) {
        val before = typed
        if (line.hasPrompt('$')) {
            if (printsPrompts || (before != null && shellEnd(before) != ShellEnd.COMPLETE)) return null
            if (before != null) commands += before
            typed = line.drop(2).takeUnless { command -> command.all { it.isShellSpace() } }
            continue
        }
        if (before != null) {
            val end = shellEnd(before)
            val continued = line.hasPrompt('>')
            if (end == ShellEnd.UNSURE || before.isSpoiled()) return null
            if (end == ShellEnd.COMPLETE && (continued || line.looksContinued())) return null
            if (end != ShellEnd.COMPLETE) {
                // Without its `> `, only a backslash tells that a line goes on.
                if (!continued && (end != ShellEnd.LINE || line.all { it.isShellSpace() })) return null
                typed = before + "\n" + if (continued) line.drop(2) else line
                continue
            }
            commands += before
            typed = null
        }
        if (line.hasOtherPrompt()) return null
        printsPrompts = printsPrompts || line.printsPrompts()
    }
    val last = typed
    // The last command may be cut off, with nothing after it that could be output.
    val complete = last == null || shellEnd(last) == ShellEnd.COMPLETE
    if (last != null) commands += last
    return if (commands.isEmpty()) null else TranscriptCommands(commands.joinToString("\n"), complete)
}
