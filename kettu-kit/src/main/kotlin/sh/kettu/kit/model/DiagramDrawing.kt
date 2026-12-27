package sh.kettu.kit.model

import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Immutable precomputed drawing geometry for a single diagram page, matching desktop `drawing.ts`.
 * Every lane, node, edge, arrowhead, label, and bounding box is precomputed once off-frame so the
 * Compose canvas only culls and draws primitives during pan/zoom.
 */
object DiagramDrawing {
    enum class TextAnchor { MIDDLE, START }

    data class DrawnTextLine(
        val text: String,
        val x: Double,
        val y: Double,
    )

    data class DrawnNode(
        val node: PlacedDiagramNode,
        val lines: List<DrawnTextLine>,
        val anchor: TextAnchor,
        val cut: Boolean,
    ) {
        val bounds: DiagramBox get() = node.box
    }

    data class DrawnLaneTitlePart(
        val text: String,
        val x: Double,
        val y: Double,
        val turn: Int,
    )

    data class DrawnLane(
        val node: PlacedDiagramNode,
        val strip: DiagramBox,
        val title: List<DrawnLaneTitlePart>,
    ) {
        val bounds: DiagramBox get() = node.box
    }

    data class DrawnArrowHead(
        val tip: DiagramPoint,
        val leftWing: DiagramPoint,
        val rightWing: DiagramPoint,
    )

    data class DrawnEdge(
        val key: String,
        val edge: DiagramEdge,
        val points: List<DiagramPoint>,
        val curved: Boolean,
        val heads: List<DrawnArrowHead>,
        val label: DiagramRoutes.EdgeLabelBox?,
        val bounds: DiagramBox,
    )

    data class PageDrawing(
        val bounds: DiagramBox,
        val lanes: List<DrawnLane>,
        val nodes: List<DrawnNode>,
        val edges: List<DrawnEdge>,
        /** Lanes and nodes in deterministic human reading order for TalkBack traversal. */
        val readingOrder: List<PlacedDiagramNode>,
    )

    /** Builds arrowhead triangle coordinates matching desktop `head(tip, from)` (length 9, half-width 4.5). */
    fun arrowhead(tip: DiagramPoint, from: DiagramPoint): DrawnArrowHead {
        val rawLen = hypot(tip.x - from.x, tip.y - from.y)
        val length = if (rawLen > 0.0) rawLen else 1.0
        val ux = (tip.x - from.x) / length
        val uy = (tip.y - from.y) / length
        val backX = tip.x - ux * 9.0
        val backY = tip.y - uy * 9.0
        return DrawnArrowHead(
            tip = tip,
            leftWing = DiagramPoint(backX - uy * 4.5, backY + ux * 4.5),
            rightWing = DiagramPoint(backX + uy * 4.5, backY - ux * 4.5),
        )
    }

    fun drawNode(node: PlacedDiagramNode): DrawnNode {
        val (lines, cut) = DiagramMeasure.nodeLines(node.shape, node.text, node.w, node.h)
        val start = node.shape == DiagramNodeShape.NOTE || node.shape == DiagramNodeShape.TEXT
        val x = if (start) {
            node.x + (if (node.shape == DiagramNodeShape.NOTE) 12.0 else 0.0)
        } else {
            node.x + node.w / 2.0
        }
        val middle = node.y + node.h / 2.0 + (if (node.shape == DiagramNodeShape.DATA) DiagramPorts.DATA_RIM / 2.0 else 0.0)
        val first = middle - ((lines.size - 1) * DiagramMeasure.LINE_HEIGHT) / 2.0 + DiagramMeasure.FONT_SIZE * 0.35
        return DrawnNode(
            node = node,
            lines = lines.mapIndexed { i, text ->
                DrawnTextLine(text = text, x = x, y = first + i * DiagramMeasure.LINE_HEIGHT)
            },
            anchor = if (start) TextAnchor.START else TextAnchor.MIDDLE,
            cut = cut,
        )
    }

    fun drawLane(node: PlacedDiagramNode, direction: DiagramDirection): DrawnLane {
        val upright = direction == DiagramDirection.RIGHT || direction == DiagramDirection.LEFT
        val strip = if (upright) {
            DiagramBox(
                x = if (direction == DiagramDirection.RIGHT) node.x else node.x + node.w - DiagramMeasure.LANE_TITLE,
                y = node.y,
                w = DiagramMeasure.LANE_TITLE,
                h = node.h,
            )
        } else {
            DiagramBox(
                x = node.x,
                y = if (direction == DiagramDirection.DOWN) node.y else node.y + node.h - DiagramMeasure.LANE_TITLE,
                w = node.w,
                h = DiagramMeasure.LANE_TITLE,
            )
        }
        val cx = strip.x + strip.w / 2.0
        val cy = strip.y + strip.h / 2.0
        val stacked = if (upright) DiagramMeasure.stackedTitle(node.text, node.h - 16.0) else null
        val title = if (stacked != null) {
            stacked.parts.map { part ->
                DrawnLaneTitlePart(
                    text = part.text,
                    x = cx,
                    y = cy - stacked.length / 2.0 + part.at,
                    turn = part.turn,
                )
            }
        } else {
            listOf(
                DrawnLaneTitlePart(
                    text = DiagramMeasure.clipText(node.text, (if (upright) node.h else node.w) - 16.0),
                    x = cx,
                    y = cy,
                    turn = if (upright) -90 else 0,
                ),
            )
        }
        return DrawnLane(node = node, strip = strip, title = title)
    }

