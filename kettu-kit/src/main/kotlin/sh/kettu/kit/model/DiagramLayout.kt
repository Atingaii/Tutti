package sh.kettu.kit.model

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Automatic layout engine matching desktop `align.ts` and `layout.ts`.
 * Nodes with explicit coordinates keep them; unplaced nodes are laid out cleanly in ranks or swimlanes.
 */
object DiagramLayout {
    internal const val NEAR: Double = 24.0
    private const val RANK_GAP: Double = 56.0
    private const val NODE_GAP: Double = 28.0
    private const val LANE_PADDING: Double = 28.0
    private const val PART_GAP: Double = 48.0
    private const val LOOSE_IN_ROW: Int = 6
    private const val CLEAR: Double = 20.0
    private const val TRACK: Double = 14.0
    private const val TRACKS: Int = 3

    internal data class Flat(
        val a: Double,
        val c: Double,
        val la: Double,
        val lc: Double,
    )

    internal data class Tie(
        val from: String,
        val to: String,
        val pull: Double,
    )

    private data class Gap(
        val before: Int,
        val after: Int,
        val room: Double,
    )

    private data class Link(
        val from: String,
        val to: String,
        val back: Boolean = false,
    )

    private data class Item(
        val id: String,
        val la: Double,
        val lc: Double,
        val rank: Int,
        val decision: Boolean,
    )

    private data class Run(
        val sum: Double,
        val weight: Double,
        val count: Int,
    )

    private data class Extent(
        val a0: Double,
        val a1: Double,
        val c0: Double,
        val c1: Double,
    )

    private class Cell {
        val nodes = ArrayList<String>()
        var up: String? = null
        var down: String? = null
        var crossed: Boolean = false
    }

    /** Matches JS `Math.round(x)` (rounds half towards +Infinity). */
    internal fun jsRound(v: Double): Double {
        val r = floor(v + 0.5)
        return if (r == 0.0) 0.0 else r
    }

    internal fun sideways(direction: DiagramDirection): Boolean =
        direction == DiagramDirection.RIGHT || direction == DiagramDirection.LEFT

    internal fun flatten(box: DiagramBox, direction: DiagramDirection): Flat = when (direction) {
        DiagramDirection.RIGHT -> Flat(box.x, box.y, box.w, box.h)
        DiagramDirection.LEFT -> Flat(-box.x - box.w, box.y, box.w, box.h)
        DiagramDirection.DOWN -> Flat(box.y, box.x, box.h, box.w)
        DiagramDirection.UP -> Flat(-box.y - box.h, box.x, box.h, box.w)
    }

    internal fun flatten(node: PlacedDiagramNode, direction: DiagramDirection): Flat =
        flatten(node.box, direction)

    private fun unflatten(flat: Flat, direction: DiagramDirection): DiagramBox {
        val a = jsRound(flat.a)
        val c = jsRound(flat.c)
        return when (direction) {
            DiagramDirection.RIGHT -> DiagramBox(a, c, flat.la, flat.lc)
            DiagramDirection.LEFT -> DiagramBox(cleanZero(-a - flat.la), c, flat.la, flat.lc)
            DiagramDirection.DOWN -> DiagramBox(c, a, flat.lc, flat.la)
            DiagramDirection.UP -> DiagramBox(c, cleanZero(-a - flat.la), flat.lc, flat.la)
        }
    }

    private fun cleanZero(v: Double): Double = if (v == 0.0) 0.0 else v

    /** Connected components of [ids] under [links], each preserving page order. */
    internal fun joined(ids: List<String>, links: List<Pair<String, String>>): List<List<String>> {
        val head = LinkedHashMap<String, String>(ids.size)
        for (id in ids) head[id] = id
        fun find(id: String): String {
            var at = id
            while (head[at] != at) {
                val parent = head[at] ?: return at
                val grand = head[parent] ?: parent
                head[at] = grand
                at = grand
            }
            return at
        }
        for ((from, to) in links) {
            if (from in head && to in head) {
                head[find(from)] = find(to)
            }
        }
        val parts = LinkedHashMap<String, MutableList<String>>()
        for (id in ids) {
            val root = find(id)
            parts.getOrPut(root) { ArrayList() }.add(id)
        }
        return parts.values.toList()
    }

