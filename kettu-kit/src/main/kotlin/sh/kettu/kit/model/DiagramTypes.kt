package sh.kettu.kit.model

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlin.math.min

/**
 * Limits enforced when reading untrusted `diagram.json` payloads, aligned with desktop `format.ts`.
 */
object DiagramLimits {
    const val FILE_NAME: String = "diagram.json"
    const val FILE: Int = 1_000_000
    const val PAGES: Int = 30
    const val NODES: Int = 300
    const val EDGES: Int = 600
    const val ALL_NODES: Int = 1500
    const val ALL_EDGES: Int = 3000
    const val ID: Int = 64
    const val TITLE: Int = 200
    const val NAME: Int = 120
    const val TEXT: Int = 400
    const val NOTE: Int = 2000
    const val LABEL: Int = 120
    const val PLACE: Double = 200_000.0
    const val MIN_SIZE: Double = 16.0
    const val SIZE: Double = 100_000.0
}

enum class DiagramNodeShape(val rawValue: String) {
    STEP("step"),
    DECISION("decision"),
    START_END("start-end"),
    DATA("data"),
    TEXT("text"),
    NOTE("note"),
    LANE("lane");

    companion object {
        fun fromRawOrNull(raw: String?): DiagramNodeShape? {
            if (raw.isNullOrEmpty()) return null
            return entries.firstOrNull { it.rawValue == raw }
        }
    }
}

enum class DiagramColor(val rawValue: String) {
    GRAY("gray"),
    BLUE("blue"),
    GREEN("green"),
    AMBER("amber"),
    RED("red"),
    VIOLET("violet");

    companion object {
        fun fromRawOrNull(raw: String?): DiagramColor? {
            if (raw.isNullOrEmpty()) return null
            return entries.firstOrNull { it.rawValue == raw }
        }
    }
}

enum class DiagramDirection(val rawValue: String) {
    RIGHT("right"),
    DOWN("down"),
    LEFT("left"),
    UP("up");

    companion object {
        fun fromRawOrNull(raw: String?): DiagramDirection? {
            if (raw.isNullOrEmpty()) return null
            return entries.firstOrNull { it.rawValue == raw }
        }
    }
}

enum class DiagramEdgeRoute(val rawValue: String) {
    ELBOW("elbow"),
    CURVE("curve"),
    LINE("line");

    companion object {
        fun fromRawOrNull(raw: String?): DiagramEdgeRoute? {
            if (raw.isNullOrEmpty()) return null
            return entries.firstOrNull { it.rawValue == raw }
        }
    }
}

enum class DiagramEdgeArrow(val rawValue: String) {
    END("end"),
    BOTH("both"),
    NONE("none");

    companion object {
        fun fromRawOrNull(raw: String?): DiagramEdgeArrow? {
            if (raw.isNullOrEmpty()) return null
            return entries.firstOrNull { it.rawValue == raw }
        }
    }
}

enum class DiagramSide(val rawValue: String) {
    TOP("top"),
    RIGHT("right"),
    BOTTOM("bottom"),
    LEFT("left");

    companion object {
        fun fromRawOrNull(raw: String?): DiagramSide? {
            if (raw.isNullOrEmpty()) return null
            return entries.firstOrNull { it.rawValue == raw }
        }
    }
}

data class DiagramPoint(val x: Double, val y: Double)

data class DiagramBox(
    val x: Double,
    val y: Double,
    val w: Double,
    val h: Double,
) {
    val right: Double get() = x + w
    val bottom: Double get() = y + h

    fun intersects(other: DiagramBox): Boolean =
        x <= other.x + other.w && other.x <= x + w && y <= other.y + other.h && other.y <= y + h

    fun strictlyIntersects(other: DiagramBox): Boolean =
        x < other.x + other.w && other.x < x + w && y < other.y + other.h && other.y < y + h
}

data class DiagramNode(
    val id: String,
    val shape: DiagramNodeShape,
    val text: String,
    val color: DiagramColor? = null,
    val lane: String? = null,
    val x: Double? = null,
    val y: Double? = null,
    val w: Double? = null,
    val h: Double? = null,
) {
    val isPlaced: Boolean
        get() = x != null && y != null && w != null && h != null
}

data class PlacedDiagramNode(
    val id: String,
    val shape: DiagramNodeShape,
    val text: String,
    val color: DiagramColor? = null,
    val lane: String? = null,
    val x: Double,
    val y: Double,
    val w: Double,
    val h: Double,
) {
    val box: DiagramBox get() = DiagramBox(x, y, w, h)
}

data class DiagramEdge(
    val from: String,
    val to: String,
    val text: String? = null,
    val route: DiagramEdgeRoute? = null,
    val dashed: Boolean = false,
    val arrow: DiagramEdgeArrow? = null,
    val color: DiagramColor? = null,
    val fromSide: DiagramSide? = null,
    val toSide: DiagramSide? = null,
)

