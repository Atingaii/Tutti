package sh.kettu.kit.model

import java.util.IdentityHashMap
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sign

/**
 * Edge routing engine matching desktop `src/shared/diagram/trees.ts` and `routes.ts`.
 * Produces clean orthogonal trees, rounded elbows, cubic bezier curves, straight lines,
 * A* obstacle avoidance, and collision-free edge label placement.
 */
object DiagramRoutes {
    const val LABEL_HEIGHT: Double = 20.0
    private const val MAX_LABEL: Double = 180.0
    private const val CLEAR: Double = 14.0
    private const val SPREAD: Double = 14.0
    private const val STRIP: Double = 8.0
    private const val CROSSING: Double = 900.0
    private const val BEND: Double = 26.0
    private const val OVER_WORDS: Double = 500.0
    private const val OVER_LINE: Double = 22.0
    private const val BORDER: Double = 8.0
    private const val ON_BORDER: Double = 3.0
    private const val POOR: Double = 60.0
    private const val SEARCH_BUDGET: Int = 1_500_000
    private const val FINE_EDGES: Int = 160

    // Tree router constants (trees.ts)
    private const val TIP: Double = 16.0
    private const val TRACK: Double = 14.0
    private const val CLOSE: Double = 12.0
    private const val ON: Double = 8.0
    internal const val SHORT: Double = 12.0

    private val WIDE = doubleArrayOf(24.0, 36.0)
    private val ALL: List<DiagramSide> = listOf(
        DiagramSide.RIGHT,
        DiagramSide.BOTTOM,
        DiagramSide.LEFT,
        DiagramSide.TOP,
    )

    data class TurnedSides(
        val start: DiagramSide,
        val end: DiagramSide,
        val low: DiagramSide,
        val high: DiagramSide,
    )

    private val TURNED: Map<DiagramDirection, TurnedSides> = mapOf(
        DiagramDirection.RIGHT to TurnedSides(DiagramSide.LEFT, DiagramSide.RIGHT, DiagramSide.TOP, DiagramSide.BOTTOM),
        DiagramDirection.LEFT to TurnedSides(DiagramSide.RIGHT, DiagramSide.LEFT, DiagramSide.TOP, DiagramSide.BOTTOM),
        DiagramDirection.DOWN to TurnedSides(DiagramSide.TOP, DiagramSide.BOTTOM, DiagramSide.LEFT, DiagramSide.RIGHT),
        DiagramDirection.UP to TurnedSides(DiagramSide.BOTTOM, DiagramSide.TOP, DiagramSide.LEFT, DiagramSide.RIGHT),
    )

    data class EdgeLabelBox(
        val x: Double,
        val y: Double,
        val w: Double,
        val h: Double,
        val text: String,
    ) {
        val box: DiagramBox get() = DiagramBox(x, y, w, h)
    }

    data class EdgePath(
        val key: String,
        val edge: DiagramEdge,
        val points: List<DiagramPoint>,
        val curved: Boolean,
        val label: EdgeLabelBox?,
    )

    private data class TreeWay(
        val points: List<DiagramPoint>,
        val out: DiagramSide,
        val into: DiagramSide,
    )

    private data class RoomSpan(val low: Double, val high: Double)

    private data class Spot(
        val node: PlacedDiagramNode,
        val a: Double,
        val c: Double,
        val la: Double,
        val lc: Double,
        val mid: Double,
        val row: Int,
        val rooms: List<RoomSpan>,
    )

    private class Pin(
        val edge: Int,
        val top: Double,
        val to: Spot,
        var offset: Double = 0.0,
    )

    private class Net(
        val pins: MutableList<Pin> = ArrayList(),
        var track: Int = 0,
        var joins: Boolean = false,
    )

    private data class LineSeg(
        val a: DiagramPoint,
        val b: DiagramPoint,
        val from: String,
        val to: String,
        val edge: DiagramEdge? = null,
    )

    private data class SideChoice(
        val points: List<DiagramPoint>,
        val out: DiagramSide,
        val into: DiagramSide,
        val clear: Boolean = true,
        val poor: Boolean = false,
    )

    private class Offsets(var out: Double = 0.0, var into: Double = 0.0)

    private fun flatPoint(point: DiagramPoint, direction: DiagramDirection): Pair<Double, Double> {
        val f = DiagramLayout.flatten(DiagramBox(point.x, point.y, 0.0, 0.0), direction)
        return f.a to f.c
    }

    private fun pagePoint(a: Double, c: Double, direction: DiagramDirection): DiagramPoint = when (direction) {
        DiagramDirection.RIGHT -> DiagramPoint(a, c)
        DiagramDirection.LEFT -> DiagramPoint(-a, c)
        DiagramDirection.DOWN -> DiagramPoint(c, a)
        DiagramDirection.UP -> DiagramPoint(c, -a)
    }

    private fun crosses(a: DiagramPoint, b: DiagramPoint, box: DiagramBox, clear: Double): Boolean =
        max(a.x, b.x) > box.x - clear &&
            min(a.x, b.x) < box.x + box.w + clear &&
            max(a.y, b.y) > box.y - clear &&
            min(a.y, b.y) < box.y + box.h + clear

    private fun cuts(a: DiagramPoint, b: DiagramPoint, box: DiagramBox): Boolean {
        var from = 0.0
        var to = 1.0
        // X axis
        val dx = b.x - a.x
        if (dx == 0.0) {
            if (a.x <= box.x || a.x >= box.x + box.w) return false
        } else {
            val t0 = (box.x - a.x) / dx
            val t1 = (box.x + box.w - a.x) / dx
            from = max(from, min(t0, t1))
            to = min(to, max(t0, t1))
        }
        // Y axis
        val dy = b.y - a.y
        if (dy == 0.0) {
            if (a.y <= box.y || a.y >= box.y + box.h) return false
        } else {
            val t0 = (box.y - a.y) / dy
            val t1 = (box.y + box.h - a.y) / dy
            from = max(from, min(t0, t1))
            to = min(to, max(t0, t1))
        }
        return from < to
    }

    private fun tidy(points: List<DiagramPoint>): List<DiagramPoint> {
        val out = ArrayList<DiagramPoint>(points.size)
        for (point in points) {
            val last = out.lastOrNull()
            if (last != null && abs(last.x - point.x) < 0.01 && abs(last.y - point.y) < 0.01) continue
            val before = if (out.size >= 2) out[out.size - 2] else null
            if (
                last != null && before != null &&
                (
                    (abs(before.x - last.x) < 0.01 && abs(last.x - point.x) < 0.01 && (last.y - before.y) * (point.y - last.y) > 0.0) ||
                        (abs(before.y - last.y) < 0.01 && abs(last.y - point.y) < 0.01 && (last.x - before.x) * (point.x - last.x) > 0.0)
                    )
            ) {
                out[out.lastIndex] = point
                continue
            }
            out.add(point)
        }
        return out
    }

    private fun span(a: DiagramPoint, b: DiagramPoint): Double = abs(a.x - b.x) + abs(a.y - b.y)

    private fun lengthCost(points: List<DiagramPoint>): Double {
        var cost = (points.size - 2) * BEND
        for (i in 1 until points.size) {
            cost += abs(points[i].x - points[i - 1].x) + abs(points[i].y - points[i - 1].y)
        }
        return cost
    }