    private class Blocks(
        rows: List<List<String>>,
        size: (String) -> Double,
        private val gap: Double,
        private val ties: List<Tie>,
    ) {
        private val at: Map<String, Int>
        private val rows: List<IntArray>
        private val sizes: DoubleArray
        private var block: IntArray
        private var middle: DoubleArray
        private val gaps = ArrayList<Gap>()
        private var order: IntArray

        init {
            val ids = rows.flatten()
            val atMap = HashMap<String, Int>(ids.size)
            ids.forEachIndexed { idx, id -> atMap[id] = idx }
            this.at = atMap
            this.rows = rows.map { row -> IntArray(row.size) { i -> atMap[row[i]]!! } }
            this.sizes = DoubleArray(ids.size) { i -> size(ids[i]) }
            this.block = IntArray(ids.size) { it }
            val midList = DoubleArray(ids.size)
            var cursor = 0
            for (row in rows) {
                var total = -gap
                for (id in row) total += size(id) + gap
                var start = -total / 2.0
                row.forEachIndexed { i, id ->
                    val s = size(id)
                    midList[cursor++] = start + s / 2.0
                    start += s + gap
                    if (i > 0) {
                        val before = row[i - 1]
                        gaps.add(
                            Gap(
                                before = atMap[before]!!,
                                after = atMap[id]!!,
                                room = (size(before) + s) / 2.0 + gap,
                            ),
                        )
                    }
                }
            }
            this.middle = midList
            this.order = IntArray(ids.size) { it }
        }

        fun of(id: String): Double = at[id]?.let { middle[block[it]] } ?: 0.0

        private fun sorted(candidateBlock: IntArray): IntArray? {
            val waiting = LinkedHashMap<Int, Int>()
            for (own in candidateBlock) waiting[own] = 0
            val after = HashMap<Int, MutableList<Int>>()
            for (g in gaps) {
                val a = candidateBlock[g.before]
                val b = candidateBlock[g.after]
                waiting[b] = (waiting[b] ?: 0) + 1
                after.getOrPut(a) { ArrayList() }.add(b)
            }
            val out = ArrayList<Int>(waiting.size)
            for ((own, count) in waiting) {
                if (count == 0) out.add(own)
            }
            var i = 0
            while (i < out.size) {
                val curr = out[i++]
                for (next in after[curr].orEmpty()) {
                    val left = waiting[next]!! - 1
                    waiting[next] = left
                    if (left == 0) out.add(next)
                }
            }
            return if (out.size == waiting.size) out.toIntArray() else null
        }

        fun join(ids: List<String>): Boolean {
            val own = LinkedHashSet<Int>()
            for (id in ids) {
                val idx = at[id] ?: continue
                own.add(block[idx])
            }
            if (own.size < 2) return true
            val first = own.first()
            val candidate = IntArray(block.size) { i ->
                val of = block[i]
                if (of in own) first else of
            }
            val nextOrder = sorted(candidate) ?: return false
            var sum = 0.0
            var count = 0
            for (of in block) {
                if (of in own) {
                    sum += middle[of]
                    count++
                }
            }
            middle[first] = sum / count
            block = candidate
            order = nextOrder
            settle()
            return true
        }

        private fun spread(rounds: Int) {
            val mass = pulls().second
            val forwardBack = ArrayList<IntArray>(rows.size * 2)
            forwardBack.addAll(rows)
            for (r in rows.indices.reversed()) forwardBack.add(rows[r])
            repeat(rounds) {
                for (row in forwardBack) {
                    val runs = ArrayList<Run>(row.size)
                    val offsets = DoubleArray(row.size)
                    var offset = 0.0
                    for (i in row.indices) {
                        val node = row[i]
                        if (i > 0) offset += (sizes[row[i - 1]] + sizes[node]) / 2.0 + gap
                        offsets[i] = offset
                        val own = block[node]
                        var run = Run(
                            sum = (middle[own] - offset) * mass[own],
                            weight = mass[own],
                            count = 1,
                        )
                        while (runs.isNotEmpty()) {
                            val last = runs.last()
                            if (last.sum / last.weight <= run.sum / run.weight) break
                            run = Run(
                                sum = last.sum + run.sum,
                                weight = last.weight + run.weight,
                                count = last.count + run.count,
                            )
                            runs.removeAt(runs.lastIndex)
                        }
                        runs.add(run)
                    }
                    var idx = 0
                    for (run in runs) {
                        val base = run.sum / run.weight
                        repeat(run.count) {
                            middle[block[row[idx]]] = base + offsets[idx]
                            idx++
                        }
                    }
                }
            }
        }

        private fun settle() {
            spread(6)
            val up = middle.copyOf()
            val down = middle.copyOf()
            val before = HashMap<Int, MutableList<Gap>>()
            val after = HashMap<Int, MutableList<Gap>>()
            for (g in gaps) {
                val a = block[g.before]
                val b = block[g.after]
                before.getOrPut(b) { ArrayList() }.add(g)
                after.getOrPut(a) { ArrayList() }.add(g)
            }
            for (own in order) {
                for (g in before[own].orEmpty()) {
                    up[own] = max(up[own], up[block[g.before]] + g.room)
                }
            }
            for (i in order.indices.reversed()) {
                val own = order[i]
                for (g in after[own].orEmpty()) {
                    down[own] = min(down[own], down[block[g.after]] - g.room)
                }
            }
            for (own in order) {
                middle[own] = (up[own] + down[own]) / 2.0
            }
        }

        private fun pulls(): Pair<DoubleArray, DoubleArray> {
            val pull = DoubleArray(middle.size) { 0.001 }
            val sum = DoubleArray(middle.size) { i -> middle[i] * 0.001 }
            for (tie in ties) {
                val aIdx = at[tie.from] ?: continue
                val bIdx = at[tie.to] ?: continue
                val a = block[aIdx]
                val b = block[bIdx]
                if (a == b) continue
                sum[a] += middle[b] * tie.pull
                sum[b] += middle[a] * tie.pull
                pull[a] += tie.pull
                pull[b] += tie.pull
            }
            return sum to pull
        }

        fun relax(passes: Int) {
            repeat(passes) {
                val (sum, pull) = pulls()
                for (i in middle.indices) {
                    middle[i] = (middle[i] + sum[i] / pull[i]) / 2.0
                }
                spread(1)
            }
            settle()
        }

        fun straighten(chains: List<List<String>>) {
            val refused = HashSet<Int>()
            while (true) {
                var bestIdx = -1
                var least = NEAR
                for (idx in chains.indices) {
                    if (idx in refused) continue
                    val chain = chains[idx]
                    if (chain.size < 2) continue
                    val off = abs(of(chain.first()) - of(chain.last()))
                    if (off < least && off > 0.001) {
                        least = off
                        bestIdx = idx
                    }
                }
                if (bestIdx < 0) break
                val best = chains[bestIdx]
                if (!join(best) && !join(listOf(best.first(), best.last()))) {
                    refused.add(bestIdx)
                }
            }
            for (own in order) middle[own] = jsRound(middle[own])
        }
    }

