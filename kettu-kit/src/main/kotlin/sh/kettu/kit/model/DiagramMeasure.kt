package sh.kettu.kit.model

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Character-based text measurement and wrapping matching desktop `src/shared/diagram/measure.ts`,
 * so node sizing, line breaks, and swimlane title orientation stay identical across platforms.
 */
object DiagramMeasure {
    const val FONT_SIZE: Double = 13.0
    const val LINE_HEIGHT: Double = 18.0
    const val LABEL_SIZE: Double = 12.0
    const val LANE_TITLE: Double = 36.0
    private const val STACKED: Double = 16.0

    data class TitlePart(
        val text: String,
        val at: Double,
        val turn: Int,
    )

    data class StackedTitleResult(
        val parts: List<TitlePart>,
        val length: Double,
    )

    data class Size2D(val w: Double, val h: Double)

    data class WrappedLines(val lines: List<String>, val cut: Boolean)

    private data class ShapeRoom(val w: Double, val h: Double, val max: Double)

    private val ROOM: Map<DiagramNodeShape, ShapeRoom> = mapOf(
        DiagramNodeShape.STEP to ShapeRoom(148.0, 52.0, 220.0),
        DiagramNodeShape.DECISION to ShapeRoom(148.0, 84.0, 260.0),
        DiagramNodeShape.START_END to ShapeRoom(124.0, 44.0, 220.0),
        DiagramNodeShape.DATA to ShapeRoom(132.0, 68.0, 220.0),
        DiagramNodeShape.TEXT to ShapeRoom(48.0, 26.0, 260.0),
        DiagramNodeShape.NOTE to ShapeRoom(168.0, 60.0, 240.0),
        DiagramNodeShape.LANE to ShapeRoom(480.0, 140.0, 480.0),
    )

    internal fun isZeroWidthMark(cp: Int): Boolean {
        if (cp == 0x200D || cp == 0xFE0F) return true
        val type = Character.getType(cp)
        return type == Character.NON_SPACING_MARK.toInt() ||
            type == Character.COMBINING_SPACING_MARK.toInt() ||
            type == Character.ENCLOSING_MARK.toInt()
    }

    internal fun isWideCodePoint(cp: Int): Boolean {
        if (
            (cp in 0x1100..0x115F) ||
            (cp in 0x2E80..0x303E) ||
            (cp in 0x3041..0xA4CF) ||
            (cp in 0xAC00..0xD7A3) ||
            (cp in 0xF900..0xFAFF) ||
            (cp in 0xFE30..0xFE6F) ||
            (cp in 0xFF00..0xFF60) ||
            (cp in 0xFFE0..0xFFE6)
        ) {
            return true
        }
        // Extended_Pictographic common blocks
        return (cp in 0x1F000..0x1FAFF) ||
            (cp in 0x2600..0x27BF) ||
            (cp in 0x231A..0x23FF) ||
            (cp in 0x2B05..0x2B55)
    }

    private fun isClosing(cp: Int): Boolean = when (cp) {
        '!'.code, '?'.code, ','.code, '.'.code, ':'.code, ';'.code, ')'.code, ']'.code, '}'.code, '%'.code,
        0x2019, 0x201D, 0x2026, 0x3001, 0x3002, 0x3009, 0x300B, 0x300D, 0x300F, 0x3011, 0x3015,
        0xFF01, 0xFF05, 0xFF09, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B, 0xFF1F, 0xFF3D, 0xFF5D, 0xFF5E, 0x30FC,
        -> true
        else -> false
    }

    private fun isOpening(cp: Int): Boolean = when (cp) {
        0x2018, 0x201C, 0x3008, 0x300A, 0x300C, 0x300E, 0x3010, 0x3014, 0xFF08, 0xFF3B, 0xFF5B -> true
        else -> false
    }

    private fun isAlong(cp: Int): Boolean = when (cp) {
        0x2014, 0x2026, 0x3014, 0x3015, 0x30FC, 0xFF08, 0xFF09, 0xFF5E -> true
        else -> cp in 0x3008..0x3011
    }

    private fun isAsciiAlphaNum(cp: Int): Boolean =
        (cp in 'A'.code..'Z'.code) || (cp in 'a'.code..'z'.code) || (cp in '0'.code..'9'.code)

    private fun charWidth(cp: Int): Double {
        if (cp <= '~'.code) {
            return when (cp.toChar()) {
                'i', 'j', 'l', '.', ',', ':', ';', '\'', '!', '|' -> 0.29
                ' ', 'f', 'r', 't', '(', ')', '[', ']', '{', '}', '/', '\\', 'I', '"', '`', '-' -> 0.38
                'm', 'w', 'M', 'W', '@', '%' -> 0.9
                in 'A'..'Z', '&', '#', '+', '=', '<', '>', '~' -> 0.69
                else -> 0.58
            }
        }
        if (isZeroWidthMark(cp)) return 0.0
        return if (isWideCodePoint(cp)) 1.02 else 0.62
    }

