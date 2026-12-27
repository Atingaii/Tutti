package cn.sparkon.tutti.ui.common

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import java.util.Locale

/** Half-open UTF-16 range `[start, end)` inside an original string. */
internal data class TextMatchSpan(
    val start: Int,
    val end: Int,
)

/**
 * Lowers [text] one Unicode code point at a time while recording each output UTF-16 code unit's
 * originating `[origStart, origEnd)` UTF-16 slice in [text].
 *
 * Lowercasing can expand a single code point into multiple UTF-16 code units (for example,
 * `İ` U+0130 -> `i` + U+0307 outside Turkish/Azeri locales), so offsets into a lowercased copy
 * cannot be applied directly to the original text.
 */
private data class LoweredTextMap(
    val lowered: String,
    val origStarts: IntArray,
    val origEnds: IntArray,
)

private fun lowerWithOriginalOffsets(text: String, locale: Locale): LoweredTextMap {
    val lowered = StringBuilder(text.length)
    var capacity = text.length + 16
    var origStarts = IntArray(capacity)
    var origEnds = IntArray(capacity)
    var outLen = 0

    var i = 0
    while (i < text.length) {
        val cp = text.codePointAt(i)
        val count = Character.charCount(cp)
        val end = i + count
        val chunkLower = text.substring(i, end).lowercase(locale)
        val needed = outLen + chunkLower.length
        if (needed > capacity) {
            capacity = maxOf(needed, capacity * 2)
            origStarts = origStarts.copyOf(capacity)
            origEnds = origEnds.copyOf(capacity)
        }
        for (j in chunkLower.indices) {
            lowered.append(chunkLower[j])
            origStarts[outLen] = i
            origEnds[outLen] = end
            outLen++
        }
        i = end
    }

    return LoweredTextMap(
        lowered = lowered.toString(),
        origStarts = origStarts.copyOf(outLen),
        origEnds = origEnds.copyOf(outLen),
    )
}

private fun lowerByCodePoint(text: String, locale: Locale): String {
    val sb = StringBuilder(text.length)
    var i = 0
    while (i < text.length) {
        val cp = text.codePointAt(i)
        val count = Character.charCount(cp)
        sb.append(text.substring(i, i + count).lowercase(locale))
        i += count
    }
    return sb.toString()
}

/**
 * Finds all case-insensitive substring matches of [needles] in [text] and returns sorted,
 * non-overlapping half-open `[start, end)` ranges guaranteed to lie within `0..text.length`.
 */
internal fun findCaseInsensitiveMatchSpans(
    text: String,
    needles: List<String>,
    locale: Locale = Locale.ROOT,
): List<TextMatchSpan> {
    if (text.isEmpty() || needles.isEmpty()) return emptyList()
    val loweredNeedles = needles.mapNotNull { needle ->
        if (needle.isEmpty()) null else lowerByCodePoint(needle, locale).takeIf { it.isNotEmpty() }
    }
    if (loweredNeedles.isEmpty()) return emptyList()

    val mapped = lowerWithOriginalOffsets(text, locale)
    val hay = mapped.lowered
    if (hay.isEmpty()) return emptyList()

    val raw = ArrayList<TextMatchSpan>()
    for (needle in loweredNeedles) {
        var searchFrom = 0
        while (searchFrom < hay.length) {
            val idx = hay.indexOf(needle, searchFrom)
            if (idx < 0) break
            val lastIdx = idx + needle.length - 1
            if (idx < mapped.origStarts.size && lastIdx < mapped.origEnds.size) {
                val origStart = mapped.origStarts[idx].coerceIn(0, text.length)
                val origEnd = mapped.origEnds[lastIdx].coerceIn(origStart, text.length)
                if (origEnd > origStart) {
                    raw.add(TextMatchSpan(origStart, origEnd))
                }
            }
            searchFrom = idx + needle.length
        }
    }

    if (raw.size <= 1) return raw
    raw.sortWith(compareBy<TextMatchSpan> { it.start }.thenBy { it.end })
    val merged = ArrayList<TextMatchSpan>(raw.size)
    for (span in raw) {
        val prev = merged.lastOrNull()
        if (prev != null && span.start <= prev.end) {
            if (span.end > prev.end) {
                merged[merged.lastIndex] = TextMatchSpan(prev.start, span.end)
            }
        } else {
            merged.add(span)
        }
    }
    return merged
}

/**
 * Applies [style] to every case-insensitive occurrence of [needles] in the text currently
 * accumulated in this [AnnotatedString.Builder], using original UTF-16 offsets.
 */
internal fun AnnotatedString.Builder.addCaseInsensitiveMatchStyle(
    needles: List<String>,
    style: SpanStyle,
    locale: Locale = Locale.ROOT,
) {
    if (needles.isEmpty() || length == 0) return
    val plain = toAnnotatedString().text
    val spans = findCaseInsensitiveMatchSpans(plain, needles, locale)
    for (span in spans) {
        addStyle(style, span.start, span.end)
    }
}