    private fun forward(ids: List<String>, links: List<Link>): List<Link> {
        val out = LinkedHashMap<String, MutableList<Pair<String, Int>>>(ids.size)
        for (id in ids) out[id] = ArrayList()
        links.forEachIndexed { at, link -> out[link.from]?.add(link.to to at) }
        val state = HashMap<String, Int>(ids.size)
        val back = HashSet<Int>()
        data class Frame(val id: String, var next: Int)
        for (root in ids) {
            if (root in state) continue
            state[root] = 1
            val stack = ArrayList<Frame>()
            stack.add(Frame(root, 0))
            while (stack.isNotEmpty()) {
                val top = stack.last()
                val edges = out[top.id].orEmpty()
                if (top.next >= edges.size) {
                    state[top.id] = 2
                    stack.removeAt(stack.lastIndex)
                } else {
                    val (to, at) = edges[top.next++]
                    val s = state[to]
                    if (s == 1) {
                        back.add(at)
                    } else if (s == null) {
                        state[to] = 1
                        stack.add(Frame(to, 0))
                    }
                }
            }
        }
        return links.mapIndexed { at, link ->
            if (at in back) Link(from = link.to, to = link.from, back = true) else link
        }
    }

    private fun ranks(ids: List<String>, links: List<Link>): Map<String, Int> {
        val rank = LinkedHashMap<String, Int>(ids.size)
        val waiting = LinkedHashMap<String, Int>(ids.size)
        val out = LinkedHashMap<String, MutableList<String>>(ids.size)
        for (id in ids) {
            rank[id] = 0
            waiting[id] = 0
            out[id] = ArrayList()
        }
        for (link in links) {
            val fromOut = out[link.from] ?: continue
            val toWait = waiting[link.to] ?: continue
            waiting[link.to] = toWait + 1
            fromOut.add(link.to)
        }
        val ready = ArrayList<String>(ids.size)
        for (id in ids) if (waiting[id] == 0) ready.add(id)
        var i = 0
        while (i < ready.size) {
            val id = ready[i++]
            val nextRank = (rank[id] ?: 0) + 1
            for (to in out[id].orEmpty()) {
                val curRank = rank[to] ?: continue
                if (nextRank > curRank) rank[to] = nextRank
                val left = (waiting[to] ?: 0) - 1
                waiting[to] = left
                if (left == 0) ready.add(to)
            }
        }
        val hasBeforeSet = links.mapTo(HashSet()) { it.to }
        for (idx in ready.indices.reversed()) {
            val id = ready[idx]
            val next = out[id].orEmpty()
            if (id !in hasBeforeSet && next.isNotEmpty()) {
                val minNext = next.minOfOrNull { rank[it] ?: 0 } ?: continue
                rank[id] = minNext - 1
            }
        }
        return rank
    }

    private fun average(values: List<Double>): Double = values.sum() / values.size

    private fun rankGaps(
        page: DiagramPage,
        rank: Map<String, Int>,
    ): (Int, Int) -> Double {
        val gaps = HashMap<Int, Double>()
        val flat = sideways(page.direction ?: DiagramDirection.RIGHT)
        for (edge in page.edges) {
            val text = edge.text ?: continue
            if (text.isEmpty()) continue
            val a = rank[edge.from] ?: continue
            val b = rank[edge.to] ?: continue
            if (abs(a - b) != 1) continue
            val room = if (flat) min(180.0, DiagramMeasure.textWidth(text, 12.0)) + 44.0 else 64.0
            val key = min(a, b)
            gaps[key] = max(gaps[key] ?: RANK_GAP, room)
        }
        return { r, turns ->
            val room = gaps[r]
            (room ?: RANK_GAP) + max(0, min(turns, 16) - (if (room != null) 0 else TRACKS)) * TRACK
        }
    }

    private fun order(rows: List<MutableList<String>>, links: List<Pair<String, String>>) {
        val near = HashMap<String, MutableList<String>>()
        for ((from, to) in links) {
            near.getOrPut(from) { ArrayList() }.add(to)
            near.getOrPut(to) { ArrayList() }.add(from)
        }
        for (pass in 0 until 8) {
            val down = pass % 2 == 0
            for (i in 1 until rows.size) {
                val at = if (down) i else rows.size - 1 - i
                val otherRow = rows[if (down) at - 1 else at + 1]
                val other = HashMap<String, Int>(otherRow.size)
                otherRow.forEachIndexed { n, id -> other[id] = n }
                val weight = HashMap<String, Double>(rows[at].size)
                rows[at].forEachIndexed { n, id ->
                    val seen = near[id].orEmpty().mapNotNull { other[it]?.toDouble() }
                    weight[id] = if (seen.isNotEmpty()) average(seen) else n.toDouble()
                }
                rows[at].sortWith(compareBy { weight[it]!! })
            }
        }
    }

