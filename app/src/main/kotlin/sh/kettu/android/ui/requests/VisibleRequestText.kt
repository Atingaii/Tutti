package cn.sparkon.tutti.ui.requests

/** Longer runs of blanks than this can push what follows them out of sight. */
private const val BLANK_RUN_MAX = 15
private const val BLANK_LINES_MAX = 3
private const val REQUEST_LINE_MAX = 300
private val LONG_BLANKS = Regex("""[\t\p{Zs}]{${BLANK_RUN_MAX + 1},}""")
private const val LINE_END_MARK = " \u21B5 "

/** Characters that draw nothing although Unicode does not class them as controls or formats. */
private val BLANK_GLYPHS = setOf(0x034F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x2065, 0x2800, 0x3164, 0xFFA0) +
    (0x180B..0x180F) + (0xFE00..0xFE0F) + (0xFFF0..0xFFF8)

/**
 * [text] as a person deciding on it should see it: long runs of blanks, characters that draw
 * nothing and those that reorder the text become marks such as `[U+202E]` or `[U+0020 \u00D740]`.
 * Line breaks stay. For display only: what goes back to the computer never passes through here.
 * [markBlanks] is off for file contents, where deep indentation is common.
 */
internal fun visibleRequestText(text: String, markBlanks: Boolean = true): String {
    val out = StringBuilder(text.length)
    val source = text.replace("\r\n", "\n")
    var at = 0
    while (at < source.length) {
        val code = source.codePointAt(at)
        when {
            drawsNothing(code) && !joinsEmoji(source, at) -> {
                var end = at
                while (end < source.length && source.codePointAt(end) == code) end += Character.charCount(code)
                out.append(mark(code, (end - at) / Character.charCount(code)))
                at = end
            }
            markBlanks && isBlank(code) -> {
                var end = at
                while (end < source.length && isBlank(source[end].code)) end++
                val run = source.substring(at, end)
                val breaks = run.count { it == '\n' }
                if (breaks > BLANK_LINES_MAX) {
                    out.append('\n').append(mark('\n'.code, breaks)).append('\n')
                    appendBlanks(out, run.substringAfterLast('\n'))
                } else {
                    run.split('\n').forEachIndexed { index, part ->
                        if (index > 0) out.append('\n')
                        appendBlanks(out, part)
                    }
                }
                at = end
            }
            else -> {
                out.appendCodePoint(code)
                at += Character.charCount(code)
            }
        }
    }
    return out.toString()
}

/**
 * [visibleRequestText] on one line, with a mark at each line end, and an ellipsis when cut. It is
 * cut at a long run of blanks too: what comes after one is for the card to show.
 */
internal fun visibleRequestLine(text: String): String {
    val whole = text.trim()
    val gap = LONG_BLANKS.find(whole)
    val line = visibleRequestText(if (gap == null) whole else whole.substring(0, gap.range.last + 1)).lineSequence()
        .map { it.trim() }
        .filter { it.isNotEmpty() }
        .joinToString(LINE_END_MARK)
    if (gap != null && line.length < REQUEST_LINE_MAX) return line + "\u2026"
    if (line.length <= REQUEST_LINE_MAX) return line
    return line.take(REQUEST_LINE_MAX).trimEnd() + "\u2026"
}

/** Whether [line] has a request's text with nothing cut or hidden, so Allow may stand beside it. */
internal fun saysRequestWhole(line: String?): Boolean {
    val text = line?.trim().orEmpty()
    return text.isNotEmpty() && !text.endsWith("\u2026") && visibleRequestLine(text) == text
}

private fun appendBlanks(out: StringBuilder, blanks: String) {
    if (blanks.length > BLANK_RUN_MAX) out.append(mark(blanks[0].code, blanks.length)) else out.append(blanks)
}

private fun mark(code: Int, count: Int): String {
    val name = "U+%04X".format(java.util.Locale.ROOT, code)
    return if (count > 1) "[$name \u00D7$count]" else "[$name]"
}

private fun isBlank(code: Int): Boolean =
    code == '\n'.code || code == '\t'.code || Character.getType(code) == Character.SPACE_SEPARATOR.toInt()

/** The one selector or joiner inside an emoji changes how it looks and hides nothing. */
private fun joinsEmoji(text: String, at: Int): Boolean {
    if (at == 0) return false
    val before = text.codePointBefore(at)
    return when (text[at].code) {
        // A keycap is a digit, this selector and U+20E3.
        0xFE0F -> isPictograph(before) || text.getOrNull(at + 1)?.code == 0x20E3
        0x200D -> (isPictograph(before) || before == 0xFE0F) &&
            at + 1 < text.length && isPictograph(text.codePointAt(at + 1))
        else -> false
    }
}

private fun isPictograph(code: Int): Boolean =
    Character.getType(code) == Character.OTHER_SYMBOL.toInt() || code in 0x1F3FB..0x1F3FF

private fun drawsNothing(code: Int): Boolean = when (Character.getType(code)) {
    Character.CONTROL.toInt() -> code != '\n'.code && code != '\t'.code
    Character.FORMAT.toInt(),
    Character.LINE_SEPARATOR.toInt(),
    Character.PARAGRAPH_SEPARATOR.toInt(),
    Character.SURROGATE.toInt(),
    -> true
    else -> code in BLANK_GLYPHS || code in 0xE0000..0xE0FFF
}