    fun textWidth(text: String, size: Double = FONT_SIZE): Double {
        var width = 0.0
        var i = 0
        val len = text.length
        while (i < len) {
            val cp = Character.codePointAt(text, i)
            width += charWidth(cp)
            i += Character.charCount(cp)
        }
        return width * size
    }

    private fun codePointsOf(text: String): IntArray {
        val list = IntArray(text.codePointCount(0, text.length))
        var i = 0
        var idx = 0
        while (i < text.length) {
            val cp = Character.codePointAt(text, i)
            list[idx++] = cp
            i += Character.charCount(cp)
        }
        return list
    }

    private fun cpString(cp: Int): String = String(Character.toChars(cp))

    private fun pieces(text: String): List<String> {
        val out = ArrayList<String>()
        val word = StringBuilder()
        val cps = codePointsOf(text)
        fun end() {
            if (word.isNotEmpty()) {
                out.add(word.toString())
                word.setLength(0)
            }
        }
        for (i in cps.indices) {
            val cp = cps[i]
            val last = out.lastOrNull()
            when {
                cp == ' '.code -> {
                    end()
                    out.add(" ")
                }
                isZeroWidthMark(cp) -> {
                    val s = cpString(cp)
                    if (word.isEmpty() && last != null && last != " ") {
                        out[out.lastIndex] = last + s
                    } else {
                        word.append(s)
                    }
                }
                isClosing(cp) && !(cp <= '~'.code && i + 1 < cps.size && isAsciiAlphaNum(cps[i + 1])) -> {
                    val s = cpString(cp)
                    if (word.isEmpty() && last != null && last != " ") {
                        out[out.lastIndex] = last + s
                    } else {
                        word.append(s)
                    }
                    if (cp > '~'.code) end()
                }
                isOpening(cp) -> {
                    end()
                    word.append(cpString(cp))
                }
                isWideCodePoint(cp) -> {
                    val wordHasOpening = word.isNotEmpty() && containsOpening(word)
                    if (!wordHasOpening) end()
                    word.append(cpString(cp))
                    end()
                }
                else -> word.append(cpString(cp))
            }
        }
        end()
        return out
    }

    private fun containsOpening(sb: StringBuilder): Boolean {
        var i = 0
        while (i < sb.length) {
            val cp = Character.codePointAt(sb, i)
            if (isOpening(cp)) return true
            i += Character.charCount(cp)
        }
        return false
    }

    fun wrapText(text: String, width: Double, size: Double = FONT_SIZE): List<String> {
        val lines = ArrayList<String>()
        for (paragraph in text.split('\n')) {
            val line = StringBuilder()
            var used = 0.0
            fun flush() {
                lines.add(line.toString().trimEnd())
                line.setLength(0)
                used = 0.0
            }
            for (piece in pieces(paragraph)) {
                val w = textWidth(piece, size)
                if (used + w <= width) {
                    if (line.isNotEmpty() || piece != " ") {
                        line.append(piece)
                        used += w
                    }
                    continue
                }
                if (piece == " ") continue
                if (line.isNotEmpty()) flush()
                if (w <= width) {
                    line.append(piece)
                    used = w
                    continue
                }
                var idx = 0
                while (idx < piece.length) {
                    val cp = Character.codePointAt(piece, idx)
                    val s = cpString(cp)
                    val c = charWidth(cp) * size
                    if (line.isNotEmpty() && used + c > width && !isClosing(cp)) flush()
                    line.append(s)
                    used += c
                    idx += Character.charCount(cp)
                }
            }
            flush()
        }
        return lines
    }

    private fun longestWord(text: String): Double {
        var best = 0.0
        for (paragraph in text.split('\n')) {
            for (piece in pieces(paragraph)) {
                best = max(best, textWidth(piece))
            }
        }
        return best
    }

    private fun wrapEven(text: String, width: Double): List<String> {
        val result = ArrayList<String>()
        for (paragraph in text.split('\n')) {
            val lines = wrapText(paragraph, width)
            if (lines.size == 1) {
                result.addAll(lines)
                continue
            }
            var low = max(textWidth(paragraph) / lines.size / 2.0, longestWord(paragraph))
            var high = width
            if (low >= high) {
                result.addAll(lines)
                continue
            }
            val atLow = wrapText(paragraph, low)
            if (atLow.size <= lines.size) {
                result.addAll(atLow)
                continue
            }
            while (high - low > 0.5) {
                val middle = (low + high) / 2.0
                if (wrapText(paragraph, middle).size > lines.size) low = middle else high = middle
            }
            result.addAll(wrapText(paragraph, high))
        }
        return result
    }

    fun clipText(text: String, width: Double, size: Double = FONT_SIZE): String {
        val flat = text.replace(Regex("""\s*\n\s*"""), " ")
        if (textWidth(flat, size) <= width) return flat
        val out = StringBuilder()
        var used = textWidth("...", size)
        var i = 0
        while (i < flat.length) {
            val cp = Character.codePointAt(flat, i)
            used += charWidth(cp) * size
            if (used > width) break
            out.append(cpString(cp))
            i += Character.charCount(cp)
        }
        return "${out.toString().trimEnd()}\u2026"
    }