    private fun mainWays(
        rows: List<List<String>>,
        items: List<Item>,
        links: List<Link>,
    ): List<Pair<String, String>> {
        val place = HashMap<String, Pair<Int, Int>>()
        rows.forEachIndexed { rank, row ->
            row.forEachIndexed { idx, id -> place[id] = rank to idx }
        }
        val out = HashMap<String, MutableList<Link>>()
        for (link in links) out.getOrPut(link.from) { ArrayList() }.add(link)

        fun returns(from: String, to: String): Boolean {
            val seen = HashSet<String>().apply { add(from) }
            val queue = ArrayList<String>().apply { add(from) }
            while (queue.isNotEmpty()) {
                val at = queue.removeAt(queue.lastIndex)
                if (links.any { it.back && it.from == to && it.to == at }) return true
                for (link in out[at].orEmpty()) {
                    if (link.back || link.to in seen) continue
                    seen.add(link.to)
                    queue.add(link.to)
                }
            }
            return false
        }

        val main = ArrayList<Pair<String, String>>()
        for (item in items) {
            if (!item.decision) continue
            val rank = place[item.id]?.first ?: continue
            val next = LinkedHashSet<String>()
            for (link in out[item.id].orEmpty()) {
                if (!link.back && place[link.to]?.first == rank + 1) next.add(link.to)
            }
            if (next.isEmpty()) continue
            val nextList = next.toList()
            val sorted = nextList.sortedBy { place[it]?.second ?: 0 }
            val way = if (nextList.size == 2) {
                nextList.firstOrNull { to -> returns(to, item.id) } ?: nextList[0]
            } else {
                sorted[(sorted.size - 1) ushr 1]
            }
            main.add(item.id to way)
        }
        return main
    }

    private fun turnsAfter(links: List<Tie>, middle: (String) -> Double): Int {
        val spans = HashMap<String, Pair<Double, Double>>()
        val outs = HashMap<String, Int>()
        for (tie in links) outs[tie.from] = (outs[tie.from] ?: 0) + 1
        for (tie in links) {
            val a = middle(tie.from)
            val b = middle(tie.to)
            if (a == b) continue
            val key = if (outs[tie.from] == 1) "to ${tie.to}" else tie.from
            val cur = spans[key] ?: (a to a)
            spans[key] = min(cur.first, min(a, b)) to max(cur.second, max(a, b))
        }
        val all = spans.values.toList()
        var best = 0
        for (one in all) {
            var count = 0
            for (o in all) {
                if (o.first <= one.first && o.second >= one.first) count++
            }
            if (count > best) best = count
        }
        return best
    }

    private fun layPart(
        items: List<Item>,
        links: List<Link>,
        gap: (Int, Int) -> Double,
    ): Map<String, Flat> {
        if (items.isEmpty()) return emptyMap()
        val size = LinkedHashMap<String, Item>(items.size)
        for (item in items) size[item.id] = item
        val first = items.minOf { it.rank }
        val last = items.maxOf { it.rank }
        val rows = List(last - first + 1) { ArrayList<String>() }
        for (item in items) rows[item.rank - first].add(item.id)

        val decisions = items.filter { it.decision }.mapTo(HashSet()) { it.id }
        val heads = HashMap<String, MutableSet<String>>()
        for (link in links) heads.getOrPut(link.to) { HashSet() }.add(link.from)
        fun alone(id: String): Boolean = heads[id]?.size == 1
        fun parts(id: String): Boolean =
            id !in decisions && links.count { it.from == id && alone(it.to) } > 1

        val chain = ArrayList<Tie>()
        val ways = ArrayList<List<String>>()
        var thin = 0
        for (link in links) {
            val fromRank = size[link.from]?.rank ?: continue
            val toRank = size[link.to]?.rank ?: continue
            val way = ArrayList<String>()
            way.add(link.from)
            var r = fromRank + 1
            while (r < toRank && thin < 2000) {
                val id = "via ${thin++}"
                size[id] = Item(id, la = 0.0, lc = 4.0, rank = r, decision = false)
                val rowIdx = r - first
                if (rowIdx in rows.indices) rows[rowIdx].add(id)
                way.add(id)
                r++
            }
            way.add(link.to)
            ways.add(way)
            val over = when {
                !alone(link.to) -> 1.0
                parts(link.to) -> 0.05
                link.from in decisions -> 1.0
                else -> 8.0
            }
            val pullVal = if (way.size > 2) 0.1 else over
            for (idx in 1 until way.size) {
                chain.add(Tie(way[idx - 1], way[idx], pullVal))
            }
        }
        order(rows, chain.map { it.from to it.to })

        val blocks = Blocks(rows, { id -> size[id]!!.lc }, NODE_GAP, chain)
        for ((a, b) in mainWays(rows, items, links)) blocks.join(listOf(a, b))
        for (way in ways) {
            if (way.size > 3) blocks.join(way.subList(1, way.size - 1))
        }
        val nearPairs = LinkedHashSet<Pair<String, String>>()
        for (way in ways) {
            if (way.size == 2) nearPairs.add(way[0] to way[1])
        }
        val outs = HashMap<String, Int>()
        val ins = HashMap<String, Int>()
        for ((from, to) in nearPairs) {
            outs[from] = (outs[from] ?: 0) + 1
            ins[to] = (ins[to] ?: 0) + 1
        }
        for ((from, to) in nearPairs) {
            if (outs[from] == 1 && ins[to] == 1) blocks.join(listOf(from, to))
        }
        blocks.relax(100)

        val nextMap = LinkedHashMap<String, LinkedHashSet<String>>()
        for ((from, to) in nearPairs) nextMap.getOrPut(from) { LinkedHashSet() }.add(to)
        val meets = ArrayList<List<String>>()
        for ((from, overSet) in nextMap) {
            val count = LinkedHashMap<String, Int>()
            for (id in overSet) {
                for (to in nextMap[id].orEmpty()) count[to] = (count[to] ?: 0) + 1
            }
            for ((to, n) in count) {
                if (n > 1) meets.add(listOf(from, to))
            }
        }
        val straightTargets = ways + meets
        blocks.straighten(straightTargets)
        blocks.relax(50)
        blocks.straighten(straightTargets)

        val flats = LinkedHashMap<String, Flat>()
        var a = 0.0
        rows.forEachIndexed { idx, row ->
            val deep = row.maxOfOrNull { size[it]?.la ?: 0.0 } ?: 0.0
            val own = row.toHashSet()
            for (id in row) {
                if (id.startsWith("via ")) continue
                val item = size[id] ?: continue
                flats[id] = Flat(
                    a = a + (deep - item.la) / 2.0,
                    c = blocks.of(id) - item.lc / 2.0,
                    la = item.la,
                    lc = item.lc,
                )
            }
            val after = chain.filter { it.from in own }
            a += deep + gap(idx + first, turnsAfter(after) { blocks.of(it) })
        }
        return flats
    }