    private fun over(a: DiagramPoint, b: DiagramPoint, line: LineSeg): Boolean {
        val level = a.y == b.y
        if (level == (line.a.y == line.b.y)) return false
        val p: DiagramPoint
        val q: DiagramPoint
        val r: DiagramPoint
        val t: DiagramPoint
        if (level) {
            p = a
            q = b
            r = line.a
            t = line.b
        } else {
            p = line.a
            q = line.b
            r = a
            t = b
        }
        return r.x > min(p.x, q.x) &&
            r.x < max(p.x, q.x) &&
            p.y > min(r.y, t.y) &&
            p.y < max(r.y, t.y)
    }

    private fun bordersOf(box: DiagramBox): List<Pair<DiagramPoint, DiagramPoint>> {
        val right = box.x + box.w
        val bottom = box.y + box.h
        return listOf(
            DiagramPoint(box.x, box.y) to DiagramPoint(right, box.y),
            DiagramPoint(box.x, bottom) to DiagramPoint(right, bottom),
            DiagramPoint(box.x, box.y) to DiagramPoint(box.x, bottom),
            DiagramPoint(right, box.y) to DiagramPoint(right, bottom),
        )
    }

    private class MinHeap {
        private var ids = IntArray(64)
        private var costs = DoubleArray(64)
        private var size = 0

        fun push(id: Int, cost: Double) {
            if (size == ids.size) {
                ids = ids.copyOf(size * 2)
                costs = costs.copyOf(size * 2)
            }
            var i = size++
            ids[i] = id
            costs[i] = cost
            while (i > 0) {
                val up = (i - 1) ushr 1
                if (costs[up] <= costs[i]) break
                val tmpId = ids[up]
                val tmpCost = costs[up]
                ids[up] = ids[i]
                costs[up] = costs[i]
                ids[i] = tmpId
                costs[i] = tmpCost
                i = up
            }
        }

        val isEmpty: Boolean get() = size == 0
        var poppedId: Int = 0
            private set
        var poppedCost: Double = 0.0
            private set

        fun pop(): Boolean {
            if (size == 0) return false
            poppedId = ids[0]
            poppedCost = costs[0]
            size--
            if (size == 0) return true
            ids[0] = ids[size]
            costs[0] = costs[size]
            var i = 0
            while (true) {
                var least = i
                val c1 = 2 * i + 1
                val c2 = 2 * i + 2
                if (c1 < size && costs[c1] < costs[least]) least = c1
                if (c2 < size && costs[c2] < costs[least]) least = c2
                if (least == i) return true
                val tmpId = ids[least]
                val tmpCost = costs[least]
                ids[least] = ids[i]
                costs[least] = costs[i]
                ids[i] = tmpId
                costs[i] = tmpCost
                i = least
            }
        }
    }

