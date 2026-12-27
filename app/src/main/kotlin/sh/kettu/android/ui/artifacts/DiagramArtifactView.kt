package cn.sparkon.tutti.ui.artifacts

import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.DotMatrix
import sh.kettu.kit.model.Diagram
import sh.kettu.kit.model.DiagramBox
import sh.kettu.kit.model.DiagramCameraState
import sh.kettu.kit.model.DiagramDrawing
import sh.kettu.kit.model.DiagramEdgeRoute
import sh.kettu.kit.model.DiagramMeasure
import sh.kettu.kit.model.DiagramNodeShape
import sh.kettu.kit.model.DiagramPage
import sh.kettu.kit.model.DiagramPalette
import sh.kettu.kit.model.DiagramPoint
import sh.kettu.kit.model.DiagramPorts
import sh.kettu.kit.model.PlacedDiagramNode
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Prebuilt world-space vector paths for a [DiagramDrawing.PageDrawing], computed once per page. */
private class PreparedDiagramPaths(
    val laneBands: List<Path>,
    val laneStrips: List<Path>,
    val edgeLines: List<Path>,
    val edgeHeads: List<Path?>,
    val edgeLabelRects: List<Path?>,
    val nodeOutlines: List<Path?>,
    val nodeDetails: List<Path?>,
)

private fun buildRoundRectPath(box: DiagramBox, radius: Float): Path {
    val r = min(radius, min(box.w.toFloat() / 2f, box.h.toFloat() / 2f)).coerceAtLeast(0f)
    return Path().apply {
        addRoundRect(
            RoundRect(
                left = box.x.toFloat(),
                top = box.y.toFloat(),
                right = (box.x + box.w).toFloat(),
                bottom = (box.y + box.h).toFloat(),
                cornerRadius = CornerRadius(r, r),
            ),
        )
    }
}

private fun buildNodeOutlinePath(node: PlacedDiagramNode): Path? {
    val x = node.x.toFloat()
    val y = node.y.toFloat()
    val w = node.w.toFloat()
    val h = node.h.toFloat()
    return when (node.shape) {
        DiagramNodeShape.TEXT -> null
        DiagramNodeShape.START_END -> buildRoundRectPath(node.box, h / 2f)
        DiagramNodeShape.DECISION -> Path().apply {
            moveTo(x + w / 2f, y)
            lineTo(x + w, y + h / 2f)
            lineTo(x + w / 2f, y + h)
            lineTo(x, y + h / 2f)
            close()
        }
        DiagramNodeShape.DATA -> {
            val rim = min(DiagramPorts.DATA_RIM.toFloat(), h / 4f).coerceAtLeast(1f)
            Path().apply {
                // Top ellipse upper half (180 -> 360 deg), right edge down, bottom ellipse lower half (0 -> 180 deg), left edge up
                arcTo(
                    rect = Rect(x, y, x + w, y + 2f * rim),
                    startAngleDegrees = 180f,
                    sweepAngleDegrees = 180f,
                    forceMoveTo = true,
                )
                lineTo(x + w, y + h - rim)
                arcTo(
                    rect = Rect(x, y + h - 2f * rim, x + w, y + h),
                    startAngleDegrees = 0f,
                    sweepAngleDegrees = 180f,
                    forceMoveTo = false,
                )
                close()
            }
        }
        DiagramNodeShape.NOTE -> {
            val fold = min(14f, min(w / 3f, h / 3f))
            Path().apply {
                moveTo(x, y)
                lineTo(x + w - fold, y)
                lineTo(x + w, y + fold)
                lineTo(x + w, y + h)
                lineTo(x, y + h)
                close()
            }
        }
        DiagramNodeShape.STEP, DiagramNodeShape.LANE -> buildRoundRectPath(node.box, 8f)
    }
}