    private fun extent(flats: Iterable<Flat>): Extent {
        var a0 = Double.POSITIVE_INFINITY
        var a1 = Double.NEGATIVE_INFINITY
        var c0 = Double.POSITIVE_INFINITY
        var c1 = Double.NEGATIVE_INFINITY
        for (flat in flats) {
            a0 = min(a0, flat.a)
            a1 = max(a1, flat.a + flat.la)
            c0 = min(c0, flat.c)
            c1 = max(c1, flat.c + flat.lc)
        }
        if (a0 == Double.POSITIVE_INFINITY) return Extent(0.0, 0.0, 0.0, 0.0)
        return Extent(a0, a1, c0, c1)
    }

    private fun flatSize(node: DiagramNode, direction: DiagramDirection): Pair<Double, Double> {
        val (w, h) = DiagramMeasure.nodeSize(node)
        return if (sideways(direction)) w to h else h to w
    }

    private fun linksOf(page: DiagramPage): List<Link> {
        val nodes = page.nodes.filter { it.shape != DiagramNodeShape.LANE }.mapTo(HashSet()) { it.id }
        return page.edges
            .filter { it.from != it.to && it.from in nodes && it.to in nodes }
            .map { Link(it.from, it.to) }
    }

    private fun columns(
        nodes: List<DiagramNode>,
        laneOf: (String) -> Int,
        links: List<Link>,
    ): Pair<Map<String, Int>, (String) -> Int> {
        val column = LinkedHashMap<String, Int>()
        val cells = HashMap<Long, Cell>()
        fun cell(lane: Int, at: Int): Cell {
            val key = (lane.toLong() shl 32) xor (at.toLong() and 0xFFFFFFFFL)
            return cells.getOrPut(key) { Cell() }
        }
        fun straight(from: String, to: String, at: Int): Boolean {
            val a = laneOf(from)
            val b = laneOf(to)
            val down = b > a
            val own = cell(a, at)
            val nearVal = if (down) own.down else own.up
            val farVal = if (down) own.up else own.down
            if (nearVal != null && nearVal != from) return false
            if (own.nodes.size > 1 && farVal == from) return false
            for (lane in (min(a, b) + 1) until max(a, b)) {
                val mid = cell(lane, at)
                if (mid.nodes.isNotEmpty() || mid.crossed) return false
            }
            val other = cell(b, at)
            return other.nodes.isEmpty() && !other.crossed
        }
        fun joinCell(from: String, to: String, at: Int) {
            val a = laneOf(from)
            val b = laneOf(to)
            val down = b > a
            if (down) {
                cell(a, at).down = from
                cell(b, at).up = to
            } else {
                cell(a, at).up = from
                cell(b, at).down = to
            }
            for (lane in (min(a, b) + 1) until max(a, b)) cell(lane, at).crossed = true
        }
        fun open(lane: Int, at: Int): Boolean {
            val c = cell(lane, at)
            return !c.crossed && !(c.nodes.isNotEmpty() && c.up != null && c.up == c.down)
        }
        fun put(id: String, at: Int) {
            column[id] = at
            cell(laneOf(id), at).nodes.add(id)
        }

        val before = LinkedHashMap<String, MutableList<String>>(nodes.size)
        val after = LinkedHashMap<String, MutableList<String>>(nodes.size)
        for (n in nodes) {
            before[n.id] = ArrayList()
            after[n.id] = ArrayList()
        }
        for (link in links) {
            val bList = before[link.to] ?: continue
            val aList = after[link.from] ?: continue
            if (link.from !in bList) bList.add(link.from)
            if (link.to !in aList) aList.add(link.to)
        }
        val waiting = LinkedHashMap<String, Int>(nodes.size)
        for (n in nodes) waiting[n.id] = before[n.id]?.size ?: 0
        val ready = ArrayList<String>()
        for (n in nodes) {
            if (waiting[n.id] == 0 && after[n.id]?.isNotEmpty() == true) ready.add(n.id)
        }
        var idx = 0
        while (idx < ready.size) {
            val id = ready[idx++]
            val lane = laneOf(id)
            val from = before[id].orEmpty()
            var at = 0
            for (of in from) {
                val cand = (column[of] ?: 0) + (if (laneOf(of) == lane) 1 else 0)
                if (cand > at) at = cand
            }
            val beside = from.filter { column[it] == at }
            val across = beside.isNotEmpty() && beside.all { straight(it, id, at) }
            if (!across) {
                if (beside.isNotEmpty()) at += 1
                while (!open(lane, at)) at += 1
            }
            put(id, at)
            if (across) {
                for (of in beside) joinCell(of, id, at)
            }
            for (to in after[id].orEmpty()) {
                val left = (waiting[to] ?: 0) - 1
                waiting[to] = left
                if (left == 0) ready.add(to)
            }
        }
        for (rIdx in ready.indices.reversed()) {
            val id = ready[rIdx]
            if (before[id]?.isNotEmpty() == true) continue
            val lane = laneOf(id)
            val own = column[id] ?: continue
            val next = after[id].orEmpty()
            val first = next.minOfOrNull { column[it] ?: 0 } ?: continue
            if (first - 1 <= own) continue
            val beside = next.filter { column[it] == first }
            val across = beside.all { laneOf(it) != lane && straight(it, id, first) }
            if (!across && !open(lane, first - 1)) continue
            cell(lane, own).nodes.remove(id)
            put(id, if (across) first else first - 1)
            if (across) {
                for (to in beside) joinCell(to, id, first)
            }
        }
        val endMap = HashMap<Int, Int>()
        for ((id, at) in column) {
            val l = laneOf(id)
            endMap[l] = max(endMap[l] ?: 0, at + 1)
        }
        for (n in nodes) {
            if (n.id in column) continue
            val lane = laneOf(n.id)
            var at = endMap[lane] ?: 0
            while (!open(lane, at)) at += 1
            put(n.id, at)
            endMap[lane] = at + 1
        }
        val sideFn: (String) -> Int = { id ->
            val col = column[id]
            if (col == null) {
                0
            } else {
                val c = cell(laneOf(id), col)
                when {
                    c.up == id -> -1
                    c.down == id -> 1
                    else -> 0
                }
            }
        }
        return column to sideFn
    }