    private class Router(
        page: PlacedDiagramPage,
        private val fine: Boolean,
        private val plain: Boolean,
    ) {
        private val nodes = page.nodes.associateBy { it.id }
        private val solid = page.nodes.filter { it.shape != DiagramNodeShape.LANE }
        private val borders: List<LineSeg> = page.nodes
            .filter { it.shape == DiagramNodeShape.LANE }
            .flatMap { lane -> bordersOf(lane.box).map { (a, b) -> LineSeg(a, b, "", "") } }
        private val drawn = HashMap<String, MutableList<LineSeg>>()
        private var budget: Int = SEARCH_BUDGET
        var words: List<DiagramBox> = emptyList()

        fun node(id: String): PlacedDiagramNode = nodes[id]!!

        private fun around(edge: DiagramEdge, start: DiagramPoint, end: DiagramPoint): List<PlacedDiagramNode> {
            fun holds(box: PlacedDiagramNode, p: DiagramPoint): Boolean =
                p.x > box.x && p.x < box.x + box.w && p.y > box.y && p.y < box.y + box.h
            return solid.filter { n ->
                n.id != edge.from && n.id != edge.to && !holds(n, start) && !holds(n, end)
            }
        }

        private fun cost(
            points: List<DiagramPoint>,
            edge: DiagramEdge,
            around: List<PlacedDiagramNode>,
            least: Double,
            most: Double,
        ): Double {
            var total = least
            val ends = listOf(node(edge.from), node(edge.to)).filter { it.shape != DiagramNodeShape.LANE }
            if (points.size > 2) {
                if (span(points[0], points[1]) < CLEAR) total += 200.0
                if (span(points[points.lastIndex], points[points.lastIndex - 1]) < CLEAR) total += 200.0
            }
            for (i in 1 until points.size) {
                val a = points[i - 1]
                val b = points[i]
                if (total >= most) return total
                if (plain && span(a, b) < SHORT) total += 200.0
                for (box in around) {
                    val bx = box.box
                    if (crosses(a, b, bx, 0.0)) {
                        total += CROSSING
                    } else if (crosses(a, b, bx, CLEAR - 4.0)) {
                        total += if (plain && crosses(a, b, bx, CLEAR / 2.0)) 300.0 else 60.0
                    }
                }
                for (box in ends) {
                    if (crosses(a, b, box.box, -1.0)) total += CROSSING
                }
                total += nuisance(a, b, edge)
            }
            return total
        }

        private fun nuisance(a: DiagramPoint, b: DiagramPoint, edge: DiagramEdge): Double {
            var total = 0.0
            for (line in beside(a, b)) {
                val shared = line.from == edge.from || line.to == edge.to
                total += together(a, b, line, 5.0) * (if (shared) 0.1 else 3.0)
            }
            for (border in borders) total += together(a, b, border, BORDER) * ON_BORDER
            for (box in words) if (crosses(a, b, box, 3.0)) total += OVER_WORDS
            if (fine) {
                val crossPenalty = if (plain) OVER_LINE * 8.0 else OVER_LINE
                for (lines in drawn.values) {
                    for (line in lines) {
                        if (line.from != edge.from && line.to != edge.to && over(a, b, line)) {
                            total += crossPenalty
                        }
                    }
                }
            }
            return total
        }

        private fun beside(a: DiagramPoint, b: DiagramPoint): List<LineSeg> {
            val way = when {
                a.y == b.y -> "level"
                a.x == b.x -> "upright"
                else -> return emptyList()
            }
            val strip = floor((if (way == "level") a.y else a.x) / STRIP).toLong()
            val out = ArrayList<LineSeg>()
            for (at in (strip - 1L)..(strip + 1L)) {
                drawn["$way $at"]?.let { out.addAll(it) }
            }
            return out
        }

        private fun together(a: DiagramPoint, b: DiagramPoint, line: LineSeg, near: Double): Double {
            if (a.y == b.y && line.a.y == line.b.y && abs(a.y - line.a.y) < near) {
                return max(
                    0.0,
                    min(max(a.x, b.x), max(line.a.x, line.b.x)) - max(min(a.x, b.x), min(line.a.x, line.b.x)),
                )
            }
            if (a.x == b.x && line.a.x == line.b.x && abs(a.x - line.a.x) < near) {
                return max(
                    0.0,
                    min(max(a.y, b.y), max(line.a.y, line.b.y)) - max(min(a.y, b.y), min(line.a.y, line.b.y)),
                )
            }
            return 0.0
        }

        private fun elbows(
            start: DiagramPoint,
            out: DiagramSide,
            end: DiagramPoint,
            into: DiagramSide,
            from: DiagramBox,
            to: DiagramBox,
            stub: Double = DiagramPorts.STUB,
        ): List<List<DiagramPoint>> {
            val outDir = DiagramPorts.out(out)
            val intoDir = DiagramPorts.out(into)
            val a = DiagramPoint(start.x + outDir.x * stub, start.y + outDir.y * stub)
            val b = DiagramPoint(end.x + intoDir.x * stub, end.y + intoDir.y * stub)
            val ways = ArrayList<List<DiagramPoint>>()
            val level = outDir.x != 0.0
            val flat = intoDir.x != 0.0
            if (level && flat) {
                val xs = doubleArrayOf(
                    (a.x + b.x) / 2.0,
                    a.x,
                    b.x,
                    (a.x + b.x) / 2.0 + 24.0,
                    (a.x + b.x) / 2.0 - 24.0,
                    min(from.x, to.x) - DiagramPorts.STUB - 8.0,
                    max(from.x + from.w, to.x + to.w) + DiagramPorts.STUB + 8.0,
                )
                for (x in xs) ways.add(listOf(DiagramPoint(x, a.y), DiagramPoint(x, b.y)))
                val ys = doubleArrayOf(
                    (a.y + b.y) / 2.0,
                    min(from.y, to.y) - DiagramPorts.STUB - 8.0,
                    max(from.y + from.h, to.y + to.h) + DiagramPorts.STUB + 8.0,
                )
                for (y in ys) ways.add(listOf(a, DiagramPoint(a.x, y), DiagramPoint(b.x, y), b))
            } else if (!level && !flat) {
                val ys = doubleArrayOf(
                    (a.y + b.y) / 2.0,
                    a.y,
                    b.y,
                    (a.y + b.y) / 2.0 + 24.0,
                    (a.y + b.y) / 2.0 - 24.0,
                    min(from.y, to.y) - DiagramPorts.STUB - 8.0,
                    max(from.y + from.h, to.y + to.h) + DiagramPorts.STUB + 8.0,
                )
                for (y in ys) ways.add(listOf(DiagramPoint(a.x, y), DiagramPoint(b.x, y)))
                val xs = doubleArrayOf(
                    (a.x + b.x) / 2.0,
                    min(from.x, to.x) - DiagramPorts.STUB - 8.0,
                    max(from.x + from.w, to.x + to.w) + DiagramPorts.STUB + 8.0,
                )
                for (x in xs) ways.add(listOf(a, DiagramPoint(x, a.y), DiagramPoint(x, b.y), b))
            } else {
                ways.add(listOf(if (level) DiagramPoint(b.x, a.y) else DiagramPoint(a.x, b.y)))
                ways.add(listOf(a, if (level) DiagramPoint(a.x, b.y) else DiagramPoint(b.x, a.y), b))
            }
            return ways.mapNotNull { way ->
                val pts = tidy(buildList(way.size + 2) { add(start); addAll(way); add(end) })
                if (pts.size < 2) return@mapNotNull null
                val first = pts[1]
                val last = pts[pts.size - 2]
                val ok = (first.x - start.x) * outDir.x + (first.y - start.y) * outDir.y > 1.0 &&
                    (last.x - end.x) * intoDir.x + (last.y - end.y) * intoDir.y > 1.0
                if (ok) pts else null
            }
        }

        private data class CandidateWay(
            val points: List<DiagramPoint>,
            val out: DiagramSide,
            val into: DiagramSide,
            val around: List<PlacedDiagramNode>,
            var least: Double,
        )

        fun best(
            edge: DiagramEdge,
            outs: List<DiagramSide>,
            intos: List<DiagramSide>,
            offsets: Offsets,
            used: Map<String, Int>? = null,
        ): SideChoice {
            val from = node(edge.from)
            val to = node(edge.to)
            val ways = ArrayList<CandidateWay>()
            for (out in outs) {
                val start = DiagramPorts.port(from, out, offsets.out)
                for (into in intos) {
                    val end = DiagramPorts.port(to, into, offsets.into)
                    val ar = around(edge, start, end)
                    val crowd = if (used != null) {
                        crowded(from, out, "out", used) + crowded(to, into, "into", used)
                    } else {
                        0.0
                    }
                    for (pts in elbows(start, out, end, into, from.box, to.box)) {
                        ways.add(CandidateWay(pts, out, into, ar, crowd + lengthCost(pts)))
                    }
                    if (!plain || out != into) continue
                    for (way in ways) {
                        if (way.out == out && way.into == into) way.least += 40.0
                    }
                    for (stub in WIDE) {
                        for (pts in elbows(start, out, end, into, from.box, to.box, stub)) {
                            ways.add(CandidateWay(pts, out, into, ar, crowd + lengthCost(pts)))
                        }
                    }
                }
            }
            ways.sortBy { it.least }
            var bestPts: List<DiagramPoint>? = null
            var bestOut = outs[0]
            var bestInto = intos[0]
            var bestCost = Double.POSITIVE_INFINITY
            for (way in ways) {
                if (bestPts != null && way.least >= bestCost) break
                val c = cost(way.points, edge, way.around, way.least, bestCost)
                if (bestPts == null || c < bestCost) {
                    bestPts = way.points
                    bestOut = way.out
                    bestInto = way.into
                    bestCost = c
                }
            }
            if (bestPts == null) {
                val out = outs.firstOrNull() ?: DiagramSide.RIGHT
                val into = intos.firstOrNull() ?: DiagramSide.LEFT
                val start = DiagramPorts.port(from, out, offsets.out)
                val end = DiagramPorts.port(to, into, offsets.into)
                val fallback = tidy(listOf(start, DiagramPoint(end.x, start.y), end))
                val safeFallback = if (fallback.size >= 2) fallback else listOf(start, end)
                return SideChoice(
                    points = safeFallback,
                    out = out,
                    into = into,
                    clear = false,
                    poor = true,
                )
            }
            val poor = price(bestPts, edge) - lengthCost(bestPts) > POOR
            return SideChoice(bestPts, bestOut, bestInto, clear = clear(bestPts, edge), poor = poor)
        }

        fun price(points: List<DiagramPoint>, edge: DiagramEdge): Double {
            if (points.size < 2) return 0.0
            val ar = around(edge, points.first(), points.last())
            return cost(points, edge, ar, lengthCost(points), Double.POSITIVE_INFINITY)
        }

        private fun crowded(
            node: PlacedDiagramNode,
            side: DiagramSide,
            end: String,
            used: Map<String, Int>,
        ): Double {
            val same = used["$end ${side.rawValue} ${node.id}"] ?: 0
            val otherEnd = if (end == "out") "into" else "out"
            val other = used["$otherEnd ${side.rawValue} ${node.id}"] ?: 0
            val decision = node.shape == DiagramNodeShape.DECISION
            return same * (if (decision) 120.0 else 12.0) +
                if (other > 0) (if (decision) 420.0 else 70.0) else 0.0
        }

        fun clear(points: List<DiagramPoint>, edge: DiagramEdge): Boolean {
            if (points.size < 2) return true
            val ar = around(edge, points.first(), points.last())
            for (i in 1 until points.size) {
                val a = points[i - 1]
                val b = points[i]
                if (ar.any { cuts(a, b, it.box) }) return false
            }
            return true
        }

        fun search(
            edge: DiagramEdge,
            out: DiagramSide,
            into: DiagramSide,
            offsets: Offsets,
        ): List<DiagramPoint>? {
            val start = DiagramPorts.port(node(edge.from), out, offsets.out)
            val end = DiagramPorts.port(node(edge.to), into, offsets.into)
            val ar = around(edge, start, end)
            val ends = listOf(node(edge.from), node(edge.to)).filter { it.shape != DiagramNodeShape.LANE }
            val boxes = (ar + ends).map { it.box }
            val outDir = DiagramPorts.out(out)
            val intoDir = DiagramPorts.out(into)
            val a = DiagramPoint(start.x + outDir.x * CLEAR, start.y + outDir.y * CLEAR)
            val b = DiagramPoint(end.x + intoDir.x * CLEAR, end.y + intoDir.y * CLEAR)
            val beside = boxes + words
            val xsSet = LinkedHashSet<Double>(beside.size * 2 + 2)
            val ysSet = LinkedHashSet<Double>(beside.size * 2 + 2)
            xsSet.add(a.x)
            xsSet.add(b.x)
            ysSet.add(a.y)
            ysSet.add(b.y)
            for (n in beside) {
                xsSet.add(n.x - CLEAR)
                xsSet.add(n.x + n.w + CLEAR)
                ysSet.add(n.y - CLEAR)
                ysSet.add(n.y + n.h + CLEAR)
            }
            val xs = xsSet.toDoubleArray().apply { sort() }
            val ys = ysSet.toDoubleArray().apply { sort() }
            val wide = xs.size
            val totalLong = wide.toLong() * ys.size.toLong()
            if (totalLong <= 0L || totalLong > budget.toLong()) return null
            val count = totalLong.toInt()

            val acrossRow = arrayOfNulls<List<DiagramBox>>(ys.size)
            val acrossCol = arrayOfNulls<List<DiagramBox>>(xs.size)
            fun blocked(p: DiagramPoint, q: DiagramPoint, row: Int, col: Int): Boolean {
                val near = if (p.y == q.y) {
                    acrossRow[row] ?: boxes.filter { p.y > it.y && p.y < it.y + it.h }.also { acrossRow[row] = it }
                } else {
                    acrossCol[col] ?: boxes.filter { p.x > it.x && p.x < it.x + it.w }.also { acrossCol[col] = it }
                }
                budget -= 1
                return near.any { crosses(p, q, it, 0.0) }
            }

            fun at(i: Int): DiagramPoint = DiagramPoint(xs[(i ushr 1) % wide], ys[(i ushr 1) / wide])
            val axIdx = xs.binarySearch(a.x)
            val ayIdx = ys.binarySearch(a.y)
            val bxIdx = xs.binarySearch(b.x)
            val byIdx = ys.binarySearch(b.y)
            if (axIdx < 0 || ayIdx < 0 || bxIdx < 0 || byIdx < 0) return null
            val first = (ayIdx * wide + axIdx) * 2 + (if (outDir.x == 0.0) 1 else 0)
            val goal = byIdx * wide + bxIdx
            val costArr = DoubleArray(count * 2) { Double.POSITIVE_INFINITY }
            val came = IntArray(count * 2) { -1 }
            costArr[first] = 0.0
            val heap = MinHeap()
            fun left(p: DiagramPoint): Double = abs(p.x - b.x) + abs(p.y - b.y)
            heap.push(first, left(a))

            val dirs = arrayOf(1 to 0, -1 to 0, 0 to 1, 0 to -1)
            while (heap.pop()) {
                if (budget <= 0) return null
                val stateId = heap.poppedId
                val stateCost = heap.poppedCost
                if (stateId ushr 1 == goal) {
                    val pts = ArrayList<DiagramPoint>()
                    pts.add(end)
                    pts.add(b)
                    var cur = stateId
                    while (cur >= 0) {
                        pts.add(at(cur))
                        cur = came[cur]
                    }
                    pts.add(start)
                    pts.reverse()
                    return tidy(pts)
                }
                val p = at(stateId)
                val spent = costArr[stateId]
                if (stateCost > spent + left(p) + 0.001) continue
                val col = (stateId ushr 1) % wide
                val row = (stateId ushr 1) / wide
                for ((dx, dy) in dirs) {
                    val nx = col + dx
                    val ny = row + dy
                    if (nx !in xs.indices || ny !in ys.indices) continue
                    val x = xs[nx]
                    val y = ys[ny]
                    val q = DiagramPoint(x, y)
                    val way = if (dx == 0) 1 else 0
                    val id = (ny * wide + nx) * 2 + way
                    val least = spent + abs(x - p.x) + abs(y - p.y) + (if (way == (stateId and 1)) 0.0 else BEND)
                    if (least >= costArr[id] || blocked(p, q, row, col)) continue
                    val next = least + nuisance(p, q, edge)
                    if (next >= costArr[id]) continue
                    costArr[id] = next
                    came[id] = stateId
                    heap.push(id, next + left(q))
                }
            }
            return null
        }

        fun smooth(points: List<DiagramPoint>, edge: DiagramEdge): List<DiagramPoint> {
            var out = points
            var i = 1
            while (i + 2 < out.size) {
                val a = out[i]
                val b = out[i + 1]
                if (span(a, b) >= SHORT) {
                    i++
                    continue
                }
                val level = a.y == b.y
                fun moved(from: Int, to: Int, by: DiagramPoint): List<DiagramPoint> = tidy(
                    out.mapIndexed { n, p ->
                        if (n < from || n > to) {
                            p
                        } else if (level) {
                            DiagramPoint(by.x, p.y)
                        } else {
                            DiagramPoint(p.x, by.y)
                        }
                    },
                )
                val tries = ArrayList<List<DiagramPoint>>(2)
                if (i > 1) {
                    val m = moved(i - 1, i, b)
                    if (clear(m, edge)) tries.add(m)
                }
                if (i + 3 < out.size) {
                    val m = moved(i + 1, i + 2, a)
                    if (clear(m, edge)) tries.add(m)
                }
                val best = tries.minByOrNull { price(it, edge) }
                if (best != null) {
                    out = best
                    i = 1
                } else {
                    i++
                }
            }
            return out
        }

        fun draw(edge: DiagramEdge, points: List<DiagramPoint>) {
            for (i in 1 until points.size) {
                val a = points[i - 1]
                val b = points[i]
                val way = when {
                    a.y == b.y -> "level"
                    a.x == b.x -> "upright"
                    else -> continue
                }
                val at = "$way ${floor((if (way == "level") a.y else a.x) / STRIP).toLong()}"
                drawn.getOrPut(at) { ArrayList() }.add(LineSeg(a, b, edge.from, edge.to, edge))
            }
        }

        fun forget(edge: DiagramEdge? = null) {
            if (edge == null) {
                drawn.clear()
                return
            }
            val iter = drawn.entries.iterator()
            while (iter.hasNext()) {
                val entry = iter.next()
                entry.value.removeAll { it.edge === edge }
                if (entry.value.isEmpty()) iter.remove()
            }
        }
    }