data class DiagramPage(
    val id: String,
    val name: String,
    val direction: DiagramDirection? = null,
    val nodes: List<DiagramNode> = emptyList(),
    val edges: List<DiagramEdge> = emptyList(),
)

data class PlacedDiagramPage(
    val id: String,
    val name: String,
    val direction: DiagramDirection? = null,
    val nodes: List<PlacedDiagramNode>,
    val edges: List<DiagramEdge>,
)

/** Theme colors for rendering a diagram natively, matching desktop `palette.ts`. */
data class DiagramColorSwatch(val fillArgb: Long, val lineArgb: Long)

data class DiagramPalette(
    val groundArgb: Long,
    val textArgb: Long,
    val mutedArgb: Long,
    val fillArgb: Long,
    val lineArgb: Long,
    val edgeArgb: Long,
    val laneArgb: Long,
    val laneLineArgb: Long,
    val dotArgb: Long,
    val colors: Map<DiagramColor, DiagramColorSwatch>,
) {
    fun swatch(color: DiagramColor?): DiagramColorSwatch? = color?.let { colors[it] }

    companion object {
        val LIGHT: DiagramPalette = DiagramPalette(
            groundArgb = 0xFFFFFFFFL,
            textArgb = 0xFF383838L,
            mutedArgb = 0xFF5C5C5CL,
            fillArgb = 0xFFFFFFFFL,
            lineArgb = 0xFFB9BBC0L,
            edgeArgb = 0xFF85888FL,
            laneArgb = 0xFFFAFAFBL,
            laneLineArgb = 0xFFE0E1E4L,
            dotArgb = 0x16000000L,
            colors = mapOf(
                DiagramColor.GRAY to DiagramColorSwatch(0xFFF1F2F4L, 0xFFA4A8B0L),
                DiagramColor.BLUE to DiagramColorSwatch(0xFFE8EFFBL, 0xFF7FA5E6L),
                DiagramColor.GREEN to DiagramColorSwatch(0xFFE6F2EBL, 0xFF74B494L),
                DiagramColor.AMBER to DiagramColorSwatch(0xFFFAF1DDL, 0xFFD3A94CL),
                DiagramColor.RED to DiagramColorSwatch(0xFFF9E9E6L, 0xFFD98C80L),
                DiagramColor.VIOLET to DiagramColorSwatch(0xFFF0EBFAL, 0xFFA78FDDL),
            ),
        )

        val DARK: DiagramPalette = DiagramPalette(
            groundArgb = 0xFF141416L,
            textArgb = 0xFFD0D0D0L,
            mutedArgb = 0xFFABABADL,
            fillArgb = 0xFF212124L,
            lineArgb = 0xFF56575CL,
            edgeArgb = 0xFF85868CL,
            laneArgb = 0xFF19191BL,
            laneLineArgb = 0xFF343539L,
            dotArgb = 0x1AFFFFFFL,
            colors = mapOf(
                DiagramColor.GRAY to DiagramColorSwatch(0xFF2B2C30L, 0xFF6C6F77L),
                DiagramColor.BLUE to DiagramColorSwatch(0xFF1D2A40L, 0xFF4F78BDL),
                DiagramColor.GREEN to DiagramColorSwatch(0xFF1B3126L, 0xFF458A67L),
                DiagramColor.AMBER to DiagramColorSwatch(0xFF352B17L, 0xFF957431L),
                DiagramColor.RED to DiagramColorSwatch(0xFF3A2320L, 0xFFA85D52L),
                DiagramColor.VIOLET to DiagramColorSwatch(0xFF2B2440L, 0xFF7A62B5L),
            ),
        )
    }
}

/** Unique edge key matching desktop `edgeKeys()`: `from>to#n`. */
fun diagramEdgeKeys(edges: List<DiagramEdge>): List<String> {
    val seen = HashMap<String, Int>(edges.size)
    return edges.map { edge ->
        val ends = "${edge.from}>${edge.to}"
        val n = seen[ends] ?: 0
        seen[ends] = n + 1
        "$ends#$n"
    }
}

/** Strips forbidden control / bidi-override characters, normalizes line endings, and repairs unpaired surrogates. */
fun cleanDiagramText(text: String): String {
    if (text.isEmpty()) return ""
    val sb = StringBuilder(text.length)
    var i = 0
    val len = text.length
    while (i < len) {
        val ch = text[i]
        when {
            ch == '\r' -> {
                sb.append('\n')
                if (i + 1 < len && text[i + 1] == '\n') i++
            }
            ch == '\t' -> sb.append(' ')
            Character.isHighSurrogate(ch) -> {
                if (i + 1 < len && Character.isLowSurrogate(text[i + 1])) {
                    sb.append(ch)
                    sb.append(text[i + 1])
                    i++
                } else {
                    sb.append('\uFFFD')
                }
            }
            Character.isLowSurrogate(ch) -> sb.append('\uFFFD')
            isForbiddenDiagramChar(ch) -> Unit
            else -> sb.append(ch)
        }
        i++
    }
    return sb.toString()
}