    private fun laneDepth(lane: DiagramNode, direction: DiagramDirection): Double {
        if (!sideways(direction)) return 196.0
        val stacked = DiagramMeasure.stackedTitle(lane.text, 260.0)?.length ?: 0.0
        return max(100.0, ceil(stacked) + 24.0)
    }

    private fun layLanes(
        page: DiagramPage,
        lanes: List<DiagramNode>,
        nodes: List<DiagramNode>,
        links: List<Link>,
        direction: DiagramDirection,
    ): Map<String, Flat> {
        val place = lanes.withIndex().associate { (i, lane) -> lane.id to i }
        val lanesOf = nodes.associate { node -> node.id to (place[node.lane ?: ""] ?: lanes.size) }
        val (rank, side) = columns(nodes, { lanesOf[it]!! }, links)
        val deepest = rank.values.maxOrNull() ?: 0
        val gap = rankGaps(page, rank)
        val sizes = nodes.associate { it.id to flatSize(it, direction) }
        val starts = DoubleArray(deepest + 1)
        var a = DiagramMeasure.LANE_TITLE + LANE_PADDING
        for (r in 0..deepest) {
            starts[r] = a
            val here = nodes.filter { rank[it.id] == r }
            if (here.isEmpty()) continue
            val maxLa = here.maxOf { sizes[it.id]!!.first }
            a += maxLa + gap(r, 0)
        }
        var long = a - RANK_GAP + LANE_PADDING
        for (lane in lanes) {
            long = max(long, flatSize(lane, direction).first)
        }
        val flats = LinkedHashMap<String, Flat>()
        val seat = HashMap<String, Double>()
        var c = 0.0
        val laneSlots: List<DiagramNode?> = lanes + listOf(null)
        for (lane in laneSlots) {
            val own = nodes.filter { it.lane == lane?.id }
            if (lane == null && own.isEmpty()) break
            if (lane == null) c += PART_GAP
            val rows = List(deepest + 1) { ArrayList<String>() }
            for (node in own) rows[rank[node.id]!!].add(node.id)
            val inside = own.mapTo(HashSet()) { it.id }
            order(
                rows,
                links.filter { it.from in inside && it.to in inside }.map { it.from to it.to },
            )
            for (row in rows) {
                fun pull(id: String): Int {
                    val s = side(id) * 2
                    if (s != 0) return s
                    val connected = links.any {
                        (it.to == id && it.from in seat) || (it.from == id && it.to in seat)
                    }
                    return if (connected) 0 else 1
                }
                row.sortWith(compareBy { pull(it) })
            }
            fun deep(row: List<String>): Double {
                var sum = -NODE_GAP
                for (id in row) sum += sizes[id]!!.second + NODE_GAP
                return sum
            }
            var wide = if (lane != null) laneDepth(lane, direction) else 0.0
            for (row in rows) {
                val cand = deep(row) + (if (lane != null) 2.0 * LANE_PADDING else 0.0)
                if (cand > wide) wide = cand
            }
            rows.forEachIndexed { r, row ->
                var colWidth = 0.0
                for ((id, sz) in sizes) {
                    if (rank[id] == r && sz.first > colWidth) colWidth = sz.first
                }
                var at = c + (wide - deep(row)) / 2.0
                for (id in row) {
                    val (la, lc) = sizes[id]!!
                    flats[id] = Flat(a = starts[r] + (colWidth - la) / 2.0, c = at, la = la, lc = lc)
                    seat[id] = at
                    at += lc + NODE_GAP
                }
            }
            if (lane != null) {
                flats[lane.id] = Flat(a = 0.0, c = c, la = long, lc = wide)
            }
            c += wide
        }
        return flats
    }