    // ------------------------------------------------------------------------
    // Tree routing (exact port of trees.ts)
    // ------------------------------------------------------------------------

    private fun spotsOf(page: PlacedDiagramPage, direction: DiagramDirection): Map<String, Spot> {
        val spots = LinkedHashMap<String, Spot>()
        val nodes = page.nodes.associateBy { it.id }
        val parts = DiagramLayout.joined(
            nodes.keys.toList(),
            page.edges.map { it.from to it.to },
        )
        for (part in parts) {
            val flats = part.map { id ->
                val node = nodes[id]!!
                node to DiagramLayout.flatten(node, direction)
            }.sortedBy { it.second.a }
            val rooms = ArrayList<RoomSpan>()
            var end = Double.NEGATIVE_INFINITY
            for ((node, flat) in flats) {
                if (flat.a > end && end > Double.NEGATIVE_INFINITY) {
                    rooms.add(RoomSpan(end, flat.a))
                }
                end = max(end, flat.a + flat.la)
                spots[node.id] = Spot(
                    node = node,
                    a = flat.a,
                    c = flat.c,
                    la = flat.la,
                    lc = flat.lc,
                    mid = flat.c + flat.lc / 2.0,
                    row = rooms.size,
                    rooms = rooms,
                )
            }
        }
        return spots
    }