    fun stackedTitle(text: String, room: Double): StackedTitleResult? {
        val hasWide = codePointsOf(text).any(::isWideCodePoint)
        if (!hasWide) return null
        val runs = ArrayList<StringBuilder>()
        var narrow = false
        val normalized = text.replace(Regex("""\s+"""), " ").trim()
        val cps = codePointsOf(normalized)
        for (cp in cps) {
            val wide = isWideCodePoint(cp)
            val s = cpString(cp)
            when {
                isZeroWidthMark(cp) && runs.isNotEmpty() -> runs.last().append(s)
                !wide && narrow -> runs.last().append(s)
                else -> {
                    runs.add(StringBuilder(s))
                    narrow = !wide
                }
            }
        }
        val parts = ArrayList<TitlePart>()
        var length = 0.0
        for (run in runs) {
            val words = run.toString().trim()
            if (words.isEmpty()) {
                length += STACKED / 4.0
                continue
            }
            val firstCp = Character.codePointAt(words, 0)
            val singleCp = Character.charCount(firstCp) == words.length
            val wide = codePointsOf(words).any(::isWideCodePoint)
            val turn = if ((singleCp && isAlong(firstCp)) || (!wide && textWidth(words) > 24.0)) 90 else 0
            val long = if (turn != 0 && !wide) textWidth(words) + 6.0 else STACKED
            if (length + long > room && parts.isNotEmpty()) {
                val last = parts.last()
                if (length + STACKED / 2.0 > room) {
                    length = last.at - STACKED / 2.0
                } else {
                    parts.add(last)
                }
                parts[parts.lastIndex] = TitlePart("\u2026", length + STACKED / 2.0, 90)
                return StackedTitleResult(parts, length + STACKED)
            }
            parts.add(TitlePart(words, length + long / 2.0, turn))
            length += long
        }
        return StackedTitleResult(parts, length)
    }

    fun textRoom(shape: DiagramNodeShape, w: Double, h: Double): Size2D = when (shape) {
        DiagramNodeShape.DECISION -> Size2D(w * 0.6, h * 0.52)
        DiagramNodeShape.DATA -> Size2D(w - 24.0, h - 28.0)
        DiagramNodeShape.START_END -> Size2D(w - 32.0, h - 8.0)
        DiagramNodeShape.TEXT -> Size2D(w, h)
        else -> Size2D(w - 24.0, h - 14.0)
    }

    fun nodeLines(shape: DiagramNodeShape, text: String, w: Double, h: Double): WrappedLines {
        val room = textRoom(shape, w, h)
        val width = max(room.w, FONT_SIZE)
        val lines = wrapText(text, width)
        val most = max(1, floor((room.h + 2.0) / LINE_HEIGHT).toInt())
        if (lines.size <= most) {
            val start = shape == DiagramNodeShape.NOTE || shape == DiagramNodeShape.TEXT
            return WrappedLines(if (start) lines else wrapEven(text, width), cut = false)
        }
        val kept = lines.subList(0, most).toMutableList()
        kept[most - 1] = clipText("${kept[most - 1]} ${lines[most]}\u2026", width)
        return WrappedLines(kept, cut = true)
    }

    fun nodeSize(node: DiagramNode): Size2D {
        val room = ROOM[node.shape] ?: ShapeRoom(148.0, 52.0, 220.0)
        if (node.shape == DiagramNodeShape.LANE) {
            return Size2D(node.w ?: room.w, node.h ?: room.h)
        }
        fun heightAt(w: Double): Double {
            val inner = textRoom(node.shape, w, 1000.0)
            val lines = wrapText(node.text, max(inner.w, FONT_SIZE)).size
            val words = lines * LINE_HEIGHT
            val h = if (node.shape == DiagramNodeShape.DECISION) {
                words / 0.52
            } else {
                words + (1000.0 - inner.h)
            }
            return max(room.h, ceil(h / 2.0) * 2.0)
        }
        var w = node.w ?: room.w
        if (node.w == null) {
            val word = longestWord(node.text)
            var least = room.w
            while (least < room.max && textRoom(node.shape, least, 1000.0).w < word) least += 2.0
            w = least
            if (node.shape == DiagramNodeShape.TEXT) {
                val longest = node.text.split('\n').maxOfOrNull { textWidth(it) } ?: 0.0
                w = min(room.max, max(room.w, ceil(longest / 2.0) * 2.0 + 4.0))
            } else {
                while (w < room.max && heightAt(w) > room.h) w = min(room.max, w + 12.0)
                while (w - 12.0 >= least && heightAt(w - 12.0) == heightAt(w)) w -= 12.0
            }
        }
        return Size2D(w, node.h ?: heightAt(w))
    }
}