    private fun layWhole(page: DiagramPage, direction: DiagramDirection): Map<String, Flat> {
        val nodes = page.nodes.filter { it.shape != DiagramNodeShape.LANE }
        val ids = nodes.map { it.id }
        val links = forward(ids, linksOf(page))
        val lanes = page.nodes.filter { it.shape == DiagramNodeShape.LANE }
        if (lanes.isNotEmpty()) return layLanes(page, lanes, nodes, links, direction)

        val rank = ranks(ids, links)
        val gap = rankGaps(page, rank)
        val flats = LinkedHashMap<String, Flat>()
        val byId = nodes.associateBy { it.id }
        val parts = joined(ids, links.map { it.from to it.to })
        var c = 0.0
        for (part in parts) {
            if (part.size <= 1) continue
            val inside = part.toHashSet()
            val laid = layPart(
                items = part.map { id ->
                    val node = byId[id]!!
                    val (la, lc) = flatSize(node, direction)
                    Item(
                        id = id,
                        la = la,
                        lc = lc,
                        rank = rank[id]!!,
                        decision = node.shape == DiagramNodeShape.DECISION,
                    )
                },
                links = links.filter { it.from in inside },
                gap = gap,
            )
            val ext = extent(laid.values)
            for ((id, flat) in laid) {
                flats[id] = flat.copy(c = flat.c - ext.c0 + c)
            }
            c += ext.c1 - ext.c0 + PART_GAP
        }
        val loose = parts.filter { it.size == 1 }.map { it[0] }
        if (loose.isNotEmpty()) {
            val inRow = max(LOOSE_IN_ROW, ceil(sqrt(loose.size.toDouble())).toInt())
            var i = 0
            while (i < loose.size) {
                var a = 0.0
                var deep = 0.0
                val end = min(loose.size, i + inRow)
                for (j in i until end) {
                    val id = loose[j]
                    val (la, lc) = flatSize(byId[id]!!, direction)
                    flats[id] = Flat(a, c, la, lc)
                    a += la + NODE_GAP
                    deep = max(deep, lc)
                }
                c += deep + NODE_GAP
                i = end
            }
        }
        return flats
    }

    private fun overlaps(x: Flat, y: Flat, clear: Double): Boolean =
        x.a < y.a + y.la + clear &&
            y.a < x.a + x.la + clear &&
            x.c < y.c + y.lc + clear &&
            y.c < x.c + x.lc + clear

    private val STEPS: List<Pair<Double, Double>> = List(41 * 41) { i ->
        ((i % 41) - 20) * 20.0 to ((i / 41) - 20) * 20.0
    }.sortedWith(
        compareBy<Pair<Double, Double>> { hypot(it.first, it.second) }
            .thenByDescending { it.first }
            .thenByDescending { it.second },
    )

    private fun fitIn(page: DiagramPage, direction: DiagramDirection): Map<String, Flat> {
        val placed = LinkedHashMap<String, Flat>()
        val solid = ArrayList<Flat>()
        for (node in page.nodes) {
            if (!node.isPlaced) continue
            val flat = flatten(DiagramBox(node.x!!, node.y!!, node.w!!, node.h!!), direction)
            placed[node.id] = flat
            if (node.shape != DiagramNodeShape.LANE) solid.add(flat)
        }
        val added = LinkedHashMap<String, Flat>()
        val lanes = page.nodes.filter { it.shape == DiagramNodeShape.LANE }
        for (lane in lanes) {
            if (lane.id in placed) continue
            val all = extent(placed.values)
            val peer = lanes.firstNotNullOfOrNull { placed[it.id] }
            val own = page.nodes.filter { it.lane == lane.id }
            val sizes = own.map { flatSize(it, direction) }
            var lc = laneDepth(lane, direction)
            for ((_, slc) in sizes) lc = max(lc, slc + 2.0 * LANE_PADDING)
            val gapC = if (peer != null) 0.0 else PART_GAP
            val flat = Flat(
                a = peer?.a ?: all.a0,
                c = all.c1 + gapC,
                la = peer?.la ?: max(480.0, all.a1 - all.a0),
                lc = lc,
            )
            placed[lane.id] = flat
            added[lane.id] = flat
        }
        val nodes = page.nodes.filter { it.shape != DiagramNodeShape.LANE }
        val ids = nodes.map { it.id }
        val links = forward(ids, linksOf(page))
        val rank = ranks(ids, links)
        val laneFlats = lanes.map { placed[it.id]!! }
        val waiting = nodes
            .filter { it.id !in placed }
            .sortedBy { rank[it.id] ?: 0 }

        for (node in waiting) {
            val (la, lc) = flatSize(node, direction)
            val lane = node.lane?.let { placed[it] }
            val before = links.mapNotNull { if (it.to == node.id) placed[it.from] else null }
            val after = links.mapNotNull { if (it.from == node.id) placed[it.to] else null }
            fun mid(flats: List<Flat>): Double = average(flats.map { it.c + it.lc / 2.0 })
            fun end(flats: List<Flat>): Double = flats.maxOf { it.a + it.la }
            val start = after.minOfOrNull { it.a } ?: Double.POSITIVE_INFINITY
            val own = if (lane != null) {
                solid.filter { it.c >= lane.c && it.c + it.lc <= lane.c + lane.lc }
            } else {
                emptyList()
            }
            var a = when {
                before.isNotEmpty() && after.isNotEmpty() && start > end(before) ->
                    (end(before) + start - la) / 2.0
                before.isNotEmpty() -> end(before) + RANK_GAP
                after.isNotEmpty() -> start - RANK_GAP - la
                lane != null -> if (own.isNotEmpty()) end(own) + RANK_GAP else lane.a + DiagramMeasure.LANE_TITLE + LANE_PADDING
                else -> extent(placed.values).a0
            }
            val around = before + after
            var c = when {
                around.isNotEmpty() -> mid(around) - lc / 2.0
                lane != null -> lane.c + (lane.lc - lc) / 2.0
                else -> extent(placed.values).c1 + PART_GAP
            }
            if (lane != null) {
                val slack = max(0.0, (lane.lc - lc) / 2.0)
                val pad = min(LANE_PADDING / 2.0, slack)
                c = min(max(c, lane.c + pad), lane.c + lane.lc - lc - pad)
                a = max(a, lane.a + DiagramMeasure.LANE_TITLE + LANE_PADDING / 2.0)
            }
            fun free(flat: Flat): Boolean {
                if (solid.any { overlaps(flat, it, CLEAR) }) return false
                if (lane == null) return laneFlats.none { overlaps(flat, it, CLEAR) }
                val edgePad = min(8.0, (lane.lc - lc) / 2.0)
                return flat.c >= lane.c + edgePad &&
                    flat.c + lc <= lane.c + lane.lc - edgePad &&
                    flat.a >= lane.a + DiagramMeasure.LANE_TITLE + 8.0
            }
            fun neat(flat: Flat): Boolean {
                if (lanes.isNotEmpty()) return true
                return around.all { f ->
                    val off = abs(f.c + f.lc / 2.0 - flat.c - lc / 2.0)
                    off == 0.0 || off >= NEAR
                }
            }
            var chosen: Flat? = null
            for ((sa, sc) in STEPS) {
                val near = Flat(a + sa, c + sc, la, lc)
                if (!free(near)) continue
                if (neat(near)) {
                    chosen = near
                    break
                }
                if (chosen == null) chosen = near
            }
            val finalFlat = chosen ?: if (lane != null) {
                val maxEnd = max(lane.a + lane.la, solid.maxOfOrNull { it.a + it.la } ?: (lane.a + lane.la))
                Flat(maxEnd + RANK_GAP, c, la, lc)
            } else {
                Flat(a, extent(placed.values).c1 + PART_GAP, la, lc)
            }
            placed[node.id] = finalFlat
            added[node.id] = finalFlat
            solid.add(finalFlat)
        }

        var reach = Double.NEGATIVE_INFINITY
        for (node in waiting) {
            val laneId = node.lane ?: continue
            val flat = added[laneId] ?: placed[laneId] ?: continue
            val own = added[node.id] ?: continue
            val needed = own.a + own.la + LANE_PADDING
            if (needed > flat.a + flat.la) reach = max(reach, needed)
        }
        if (reach > Double.NEGATIVE_INFINITY && laneFlats.isNotEmpty()) {
            val ends = laneFlats.map { it.a + it.la }
            val even = ends.maxOrNull() ?: return added
            lanes.forEachIndexed { idx, lane ->
                val flat = laneFlats[idx]
                val holds = waiting.any { node ->
                    val own = added[node.id] ?: return@any false
                    node.lane == lane.id && (own.a + own.la + LANE_PADDING > flat.a + flat.la)
                }
                if (!holds && ends[idx] != even) return@forEachIndexed
                added[lane.id] = flat.copy(la = max(flat.la, reach - flat.a))
            }
        }
        return added
    }