    private fun foot(pin: Pin): Double = pin.to.mid + pin.offset

    private fun reach(net: Net): Pair<Double, Double> {
        var low = Double.POSITIVE_INFINITY
        var high = Double.NEGATIVE_INFINITY
        for (pin in net.pins) {
            low = min(low, min(pin.top, foot(pin)))
            high = max(high, max(pin.top, foot(pin)))
        }
        return low to high
    }

    private fun runsOn(pin: Pin, other: Net): Boolean =
        other.pins.any { abs(foot(pin) - it.top) < ON }

    private fun crossings(up: Net, down: Net): Int {
        fun count(at: List<Double>, range: Pair<Double, Double>): Int {
            val uniq = LinkedHashSet<Double>(at)
            return uniq.count { c -> c > range.first + 1.0 && c < range.second - 1.0 }
        }
        val upReach = reach(up)
        val downReach = reach(down)
        return count(down.pins.map { it.top }, upReach) +
            count(up.pins.map(::foot), downReach) +
            if (up.pins.any { runsOn(it, down) }) 100 else 0
    }

    private fun turns(net: Net): Boolean = net.pins.any { abs(foot(it) - it.top) >= SHORT }

    private fun gathered(nets: List<Net>): MutableList<Net> {
        val single = HashMap<Spot, Net>()
        val out = ArrayList<Net>()
        for (net in nets) {
            if (net.pins.size > 1) {
                out.add(net)
            } else {
                val pin = net.pins[0]
                val own = single[pin.to]
                if (own == null) {
                    single[pin.to] = net
                    out.add(net)
                } else {
                    own.pins.add(pin)
                }
            }
        }
        return out
    }

    private fun sortNets(nets: MutableList<Net>) {
        nets.sortBy { it.pins[0].top }
        if (nets.size > 80) return
        for (pass in 0 until nets.size) {
            var moved = false
            for (i in 1 until nets.size) {
                val x = nets[i - 1]
                val y = nets[i]
                if (crossings(y, x) >= crossings(x, y)) continue
                nets[i - 1] = y
                nets[i] = x
                moved = true
            }
            if (!moved) break
        }
    }

    private fun track(nets: List<Net>): Int {
        data class Laid(val net: Net, val low: Double, val high: Double)
        val laid = ArrayList<Laid>(nets.size)
        var count = 0
        for (net in nets) {
            val (low, high) = reach(net)
            var t = 0
            for (one in laid) {
                if (one.low < high + 2.0 * ON && low < one.high + 2.0 * ON) {
                    t = max(t, one.net.track + 1)
                }
            }
            net.track = t
            laid.add(Laid(net, low, high))
            count = max(count, t + 1)
        }
        return count
    }

    private fun setApart(nets: List<Net>): Boolean {
        val apart = LinkedHashSet<Spot>()
        nets.forEachIndexed { i, up ->
            for (j in (i + 1) until nets.size) {
                val down = nets[j]
                for (pin in up.pins) {
                    if (runsOn(pin, down) && pin.to.node.shape != DiagramNodeShape.DECISION) {
                        apart.add(pin.to)
                    }
                }
            }
        }
        for (to in apart) {
            for (side in intArrayOf(-1, 1)) {
                val own = ArrayList<List<Pin>>()
                for (net in nets) {
                    val pins = net.pins.filter { it.to == to && (it.top - to.mid) * side >= ON }
                    if (pins.isNotEmpty()) own.add(pins)
                }
                val step = min(TRACK, (to.lc * 0.35) / max(1, own.size))
                own.forEachIndexed { idx, pins ->
                    for (pin in pins) pin.offset = side * step * (idx + 1)
                }
            }
        }
        return apart.isNotEmpty()
    }

    private fun layNets(
        nets: List<Net>,
        room: RoomSpan,
        words: Double,
    ): Map<Net, Double> {
        val low = room.low + DiagramPorts.STUB
        val high = room.high - TIP
        val early = ArrayList<Net>()
        val late = ArrayList<Net>()
        val into = HashMap<Spot, Int>()
        for (net in nets) {
            for (pin in net.pins) into[pin.to] = (into[pin.to] ?: 0) + 1
        }
        for (net in nets) {
            val firstTo = net.pins[0].to
            val meets = net.pins.all { it.to == firstTo }
            val last = meets && (net.pins.size > 1 || (into[firstTo] ?: 0) > 1)
            if (words > 0.0 && (last || net.joins)) late.add(net) else early.add(net)
        }
        sortNets(early)
        sortNets(late)
        if (setApart(early + late)) {
            sortNets(early)
            sortNets(late)
        }
        val first = track(early)
        val second = track(late.asReversed())
        val steps = max(0, first - 1) + max(0, second - 1)
        val free = max(high - low - words, ((high - low) * steps) / (steps + 1))
        val step = if (steps > 0) min(TRACK, free / steps) else 0.0
        val start = if (words > 0.0) low else (low + high - step * (first - 1)) / 2.0
        val out = IdentityHashMap<Net, Double>()
        for (net in early) out[net] = start + step * net.track
        for (net in late) out[net] = high - step * net.track
        return out
    }