private fun buildNodeDetailPath(node: PlacedDiagramNode): Path? {
    val x = node.x.toFloat()
    val y = node.y.toFloat()
    val w = node.w.toFloat()
    val h = node.h.toFloat()
    return when (node.shape) {
        DiagramNodeShape.DATA -> {
            val rim = min(DiagramPorts.DATA_RIM.toFloat(), h / 4f).coerceAtLeast(1f)
            Path().apply {
                arcTo(
                    rect = Rect(x, y, x + w, y + 2f * rim),
                    startAngleDegrees = 180f,
                    sweepAngleDegrees = -180f,
                    forceMoveTo = true,
                )
            }
        }
        DiagramNodeShape.NOTE -> {
            val fold = min(14f, min(w / 3f, h / 3f))
            Path().apply {
                moveTo(x + w - fold, y)
                lineTo(x + w - fold, y + fold)
                lineTo(x + w, y + fold)
            }
        }
        else -> null
    }
}

private fun buildRoundedPolylinePath(points: List<DiagramPoint>, radius: Double): Path {
    val path = Path()
    if (points.isEmpty()) return path
    path.moveTo(points[0].x.toFloat(), points[0].y.toFloat())
    if (points.size == 1) return path
    for (i in 1 until points.lastIndex) {
        val before = points[i - 1]
        val p = points[i]
        val after = points[i + 1]
        val a = hypot(p.x - before.x, p.y - before.y)
        val b = hypot(after.x - p.x, after.y - p.y)
        val r = min(radius, min(a / 2.0, b / 2.0))
        if (r < 0.5 || a == 0.0 || b == 0.0) {
            path.lineTo(p.x.toFloat(), p.y.toFloat())
            continue
        }
        val enterX = (p.x + ((before.x - p.x) * r) / a).toFloat()
        val enterY = (p.y + ((before.y - p.y) * r) / a).toFloat()
        val exitX = (p.x + ((after.x - p.x) * r) / b).toFloat()
        val exitY = (p.y + ((after.y - p.y) * r) / b).toFloat()
        path.lineTo(enterX, enterY)
        path.quadraticTo(p.x.toFloat(), p.y.toFloat(), exitX, exitY)
    }
    val last = points.last()
    path.lineTo(last.x.toFloat(), last.y.toFloat())
    return path
}

private fun buildEdgeLinePath(edge: DiagramDrawing.DrawnEdge): Path {
    val pts = edge.points
    if (edge.curved && pts.size >= 4) {
        return Path().apply {
            moveTo(pts[0].x.toFloat(), pts[0].y.toFloat())
            cubicTo(
                pts[1].x.toFloat(),
                pts[1].y.toFloat(),
                pts[2].x.toFloat(),
                pts[2].y.toFloat(),
                pts[3].x.toFloat(),
                pts[3].y.toFloat(),
            )
        }
    }
    val radius = if (edge.edge.route == DiagramEdgeRoute.CURVE) 28.0 else 8.0
    return buildRoundedPolylinePath(pts, radius)
}

private fun buildArrowHeadsPath(heads: List<DiagramDrawing.DrawnArrowHead>): Path? {
    if (heads.isEmpty()) return null
    return Path().apply {
        for (h in heads) {
            moveTo(h.tip.x.toFloat(), h.tip.y.toFloat())
            lineTo(h.leftWing.x.toFloat(), h.leftWing.y.toFloat())
            lineTo(h.rightWing.x.toFloat(), h.rightWing.y.toFloat())
            close()
        }
    }
}

private fun prepareDiagramPaths(drawing: DiagramDrawing.PageDrawing): PreparedDiagramPaths =
    PreparedDiagramPaths(
        laneBands = drawing.lanes.map { buildRoundRectPath(it.node.box, 10f) },
        laneStrips = drawing.lanes.map { buildRoundRectPath(it.strip, 10f) },
        edgeLines = drawing.edges.map(::buildEdgeLinePath),
        edgeHeads = drawing.edges.map { buildArrowHeadsPath(it.heads) },
        edgeLabelRects = drawing.edges.map { it.label?.let { lbl -> buildRoundRectPath(lbl.box, 5f) } },
        nodeOutlines = drawing.nodes.map { buildNodeOutlinePath(it.node) },
        nodeDetails = drawing.nodes.map { buildNodeDetailPath(it.node) },
    )