    /** Places every node on [page]; nodes that already have a full box keep their exact coordinates. */
    fun placeNodes(page: DiagramPage): PlacedDiagramPage {
        if (page.nodes.isEmpty()) {
            return PlacedDiagramPage(page.id, page.name, page.direction, emptyList(), emptyList())
        }
        val direction = page.direction ?: DiagramDirection.RIGHT
        val uniqueNodes = page.nodes.distinctBy { it.id }
        val nodeIds = uniqueNodes.mapTo(HashSet(uniqueNodes.size)) { it.id }
        val validEdges = page.edges.filter { it.from in nodeIds && it.to in nodeIds }
        val sized = uniqueNodes.map { node ->
            val validX = node.x?.takeIf { it.isFinite() }
            val validY = node.y?.takeIf { it.isFinite() }
            val validW = node.w?.takeIf { it.isFinite() && it > 0.0 }
            val validH = node.h?.takeIf { it.isFinite() && it > 0.0 }
            val clean = if (validX != null && validY != null) {
                node.copy(x = validX, y = validY, w = validW, h = validH)
            } else {
                node.copy(x = null, y = null, w = validW, h = validH)
            }
            if (clean.x == null || clean.isPlaced) {
                clean
            } else {
                val (w, h) = DiagramMeasure.nodeSize(clean)
                clean.copy(w = w, h = h)
            }
        }
        if (sized.all { it.isPlaced }) {
            return PlacedDiagramPage(
                id = page.id,
                name = page.name,
                direction = page.direction,
                nodes = sized.map {
                    PlacedDiagramNode(it.id, it.shape, it.text, it.color, it.lane, it.x!!, it.y!!, it.w!!, it.h!!)
                },
                edges = validEdges,
            )
        }
        val sizedPage = page.copy(nodes = sized, edges = validEdges)
        val hasSomePlaced = sized.any { it.isPlaced }
        val flats = if (hasSomePlaced) fitIn(sizedPage, direction) else layWhole(sizedPage, direction)
        var boxes = flats.mapValues { (_, flat) -> unflatten(flat, direction) }
        if (!hasSomePlaced && boxes.isNotEmpty()) {
            val minX = boxes.values.minOf { it.x }
            val minY = boxes.values.minOf { it.y }
            boxes = boxes.mapValues { (_, box) ->
                box.copy(x = cleanZero(box.x - minX), y = cleanZero(box.y - minY))
            }
        }
        val placedNodes = sized.map { node ->
            val box = boxes[node.id]
            if (box != null) {
                PlacedDiagramNode(node.id, node.shape, node.text, node.color, node.lane, box.x, box.y, box.w, box.h)
            } else {
                PlacedDiagramNode(node.id, node.shape, node.text, node.color, node.lane, node.x!!, node.y!!, node.w!!, node.h!!)
            }
        }
        return PlacedDiagramPage(page.id, page.name, page.direction, placedNodes, validEdges)
    }
}