    private fun treeWays(
        page: PlacedDiagramPage,
        clear: (List<DiagramPoint>, DiagramEdge) -> Boolean,
    ): Map<Int, TreeWay> {
        val direction = page.direction ?: DiagramDirection.RIGHT
        val side = TURNED[direction]!!
        val spots = spotsOf(page, direction)
        val byRow = IdentityHashMap<List<RoomSpan>, MutableList<MutableList<Spot>>>()
        for (spot in spots.values) {
            val rows = byRow.getOrPut(spot.rooms) { ArrayList() }
            while (rows.size <= spot.row) rows.add(ArrayList())
            rows[spot.row].add(spot)
        }
        fun open(from: Spot, to: Spot, c: Double): Boolean {
            val rows = byRow[from.rooms] ?: return true
            for (r in from.row until to.row) {
                for (n in rows[r]) {
                    if (n !== from && c > n.c - CLOSE && c < n.c + n.lc + CLOSE) return false
                }
            }
            return true
        }

        val ways = LinkedHashMap<Int, TreeWay>()
        val seen = HashSet<String>()
        val outs = LinkedHashMap<Spot, MutableList<Pair<Int, Spot>>>()
        page.edges.forEachIndexed { i, edge ->
            val from = spots[edge.from] ?: return@forEachIndexed
            val to = spots[edge.to] ?: return@forEachIndexed
            if (from.rooms !== to.rooms || to.row <= from.row) return@forEachIndexed
            if (edge.route == DiagramEdgeRoute.LINE) return@forEachIndexed
            if ((edge.fromSide ?: side.end) != side.end || (edge.toSide ?: side.start) != side.start) {
                return@forEachIndexed
            }
            val key = "${edge.from} ${edge.to}"
            if (!seen.add(key)) return@forEachIndexed
            outs.getOrPut(from) { ArrayList() }.add(i to to)
        }

        val nets = IdentityHashMap<RoomSpan, LinkedHashMap<Spot, Net>>()
        fun pin(from: Spot, room: RoomSpan, edge: Int, to: Spot) {
            val here = nets.getOrPut(room) { LinkedHashMap() }
            val net = here.getOrPut(from) { Net() }
            net.pins.add(Pin(edge, from.mid, to))
        }

        for ((from, own) in outs) {
            val rest = ArrayList<Pair<Int, Spot>>()
            if (from.node.shape == DiagramNodeShape.DECISION && own.size > 1) {
                val sorted = own.sortedWith(
                    compareBy<Pair<Int, Spot>> { min(it.second.row - from.row, 2) }
                        .thenBy { abs(it.second.mid - from.mid) },
                )
                rest.add(sorted[0])
                val others = sorted.subList(1, sorted.size)
                for (waySide in listOf(side.low to -1, side.high to 1)) {
                    val (exitSide, signVal) = waySide
                    val far = others
                        .filter { (_, to) -> (to.mid - from.mid) * signVal >= from.lc / 2.0 + SHORT }
                        .sortedWith(compareByDescending { (_, to) -> (to.mid - from.mid) * signVal })
                        .firstOrNull() ?: continue
                    val edge = page.edges[far.first]
                    val start = DiagramPorts.port(from.node, exitSide, 0.0)
                    val end = DiagramPorts.port(far.second.node, side.start, 0.0)
                    val turn = pagePoint(flatPoint(start, direction).first, far.second.mid, direction)
                    val pts = listOf(start, turn, end)
                    if (edge.fromSide != null || !open(from, far.second, far.second.mid) || !clear(pts, edge)) {
                        continue
                    }
                    ways[far.first] = TreeWay(pts, exitSide, side.start)
                }
                for (pair in others) {
                    if (pair.first !in ways) rest.add(pair)
                }
            } else {
                rest.addAll(own)
            }
            val hasNext = rest.any { (_, to) -> to.row == from.row + 1 }
            for ((edgeIdx, to) in rest) {
                val early = open(from, to, to.mid)
                val late = open(from, to, from.mid)
                val firstRoom = from.rooms.getOrNull(from.row)
                val lastRoom = from.rooms.getOrNull(to.row - 1)
                if (early && firstRoom != null && (hasNext || !late)) {
                    pin(from, firstRoom, edgeIdx, to)
                } else if (late && lastRoom != null) {
                    pin(from, lastRoom, edgeIdx, to)
                }
            }
        }

        val upright = direction == DiagramDirection.RIGHT || direction == DiagramDirection.LEFT
        for ((room, here) in nets) {
            val allHere = here.values.toList()
            val own = gathered(allHere.filter(::turns))
            val straight = allHere.filter { !turns(it) }
            if (room.high - room.low < DiagramPorts.STUB + TIP) continue
            val ends = straight.flatMapTo(HashSet()) { net -> net.pins.map { it.to } }
            for (net in own) net.joins = net.pins.size == 1 && net.pins[0].to in ends
            var maxWords = 0.0
            for (net in own + straight) {
                for (p in net.pins) {
                    val text = page.edges[p.edge].text ?: continue
                    if (text.isEmpty()) continue
                    val wide = min(180.0, DiagramMeasure.textWidth(text, DiagramMeasure.LABEL_SIZE) + 12.0)
                    val alone = net.pins.all { it.edge == p.edge || it.top != p.top }
                    if (alone && abs(p.to.mid - p.top) > (if (upright) 48.0 else wide + 32.0)) continue
                    maxWords = max(maxWords, if (upright) wide + 12.0 else 26.0)
                }
            }
            val lines = layNets(own, room, maxWords)
            for (net in own + straight) {
                val at = lines[net] ?: 0.0
                for (p in net.pins) {
                    val line = page.edges[p.edge]
                    val from = spots[line.from]!!
                    var outOff = 0.0
                    var intoOff = p.offset
                    val off = from.mid - p.to.mid
                    if (p.offset == 0.0 && off != 0.0 && abs(off) < SHORT) {
                        if (p.to.node.shape != DiagramNodeShape.DECISION) {
                            intoOff = off
                        } else if (from.node.shape != DiagramNodeShape.DECISION) {
                            outOff = -off
                        }
                    }
                    val firstPt = DiagramPorts.port(from.node, side.end, outOff)
                    val lastPt = DiagramPorts.port(p.to.node, side.start, intoOff)
                    val a = flatPoint(firstPt, direction).second
                    val b = flatPoint(lastPt, direction).second
                    val pts = if (abs(a - b) < SHORT) {
                        listOf(firstPt, lastPt)
                    } else {
                        listOf(firstPt, pagePoint(at, a, direction), pagePoint(at, b, direction), lastPt)
                    }
                    if (clear(pts, line)) ways[p.edge] = TreeWay(pts, side.end, side.start)
                }
            }
        }
        return ways
    }

    private fun selfLoop(node: PlacedDiagramNode, n: Int): List<DiagramPoint> {
        val start = DiagramPorts.port(node, DiagramSide.RIGHT, 0.0)
        val end = DiagramPorts.port(node, DiagramSide.TOP, 0.0)
        val x = node.x + node.w + DiagramPorts.STUB + n * 10.0
        val y = node.y - DiagramPorts.STUB - n * 10.0
        return listOf(start, DiagramPoint(x, start.y), DiagramPoint(x, y), DiagramPoint(end.x, y), end)
    }

    private fun curvePoint(p: List<DiagramPoint>, t: Double): DiagramPoint {
        val u = 1.0 - t
        fun mix(a: Double, b: Double, c: Double, d: Double): Double =
            u * u * u * a + 3.0 * u * u * t * b + 3.0 * u * t * t * c + t * t * t * d
        return DiagramPoint(
            mix(p[0].x, p[1].x, p[2].x, p[3].x),
            mix(p[0].y, p[1].y, p[2].y, p[3].y),
        )
    }

    fun curveLines(points: List<DiagramPoint>): List<DiagramPoint> =
        if (points.size < 4) points else List(17) { i -> curvePoint(points, i / 16.0) }

    private fun sideTo(node: PlacedDiagramNode, other: PlacedDiagramNode): DiagramSide {
        val a = DiagramPorts.center(node)
        val b = DiagramPorts.center(other)
        val dx = b.x - a.x
        val dy = b.y - a.y
        return if (abs(dx) * node.h >= abs(dy) * node.w) {
            if (dx >= 0.0) DiagramSide.RIGHT else DiagramSide.LEFT
        } else {
            if (dy >= 0.0) DiagramSide.BOTTOM else DiagramSide.TOP
        }
    }

    private fun leadsBack(router: Router, edge: DiagramEdge, direction: DiagramDirection): Boolean {
        val from = DiagramLayout.flatten(router.node(edge.from), direction)
        val to = DiagramLayout.flatten(router.node(edge.to), direction)
        return to.a + to.la <= from.a
    }

    private fun sidesOf(
        page: PlacedDiagramPage,
        router: Router,
        edge: DiagramEdge,
        at: Int,
        used: Map<String, Int>,
    ): Pair<List<DiagramSide>, List<DiagramSide>> {
        val direction = page.direction ?: DiagramDirection.RIGHT
        val (start, end, low, high) = TURNED[direction]!!
        val from = DiagramLayout.flatten(router.node(edge.from), direction)
        val to = DiagramLayout.flatten(router.node(edge.to), direction)
        val beside = listOf(high, low) to listOf(high, low)
        if (leadsBack(router, edge, direction)) {
            val taken = listOf(high, low).all { s -> "out ${s.rawValue} ${edge.to}" in used }
            return if (router.node(edge.to).shape == DiagramNodeShape.DECISION && taken) {
                listOf(high, low) to listOf(high, low, start)
            } else {
                beside
            }
        }
        if (from.a + from.la > to.a) return ALL to ALL
        val twin = page.edges.indexOfFirst { it.from == edge.from && it.to == edge.to }
        if (twin != at) return beside
        val straight = router.best(edge, listOf(end), listOf(start), Offsets())
        if (straight.clear && !straight.poor && straight.points.size <= 4) {
            return listOf(end) to listOf(start)
        }
        return listOf(end, high, low) to listOf(start, high, low)
    }

