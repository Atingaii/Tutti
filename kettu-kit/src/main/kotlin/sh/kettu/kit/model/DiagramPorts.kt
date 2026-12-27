package sh.kettu.kit.model

import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Node port geometry matching desktop `src/shared/diagram/ports.ts`.
 */
object DiagramPorts {
    const val STUB: Double = 14.0
    const val DATA_RIM: Double = 9.0

    val OUT: Map<DiagramSide, DiagramPoint> = mapOf(
        DiagramSide.TOP to DiagramPoint(0.0, -1.0),
        DiagramSide.RIGHT to DiagramPoint(1.0, 0.0),
        DiagramSide.BOTTOM to DiagramPoint(0.0, 1.0),
        DiagramSide.LEFT to DiagramPoint(-1.0, 0.0),
    )

    fun out(side: DiagramSide): DiagramPoint = OUT[side] ?: DiagramPoint(1.0, 0.0)

    fun center(box: DiagramBox): DiagramPoint =
        DiagramPoint(box.x + box.w / 2.0, box.y + box.h / 2.0)

    fun center(node: PlacedDiagramNode): DiagramPoint =
        DiagramPoint(node.x + node.w / 2.0, node.y + node.h / 2.0)

    /**
     * Returns the attachment point at [offset] along [side] on [node]'s outline.
     * Decisions always attach at their four diamond vertices (`offset = 0`).
     */
    fun port(node: PlacedDiagramNode, side: DiagramSide, offset: Double): DiagramPoint {
        val mid = center(node)
        val upright = side == DiagramSide.LEFT || side == DiagramSide.RIGHT
        val half = (if (upright) node.h else node.w) / 2.0
        val reach = (if (upright) node.w else node.h) / 2.0
        val off = if (node.shape == DiagramNodeShape.DECISION) {
            0.0
        } else {
            max(-half * 0.8, min(half * 0.8, offset))
        }
        var inset = 0.0
        if (node.shape == DiagramNodeShape.START_END && upright) {
            val r = min(node.h / 2.0, node.w / 2.0)
            inset = r - sqrt(max(0.0, r * r - off * off))
        } else if (node.shape == DiagramNodeShape.DATA && !upright && half > 0.0) {
            val ratio = off / half
            inset = DATA_RIM * (1.0 - sqrt(max(0.0, 1.0 - ratio * ratio)))
        }
        val dir = out(side)
        return DiagramPoint(
            x = mid.x + dir.x * (reach - inset) + (if (upright) 0.0 else off),
            y = mid.y + dir.y * (reach - inset) + (if (upright) off else 0.0),
        )
    }
}