private fun isForbiddenDiagramChar(ch: Char): Boolean {
    val code = ch.code
    return (code in 0x0000..0x0008) ||
        (code in 0x000B..0x001F) ||
        code == 0x007F ||
        (code in 0x202A..0x202E) ||
        (code in 0x2066..0x2069) ||
        code == 0xFFFE ||
        code == 0xFFFF
}

internal fun truncateCodePoints(text: String, maxCodePoints: Int): String {
    if (maxCodePoints <= 0) return ""
    if (text.length <= maxCodePoints) return text
    var count = 0
    var i = 0
    val len = text.length
    while (i < len && count < maxCodePoints) {
        val cp = Character.codePointAt(text, i)
        i += Character.charCount(cp)
        count++
    }
    return if (i < len) text.substring(0, i) else text
}

/**
 * Multi-page diagram document (`diagram.json`).
 * Use [parseLenient] for untrusted agent payloads so malformed entries, out-of-range coordinates,
 * dangling edges, unknown shapes/colors, and over-limit lists degrade safely without crashing.
 */
data class Diagram(
    val title: String? = null,
    val pages: List<DiagramPage>,
) {
    companion object {
        /**
         * Parses untrusted `diagram.json` text into a sanitized [Diagram], drawing as much valid
         * content as possible while respecting [DiagramLimits]. Returns `null` only when the file
         * exceeds [DiagramLimits.FILE], is not valid JSON, or contains no usable pages.
         */
        fun parseLenient(jsonText: String): Diagram? {
            if (jsonText.isEmpty() || jsonText.length > DiagramLimits.FILE) return null
            val root = runCatching { ModelJson.parseToJsonElement(jsonText) }.getOrNull() as? JsonObject
                ?: return null
            val rawPages = root["pages"] as? JsonArray ?: return null
            if (rawPages.isEmpty()) return null

            val title = root.stringField("title")
                ?.let { truncateCodePoints(cleanDiagramText(it), DiagramLimits.TITLE) }
                ?.takeIf { it.isNotBlank() }

            val pages = ArrayList<DiagramPage>(min(rawPages.size, DiagramLimits.PAGES))
            val usedPageIds = HashSet<String>()
            var totalNodes = 0
            var totalEdges = 0

            for (rawEl in rawPages) {
                if (pages.size >= DiagramLimits.PAGES) break
                val pageObj = rawEl as? JsonObject ?: continue
                val pageNumber = pages.size + 1

                val rawId = pageObj.stringField("id")
                    ?.let { truncateCodePoints(cleanDiagramText(it).trim(), DiagramLimits.ID) }
                    ?.takeIf { it.isNotEmpty() }
                var pageId = rawId ?: "page-$pageNumber"
                if (pageId in usedPageIds) {
                    var suffix = 2
                    while ("$pageId-$suffix" in usedPageIds) suffix++
                    pageId = "$pageId-$suffix"
                }
                usedPageIds.add(pageId)

                val pageName = pageObj.stringField("name")
                    ?.let { truncateCodePoints(cleanDiagramText(it), DiagramLimits.NAME) }
                    ?.takeIf { it.isNotBlank() }
                    ?: "Page $pageNumber"

                val direction = DiagramDirection.fromRawOrNull(pageObj.stringField("direction"))

                val rawNodes = pageObj["nodes"] as? JsonArray
                val remainingNodes = (DiagramLimits.ALL_NODES - totalNodes).coerceAtLeast(0)
                val nodeLimit = min(DiagramLimits.NODES, remainingNodes)
                val parsedNodes = ArrayList<DiagramNode>()
                val nodeShapes = LinkedHashMap<String, DiagramNodeShape>()

                if (rawNodes != null && nodeLimit > 0) {
                    for (nodeEl in rawNodes) {
                        if (parsedNodes.size >= nodeLimit) break
                        val nodeObj = nodeEl as? JsonObject ?: continue
                        val id = nodeObj.stringField("id")
                            ?.let { truncateCodePoints(cleanDiagramText(it).trim(), DiagramLimits.ID) }
                            ?.takeIf { it.isNotEmpty() }
                            ?: continue
                        if (id in nodeShapes) continue

                        val shape = DiagramNodeShape.fromRawOrNull(nodeObj.stringField("shape"))
                            ?: DiagramNodeShape.STEP
                        val maxChars = if (shape == DiagramNodeShape.NOTE) DiagramLimits.NOTE else DiagramLimits.TEXT
                        val text = nodeObj.stringField("text")
                            ?.let { truncateCodePoints(cleanDiagramText(it), maxChars) }
                            ?: ""
                        val color = DiagramColor.fromRawOrNull(nodeObj.stringField("color"))
                        val rawLane = nodeObj.stringField("lane")
                            ?.let { truncateCodePoints(cleanDiagramText(it).trim(), DiagramLimits.ID) }
                            ?.takeIf { it.isNotEmpty() }

                        val rawX = nodeObj.finiteNumber("x")?.takeIf { it in -DiagramLimits.PLACE..DiagramLimits.PLACE }
                        val rawY = nodeObj.finiteNumber("y")?.takeIf { it in -DiagramLimits.PLACE..DiagramLimits.PLACE }
                        val (x, y) = if (rawX != null && rawY != null) rawX to rawY else null to null
                        val w = nodeObj.finiteNumber("w")?.takeIf { it in DiagramLimits.MIN_SIZE..DiagramLimits.SIZE }
                        val h = nodeObj.finiteNumber("h")?.takeIf { it in DiagramLimits.MIN_SIZE..DiagramLimits.SIZE }

                        nodeShapes[id] = shape
                        parsedNodes.add(
                            DiagramNode(
                                id = id,
                                shape = shape,
                                text = text,
                                color = color,
                                lane = rawLane,
                                x = x,
                                y = y,
                                w = w,
                                h = h,
                            ),
                        )
                    }
                }

                // Resolve lane references: lanes cannot stand inside lanes, and missing/non-lane refs are dropped.
                val sanitizedNodes = parsedNodes.map { node ->
                    val validLane = if (node.shape == DiagramNodeShape.LANE) {
                        null
                    } else {
                        node.lane?.takeIf { nodeShapes[it] == DiagramNodeShape.LANE }
                    }
                    if (validLane == node.lane) node else node.copy(lane = validLane)
                }
                totalNodes += sanitizedNodes.size

                val rawEdges = pageObj["edges"] as? JsonArray
                val remainingEdges = (DiagramLimits.ALL_EDGES - totalEdges).coerceAtLeast(0)
                val edgeLimit = min(DiagramLimits.EDGES, remainingEdges)
                val sanitizedEdges = ArrayList<DiagramEdge>()

                if (rawEdges != null && edgeLimit > 0 && nodeShapes.isNotEmpty()) {
                    for (edgeEl in rawEdges) {
                        if (sanitizedEdges.size >= edgeLimit) break
                        val edgeObj = edgeEl as? JsonObject ?: continue
                        val from = edgeObj.stringField("from")
                            ?.let { truncateCodePoints(cleanDiagramText(it).trim(), DiagramLimits.ID) }
                            ?: continue
                        val to = edgeObj.stringField("to")
                            ?.let { truncateCodePoints(cleanDiagramText(it).trim(), DiagramLimits.ID) }
                            ?: continue
                        if (from !in nodeShapes || to !in nodeShapes) continue

                        val edgeText = edgeObj.stringField("text")
                            ?.let { truncateCodePoints(cleanDiagramText(it), DiagramLimits.LABEL) }
                            ?.takeIf { it.isNotBlank() }
                        val route = DiagramEdgeRoute.fromRawOrNull(edgeObj.stringField("route"))
                        val dashed = (edgeObj["dashed"] as? JsonPrimitive)?.booleanOrNull == true
                        val arrow = DiagramEdgeArrow.fromRawOrNull(edgeObj.stringField("arrow"))
                        val color = DiagramColor.fromRawOrNull(edgeObj.stringField("color"))
                        val fromSide = DiagramSide.fromRawOrNull(edgeObj.stringField("fromSide"))
                        val toSide = DiagramSide.fromRawOrNull(edgeObj.stringField("toSide"))

                        sanitizedEdges.add(
                            DiagramEdge(
                                from = from,
                                to = to,
                                text = edgeText,
                                route = route,
                                dashed = dashed,
                                arrow = arrow,
                                color = color,
                                fromSide = fromSide,
                                toSide = toSide,
                            ),
                        )
                    }
                }
                totalEdges += sanitizedEdges.size

                pages.add(
                    DiagramPage(
                        id = pageId,
                        name = pageName,
                        direction = direction,
                        nodes = sanitizedNodes,
                        edges = sanitizedEdges,
                    ),
                )
            }

            if (pages.isEmpty()) return null
            return Diagram(title = title, pages = pages)
        }

        private fun JsonObject.stringField(key: String): String? {
            val prim = this[key] as? JsonPrimitive ?: return null
            return if (prim.isString) prim.content else null
        }

        private fun JsonObject.finiteNumber(key: String): Double? {
            val prim = this[key] as? JsonPrimitive ?: return null
            if (prim.isString) return null
            val v = prim.doubleOrNull ?: return null
            return if (v.isFinite()) v else null
        }
    }
}