    /** Computes routes and label boxes for every edge on [page]. */
    fun routeEdges(rawPage: PlacedDiagramPage): List<EdgePath> {
        if (rawPage.edges.isEmpty() || rawPage.nodes.isEmpty()) return emptyList()
        val nodeIds = rawPage.nodes.mapTo(HashSet(rawPage.nodes.size)) { it.id }
        val validEdges = rawPage.edges.filter { it.from in nodeIds && it.to in nodeIds }
        if (validEdges.isEmpty()) return emptyList()
        val page = if (validEdges.size == rawPage.edges.size) rawPage else rawPage.copy(edges = validEdges)
        val fine = page.edges.size <= FINE_EDGES
        val plain = page.nodes.none { it.shape == DiagramNodeShape.LANE }
        val router = Router(page, fine, plain)
        val trees = if (plain) {
            treeWays(page) { pts, edge -> router.clear(pts, edge) }
        } else {
            emptyMap()
        }
        fun drawTrees() {
            for ((i, tw) in trees) router.draw(page.edges[i], tw.points)
        }
        val keys = diagramEdgeKeys(page.edges)
        val used = HashMap<String, Int>()
        fun use(edge: DiagramEdge, out: DiagramSide, into: DiagramSide) {
            val k1 = "out ${out.rawValue} ${edge.from}"
            val k2 = "into ${into.rawValue} ${edge.to}"
            used[k1] = (used[k1] ?: 0) + 1
            used[k2] = (used[k2] ?: 0) + 1
        }
        for ((i, tree) in trees) use(page.edges[i], tree.out, tree.into)
        drawTrees()

        val freeOuts = Array<List<DiagramSide>>(page.edges.size) { ALL }
        val freeIntos = Array<List<DiagramSide>>(page.edges.size) { ALL }
        val sides = arrayOfNulls<SideChoice>(page.edges.size)
        val dir = page.direction ?: DiagramDirection.RIGHT
        val late = BooleanArray(page.edges.size) { i -> plain && leadsBack(router, page.edges[i], dir) }
        val orderIdx = page.edges.indices.filter { !late[it] } + page.edges.indices.filter { late[it] }
        for (i in orderIdx) {
            val edge = page.edges[i]
            if (edge.from == edge.to) continue
            val (baseOuts, baseIntos) = if (plain) sidesOf(page, router, edge, i, used) else (ALL to ALL)
            val outs = edge.fromSide?.let(::listOf) ?: baseOuts
            val intos = edge.toSide?.let(::listOf) ?: baseIntos
            freeOuts[i] = outs
            freeIntos[i] = intos
            val tree = trees[i]
            if (tree != null) {
                sides[i] = SideChoice(tree.points, tree.out, tree.into)
                continue
            }
            val found = router.best(edge, outs, intos, Offsets(), used)
            sides[i] = found
            use(edge, found.out, found.into)
            router.draw(edge, found.points)
        }
        router.forget()
        drawTrees()

        data class SharedEnd(val edge: Int, val isOut: Boolean, val toward: Double)
        val shared = LinkedHashMap<String, MutableList<SharedEnd>>()
        sides.forEachIndexed { i, side ->
            if (side == null || i in trees) return@forEachIndexed
            val edge = page.edges[i]
            for (isOut in booleanArrayOf(true, false)) {
                val id = if (isOut) edge.from else edge.to
                val s = if (isOut) side.out else side.into
                val upright = DiagramPorts.out(s).x != 0.0
                val pts = if (isOut) side.points else side.points.asReversed()
                if (pts.size < 2) continue
                val turn = pts.getOrNull(2) ?: pts[1]
                val own = DiagramPorts.center(router.node(id))
                val at = "${s.rawValue} $id"
                val first = abs(pts[1].x - pts[0].x) + abs(pts[1].y - pts[0].y)
                val delta = DiagramLayout.jsRound(if (upright) turn.y - own.y else turn.x - own.x)
                val toward = sign(delta) / (1.0 + first)
                shared.getOrPut(at) { ArrayList() }.add(SharedEnd(i, isOut, toward))
            }
        }
        val offsets = Array(page.edges.size) { Offsets() }
        for ((at, ends) in shared) {
            val space = at.indexOf(' ')
            if (space <= 0) continue
            val side = DiagramSide.fromRawOrNull(at.substring(0, space)) ?: continue
            val id = at.substring(space + 1)
            val node = router.node(id)
            if (ends.size < 2 || node.shape == DiagramNodeShape.DECISION) continue
            val length = if (DiagramPorts.out(side).x != 0.0) node.h else node.w
            val step = min(SPREAD, (length * 0.7) / (ends.size - 1))
            ends.sortWith(compareBy<SharedEnd> { it.toward }.thenBy { it.edge })
            val straightIdx = ends.indexOfFirst { it.toward == 0.0 }
            val middle = if (straightIdx >= 0) straightIdx.toDouble() else (ends.size - 1) / 2.0
            ends.forEachIndexed { idx, end ->
                val value = (idx - middle) * step
                if (end.isOut) offsets[end.edge].out = value else offsets[end.edge].into = value
            }
        }

        page.edges.forEachIndexed { i, edge ->
            val side = sides[i] ?: return@forEachIndexed
            if (i in trees) return@forEachIndexed
            val outDir = DiagramPorts.out(side.out)
            val intoDir = DiagramPorts.out(side.into)
            if (outDir.x != -intoDir.x || outDir.y != -intoDir.y) return@forEachIndexed
            val from = router.node(edge.from)
            val to = router.node(edge.to)
            val upright = outDir.x != 0.0
            val offset = offsets[i]
            val own = DiagramPorts.center(from)
            val other = DiagramPorts.center(to)
            val off = if (upright) {
                own.y + offset.out - (other.y + offset.into)
            } else {
                own.x + offset.out - (other.x + offset.into)
            }
            if (off == 0.0) return@forEachIndexed
            for (isInto in booleanArrayOf(true, false)) {
                val node = if (isInto) to else from
                val s = if (isInto) side.into else side.out
                val alone = shared["${s.rawValue} ${node.id}"]?.size == 1
                val cur = if (isInto) offset.into else offset.out
                val next = cur + if (isInto) off else -off
                val half = (if (upright) node.h else node.w) / 2.0
                if (!alone || node.shape == DiagramNodeShape.DECISION || abs(next) > half * 0.6) continue
                if (isInto) offset.into = next else offset.out = next
                return@forEachIndexed
            }
        }

        fun elbow(edge: DiagramEdge, side: SideChoice, offset: Offsets): List<DiagramPoint> {
            val short = router.best(edge, listOf(side.out), listOf(side.into), offset)
            if (short.clear && !(short.poor && fine)) return short.points
            val from = router.node(edge.from)
            val to = router.node(edge.to)
            val found = router.search(edge, side.out, side.into, offset)
                ?: if (short.clear) {
                    null
                } else {
                    router.search(
                        edge,
                        edge.fromSide ?: sideTo(from, to),
                        edge.toSide ?: sideTo(to, from),
                        Offsets(),
                    )
                }
            if (found == null) return short.points
            return if (!short.clear || router.price(found, edge) < router.price(short.points, edge)) {
                found
            } else {
                short.points
            }
        }

        fun way(edge: DiagramEdge, side: SideChoice, offset: Offsets): List<DiagramPoint> {
            val pts = elbow(edge, side, offset)
            return if (plain) router.smooth(pts, edge) else pts
        }

        class MutableEdgePath(
            val key: String,
            val edge: DiagramEdge,
            var points: List<DiagramPoint>,
            val curved: Boolean,
        )

        val loops = HashMap<String, Int>()
        val paths = page.edges.mapIndexed { i, edge ->
            val key = keys[i]
            val from = router.node(edge.from)
            val to = router.node(edge.to)
            val side = sides[i]
            if (side == null) {
                val n = loops[edge.from] ?: 0
                loops[edge.from] = n + 1
                val pts = selfLoop(from, n)
                router.draw(edge, pts)
                return@mapIndexed MutableEdgePath(key, edge, pts, curved = false)
            }
            val offset = offsets[i]
            if (edge.route == DiagramEdgeRoute.LINE) {
                val pts = listOf(
                    DiagramPorts.port(from, edge.fromSide ?: sideTo(from, to), if (edge.fromSide != null) offset.out else 0.0),
                    DiagramPorts.port(to, edge.toSide ?: sideTo(to, from), if (edge.toSide != null) offset.into else 0.0),
                )
                if (router.clear(pts, edge)) {
                    router.draw(edge, pts)
                    return@mapIndexed MutableEdgePath(key, edge, pts, curved = false)
                }
            }
            if (edge.route == DiagramEdgeRoute.CURVE) {
                val start = DiagramPorts.port(from, side.out, offset.out)
                val end = DiagramPorts.port(to, side.into, offset.into)
                val pull = max(30.0, hypot(end.x - start.x, end.y - start.y) * 0.4)
                val outDir = DiagramPorts.out(side.out)
                val intoDir = DiagramPorts.out(side.into)
                val pts = listOf(
                    start,
                    DiagramPoint(start.x + outDir.x * pull, start.y + outDir.y * pull),
                    DiagramPoint(end.x + intoDir.x * pull, end.y + intoDir.y * pull),
                    end,
                )
                if (router.clear(curveLines(pts), edge)) {
                    return@mapIndexed MutableEdgePath(key, edge, pts, curved = true)
                }
            }
            val tree = trees[i]
            if (tree != null) return@mapIndexed MutableEdgePath(key, edge, tree.points, curved = false)
            val pts = way(edge, side, offset)
            router.draw(edge, pts)
            MutableEdgePath(key, edge, pts, curved = false)
        }

        val solidBoxes = page.nodes.filter { it.shape != DiagramNodeShape.LANE }.map { it.box }
        val lines = Array(paths.size) { i ->
            val p = paths[i]
            if (p.curved) curveLines(p.points) else p.points
        }
        val labels = arrayOfNulls<EdgeLabelBox>(paths.size)
        fun updateLabel(i: Int) {
            val text = paths[i].edge.text
            if (text.isNullOrEmpty()) return
            val taken = ArrayList<DiagramBox>()
            for (n in labels.indices) {
                if (n != i) labels[n]?.let { taken.add(it.box) }
            }
            labels[i] = placeLabel(text, i, lines, solidBoxes, taken)
        }
        for (i in paths.indices) updateLabel(i)

        if (fine) {
            for (round in 0 until 3) {
                var moved = false
                for (i in paths.indices) {
                    val path = paths[i]
                    val words = ArrayList<DiagramBox>()
                    for (n in labels.indices) {
                        if (n != i) labels[n]?.let { words.add(it.box) }
                    }
                    val side = sides[i] ?: continue
                    if (path.curved || path.edge.route == DiagramEdgeRoute.LINE) continue
                    val runs = (1 until path.points.size).any { n ->
                        words.any { box -> cuts(path.points[n - 1], path.points[n], box) }
                    }
                    if (!runs) continue
                    router.forget(path.edge)
                    router.words = words
                    var pts = way(path.edge, side, offsets[i])
                    val alt = if (i in trees) {
                        pts
                    } else {
                        router.best(path.edge, freeOuts[i], freeIntos[i], Offsets(), used).points
                    }
                    if (router.price(alt, path.edge) + POOR < router.price(pts, path.edge)) pts = alt
                    if (
                        router.price(pts, path.edge) < router.price(path.points, path.edge) &&
                        (router.clear(pts, path.edge) || !router.clear(path.points, path.edge))
                    ) {
                        path.points = pts
                        lines[i] = pts
                        updateLabel(i)
                        moved = true
                    }
                    router.draw(path.edge, path.points)
                }
                if (!moved) break
                for (i in paths.indices) updateLabel(i)
            }
        }

        return paths.mapIndexed { i, path ->
            EdgePath(path.key, path.edge, path.points, path.curved, labels[i])
        }
    }

