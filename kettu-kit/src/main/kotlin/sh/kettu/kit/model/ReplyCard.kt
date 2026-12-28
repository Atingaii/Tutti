package sh.kettu.kit.model

/**
 * A card an agent draws in its reply: a fenced `ui <card>` block that holds settings, one per line,
 * and then a Markdown table. The app shows it as its title over that table.
 *
 * The rules are the desktop's, and `reply-cards.json` in the tests holds what it makes of each
 * sample, so a change there comes here with a new file. Models say one thing in several ways, so
 * what they usually write is taken as well: a task list for steps, a table without its outer pipes,
 * a header left out, "(recommended)" on an option.
 */
class ReplyCard private constructor(
    /** A built-in card's name, or `<author>/<card>` for one from the Marketplace. */
    val type: String,
    /** The settings, by lower-case name. */
    val settings: Map<String, String>,
    /** The names of the table's columns; null until the header row is whole. */
    val head: List<String>?,
    /** Rows of the table. A row counts once its line is whole, so half a row never shows. */
    val rows: List<List<String>>,
    /** What `code`, `draft` and `app` carry as it is. */
    val raw: String?,
    /** The lines of a finished block that no table could be read from. */
    val text: List<String>?,
    /** Whether the card's fence has closed or the reply has finished streaming. */
    val done: Boolean = true,
) {
    /** A single row of a `gallery` card: its file path/URL, caption, and joined trailing columns. */
    data class GalleryItem(
        val path: String,
        val caption: String,
        val detail: String,
    )

    /** The card's title setting, if present and non-empty. */
    val title: String? get() = settings["title"]?.takeIf { it.isNotEmpty() }

    /** What the card adds under its table. */
    val note: String? get() = settings["note"]?.takeIf { it.isNotEmpty() }

    /**
     * Structured image rows of a `gallery` card; empty for every other card type.
     * Unwraps Markdown image/link destinations and surrounding backticks from the file column.
     */
    fun galleryItems(): List<GalleryItem> {
        if (type != "gallery" || rows.isEmpty()) return emptyList()
        return buildList(rows.size) {
            for (row in rows) {
                val path = extractGalleryPath(row.getOrNull(0).orEmpty())
                if (path.isEmpty()) continue
                val caption = row.getOrNull(1)?.trim().orEmpty()
                val detail = row.drop(2)
                    .map { it.trim() }
                    .filter { it.isNotEmpty() }
                    .joinToString(" · ")
                add(GalleryItem(path = path, caption = caption, detail = detail))
            }
        }
    }

    /**
     * The card as Markdown: its title over the table the agent wrote. [withNote] false leaves the
     * note out, for a view that sets it in small text of its own.
     */
    fun markdown(withNote: Boolean = true): String {
        val parts = mutableListOf<String>()
        settings["title"]?.takeIf { it.isNotEmpty() }?.let { parts += "**$it**" }
        if (type == "code" && !raw.isNullOrBlank()) {
            val file = settings["file"]?.takeIf { it.isNotEmpty() }?.let { "$it\n\n" }.orEmpty()
            val longest = TICKS.findAll(raw).maxOfOrNull { it.value.length } ?: 0
            val mark = "`".repeat(maxOf(3, longest + 1))
            parts += "$file$mark${settings["lang"].orEmpty()}\n${raw.trimStart('\n').trimEnd()}\n$mark"
            parts += rows.joinToString("\n") { row ->
                "${row[0]}. ${row.drop(1).filter { it.isNotEmpty() }.joinToString(" ")}"
            }
        } else if (type == "draft" && !raw.isNullOrBlank()) {
            val lines = listOf("to" to "To", "cc" to "Cc", "subject" to "Subject").mapNotNull { (key, label) ->
                settings[key]?.takeIf { it.isNotEmpty() }?.let { "$label: $it" }
            }
            if (lines.isNotEmpty()) parts += lines.joinToString("  \n")
            parts += raw.trim()
        } else if (text != null) {
            parts += text.joinToString("\n\n")
        } else {
            parts += table()
        }
        if (withNote) note?.let { parts += it }
        return parts.filter { it.isNotEmpty() }.joinToString("\n\n")
    }

    private fun table(): String {
        if (head == null || rows.isEmpty()) return ""
        if (head.all { it.isEmpty() }) {
            return rows.joinToString("\n") { row ->
                val box = when (row.getOrNull(1)) {
                    "done" -> "[x] "
                    "waiting" -> "[ ] "
                    else -> ""
                }
                "- $box${row[0]}"
            }
        }
        return (listOf(line(head), head.joinToString("|", "|", "|") { "---" }) + rows.map(::line)).joinToString("\n")
    }

    private fun line(cells: List<String>): String =
        cells.joinToString(" | ", "| ", " |") { cell -> BARE_PIPE.replace(cell) { "\\|" } }

    companion object {
        /** The fence's language, as in "```ui chart". */
        const val LANGUAGE = "ui"

        /** The card a fence names after `ui`, as in "ui chart" or "ui someone/gantt"; `table` for none. */
        fun nameOf(meta: String): String = NAME.find(meta)?.groupValues?.get(1)?.lowercase() ?: "table"

        /**
         * Returns the normalized card type if [fenceInfo] (the text after opening backticks/tildes)
         * opens a `ui` reply card fence, or null for ordinary code fences.
         */
        fun cardTypeForFenceInfo(fenceInfo: String): String? {
            val trimmed = fenceInfo.trim()
            if (trimmed.isEmpty()) return null
            var firstEnd = 0
            while (firstEnd < trimmed.length && !trimmed[firstEnd].isWhitespace()) firstEnd++
            val firstWord = trimmed.substring(0, firstEnd)
            if (!firstWord.equals(LANGUAGE, ignoreCase = true)) return null
            return nameOf(trimmed.substring(firstEnd).trimStart())
        }

        /** Reads the block of the card [name], as [nameOf] gives it. */
        fun parse(name: String, source: String, done: Boolean): ReplyCard = Draft(name, done).read(source)

        /**
         * Extracts all [GalleryItem]s from top-level `ui gallery` fences in [markdown] in document
         * order, skipping cards nested inside ordinary fenced code blocks.
         */
        fun galleryItemsInMarkdown(markdown: String, streaming: Boolean = false): List<GalleryItem> {
            val normalized = if ('\r' in markdown) {
                markdown.replace("\r\n", "\n").replace('\r', '\n')
            } else {
                markdown
            }
            if (!MAY_HOLD.containsMatchIn(normalized)) return emptyList()
            val out = mutableListOf<GalleryItem>()
            for (fence in fences(normalized.split('\n'))) {
                if (nameOf(fence.meta) != "gallery") continue
                val card = parse("gallery", fence.source, done = fence.closed || !streaming)
                out.addAll(card.galleryItems())
            }
            return out
        }

        /**
         * A reply with its cards as plain Markdown, for a copy or an export; the text itself when it
         * holds none.
         */
        fun plain(markdown: String): String {
            if (!MAY_HOLD.containsMatchIn(markdown)) return markdown
            val lines = markdown.split('\n').toMutableList()
            for (fence in fences(lines).asReversed()) {
                val card = parse(nameOf(fence.meta), fence.source, done = true).markdown()
                repeat(fence.end - fence.start) { lines.removeAt(fence.start) }
                lines.add(fence.start, card)
            }
            return lines.joinToString("\n")
        }

        /** The words after `ui` on the first line, the block, and the lines it takes with its marks. */
        private class Fence(
            val meta: String,
            val source: String,
            val start: Int,
            val end: Int,
            val closed: Boolean,
        )

        /** The cards' fences in order; other fences are passed over, so a card shown as code stays code. */
        private fun fences(lines: List<String>): List<Fence> {
            val found = mutableListOf<Fence>()
            var index = 0
            while (index < lines.size) {
                val mark = FENCE.find(lines[index])?.groupValues?.get(1)
                if (mark == null) {
                    index++
                    continue
                }
                var end = index + 1
                while (end < lines.size && !closes(lines[end], mark)) end++
                val closed = end < lines.size
                OPENS.find(lines[index])?.let { card ->
                    found += Fence(
                        meta = card.groupValues[2].trim(),
                        source = lines.subList(index + 1, end).joinToString("\n"),
                        start = index,
                        end = minOf(lines.size, end + 1),
                        closed = closed,
                    )
                }
                index = end + 1
            }
            return found
        }

        private fun extractGalleryPath(raw: String): String {
            var value = raw.trim().trim('`').trim()
            if (value.isEmpty()) return ""
            unwrapMarkdownDestination(value)?.let { value = it }
            if (value.startsWith('<') && value.endsWith('>') && value.length >= 2) {
                value = value.substring(1, value.length - 1).trim()
            }
            return value.trim('`').trim()
        }

        /**
         * Unwraps a cell written as `![alt](dest)` or `[label](dest)` (including `<dest with spaces>`
         * and optional trailing `"title"` / `'title'`) into its destination string, or null if not a
         * Markdown image/link wrapper.
         */
        private fun unwrapMarkdownDestination(value: String): String? {
            if (!value.endsWith(')')) return null
            val labelStart = when {
                value.startsWith("![") -> 2
                value.startsWith("[") -> 1
                else -> return null
            }
            var depth = 1
            var i = labelStart
            while (i < value.length && depth > 0) {
                when (value[i]) {
                    '\\' -> i += 2
                    '[' -> {
                        depth++
                        i++
                    }
                    ']' -> {
                        depth--
                        i++
                    }
                    else -> i++
                }
            }
            if (depth != 0 || i >= value.length || value[i] != '(') return null
            val inner = value.substring(i + 1, value.length - 1).trim()
            if (inner.isEmpty()) return ""
            if (inner.startsWith('<')) {
                val closeAngle = inner.indexOf('>', startIndex = 1)
                if (closeAngle < 0) return null
                val trailing = inner.substring(closeAngle + 1)
                if (trailing.isNotEmpty() && !trailing.first().isWhitespace()) return null
                return inner.substring(1, closeAngle).trim()
            }
            val quoteIdx = inner.indexOfFirst { it == '"' || it == '\'' }
            return if (quoteIdx > 0 && inner[quoteIdx - 1].isWhitespace()) {
                inner.substring(0, quoteIdx).trimEnd()
            } else {
                inner
            }
        }

        private fun closes(line: String, mark: String): Boolean {
            val body = line.trimStart(' ')
            if (line.length - body.length > 3) return false
            val after = body.trimStart(mark[0])
            return body.length - after.length >= mark.length && after.all { it == ' ' || it == '\t' }
        }

        /** The cards Kettu draws itself. */
        private val KINDS = setOf(
            "stats", "chart", "usage", "points", "compare", "checks", "steps", "facts", "table", "links",
            "files", "gallery", "code", "timeline", "choice", "ask", "form", "todo", "draft", "app",
        )

        /** Names a block may give that belong to one of the built-in cards, with the chart's kind. */
        private val ALIASES: Map<String, Pair<String, String?>> = mapOf(
            "stat" to ("stats" to null), "metric" to ("stats" to null), "metrics" to ("stats" to null),
            "bar" to ("chart" to "bar"), "column" to ("chart" to "column"), "line" to ("chart" to "line"),
            "area" to ("chart" to "area"), "stacked" to ("chart" to "stacked"), "share" to ("chart" to "share"),
            "pie" to ("chart" to "share"), "donut" to ("chart" to "share"), "scatter" to ("chart" to "scatter"),
            "link" to ("links" to null), "file" to ("files" to null), "fact" to ("facts" to null),
            "point" to ("points" to null), "step" to ("steps" to null), "check" to ("checks" to null),
            "question" to ("ask" to null), "questions" to ("ask" to null), "schedule" to ("timeline" to null),
            "agenda" to ("timeline" to null),
        )

        // The patterns of a block's lines. `\z` is the very end, which `$` is not, and letters and
        // digits are spelled out, since `\w` and `\d` take more on a phone than on the JVM.
        private val MAY_HOLD = Regex("""(?im)(?:`{3}|~{3})[ \t]*ui(?:[ \t]|$)""")
        private val FENCE = Regex("""^ {0,3}(`{3,}|~{3,})""")
        private val OPENS = Regex("""(?i)^ {0,3}(`{3,}|~{3,})[ \t]*ui(?:[ \t]+(.*))?\z""")
        private val NAME = Regex("""^\s*@?([A-Za-z0-9_-]+(?:/[A-Za-z0-9_.-]+)?)""")
        private val SETTING = Regex("""(?i)^([a-z]+):\s*(.*)\z""")
        private val STARTS_SETTING = Regex("""(?i)^[a-z]+:""")

        /** The settings of the cards that carry text as it is, which ends them at the first other line. */
        private val RAW_SETTING =
            Regex("""(?i)^(title|file|lang|language|note|to|cc|subject|kind|submit|tone|height|src):\s*(.*)\z""")
        private val RULE_ROW = Regex("""^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*\z""")
        private val OUTER_PIPE = Regex("""^\s*\|""")
        private val INNER_PIPE = Regex("""\s\|\s""")
        private val OUTER_PIPES = Regex("""^\||(?<!\\)\|\z""")
        private val BARE_PIPE = Regex("""(?<!\\)\|""")
        private val LEADING_BULLET = Regex("""^[-*]\s+(?=[^|]*\s\|)""")
        private val ITEM = Regex("""^\s*(?:[-*]|[0-9]+\.)\s+(?:\[([ xX~-])\]\s*)?(.+)\z""")
        private val UNDER_WAY = Regex("""中\z|^正在|ing(?![A-Za-z0-9_])""")
        private val BLANK_OR_RULE = Regex("""^(?:-{3,})?\s*\z""")
        private val ONLY_TICKS = Regex("""^`+\z""")
        private val FENCE_HEAD = Regex("""^(?:-{3,}|\s*```[A-Za-z0-9_]*)\s*\n""")
        private val FENCE_TAIL = Regex("""\n\s*```\s*\z""")
        private val TICKS = Regex("`+")
        private val NUMBER = Regex("""^([0-9]+)[.、)]\s*\S""")
        private val NUMBER_MARK = Regex("""^[0-9]+[.、)]\s*""")
        private val SAID = Regex("""^(.{1,24}?)[：:]\s*(.+)\z""")
        private val RECOMMENDED =
            Regex("""(?i)\s*[（(]\s*(?:推荐|建议|首选|おすすめ|추천|recommended)\s*[)）]\s*\z""")
        private val SAYS_RECOMMENDED = Regex("""^(?:我(?:的)?|最)?(?:推荐|建议)[：:，,]\s*""")
        private val MARKS_POINT = Regex("line|area|column")
        private val NOTED = Regex("""^(.+?)\s*[（(](.+?)[)）]\z""")
        private val QUOTED = Regex("^\"([^\"]*)\"\\z")

        private fun unquoted(value: String): String =
            value.trim().let { QUOTED.find(it)?.groupValues?.get(1) ?: it }

        /** The cells of a row, split at the pipes that are not escaped. */
        private fun cellsOf(line: String): MutableList<String> =
            LEADING_BULLET.replace(line.trim(), "")
                .let { OUTER_PIPES.replace(it, "") }
                .split(BARE_PIPE)
                .mapTo(mutableListOf()) { it.trim().replace("\\|", "|") }

        /** A block as it is read, line by line. */
        private class Draft(name: String, private val done: Boolean) {
            private val alias = if (name in KINDS || '/' in name) null else ALIASES[name]
            private val type = alias?.first ?: name
            private val set = mutableMapOf<String, String>().apply { alias?.second?.let { put("kind", it) } }
            private var head: MutableList<String>? = null
            private val rows = mutableListOf<MutableList<String>>()
            private var raw: String? = null

            fun read(source: String): ReplyCard {
                var lines = source.replace("\r\n", "\n").replace('\r', '\n').removeSuffix("\n").split('\n')
                if (type == "code" || type == "draft" || type == "app") lines = readRaw(lines)
                readLines(lines)
                val text = if (done && rows.isEmpty() && raw.isNullOrBlank() && "images" !in set) {
                    lines.filter { it.isNotBlank() && !SETTING.containsMatchIn(it) }
                } else {
                    null
                }
                settle()
                return ReplyCard(type, set, head, rows, raw, text, done)
            }

            /** Takes the settings and the text of a card that carries text; gives back the notes after code. */
            private fun readRaw(all: List<String>): List<String> {
                var lines = all
                var at = 0
                while (at < lines.size) {
                    val (key, value) = RAW_SETTING.find(lines[at])?.destructured ?: break
                    if (done || at < lines.lastIndex || key.equals("title", ignoreCase = true)) {
                        set[key.lowercase()] = unquoted(value)
                    }
                    at++
                }
                if (at < lines.size && BLANK_OR_RULE.containsMatchIn(lines[at])) {
                    at++
                } else if (!done && at >= lines.lastIndex) {
                    // The line being written may still turn out to be a setting.
                    at = lines.size
                }
                if (!done && lines.isNotEmpty() && ONLY_TICKS.containsMatchIn(lines.last())) lines = lines.dropLast(1)
                at = minOf(at, lines.size)
                val notes = if (type == "code") {
                    (at until lines.size).firstOrNull { lines[it].startsWith("|") }
                } else {
                    null
                }
                raw = lines.subList(at, notes ?: lines.size).joinToString("\n")
                    .let { FENCE_HEAD.replace(it, "") }
                    .let { FENCE_TAIL.replace(it, "") }
                return if (notes == null) emptyList() else lines.drop(notes)
            }

            private fun readLines(lines: List<String>) {
                // Whether the header is one the model wrote, rather than one put in for a list.
                var written = false
                lines.forEachIndexed { index, line ->
                    val partial = !done && index == lines.lastIndex
                    val isRow = OUTER_PIPE.containsMatchIn(line) ||
                        (INNER_PIPE.containsMatchIn(line) && (head != null || !STARTS_SETTING.containsMatchIn(line)))
                    if (isRow) {
                        if (partial || RULE_ROW.containsMatchIn(line)) return@forEachIndexed
                        val cells = cellsOf(line)
                        if (head != null) {
                            rows += cells
                        } else {
                            head = cells
                            written = true
                        }
                        return@forEachIndexed
                    }
                    val item = if (written) null else ITEM.find(line)
                    if (item != null) {
                        if (partial) return@forEachIndexed
                        val box = item.groups[1]?.value
                        val text = item.groupValues[2]
                        if (head == null) head = mutableListOf("", "")
                        val state = when {
                            box.equals("x", ignoreCase = true) -> "done"
                            UNDER_WAY.containsMatchIn(text) -> "running"
                            box != null -> "waiting"
                            else -> ""
                        }
                        rows += mutableListOf(text, state)
                        return@forEachIndexed
                    }
                    val (name, value) = SETTING.find(line)?.destructured ?: return@forEachIndexed
                    val key = name.lowercase()
                    // A form's results are worked out on the computer.
                    if (key != "out" && (!partial || key == "title")) set[key] = unquoted(value)
                }
            }

            /** Brings the usual ways to say one thing to one. */
            private fun settle() {
                val numbered = rows.withIndex().all { (index, row) ->
                    NUMBER.find(row[0])?.groupValues?.get(1) == "${index + 1}"
                }
                if (type != "gallery" && rows.size > 1 && numbered) {
                    rows.forEach { it[0] = NUMBER_MARK.replace(it[0], "") }
                }
                if (type == "choice") {
                    if ("title" !in set) set["question"]?.let { set["title"] = it }
                    if (set["title"]?.isEmpty() == true) set.remove("title")
                    for (row in rows) {
                        if (row.drop(1).any { it.isNotEmpty() }) continue
                        val (name, why) = SAID.find(row[0])?.destructured ?: continue
                        row[0] = name
                        if (row.size > 1) row[1] = why else row += why
                    }
                    rows.filter { it.size > 1 && SAYS_RECOMMENDED.containsMatchIn(it[1]) }.singleOrNull()?.let { row ->
                        set.getOrPut("best") { row[0] }
                        row[1] = SAYS_RECOMMENDED.replace(row[1], "")
                    }
                    rows.firstOrNull { RECOMMENDED.containsMatchIn(it[0]) }?.let { row ->
                        row[0] = RECOMMENDED.replace(row[0], "")
                        set.getOrPut("best") { row[0] }
                    }
                }
                head?.takeIf { type == "compare" }?.let { names ->
                    val at = names.indexOfFirst { RECOMMENDED.containsMatchIn(it) }
                    if (at >= 0) {
                        names[at] = RECOMMENDED.replace(names[at], "")
                        set.getOrPut("best") { names[at] }
                    }
                }
                // One point of a line with a note in brackets is the point to mark.
                if (type == "chart" && "mark" !in set && MARKS_POINT.containsMatchIn(set["kind"].orEmpty())) {
                    rows.mapNotNull { row -> NOTED.find(row[0])?.let { row to it } }.singleOrNull()?.let { (row, match) ->
                        row[0] = match.groupValues[1]
                        set["mark"] = "${match.groupValues[1]}\t${match.groupValues[2]}"
                    }
                }
            }
        }
    }
}