/** Per-page layout and routing status cached inside [DiagramArtifactView]. */
internal sealed interface DiagramPageRenderState {
    data object Loading : DiagramPageRenderState
    data class Ready(val drawing: DiagramDrawing.PageDrawing) : DiagramPageRenderState
    data object Failed : DiagramPageRenderState
}

/**
 * Lays out and routes [page], converting unexpected failures into [DiagramPageRenderState.Failed]
 * while letting coroutine [CancellationException] propagate.
 */
internal fun computeDiagramPageRenderState(
    page: DiagramPage,
    drawer: (DiagramPage) -> DiagramDrawing.PageDrawing = DiagramDrawing::drawPage,
): DiagramPageRenderState = try {
    DiagramPageRenderState.Ready(drawer(page))
} catch (ce: CancellationException) {
    throw ce
} catch (_: Throwable) {
    DiagramPageRenderState.Failed
}

/**
 * Native Compose viewer for `diagram` (`diagram.json`) artifacts.
 * Supports pan, pinch-to-zoom around finger centroid, fit-to-screen, multi-page switching,
 * light/dark palette parity with desktop, viewport culling for smooth large-graph interaction,
 * and deterministic TalkBack reading order across every node on the page.
 */
@Composable
internal fun DiagramArtifactView(
    diagram: Diagram,
    initialPageId: String? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val palette = if (colors.isDark) DiagramPalette.DARK else DiagramPalette.LIGHT

    if (diagram.pages.isEmpty()) {
        DiagramUnreadablePageNotice(
            modifier = modifier
                .fillMaxSize()
                .background(Color(palette.groundArgb)),
        )
        return
    }

    val initialIdx = remember(diagram, initialPageId) {
        if (!initialPageId.isNullOrBlank()) {
            diagram.pages.indexOfFirst { it.id == initialPageId }.takeIf { it >= 0 } ?: 0
        } else {
            0
        }
    }
    var selectedPageIdx by remember(diagram, initialPageId) { mutableIntStateOf(initialIdx) }
    val activePage: DiagramPage = diagram.pages[selectedPageIdx.coerceIn(0, diagram.pages.lastIndex)]

    // Per-page saved camera and cached drawing so switching tabs never flashes the previous page
    // and returning to an already laid-out page renders immediately without re-running drawPage.
    val savedCameras = remember(diagram) { mutableStateMapOf<String, DiagramCameraState>() }
    val userMovedPages = remember(diagram) { mutableStateMapOf<String, Boolean>() }
    val pageStates = remember(diagram) { mutableStateMapOf<String, DiagramPageRenderState>() }

    // Precompute layout and edge routing off the UI thread so large graphs never stall frames.
    LaunchedEffect(diagram, activePage.id) {
        if (activePage.nodes.isEmpty()) return@LaunchedEffect
        if (pageStates[activePage.id] != null) return@LaunchedEffect
        val computed = withContext(Dispatchers.Default) {
            computeDiagramPageRenderState(activePage)
        }
        pageStates[activePage.id] = computed
    }

    val activeState = pageStates[activePage.id] ?: DiagramPageRenderState.Loading

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groundArgb)),
    ) {
        if (diagram.pages.size > 1) {
            DiagramPagePickerBar(
                pages = diagram.pages,
                selectedIndex = selectedPageIdx.coerceIn(0, diagram.pages.lastIndex),
                onSelect = { selectedPageIdx = it },
            )
            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
        }

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            when {
                activePage.nodes.isEmpty() -> {
                    DiagramEmptyPageNotice(modifier = Modifier.fillMaxSize())
                }
                activeState is DiagramPageRenderState.Loading -> {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 22.dp, color = colors.fox, animated = true)
                    }
                }
                activeState is DiagramPageRenderState.Failed -> {
                    DiagramUnreadablePageNotice(modifier = Modifier.fillMaxSize())
                }
                activeState is DiagramPageRenderState.Ready -> {
                    key(activePage.id) {
                        DiagramCanvasStage(
                            pageId = activePage.id,
                            drawing = activeState.drawing,
                            palette = palette,
                            savedCamera = savedCameras[activePage.id],
                            userMoved = userMovedPages[activePage.id] == true,
                            onCameraChanged = { cam, movedByUser ->
                                savedCameras[activePage.id] = cam
                                if (movedByUser) userMovedPages[activePage.id] = true
                            },
                            onResetMoved = { userMovedPages[activePage.id] = false },
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DiagramPagePickerBar(
    pages: List<DiagramPage>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
) {
    val colors = Palette.colors
    val listDescription = KettuStrings.t("Diagram pages")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.app)
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 12.dp, vertical = 7.dp)
            .semantics {
                contentDescription = listDescription
                isTraversalGroup = true
            },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        pages.forEachIndexed { idx, page ->
            val isSelected = idx == selectedIndex
            Box(
                modifier = Modifier
                    .heightIn(min = 36.dp)
                    .widthIn(min = 44.dp, max = 220.dp)
                    .clip(CircleShape)
                    .background(if (isSelected) colors.inkFill else colors.subtle)
                    .border(
                        width = if (isSelected) 0.dp else 0.5.dp,
                        color = if (isSelected) Color.Transparent else colors.line,
                        shape = CircleShape,
                    )
                    .semantics {
                        selected = isSelected
                        role = Role.Tab
                    }
                    .clickable { onSelect(idx) }
                    .padding(horizontal = 13.dp, vertical = 7.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = page.name.ifBlank { "${idx + 1}" },
                    style = KettuType.buttonSmall.copy(
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = if (isSelected) colors.onFill else colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun DiagramEmptyPageNotice(modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Box(
        modifier = modifier.padding(horizontal = 24.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Flowchart, size = 30.dp, tint = colors.faint)
            Text(
                text = KettuStrings.t("This page has no nodes yet."),
                style = KettuType.body,
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun DiagramUnreadablePageNotice(modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Box(
        modifier = modifier.padding(horizontal = 24.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = KettuStrings.t("This diagram could not be parsed."),
            style = KettuType.body,
            color = colors.ink3,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun DiagramCanvasStage(
    pageId: String,
    drawing: DiagramDrawing.PageDrawing,
    palette: DiagramPalette,
    savedCamera: DiagramCameraState?,
    userMoved: Boolean,
    onCameraChanged: (DiagramCameraState, Boolean) -> Unit,
    onResetMoved: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val prepared = remember(drawing) { prepareDiagramPaths(drawing) }

    // Pre-allocated Paints reused across frames (never allocated inside Canvas draw).
    val laneTypeface = remember {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            Typeface.create(Typeface.DEFAULT, 600, false)
        } else {
            Typeface.DEFAULT_BOLD
        }
    }
    val textPaint = remember {
        Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG)
    }
    val lanePaint = remember(laneTypeface) {
        Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            typeface = laneTypeface
            textAlign = Paint.Align.CENTER
        }
    }
    val labelPaint = remember {
        Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            textAlign = Paint.Align.CENTER
        }
    }
    val dashedEffect = remember { PathEffect.dashPathEffect(floatArrayOf(5f, 4f), 0f) }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groundArgb))
            .clipToBounds(),
    ) {
        val viewportWDp = maxWidth.value.toDouble().coerceAtLeast(1.0)
        val viewportHDp = maxHeight.value.toDouble().coerceAtLeast(1.0)
        val pxPerDp = density.density.coerceAtLeast(0.5f)
        val compactHeight = viewportHDp < 360.0
        val bottomInsetDp = if (compactHeight) 56.0 else 72.0

        fun computeFit(): DiagramCameraState = DiagramCameraState.fitToViewport(
            bounds = drawing.bounds,
            viewportWidth = viewportWDp,
            viewportHeight = viewportHDp,
            insetTop = if (compactHeight) 4.0 else 8.0,
            insetBottom = bottomInsetDp,
            padding = if (compactHeight) 10.0 else 20.0,
        )

        var camera by remember(pageId) {
            mutableStateOf(savedCamera ?: computeFit())
        }

        // Re-fit automatically when the page changes or the device rotates before manual pan/zoom.
        LaunchedEffect(pageId, drawing.bounds, viewportWDp, viewportHDp) {
            if (!userMoved || savedCamera == null) {
                val fitted = computeFit()
                camera = fitted
                onCameraChanged(fitted, false)
            }
        }

        // 1) Interactive gesture + vector canvas layer
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(pageId, drawing, pxPerDp) {
                    detectTransformGestures { centroid, pan, gestureZoom, _ ->
                        val next = camera.zoomAroundAnchor(
                            zoomFactor = gestureZoom.toDouble(),
                            anchorX = (centroid.x / pxPerDp).toDouble(),
                            anchorY = (centroid.y / pxPerDp).toDouble(),
                            panDeltaX = (pan.x / pxPerDp).toDouble(),
                            panDeltaY = (pan.y / pxPerDp).toDouble(),
                        )
                        camera = next
                        onCameraChanged(next, true)
                    }
                }
                .pointerInput(pageId, drawing, viewportWDp, viewportHDp, pxPerDp) {
                    detectTapGestures(
                        onDoubleTap = { pos ->
                            val fit = computeFit()
                            val nearFit = abs(camera.zoom - fit.zoom) < 0.05
                            val next = if (nearFit && fit.zoom < 1.2) {
                                val target = min(1.8, max(1.0, fit.zoom * 2.0))
                                camera.zoomTo(
                                    targetZoom = target,
                                    anchorX = (pos.x / pxPerDp).toDouble(),
                                    anchorY = (pos.y / pxPerDp).toDouble(),
                                )
                            } else {
                                onResetMoved()
                                fit
                            }
                            camera = next
                            onCameraChanged(next, next != fit)
                        },
                    )
                },
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val zoom = camera.zoom.toFloat()
                val worldToPx = zoom * pxPerDp
                val panPxX = camera.x.toFloat() * pxPerDp
                val panPxY = camera.y.toFloat() * pxPerDp
                val visibleWorld = camera.visibleWorldBounds(
                    viewportWidth = viewportWDp,
                    viewportHeight = viewportHDp,
                    marginDp = 48.0,
                )

                // Adaptive subtle dot grid
                var gridWorldStep = 24f
                while (gridWorldStep * zoom < 16f && gridWorldStep < 384f) gridWorldStep *= 2f
                val gridStepPx = (gridWorldStep * worldToPx).coerceAtLeast(16f)
                val dotColor = Color(palette.dotArgb)
                val dotRadius = (0.9f * pxPerDp).coerceIn(1f, 2.5f)
                var gx = ((panPxX % gridStepPx) + gridStepPx) % gridStepPx
                while (gx < size.width) {
                    var gy = ((panPxY % gridStepPx) + gridStepPx) % gridStepPx
                    while (gy < size.height) {
                        drawCircle(dotColor, radius = dotRadius, center = Offset(gx, gy))
                        gy += gridStepPx
                    }
                    gx += gridStepPx
                }

                val laneStroke = Stroke(width = 1f)
                val edgeSolidStroke = Stroke(width = 1.5f, cap = StrokeCap.Round, join = StrokeJoin.Round)
                val edgeDashedStroke = Stroke(
                    width = 1.5f,
                    cap = StrokeCap.Butt,
                    join = StrokeJoin.Round,
                    pathEffect = dashedEffect,
                )
                val nodeStroke = Stroke(width = 1.25f, join = StrokeJoin.Round)

                val groundColor = Color(palette.groundArgb)
                val laneBgColor = Color(palette.laneArgb)
                val laneLineDefault = Color(palette.laneLineArgb)
                val nodeFillDefault = Color(palette.fillArgb)
                val nodeLineDefault = Color(palette.lineArgb)
                val edgeLineDefault = Color(palette.edgeArgb)

                // Draw culled vector geometry in world space with a single matrix transform.
                withTransform({
                    translate(left = panPxX, top = panPxY)
                    scale(scaleX = worldToPx, scaleY = worldToPx, pivot = Offset.Zero)
                }) {
                    // 1. Swimlanes
                    drawing.lanes.forEachIndexed { idx, lane ->
                        if (!lane.bounds.intersects(visibleWorld)) return@forEachIndexed
                        val swatch = palette.swatch(lane.node.color)
                        val strokeCol = swatch?.let { Color(it.lineArgb) } ?: laneLineDefault
                        val stripFill = swatch?.let { Color(it.fillArgb) } ?: laneBgColor
                        val bandPath = prepared.laneBands[idx]
                        val stripPath = prepared.laneStrips[idx]
                        drawPath(bandPath, color = laneBgColor)
                        drawPath(bandPath, color = strokeCol, style = laneStroke)
                        drawPath(stripPath, color = stripFill)
                        drawPath(stripPath, color = strokeCol, style = laneStroke)
                    }

                    // 2. Edges + arrowheads
                    drawing.edges.forEachIndexed { idx, edge ->
                        if (!edge.bounds.intersects(visibleWorld)) return@forEachIndexed
                        val color = palette.swatch(edge.edge.color)?.let { Color(it.lineArgb) } ?: edgeLineDefault
                        val stroke = if (edge.edge.dashed) edgeDashedStroke else edgeSolidStroke
                        drawPath(prepared.edgeLines[idx], color = color, style = stroke)
                        prepared.edgeHeads[idx]?.let { headPath ->
                            drawPath(headPath, color = color)
                        }
                    }

                    // 3. Nodes (shapes + details)
                    drawing.nodes.forEachIndexed { idx, drawn ->
                        if (!drawn.bounds.intersects(visibleWorld)) return@forEachIndexed
                        val swatch = palette.swatch(drawn.node.color)
                        val lineCol = swatch?.let { Color(it.lineArgb) } ?: nodeLineDefault
                        prepared.nodeOutlines[idx]?.let { outlinePath ->
                            val fillCol = swatch?.let { Color(it.fillArgb) } ?: nodeFillDefault
                            drawPath(outlinePath, color = fillCol)
                            drawPath(outlinePath, color = lineCol, style = nodeStroke)
                        }
                        prepared.nodeDetails[idx]?.let { detailPath ->
                            drawPath(detailPath, color = lineCol, style = nodeStroke)
                        }
                    }

                    // 4. Edge label background pills (over lines)
                    drawing.edges.forEachIndexed { idx, edge ->
                        val label = edge.label ?: return@forEachIndexed
                        if (!label.box.intersects(visibleWorld)) return@forEachIndexed
                        prepared.edgeLabelRects[idx]?.let { pillPath ->
                            drawPath(pillPath, color = groundColor)
                        }
                    }
                }

                // Draw crisp screen-space vector text for visible lanes, nodes, and edge labels.
                val native = drawContext.canvas.nativeCanvas
                val nodeTextSizePx = (DiagramMeasure.FONT_SIZE * worldToPx).toFloat()
                if (nodeTextSizePx >= 2.2f) {
                    val primaryArgb = palette.textArgb.toInt()
                    val mutedArgb = palette.mutedArgb.toInt()
                    val baselineShiftPx = (DiagramMeasure.FONT_SIZE * 0.35 * worldToPx).toFloat()

                    // Lane titles
                    lanePaint.textSize = nodeTextSizePx
                    lanePaint.color = primaryArgb
                    for (lane in drawing.lanes) {
                        if (!lane.bounds.intersects(visibleWorld)) continue
                        for (part in lane.title) {
                            if (part.text.isEmpty()) continue
                            val sx = (part.x * worldToPx + panPxX).toFloat()
                            val sy = (part.y * worldToPx + panPxY).toFloat()
                            if (part.turn != 0) {
                                native.save()
                                native.rotate(part.turn.toFloat(), sx, sy)
                                native.drawText(part.text, sx, sy + baselineShiftPx, lanePaint)
                                native.restore()
                            } else {
                                native.drawText(part.text, sx, sy + baselineShiftPx, lanePaint)
                            }
                        }
                    }

                    // Node text lines
                    textPaint.textSize = nodeTextSizePx
                    for (drawn in drawing.nodes) {
                        if (!drawn.bounds.intersects(visibleWorld)) continue
                        val inkArgb = if (drawn.node.shape == DiagramNodeShape.TEXT) {
                            palette.swatch(drawn.node.color)?.lineArgb?.toInt() ?: mutedArgb
                        } else {
                            primaryArgb
                        }
                        textPaint.color = inkArgb
                        textPaint.textAlign = if (drawn.anchor == DiagramDrawing.TextAnchor.START) {
                            Paint.Align.LEFT
                        } else {
                            Paint.Align.CENTER
                        }
                        for (row in drawn.lines) {
                            if (row.text.isEmpty()) continue
                            val sx = (row.x * worldToPx + panPxX).toFloat()
                            val sy = (row.y * worldToPx + panPxY).toFloat()
                            native.drawText(row.text, sx, sy, textPaint)
                        }
                    }
                }

                // Edge label text
                val labelTextSizePx = (DiagramMeasure.LABEL_SIZE * worldToPx).toFloat()
                if (labelTextSizePx >= 2.2f) {
                    labelPaint.textSize = labelTextSizePx
                    labelPaint.color = palette.mutedArgb.toInt()
                    val labelBaselineOffset = DiagramMeasure.LABEL_SIZE * 0.35
                    for (edge in drawing.edges) {
                        val label = edge.label ?: continue
                        if (!label.box.intersects(visibleWorld)) continue
                        val sx = ((label.x + label.w / 2.0) * worldToPx + panPxX).toFloat()
                        val sy = ((label.y + label.h / 2.0 + labelBaselineOffset) * worldToPx + panPxY).toFloat()
                        native.drawText(label.text, sx, sy, labelPaint)
                    }
                }
            }
        }

        // 2) TalkBack reading-order semantic overlay (no pointer capture, never recomposed during pan/zoom).
        DiagramAccessibilityOverlay(
            readingOrder = drawing.readingOrder,
            fitCamera = remember(drawing.bounds, viewportWDp, viewportHDp) { computeFit() },
            pxPerDp = pxPerDp,
            modifier = Modifier.fillMaxSize(),
        )

        // 3) Floating zoom & fit controls pill (scrollable + min 44dp touch targets for 200% font scale).
        DiagramZoomControlsBar(
            zoomPercent = (camera.zoom * 100.0).roundToInt(),
            canZoomOut = camera.zoom > DiagramCameraState.MIN_ZOOM * 1.01,
            canZoomIn = camera.zoom < DiagramCameraState.MAX_ZOOM / 1.01,
            onZoomOut = {
                val next = camera.stepZoom(-1, viewportWDp / 2.0, viewportHDp / 2.0)
                camera = next
                onCameraChanged(next, true)
            },
            onZoomIn = {
                val next = camera.stepZoom(1, viewportWDp / 2.0, viewportHDp / 2.0)
                camera = next
                onCameraChanged(next, true)
            },
            onFit = {
                val fitted = computeFit()
                onResetMoved()
                camera = fitted
                onCameraChanged(fitted, false)
            },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(horizontal = 12.dp, vertical = if (compactHeight) 6.dp else 12.dp),
        )
    }
}

private fun safeRound(value: Double): Int = if (value.isFinite()) value.roundToInt() else 0

/**
 * Exposes every lane and node in deterministic reading order to TalkBack without intercepting
 * touch gestures or triggering layout work during interactive pan/zoom.
 */
@Composable
private fun DiagramAccessibilityOverlay(
    readingOrder: List<PlacedDiagramNode>,
    fitCamera: DiagramCameraState,
    pxPerDp: Float,
    modifier: Modifier = Modifier,
) {
    if (readingOrder.isEmpty()) return
    Layout(
        modifier = modifier.semantics { isTraversalGroup = true },
        content = {
            for (node in readingOrder) {
                val label = node.text.trim().ifEmpty { node.id }
                val isLane = node.shape == DiagramNodeShape.LANE
                Box(
                    modifier = Modifier.clearAndSetSemantics {
                        contentDescription = label
                        if (isLane) heading()
                    },
                )
            }
        },
    ) { measurables, constraints ->
        val maxW = constraints.maxWidth.coerceAtLeast(1)
        val maxH = constraints.maxHeight.coerceAtLeast(1)
        val worldToPx = fitCamera.zoom * pxPerDp
        val panX = fitCamera.x * pxPerDp
        val panY = fitCamera.y * pxPerDp

        val placed = measurables.mapIndexed { idx, measurable ->
            val node = readingOrder[idx]
            val sx = safeRound(node.x * worldToPx + panX).coerceIn(0, maxW - 1)
            val sy = safeRound(node.y * worldToPx + panY).coerceIn(0, maxH - 1)
            val sw = safeRound(node.w * worldToPx).coerceIn(1, maxW - sx)
            val sh = safeRound(node.h * worldToPx).coerceIn(1, maxH - sy)
            Triple(measurable.measure(Constraints.fixed(sw, sh)), sx, sy)
        }
        layout(maxW, maxH) {
            for ((placeable, x, y) in placed) {
                placeable.place(x, y)
            }
        }
    }
}

@Composable
private fun DiagramZoomControlsBar(
    zoomPercent: Int,
    canZoomOut: Boolean,
    canZoomIn: Boolean,
    onZoomOut: () -> Unit,
    onZoomIn: () -> Unit,
    onFit: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val fitLabel = KettuStrings.t("Fit to screen")
    Row(
        modifier = modifier
            .shadow(elevation = 4.dp, shape = CircleShape)
            .clip(CircleShape)
            .background(colors.card.copy(alpha = 0.96f))
            .border(0.5.dp, colors.line, CircleShape)
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 6.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        DiagramControlIconButton(
            icon = KettuIcon.ZoomOut,
            contentDescription = KettuStrings.t("Zoom out"),
            enabled = canZoomOut,
            onClick = onZoomOut,
        )
        Box(
            modifier = Modifier
                .heightIn(min = 38.dp)
                .widthIn(min = 52.dp)
                .clip(CircleShape)
                .semantics {
                    contentDescription = "$zoomPercent%, $fitLabel"
                    role = Role.Button
                }
                .clickable(onClick = onFit)
                .padding(horizontal = 10.dp, vertical = 6.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = "$zoomPercent%",
                style = KettuType.buttonSmall.tabular.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
            )
        }
        DiagramControlIconButton(
            icon = KettuIcon.ZoomIn,
            contentDescription = KettuStrings.t("Zoom in"),
            enabled = canZoomIn,
            onClick = onZoomIn,
        )
        Box(
            modifier = Modifier
                .width(0.5.dp)
                .height(20.dp)
                .background(colors.line),
        )
        Spacer(Modifier.width(2.dp))
        DiagramControlIconButton(
            icon = KettuIcon.Fit,
            contentDescription = fitLabel,
            enabled = true,
            onClick = onFit,
        )
    }
}

@Composable
private fun DiagramControlIconButton(
    icon: KettuIcon,
    contentDescription: String,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, onClick = onClick)
            .clearAndSetSemantics {
                this.contentDescription = contentDescription
                role = Role.Button
            },
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = icon,
            size = 18.dp,
            tint = if (enabled) colors.ink else colors.faint,
            contentDescription = null,
        )
    }
}