    private val LABEL_T = doubleArrayOf(0.5, 0.35, 0.65, 0.25, 0.75, 0.15, 0.85)

    private fun placeLabel(
        words: String,
        at: Int,
        lines: Array<List<DiagramPoint>>,
        solid: List<DiagramBox>,
        taken: List<DiagramBox>,
    ): EdgeLabelBox {
        val text = DiagramMeasure.clipText(words, MAX_LABEL, DiagramMeasure.LABEL_SIZE)
        val w = ceil(DiagramMeasure.textWidth(text, DiagramMeasure.LABEL_SIZE)) + 12.0
        val h = LABEL_HEIGHT
        val points = lines[at]
        val anchor = points.firstOrNull() ?: DiagramPoint(0.0, 0.0)
        var best = DiagramBox(anchor.x - w / 2.0, anchor.y - h / 2.0, w, h)
        var least = Double.POSITIVE_INFINITY
        for (i in 1 until points.size) {
            val a = points[i - 1]
            val b = points[i]
            val level = abs(a.x - b.x) >= abs(a.y - b.y)
            val length = hypot(a.x - b.x, a.y - b.y)
            for (t in LABEL_T) {
                val box = DiagramBox(
                    x = a.x + (b.x - a.x) * t - w / 2.0,
                    y = a.y + (b.y - a.y) * t - h / 2.0,
                    w = w,
                    h = h,
                )
                fun hit(other: DiagramBox, clear: Double): Boolean =
                    box.x < other.x + other.w + clear &&
                        other.x < box.x + w + clear &&
                        box.y < other.y + other.h + clear &&
                        other.y < box.y + h + clear
                var cost = abs(t - 0.5) * 40.0 - min(length, 200.0) * 0.3
                cost += max(0.0, (if (level) w + 16.0 else h + 12.0) - length) * 1.5
                for (node in solid) if (hit(node, 2.0)) cost += 500.0
                for (label in taken) if (hit(label, 2.0)) cost += 400.0
                lines.forEachIndexed { n, other ->
                    if (n == at) return@forEachIndexed
                    for (j in 1 until other.size) {
                        if (crosses(other[j - 1], other[j], box, 0.0) && cuts(other[j - 1], other[j], box)) {
                            cost += 160.0
                        }
                    }
                }
                if (cost < least) {
                    least = cost
                    best = box
                }
            }
        }
        return EdgeLabelBox(best.x, best.y, best.w, best.h, text)
    }
}
