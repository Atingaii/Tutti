package sh.kettu.kit.terminal

// Whether a shell command, as written so far, goes on with the next line. The same rule as the
// desktop app's `shell-open.ts`: it reads what decides that (quotes, brackets, operators, compound
// commands and here-documents) and runs nothing. What it cannot follow is UNSURE, never a guess.

internal enum class ShellEnd {
    COMPLETE,

    /** Only a backslash at its end carries it on. */
    LINE,

    /** Something else than a backslash carries it on. */
    OPEN,
    UNSURE,
}

private val OPENS = mapOf(
    "if" to "fi",
    "for" to "done",
    "while" to "done",
    "until" to "done",
    "select" to "done",
    "case" to "esac",
    "{" to "}",
)
private val CLOSES = OPENS.values.toSet()

/** Words a command follows, as one follows a `;`. */
private val LEADS = setOf("then", "do", "else", "elif", "!", "time")

// Classes are spelled out: `\w` and `\s` take other characters on Android than on the desktop.
private val HEREDOC = Regex("""<<(-?)[ \t]*(?:'([^'\n]+)'|"([^"\n]+)"|\\?([A-Za-z0-9_.-]+))""")

/** What the desktop's JavaScript takes for white space, on every platform the app runs on. */
internal fun Char.isShellSpace(): Boolean = when (this) {
    in '\t'..'\r', ' ', '\u00a0', '\u1680', in '\u2000'..'\u200a',
    '\u2028', '\u2029', '\u202f', '\u205f', '\u3000', '\ufeff',
    -> true
    else -> false
}

private fun Char.endsKeyword(): Boolean = isShellSpace() || this in ";&|()<>"

private fun Char.endsWord(): Boolean = endsKeyword() || this in "'\"`\\"

/** Where the quote that opens before [from] ends, or -1. */
private fun quoteEnd(text: String, from: Int, quote: Char, escapes: Boolean): Int {
    var i = from
    while (i < text.length) {
        if (escapes && text[i] == '\\') i++ else if (text[i] == quote) return i
        i++
    }
    return -1
}

/** A double-quoted text whose own commands hold quotes ends elsewhere than at the next quote. */
private fun nestsQuotes(inside: String): Boolean {
    val opened = inside.windowed(2).count { it == "$(" }
    val closed = inside.count { it == ')' }
    return closed < opened || inside.count { it == '`' } % 2 == 1
}

private data class Heredoc(val word: String, val tabs: Boolean)

internal fun shellEnd(text: String): ShellEnd {
    val closers = ArrayDeque<String>()
    val heredocs = ArrayDeque<Heredoc>()
    // A command may start here, so a word such as `if` or `done` is one of the shell's.
    var leads = true
    var wordStart = true
    // The last thing was a pipe, `&&` or `||`.
    var joins = false
    var i = 0
    while (i < text.length) {
        val char = text[i]
        if (char == '\n') {
            i++
            while (heredocs.isNotEmpty()) {
                val (word, tabs) = heredocs.removeFirst()
                var found = false
                while (!found && i <= text.length) {
                    val end = text.indexOf('\n', i).let { if (it < 0) text.length else it }
                    val line = text.substring(i, end)
                    found = (if (tabs) line.trimStart('\t') else line) == word
                    i = end + 1
                }
                if (!found) return ShellEnd.OPEN
            }
            leads = true
            wordStart = true
            continue
        }
        if (char.isShellSpace()) {
            wordStart = true
            i++
            continue
        }
        if (char == '#' && wordStart) {
            // After a `$( )` it is part of the word, after a `( )` a comment.
            if (text.getOrNull(i - 1) == ')') return ShellEnd.UNSURE
            i = text.indexOf('\n', i).let { if (it < 0) text.length else it }
            continue
        }
        if (char == '\\') {
            if (i == text.length - 1) {
                return if (closers.isNotEmpty() || heredocs.isNotEmpty()) ShellEnd.OPEN else ShellEnd.LINE
            }
            // One before a line's end joins the lines; any other is part of a word.
            if (text[i + 1] != '\n') {
                leads = false
                wordStart = false
                joins = false
            }
            i += 2
            continue
        }
        if (char == ';' || char == '&' || char == '|') {
            val double = text.getOrNull(i + 1) == char
            joins = char == '|' || (char == '&' && (double || text.getOrNull(i - 1) == '|'))
            i += if (double) 2 else 1
            leads = true
            wordStart = true
            continue
        }
        if (char == '(') {
            closers.addLast(")")
            joins = false
            leads = true
            wordStart = true
            i++
            continue
        }
        if (char == ')') {
            val top = closers.lastOrNull()
            // A pattern of `case` ends in one that nothing opened.
            if (top == ")") closers.removeAt(closers.lastIndex) else if (top != "esac") return ShellEnd.UNSURE
            // A function's body follows its `()`.
            joins = text.getOrNull(i - 1) == '('
            leads = top == "esac" || joins
            wordStart = true
            i++
            continue
        }
        if (char == '<' && text.getOrNull(i + 1) == '<' && text.getOrNull(i + 2) != '<') {
            val match = HEREDOC.find(text, i)?.takeIf { it.range.first == i } ?: return ShellEnd.UNSURE
            val groups = match.groupValues
            heredocs.addLast(Heredoc(groups[2].ifEmpty { groups[3] }.ifEmpty { groups[4] }, groups[1] == "-"))
            i += match.value.length
            leads = false
            wordStart = false
            joins = false
            continue
        }
        if (char == '<' || char == '>') {
            i += if (text.startsWith("<<<", i)) 3 else 1
            leads = false
            joins = false
            wordStart = true
            continue
        }
        joins = false
        if (char == '\'' || char == '"' || char == '`') {
            val escapes = char != '\'' || text.getOrNull(i - 1) == '$'
            val end = quoteEnd(text, i + 1, char, escapes)
            if (end < 0) return ShellEnd.OPEN
            if (char == '"' && nestsQuotes(text.substring(i + 1, end))) return ShellEnd.UNSURE
            leads = false
            wordStart = false
            i = end + 1
            continue
        }
        if (text.startsWith("\${", i)) {
            val end = text.indexOf('}', i)
            if (end < 0) return ShellEnd.UNSURE
            val inside = text.substring(i + 2, end)
            if (inside.any { it in "'\"`\n" } || "$(" in inside || "\${" in inside) return ShellEnd.UNSURE
            leads = false
            wordStart = false
            i = end + 1
            continue
        }
        var end = i + 1
        while (end < text.length && !text[end].endsWord() && !text.startsWith("\${", end)) end++
        // A word with a quote or a `$( )` in it is no keyword.
        val whole = wordStart && (end == text.length || text[end].endsKeyword())
        val word = text.substring(i, end)
        if (leads && wordStart && text.startsWith("\\\n", end)) return ShellEnd.UNSURE
        val closer = OPENS[word]
        if (whole && leads && closer != null) {
            closers.addLast(closer)
            leads = word != "for" && word != "select" && word != "case"
        } else if (whole && leads && word in CLOSES) {
            if (closers.lastOrNull() != word) return ShellEnd.UNSURE
            closers.removeAt(closers.lastIndex)
            leads = false
        } else {
            leads = whole && leads && word in LEADS
        }
        wordStart = false
        i = end
    }
    return if (joins || closers.isNotEmpty() || heredocs.isNotEmpty()) ShellEnd.OPEN else ShellEnd.COMPLETE
}