    fun drawEdge(path: DiagramRoutes.EdgePath): DrawnEdge {
        val pts = path.points
        val arrow = path.edge.arrow ?: DiagramEdgeArrow.END
        val heads = buildList(2) {
            if (pts.size >= 2) {
                if (arrow != DiagramEdgeArrow.NONE) {
                    add(arrowhead(pts[pts.lastIndex], pts[pts.lastIndex - 1]))
                }
                if (arrow == DiagramEdgeArrow.BOTH) {
                    add(arrowhead(pts[0], pts[1]))
                }
            }
        }
        val edgeBoxes = buildList(pts.size + 1) {
            for (p in pts) add(DiagramBox(p.x - 10.0, p.y - 10.0, 20.0, 20.0))
            path.label?.let { add(it.box) }
        }
        return DrawnEdge(
            key = path.key,
            edge = path.edge,
            points = pts,
            curved = path.curved,
            heads = heads,
            label = path.label,
            bounds = boundsOf(edgeBoxes),
        )
    }

    fun boundsOf(boxes: Iterable<DiagramBox>): DiagramBox {
        var x0 = Double.POSITIVE_INFINITY
        var y0 = Double.POSITIVE_INFINITY
        var x1 = Double.NEGATIVE_INFINITY
        var y1 = Double.NEGATIVE_INFINITY
        for (box in boxes) {
            x0 = min(x0, box.x)
            y0 = min(y0, box.y)
            x1 = max(x1, box.x + box.w)
            y1 = max(y1, box.y + box.h)
        }
        return if (x0 == Double.POSITIVE_INFINITY) {
            DiagramBox(0.0, 0.0, 0.0, 0.0)
        } else {
            DiagramBox(x0, y0, x1 - x0, y1 - y0)
        }
    }

    /** Computes deterministic reading order matching the page's flow direction and swimlanes. */
    private fun readingOrderOf(page: PlacedDiagramPage): List<PlacedDiagramNode> {
        val direction = page.direction ?: DiagramDirection.RIGHT
        val comparator = Comparator<PlacedDiagramNode> { a, b ->
            val fa = DiagramLayout.flatten(a, direction)
            val fb = DiagramLayout.flatten(b, direction)
            // Primary reading axis along flow direction (bucketed slightly so near-aligned steps stay stable),
            // secondary axis across flow direction.
            val aCmp = fa.a.compareTo(fb.a)
            if (aCmp != 0) aCmp else fa.c.compareTo(fb.c)
        }
        val lanes = page.nodes.filter { it.shape == DiagramNodeShape.LANE }
        val nonLanes = page.nodes.filter { it.shape != DiagramNodeShape.LANE }
        if (lanes.isEmpty()) {
            return nonLanes.sortedWith(comparator)
        }
        val byLane = nonLanes.groupBy { it.lane }
        val result = ArrayList<PlacedDiagramNode>(page.nodes.size)
        val visited = HashSet<String>()
        for (lane in lanes) {
            result.add(lane)
            for (member in byLane[lane.id].orEmpty().sortedWith(comparator)) {
                result.add(member)
                visited.add(member.id)
            }
        }
        val outside = nonLanes.filter { it.id !in visited }.sortedWith(comparator)
        result.addAll(outside)
        return result
    }

    /** Lays out (if needed), routes all edges, and builds the complete [PageDrawing] for [source]. */
    fun drawPage(source: DiagramPage): PageDrawing {
        val page = DiagramLayout.placeNodes(source)
        val direction = page.direction ?: DiagramDirection.RIGHT
        val edges = DiagramRoutes.routeEdges(page).map(::drawEdge)
        val boxes = ArrayList<DiagramBox>(page.nodes.size + edges.size * 4)
        for (n in page.nodes) boxes.add(n.box)
        for (e in edges) {
            for (p in e.points) boxes.add(DiagramBox(p.x - 5.0, p.y - 5.0, 10.0, 10.0))
            e.label?.let { boxes.add(it.box) }
        }
        return PageDrawing(
            bounds = boundsOf(boxes),
            lanes = page.nodes.filter { it.shape == DiagramNodeShape.LANE }.map { drawLane(it, direction) },
            nodes = page.nodes.filter { it.shape != DiagramNodeShape.LANE }.map(::drawNode),
            edges = edges,
            readingOrder = readingOrderOf(page),
        )
    }
}
