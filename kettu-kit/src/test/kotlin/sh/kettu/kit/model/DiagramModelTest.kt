package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.math.abs

class DiagramModelTest {

    private fun <T> requireNonNull(value: T?, message: String = "Expected non-null"): T {
        assertTrue(value != null, message)
        return value!!
    }

    // ------------------------------------------------------------------------
    // 1. Parsing: normal, legacy/minimal, malformed, over-limit, plain text
    // ------------------------------------------------------------------------

    @Test
    fun parseLenientReadsNormalMultiPageDiagramAndPreservesLiteralPlainText() {
        val raw = """
            {
              "title": "Refunds <script>alert(1)</script>",
              "pages": [
                {
                  "id": "main",
                  "name": "退款流程",
                  "direction": "down",
                  "nodes": [
                    { "id": "team", "shape": "lane", "text": "Team", "x": 0, "y": 0, "w": 400, "h": 200 },
                    { "id": "check", "shape": "decision", "text": "[click](https://example.com)\n<b>bold</b>", "color": "green", "lane": "team" },
                    { "id": "store", "shape": "data", "text": "Orders DB", "color": "blue", "x": 40, "y": 120, "w": 132, "h": 68 },
                    { "id": "memo", "shape": "note", "text": "Plain note only", "color": "amber" }
                  ],
                  "edges": [
                    { "from": "check", "to": "store", "text": "yes", "route": "curve", "dashed": true, "arrow": "both", "color": "violet", "fromSide": "bottom", "toSide": "top" }
                  ]
                },
                {
                  "id": "empty",
                  "name": "Empty",
                  "nodes": [],
                  "edges": []
                }
              ]
            }
        """.trimIndent()

        val diagram = requireNonNull(Diagram.parseLenient(raw))
        assertEquals("Refunds <script>alert(1)</script>", diagram.title)
        assertEquals(2, diagram.pages.size)

        val p0 = diagram.pages[0]
        assertEquals("main", p0.id)
        assertEquals("退款流程", p0.name)
        assertEquals(DiagramDirection.DOWN, p0.direction)
        assertEquals(4, p0.nodes.size)
        assertEquals("[click](https://example.com)\n<b>bold</b>", p0.nodes[1].text)
        assertEquals("team", p0.nodes[1].lane)
        assertEquals(DiagramColor.GREEN, p0.nodes[1].color)
        assertTrue(p0.nodes[2].isPlaced)
        assertEquals(1, p0.edges.size)
        val e0 = p0.edges[0]
        assertEquals(DiagramEdgeRoute.CURVE, e0.route)
        assertTrue(e0.dashed)
        assertEquals(DiagramEdgeArrow.BOTH, e0.arrow)
        assertEquals(DiagramColor.VIOLET, e0.color)
        assertEquals(DiagramSide.BOTTOM, e0.fromSide)
        assertEquals(DiagramSide.TOP, e0.toSide)

        val p1 = diagram.pages[1]
        assertEquals("empty", p1.id)
        assertTrue(p1.nodes.isEmpty())
        assertTrue(p1.edges.isEmpty())
    }

    @Test
    fun parseLenientReadsMinimalAndLegacyPayloadsWithUnknownExtraFields() {
        val minimal = """
            {
              "extraRootField": 123,
              "pages": [
                {
                  "id": "p1",
                  "name": "Overview",
                  "nodes": [
                    { "id": "a", "shape": "step", "text": "Start", "href": "https://ignored.example" },
                    { "id": "b", "shape": "start-end", "text": "Done" }
                  ]
                }
              ]
            }
        """.trimIndent()

        val diagram = requireNonNull(Diagram.parseLenient(minimal))
        assertNull(diagram.title)
        assertEquals(1, diagram.pages.size)
        assertNull(diagram.pages[0].direction)
        assertEquals(2, diagram.pages[0].nodes.size)
        assertTrue(diagram.pages[0].edges.isEmpty())
        val drawing = DiagramDrawing.drawPage(diagram.pages[0])
        assertEquals(2, drawing.nodes.size)
        assertTrue(drawing.bounds.w > 0.0 && drawing.bounds.h > 0.0)
    }

    @Test
    fun parseLenientSanitizesMalformedCoordsDanglingEdgesUnknownShapesAndLanes() {
        val dirty = """
            {
              "pages": [
                null,
                {
                  "id": "p1",
                  "name": "Dirty",
                  "direction": "diagonal",
                  "nodes": [
                    null,
                    { "id": "laneA", "shape": "lane", "text": "Lane A" },
                    { "id": "laneB", "shape": "lane", "text": "Nested lane", "lane": "laneA" },
                    { "id": "n1", "shape": "hexagon", "text": "Bad\u0000\u202eText", "color": "#ff00ff", "x": 1e9, "y": 10, "w": 4, "h": 9999999 },
                    { "id": "n1", "shape": "step", "text": "Duplicate ignored" },
                    { "id": "n2", "shape": "step", "text": "Half placed", "x": 50, "lane": "missingLane" },
                    { "id": "n3", "shape": "step", "text": "String NaN", "x": "NaN", "y": "Infinity", "w": "abc", "lane": "n2" }
                  ],
                  "edges": [
                    null,
                    { "from": "n1", "to": "n2", "color": "neon", "arrow": "huge", "route": "zigzag" },
                    { "from": "n1", "to": "doesNotExist" },
                    { "from": "ghost", "to": "n2" }
                  ]
                }
              ]
            }
        """.trimIndent()

        val diagram = requireNonNull(Diagram.parseLenient(dirty))
        assertEquals(1, diagram.pages.size)
        val page = diagram.pages[0]
        assertNull(page.direction)
        // Duplicate n1 and null entry skipped -> 5 valid nodes remain
        assertEquals(listOf("laneA", "laneB", "n1", "n2", "n3"), page.nodes.map { it.id })

        val laneB = page.nodes.first { it.id == "laneB" }
        assertNull(laneB.lane, "A lane cannot stand inside another lane")

        val n1 = page.nodes.first { it.id == "n1" }
        assertEquals(DiagramNodeShape.STEP, n1.shape, "Unknown shape falls back to step")
        assertEquals("BadText", n1.text, "Forbidden control and bidi chars are stripped")
        assertNull(n1.color, "Unknown color name is dropped")
        assertNull(n1.x)
        assertNull(n1.y)
        assertNull(n1.w)
        assertNull(n1.h)

        val n2 = page.nodes.first { it.id == "n2" }
        assertNull(n2.x, "Partial x without y is treated as unplaced")
        assertNull(n2.y)
        assertNull(n2.lane, "Missing lane reference is dropped")

        val n3 = page.nodes.first { it.id == "n3" }
        assertNull(n3.x)
        assertNull(n3.y)
        assertNull(n3.lane, "Non-lane node id cannot be used as lane")

        assertEquals(1, page.edges.size, "Dangling edges are dropped")
        assertNull(page.edges[0].color)
        assertNull(page.edges[0].arrow)
        assertNull(page.edges[0].route)

        // Must lay out and draw cleanly with no crash or overlap.
        val drawing = DiagramDrawing.drawPage(page)
        assertEquals(2, drawing.lanes.size)
        assertEquals(3, drawing.nodes.size)
        assertEquals(1, drawing.edges.size)
    }

    @Test
    fun parseLenientEnforcesFormatLimitsAndRejectsUnreadableInput() {
        // Completely unreadable inputs return null
        assertNull(Diagram.parseLenient(""))
        assertNull(Diagram.parseLenient("{"))
        assertNull(Diagram.parseLenient("[]"))
        assertNull(Diagram.parseLenient("""{"pages":[]}"""))
        assertNull(Diagram.parseLenient("""{"pages":[null, 42]}"""))
        // Oversized raw file returns null without parsing
        assertNull(Diagram.parseLenient(" ".repeat(DiagramLimits.FILE + 1)))

        // Over-limit pages, nodes, edges, and text are capped rather than crashing
        val manyNodes = (0 until DiagramLimits.NODES + 40).joinToString(",") { i ->
            """{"id":"n$i","shape":"step","text":"${"a".repeat(DiagramLimits.TEXT + 50)}"}"""
        }
        val manyEdges = (0 until DiagramLimits.EDGES + 40).joinToString(",") { i ->
            """{"from":"n0","to":"n${(i % 10) + 1}","text":"${"b".repeat(DiagramLimits.LABEL + 30)}"}"""
        }
        val extraPages = (0 until DiagramLimits.PAGES + 5).joinToString(",") { p ->
            if (p == 0) {
                """{"id":"p0","name":"Main","nodes":[$manyNodes],"edges":[$manyEdges]}"""
            } else {
                """{"id":"p$p","name":"P$p","nodes":[{"id":"a","shape":"step","text":"ok"}],"edges":[]}"""
            }
        }
        val capped = requireNonNull(Diagram.parseLenient("""{"pages":[$extraPages]}"""))
        assertEquals(DiagramLimits.PAGES, capped.pages.size)
        assertEquals(DiagramLimits.NODES, capped.pages[0].nodes.size)
        assertEquals(DiagramLimits.EDGES, capped.pages[0].edges.size)
        assertEquals(DiagramLimits.TEXT, capped.pages[0].nodes[0].text.length)
        assertEquals(DiagramLimits.LABEL, capped.pages[0].edges[0].text!!.length)
    }

    // ------------------------------------------------------------------------
    // 2. Ports, edge endpoints, and arrowhead geometry
    // ------------------------------------------------------------------------

    @Test
    fun portsAndArrowheadsMatchDesktopGeometry() {
        val decision = PlacedDiagramNode("d", DiagramNodeShape.DECISION, "?", x = 100.0, y = 200.0, w = 148.0, h = 84.0)
        // Decision ignores non-zero offset and attaches to its diamond vertices.
        assertPointNear(DiagramPoint(174.0, 200.0), DiagramPorts.port(decision, DiagramSide.TOP, 25.0))
        assertPointNear(DiagramPoint(248.0, 242.0), DiagramPorts.port(decision, DiagramSide.RIGHT, -15.0))
        assertPointNear(DiagramPoint(174.0, 284.0), DiagramPorts.port(decision, DiagramSide.BOTTOM, 30.0))
        assertPointNear(DiagramPoint(100.0, 242.0), DiagramPorts.port(decision, DiagramSide.LEFT, 10.0))

        val pill = PlacedDiagramNode("s", DiagramNodeShape.START_END, "Start", x = 0.0, y = 0.0, w = 124.0, h = 44.0)
        val pillCenter = DiagramPorts.port(pill, DiagramSide.RIGHT, 0.0)
        val pillShifted = DiagramPorts.port(pill, DiagramSide.RIGHT, 11.0)
        assertPointNear(DiagramPoint(124.0, 22.0), pillCenter)
        assertTrue(pillShifted.x < 124.0, "Off-center port on stadium curves inward")
        assertPointNear(DiagramPoint(124.0 - (22.0 - kotlin.math.sqrt(22.0 * 22.0 - 11.0 * 11.0)), 33.0), pillShifted)

        val data = PlacedDiagramNode("db", DiagramNodeShape.DATA, "DB", x = 0.0, y = 0.0, w = 132.0, h = 68.0)
        val dataTopCenter = DiagramPorts.port(data, DiagramSide.TOP, 0.0)
        val dataTopEdge = DiagramPorts.port(data, DiagramSide.TOP, 33.0)
        assertPointNear(DiagramPoint(66.0, 0.0), dataTopCenter)
        assertTrue(dataTopEdge.y > 0.0, "Off-center top port on cylinder follows elliptical rim")

        // Arrowhead pointing right from (100, 50) to (200, 50)
        val headRight = DiagramDrawing.arrowhead(DiagramPoint(200.0, 50.0), DiagramPoint(100.0, 50.0))
        assertPointNear(DiagramPoint(200.0, 50.0), headRight.tip)
        assertPointNear(DiagramPoint(191.0, 54.5), headRight.leftWing)
        assertPointNear(DiagramPoint(191.0, 45.5), headRight.rightWing)

        // Arrowhead pointing down from (50, 10) to (50, 80)
        val headDown = DiagramDrawing.arrowhead(DiagramPoint(50.0, 80.0), DiagramPoint(50.0, 10.0))
        assertPointNear(DiagramPoint(50.0, 80.0), headDown.tip)
        assertPointNear(DiagramPoint(45.5, 71.0), headDown.leftWing)
        assertPointNear(DiagramPoint(54.5, 71.0), headDown.rightWing)

        // Arrow modes: END -> 1 head, BOTH -> 2 heads, NONE -> 0 heads
        val basePath = DiagramRoutes.EdgePath(
            key = "a>b#0",
            edge = DiagramEdge("a", "b", arrow = DiagramEdgeArrow.BOTH),
            points = listOf(DiagramPoint(0.0, 0.0), DiagramPoint(100.0, 0.0)),
            curved = false,
            label = null,
        )
        assertEquals(2, DiagramDrawing.drawEdge(basePath).heads.size)
        assertEquals(0, DiagramDrawing.drawEdge(basePath.copy(edge = DiagramEdge("a", "b", arrow = DiagramEdgeArrow.NONE))).heads.size)
        assertEquals(1, DiagramDrawing.drawEdge(basePath.copy(edge = DiagramEdge("a", "b", arrow = null))).heads.size)
    }

    // ------------------------------------------------------------------------
    // 3. Fit-to-screen, pinch-zoom around finger centroid, and culling
    // ------------------------------------------------------------------------

    @Test
    fun fitToViewportCentersBoundsAndRespectsInsetsAndMaxFitZoom() {
        val wideBounds = DiagramBox(x = 0.0, y = 0.0, w = 1600.0, h = 560.0)
        // Portrait phone: 400 x 800 dp with bottom control bar inset 72dp
        val portrait = DiagramCameraState.fitToViewport(
            bounds = wideBounds,
            viewportWidth = 400.0,
            viewportHeight = 800.0,
            insetTop = 8.0,
            insetBottom = 72.0,
            padding = 20.0,
        )
        // Usable width = 360 -> zoom = 360 / 1600 = 0.225
        assertDoubleNear(0.225, portrait.zoom, 1e-4)
        // Left edge lands at padding = 20, right edge at 380
        assertDoubleNear(20.0, portrait.worldToScreen(DiagramPoint(0.0, 0.0)).x, 1e-3)
        assertDoubleNear(380.0, portrait.worldToScreen(DiagramPoint(1600.0, 0.0)).x, 1e-3)

        // Small diagram never scales above 100% on fit
        val tinyBounds = DiagramBox(x = 10.0, y = 20.0, w = 120.0, h = 60.0)
        val tinyFit = DiagramCameraState.fitToViewport(tinyBounds, viewportWidth = 800.0, viewportHeight = 600.0)
        assertDoubleNear(1.0, tinyFit.zoom, 1e-6)

        // Empty bounds degrade cleanly
        val emptyFit = DiagramCameraState.fitToViewport(DiagramBox(0.0, 0.0, 0.0, 0.0), 400.0, 700.0)
        assertDoubleNear(1.0, emptyFit.zoom, 1e-6)
        assertTrue(emptyFit.x.isFinite() && emptyFit.y.isFinite())
    }

    @Test
    fun pinchZoomKeepsWorldPointUnderFingerCentroidFixedAndClampsBounds() {
        val initial = DiagramCameraState(x = 42.0, y = -18.0, zoom = 0.6)
        val anchorX = 275.0
        val anchorY = 410.0
        val worldBefore = initial.screenToWorld(anchorX, anchorY)

        // Pure pinch zoom x2.5 around (anchorX, anchorY)
        val zoomed = initial.zoomAroundAnchor(zoomFactor = 2.5, anchorX = anchorX, anchorY = anchorY)
        assertDoubleNear(1.5, zoomed.zoom, 1e-6)
        val screenAfter = zoomed.worldToScreen(worldBefore)
        assertDoubleNear(anchorX, screenAfter.x, 1e-6)
        assertDoubleNear(anchorY, screenAfter.y, 1e-6)

        // Simultaneous pinch + finger pan translates anchored world point by exact pan delta
        val panned = initial.zoomAroundAnchor(
            zoomFactor = 1.8,
            anchorX = anchorX,
            anchorY = anchorY,
            panDeltaX = -22.5,
            panDeltaY = 14.0,
        )
        val screenPanned = panned.worldToScreen(worldBefore)
        assertDoubleNear(anchorX - 22.5, screenPanned.x, 1e-6)
        assertDoubleNear(anchorY + 14.0, screenPanned.y, 1e-6)

        // Clamping & NaN resilience
        val clampedHigh = initial.zoomAroundAnchor(zoomFactor = 100.0, anchorX = anchorX, anchorY = anchorY)
        assertDoubleNear(DiagramCameraState.MAX_ZOOM, clampedHigh.zoom, 1e-6)
        val clampedLow = initial.zoomAroundAnchor(zoomFactor = 0.0001, anchorX = anchorX, anchorY = anchorY)
        assertDoubleNear(DiagramCameraState.MIN_ZOOM, clampedLow.zoom, 1e-6)
        val safeNaN = initial.zoomAroundAnchor(zoomFactor = Double.NaN, anchorX = Double.NaN, anchorY = Double.POSITIVE_INFINITY)
        assertTrue(safeNaN.zoom.isFinite() && safeNaN.x.isFinite() && safeNaN.y.isFinite())

        // Viewport culling detects on-screen vs off-screen nodes
        val cam = DiagramCameraState(x = 0.0, y = 0.0, zoom = 1.0)
        val visible = cam.visibleWorldBounds(viewportWidth = 400.0, viewportHeight = 600.0, marginDp = 20.0)
        assertTrue(DiagramBox(100.0, 100.0, 148.0, 52.0).intersects(visible))
        assertFalse(DiagramBox(900.0, 100.0, 148.0, 52.0).intersects(visible))
    }

    // ------------------------------------------------------------------------
    // 4. Desktop parity against desktop FLOW, services, and order fixtures
    // ------------------------------------------------------------------------

    @Test
    fun desktopParityMatchesFlowSwimlaneFixture() {
        val flowPage = DiagramPage(
            id = "flow",
            name = "Buying a book",
            nodes = listOf(
                DiagramNode("desk", DiagramNodeShape.LANE, "前台"),
                DiagramNode("buying", DiagramNodeShape.LANE, "采购与编目"),
                DiagramNode("stock", DiagramNodeShape.LANE, "库房"),
                DiagramNode("supplier", DiagramNodeShape.LANE, "Supplier"),
                DiagramNode("ask", DiagramNodeShape.START_END, "收到荐购单", color = DiagramColor.GRAY, lane = "desk"),
                DiagramNode("check", DiagramNodeShape.STEP, "核对书名和版本", lane = "desk"),
                DiagramNode("complete", DiagramNodeShape.DECISION, "信息齐全？", lane = "desk"),
                DiagramNode("contact", DiagramNodeShape.STEP, "联系读者", color = DiagramColor.RED, lane = "desk"),
                DiagramNode("search", DiagramNodeShape.STEP, "查询 ISBN", lane = "buying"),
                DiagramNode("missing", DiagramNodeShape.DECISION, "馆里还没有？", lane = "buying"),
                DiagramNode("list", DiagramNodeShape.STEP, "排入采购单", color = DiagramColor.VIOLET, lane = "buying"),
                DiagramNode("number", DiagramNodeShape.STEP, "生成订单编号", color = DiagramColor.BLUE, lane = "stock"),
                DiagramNode("budget", DiagramNodeShape.DECISION, "预算够用？", lane = "stock"),
                DiagramNode("send", DiagramNodeShape.STEP, "发出订单", color = DiagramColor.GREEN, lane = "stock"),
                DiagramNode("confirm", DiagramNodeShape.STEP, "书商确认库存", lane = "supplier"),
                DiagramNode("arrived", DiagramNodeShape.DECISION, "10 天内到齐了？", color = DiagramColor.AMBER, lane = "supplier"),
                DiagramNode("shelve", DiagramNodeShape.STEP, "入库上架", lane = "stock"),
                DiagramNode("done", DiagramNodeShape.START_END, "通知读者取书", lane = "buying"),
            ),
            edges = listOf(
                DiagramEdge("ask", "check"),
                DiagramEdge("check", "complete"),
                DiagramEdge("complete", "search", text = "是"),
                DiagramEdge("complete", "contact", text = "否"),
                DiagramEdge("contact", "check"),
                DiagramEdge("search", "missing"),
                DiagramEdge("missing", "list", text = "没有"),
                DiagramEdge("missing", "contact", text = "已有", dashed = true),
                DiagramEdge("list", "number"),
                DiagramEdge("number", "budget"),
                DiagramEdge("budget", "send", text = "够"),
                DiagramEdge("send", "confirm"),
                DiagramEdge("confirm", "arrived"),
                DiagramEdge("arrived", "shelve", text = "是"),
                DiagramEdge("arrived", "list", text = "补订", dashed = true),
                DiagramEdge("shelve", "done"),
            ),
        )

        val drawing = DiagramDrawing.drawPage(flowPage)
        assertBoxNear(DiagramBox(0.0, 0.0, 1656.96, 560.0), drawing.bounds)
        assertEquals(4, drawing.lanes.size)
        assertEquals(14, drawing.nodes.size)
        assertEquals(16, drawing.edges.size)

        val expectedNodes = mapOf(
            "ask" to DiagramBox(64.0, 48.0, 124.0, 44.0),
            "check" to DiagramBox(244.0, 44.0, 148.0, 52.0),
            "complete" to DiagramBox(448.0, 28.0, 148.0, 84.0),
            "contact" to DiagramBox(652.0, 44.0, 148.0, 52.0),
            "search" to DiagramBox(448.0, 184.0, 148.0, 52.0),
            "missing" to DiagramBox(652.0, 168.0, 148.0, 84.0),
            "list" to DiagramBox(869.0, 184.0, 148.0, 52.0),
            "number" to DiagramBox(869.0, 324.0, 148.0, 52.0),
            "budget" to DiagramBox(1073.0, 308.0, 148.0, 84.0),
            "send" to DiagramBox(1277.0, 324.0, 148.0, 52.0),
            "confirm" to DiagramBox(1277.0, 464.0, 148.0, 52.0),
            "arrived" to DiagramBox(1481.0, 448.0, 148.0, 84.0),
            "shelve" to DiagramBox(1481.0, 324.0, 148.0, 52.0),
            "done" to DiagramBox(1493.0, 188.0, 124.0, 44.0),
        )
        val actualNodes = drawing.nodes.associate { it.node.id to it.node.box }
        for ((id, box) in expectedNodes) {
            assertBoxNear(box, requireNonNull(actualNodes[id], "missing node $id"))
        }

        // Verify key edge endpoints & label boxes match desktop `drawPage(FLOW)`
        val edgesByKey = drawing.edges.associateBy { it.key }
        val completeToSearch = requireNonNull(edgesByKey["complete>search#0"])
        assertPointNear(DiagramPoint(522.0, 112.0), completeToSearch.points.first())
        assertPointNear(DiagramPoint(522.0, 184.0), completeToSearch.points.last())
        assertBoxNear(DiagramBox(509.5, 138.0, 25.0, 20.0), requireNonNull(completeToSearch.label).box)

        val arrivedToList = requireNonNull(edgesByKey["arrived>list#0"])
        assertPointNear(DiagramPoint(1555.0, 532.0), arrivedToList.points.first())
        assertPointNear(DiagramPoint(1017.0, 210.0), arrivedToList.points.last())
        assertEquals(5, arrivedToList.points.size)
        assertBoxNear(DiagramBox(1274.5, 536.0, 37.0, 20.0), requireNonNull(arrivedToList.label).box)

        // Verify lane stacked CJK title vs rotated Latin title ("Supplier")
        val deskLane = drawing.lanes.first { it.node.id == "desk" }
        assertEquals(listOf("前", "台"), deskLane.title.map { it.text })
        val supplierLane = drawing.lanes.first { it.node.id == "supplier" }
        assertEquals(1, supplierLane.title.size)
        assertEquals(-90, supplierLane.title[0].turn)

        // Reading order covers every lane and node deterministically
        assertEquals(18, drawing.readingOrder.size)
        assertEquals("desk", drawing.readingOrder[0].id)
        assertEquals("ask", drawing.readingOrder[1].id)
    }

    @Test
    fun desktopParityMatchesServicesAndOrderPlainFlowFixtures() {
        val servicesPage = DiagramPage(
            id = "services",
            name = "services",
            direction = DiagramDirection.DOWN,
            nodes = listOf(
                DiagramNode("gw", DiagramNodeShape.STEP, "Gateway", color = DiagramColor.BLUE),
                DiagramNode("auth", DiagramNodeShape.STEP, "Accounts"),
                DiagramNode("pay", DiagramNodeShape.STEP, "Payments"),
                DiagramNode("search", DiagramNodeShape.STEP, "Search"),
                DiagramNode("files", DiagramNodeShape.STEP, "Files"),
                DiagramNode("db", DiagramNodeShape.DATA, "Main database"),
                DiagramNode("idx", DiagramNodeShape.DATA, "Index"),
                DiagramNode("blob", DiagramNodeShape.DATA, "Storage"),
                DiagramNode("mail", DiagramNodeShape.STEP, "Mail"),
            ),
            edges = listOf(
                DiagramEdge("gw", "auth"),
                DiagramEdge("gw", "pay"),
                DiagramEdge("gw", "search"),
                DiagramEdge("gw", "files"),
                DiagramEdge("auth", "db"),
                DiagramEdge("pay", "db"),
                DiagramEdge("search", "idx"),
                DiagramEdge("files", "blob"),
                DiagramEdge("pay", "mail", dashed = true),
                DiagramEdge("auth", "mail", dashed = true),
            ),
        )
        val servicesDraw = DiagramDrawing.drawPage(servicesPage)
        assertBoxNear(DiagramBox(0.0, 0.0, 676.0, 284.0), servicesDraw.bounds)
        val sNodes = servicesDraw.nodes.associate { it.node.id to it.node.box }
        assertBoxNear(DiagramBox(264.0, 0.0, 148.0, 52.0), sNodes["gw"]!!)
        assertBoxNear(DiagramBox(8.0, 216.0, 132.0, 68.0), sNodes["db"]!!)
        assertBoxNear(DiagramBox(176.0, 224.0, 148.0, 52.0), sNodes["mail"]!!)
        val authMail = servicesDraw.edges.first { it.key == "auth>mail#0" }
        assertPointNear(DiagramPoint(74.0, 160.0), authMail.points.first())
        assertPointNear(DiagramPoint(236.0, 224.0), authMail.points.last())

        val orderPage = DiagramPage(
            id = "order",
            name = "order",
            direction = DiagramDirection.DOWN,
            nodes = listOf(
                DiagramNode("A", DiagramNodeShape.STEP, "收到订单"),
                DiagramNode("B", DiagramNodeShape.DECISION, "库存够吗？"),
                DiagramNode("C", DiagramNodeShape.STEP, "锁定库存"),
                DiagramNode("D", DiagramNodeShape.STEP, "通知采购"),
                DiagramNode("E", DiagramNodeShape.STEP, "补货到仓"),
                DiagramNode("F", DiagramNodeShape.STEP, "打包"),
                DiagramNode("G", DiagramNodeShape.STEP, "开发票"),
                DiagramNode("H", DiagramNodeShape.STEP, "发货"),
                DiagramNode("I", DiagramNodeShape.START_END, "完成"),
            ),
            edges = listOf(
                DiagramEdge("A", "B"),
                DiagramEdge("B", "C", text = "够"),
                DiagramEdge("B", "D", text = "不够"),
                DiagramEdge("D", "E"),
                DiagramEdge("E", "B"),
                DiagramEdge("C", "F"),
                DiagramEdge("C", "G"),
                DiagramEdge("F", "H"),
                DiagramEdge("G", "H"),
                DiagramEdge("H", "I"),
            ),
        )
        val orderDraw = DiagramDrawing.drawPage(orderPage)
        assertBoxNear(DiagramBox(0.0, 0.0, 527.0, 638.0), orderDraw.bounds)
        val oNodes = orderDraw.nodes.associate { it.node.id to it.node.box }
        assertBoxNear(DiagramBox(352.0, 0.0, 148.0, 52.0), oNodes["A"]!!)
        assertBoxNear(DiagramBox(89.0, 270.0, 148.0, 52.0), oNodes["C"]!!)
        assertBoxNear(DiagramBox(101.0, 594.0, 124.0, 44.0), oNodes["I"]!!)
        val eToB = orderDraw.edges.first { it.key == "E>B#0" }
        assertPointNear(DiagramPoint(500.0, 404.0), eToB.points.first())
        assertPointNear(DiagramPoint(500.0, 150.0), eToB.points.last())
    }

    @Test
    fun largeDiagram300Nodes600EdgesDrawsCleanlyAndQuickly() {
        val nodes = List(300) { i ->
            DiagramNode("n$i", if (i % 15 == 0) DiagramNodeShape.DECISION else DiagramNodeShape.STEP, "Step $i")
        }
        val edges = List(600) { i ->
            val from = (i * 7919) % 300
            val to = minOf(299, from + 1 + ((i * 31) % 9))
            DiagramEdge("n$from", "n$to")
        }
        val page = DiagramPage(id = "big", name = "Big", nodes = nodes, edges = edges)
        val drawing = DiagramDrawing.drawPage(page)
        assertEquals(300, drawing.nodes.size)
        assertEquals(600, drawing.edges.size)
        assertEquals(300, drawing.readingOrder.size)
        assertTrue(drawing.bounds.w > 0.0 && drawing.bounds.h > 0.0)
    }

    // ------------------------------------------------------------------------
    // 5. Odd & adversarial pages across all four directions
    // ------------------------------------------------------------------------

    @Test
    fun oddPagesNeverThrowAndProduceFiniteGeometryInAllDirections() {
        val allDirections: List<DiagramDirection?> = listOf(
            DiagramDirection.RIGHT,
            DiagramDirection.DOWN,
            DiagramDirection.LEFT,
            DiagramDirection.UP,
            null,
        )

        fun buildOddPages(dir: DiagramDirection?): List<Pair<String, DiagramPage>> = listOf(
            "empty-page" to DiagramPage(
                id = "empty",
                name = "Empty",
                direction = dir,
                nodes = emptyList(),
                edges = emptyList(),
            ),
            "only-lanes-single" to DiagramPage(
                id = "only-lane-1",
                name = "Only one lane",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "Solo Lane"),
                ),
            ),
            "only-lanes-multiple" to DiagramPage(
                id = "only-lanes",
                name = "Only lanes",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "泳道一", color = DiagramColor.BLUE),
                    DiagramNode("l2", DiagramNodeShape.LANE, "Lane Two", color = DiagramColor.GREEN),
                    DiagramNode("l3", DiagramNodeShape.LANE, ""),
                ),
            ),
            "only-lanes-partial-placed" to DiagramPage(
                id = "only-lanes-mixed",
                name = "Only lanes mixed placement",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "Fixed", x = 20.0, y = 40.0, w = 500.0, h = 160.0),
                    DiagramNode("l2", DiagramNodeShape.LANE, "Auto"),
                ),
            ),
            "empty-lane-next-to-full" to DiagramPage(
                id = "empty-next-full",
                name = "Empty lane next to full",
                direction = dir,
                nodes = listOf(
                    DiagramNode("empty1", DiagramNodeShape.LANE, "Empty First"),
                    DiagramNode("full", DiagramNodeShape.LANE, "Full Middle", color = DiagramColor.BLUE),
                    DiagramNode("empty2", DiagramNodeShape.LANE, "Empty Last"),
                    DiagramNode("a", DiagramNodeShape.START_END, "Start", lane = "full"),
                    DiagramNode("b", DiagramNodeShape.DECISION, "Check?", lane = "full"),
                    DiagramNode("c", DiagramNodeShape.STEP, "Finish", lane = "full"),
                ),
                edges = listOf(
                    DiagramEdge("a", "b"),
                    DiagramEdge("b", "c", text = "yes"),
                ),
            ),
            "self-loops" to DiagramPage(
                id = "self-loops",
                name = "Self loops",
                direction = dir,
                nodes = listOf(
                    DiagramNode("solo", DiagramNodeShape.STEP, "Retry"),
                    DiagramNode("dec", DiagramNodeShape.DECISION, "Loop?"),
                ),
                edges = listOf(
                    DiagramEdge("solo", "solo", text = "again"),
                    DiagramEdge("solo", "solo", text = "twice", route = DiagramEdgeRoute.CURVE),
                    DiagramEdge("solo", "solo", route = DiagramEdgeRoute.LINE, arrow = DiagramEdgeArrow.BOTH),
                    DiagramEdge("solo", "dec"),
                    DiagramEdge("dec", "dec", text = "wait", dashed = true),
                ),
            ),
            "two-edges-both-ways" to DiagramPage(
                id = "two-ways",
                name = "Two edges both ways",
                direction = dir,
                nodes = listOf(
                    DiagramNode("a", DiagramNodeShape.STEP, "Client"),
                    DiagramNode("b", DiagramNodeShape.STEP, "Server"),
                ),
                edges = listOf(
                    DiagramEdge("a", "b", text = "req 1"),
                    DiagramEdge("a", "b", text = "req 2", dashed = true),
                    DiagramEdge("b", "a", text = "res 1"),
                    DiagramEdge("b", "a", text = "res 2", route = DiagramEdgeRoute.CURVE),
                ),
            ),
            "two-edges-both-ways-in-lanes" to DiagramPage(
                id = "two-ways-lanes",
                name = "Two ways in lanes",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "L1"),
                    DiagramNode("l2", DiagramNodeShape.LANE, "L2"),
                    DiagramNode("a", DiagramNodeShape.STEP, "A", lane = "l1"),
                    DiagramNode("b", DiagramNodeShape.STEP, "B", lane = "l2"),
                ),
                edges = listOf(
                    DiagramEdge("a", "b", text = "1"),
                    DiagramEdge("a", "b", text = "2"),
                    DiagramEdge("b", "a", text = "3"),
                    DiagramEdge("b", "a", text = "4"),
                ),
            ),
            "cycle-no-start-plain" to DiagramPage(
                id = "cycle-plain",
                name = "Cycle without start",
                direction = dir,
                nodes = listOf(
                    DiagramNode("a", DiagramNodeShape.STEP, "A"),
                    DiagramNode("b", DiagramNodeShape.DECISION, "B"),
                    DiagramNode("c", DiagramNodeShape.DATA, "C"),
                ),
                edges = listOf(
                    DiagramEdge("a", "b", text = "1"),
                    DiagramEdge("b", "c", text = "2"),
                    DiagramEdge("c", "a", text = "3"),
                ),
            ),
            "cycle-no-start-lanes" to DiagramPage(
                id = "cycle-lanes",
                name = "Cycle in lanes",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "One"),
                    DiagramNode("l2", DiagramNodeShape.LANE, "Two"),
                    DiagramNode("a", DiagramNodeShape.STEP, "A", lane = "l1"),
                    DiagramNode("b", DiagramNodeShape.STEP, "B", lane = "l2"),
                    DiagramNode("c", DiagramNodeShape.STEP, "C", lane = "l1"),
                ),
                edges = listOf(
                    DiagramEdge("a", "b"),
                    DiagramEdge("b", "c"),
                    DiagramEdge("c", "a"),
                ),
            ),
            "edges-touching-lanes" to DiagramPage(
                id = "lane-edges",
                name = "Edges ending/starting at lanes",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "Upstream"),
                    DiagramNode("l2", DiagramNodeShape.LANE, "Downstream"),
                    DiagramNode("n1", DiagramNodeShape.STEP, "Trigger", lane = "l1"),
                    DiagramNode("n2", DiagramNodeShape.STEP, "Handle", lane = "l2"),
                    DiagramNode("outside", DiagramNodeShape.NOTE, "Outside note"),
                ),
                edges = listOf(
                    DiagramEdge("n1", "l2", text = "to lane"),
                    DiagramEdge("l1", "n2", text = "from lane"),
                    DiagramEdge("l1", "l2", text = "lane to lane"),
                    DiagramEdge("n1", "l1", text = "to own lane"),
                    DiagramEdge("outside", "l2", route = DiagramEdgeRoute.LINE),
                    DiagramEdge("l2", "l2", text = "lane loop"),
                ),
            ),
            "every-node-without-text" to DiagramPage(
                id = "no-text",
                name = "All empty text",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, ""),
                    DiagramNode("s1", DiagramNodeShape.STEP, "", lane = "l1"),
                    DiagramNode("d1", DiagramNodeShape.DECISION, "", lane = "l1"),
                    DiagramNode("e1", DiagramNodeShape.START_END, "", lane = "l1"),
                    DiagramNode("db", DiagramNodeShape.DATA, ""),
                    DiagramNode("t1", DiagramNodeShape.TEXT, ""),
                    DiagramNode("nt", DiagramNodeShape.NOTE, ""),
                ),
                edges = listOf(
                    DiagramEdge("s1", "d1", text = ""),
                    DiagramEdge("d1", "e1"),
                    DiagramEdge("e1", "db"),
                    DiagramEdge("db", "t1"),
                    DiagramEdge("t1", "nt"),
                ),
            ),
            "partial-placement-plain" to DiagramPage(
                id = "partial-plain",
                name = "Partial placement plain",
                direction = dir,
                nodes = listOf(
                    DiagramNode("p1", DiagramNodeShape.STEP, "Placed full", x = 100.0, y = 80.0, w = 160.0, h = 60.0),
                    DiagramNode("p2", DiagramNodeShape.DECISION, "Placed pos only", x = 340.0, y = 80.0),
                    DiagramNode("u1", DiagramNodeShape.STEP, "Unplaced before"),
                    DiagramNode("u2", DiagramNodeShape.DATA, "Unplaced between", w = 180.0, h = 80.0),
                    DiagramNode("u3", DiagramNodeShape.START_END, "Unplaced after"),
                    DiagramNode("u4", DiagramNodeShape.NOTE, "Loose unplaced"),
                ),
                edges = listOf(
                    DiagramEdge("u1", "p1"),
                    DiagramEdge("p1", "u2"),
                    DiagramEdge("u2", "p2"),
                    DiagramEdge("p2", "u3"),
                ),
            ),
            "partial-placement-with-lanes" to DiagramPage(
                id = "partial-lanes",
                name = "Partial placement with lanes",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l1", DiagramNodeShape.LANE, "Placed Lane", x = 0.0, y = 0.0, w = 400.0, h = 140.0),
                    DiagramNode("l2", DiagramNodeShape.LANE, "Tiny Lane", x = 0.0, y = 140.0, w = 80.0, h = 24.0),
                    DiagramNode("l3", DiagramNodeShape.LANE, "Auto Lane"),
                    DiagramNode("n1", DiagramNodeShape.STEP, "Placed in L1", lane = "l1", x = 60.0, y = 40.0, w = 148.0, h = 52.0),
                    DiagramNode("n2", DiagramNodeShape.STEP, "Auto in L1", lane = "l1"),
                    DiagramNode("n3", DiagramNodeShape.STEP, "Auto in tiny L2", lane = "l2"),
                    DiagramNode("n4", DiagramNodeShape.STEP, "Auto in auto L3", lane = "l3"),
                    DiagramNode("n5", DiagramNodeShape.STEP, "Auto outside"),
                ),
                edges = listOf(
                    DiagramEdge("n1", "n2"),
                    DiagramEdge("n2", "n3"),
                    DiagramEdge("n3", "n4"),
                    DiagramEdge("n4", "n5"),
                ),
            ),
            "far-limits-max-sizes" to DiagramPage(
                id = "far-limits",
                name = "Far limits",
                direction = dir,
                nodes = listOf(
                    DiagramNode(
                        "minCorner",
                        DiagramNodeShape.STEP,
                        "Min limit",
                        x = -DiagramLimits.PLACE,
                        y = -DiagramLimits.PLACE,
                        w = DiagramLimits.SIZE,
                        h = DiagramLimits.SIZE,
                    ),
                    DiagramNode(
                        "maxCorner",
                        DiagramNodeShape.DATA,
                        "Max limit",
                        x = DiagramLimits.PLACE,
                        y = DiagramLimits.PLACE,
                        w = DiagramLimits.SIZE,
                        h = DiagramLimits.SIZE,
                    ),
                    DiagramNode(
                        "tinyAtEdge",
                        DiagramNodeShape.DECISION,
                        "Tiny",
                        x = DiagramLimits.PLACE,
                        y = -DiagramLimits.PLACE,
                        w = DiagramLimits.MIN_SIZE,
                        h = DiagramLimits.MIN_SIZE,
                    ),
                ),
                edges = listOf(
                    DiagramEdge("minCorner", "maxCorner", text = "across"),
                    DiagramEdge("maxCorner", "tinyAtEdge", route = DiagramEdgeRoute.CURVE, text = "curved"),
                    DiagramEdge("tinyAtEdge", "minCorner", route = DiagramEdgeRoute.LINE, arrow = DiagramEdgeArrow.BOTH),
                ),
            ),
            "far-limits-with-unplaced" to DiagramPage(
                id = "far-limits-mixed",
                name = "Far limits mixed",
                direction = dir,
                nodes = listOf(
                    DiagramNode(
                        "hugeLane",
                        DiagramNodeShape.LANE,
                        "Huge",
                        x = -DiagramLimits.PLACE,
                        y = -DiagramLimits.PLACE,
                        w = DiagramLimits.SIZE,
                        h = DiagramLimits.SIZE,
                    ),
                    DiagramNode(
                        "fixedMax",
                        DiagramNodeShape.STEP,
                        "Fixed",
                        lane = "hugeLane",
                        x = DiagramLimits.PLACE,
                        y = DiagramLimits.PLACE,
                        w = DiagramLimits.SIZE,
                        h = DiagramLimits.SIZE,
                    ),
                    DiagramNode("autoNode", DiagramNodeShape.STEP, "Auto", lane = "hugeLane"),
                ),
                edges = listOf(
                    DiagramEdge("fixedMax", "autoNode", text = "link"),
                ),
            ),
            "two-nodes-same-place" to DiagramPage(
                id = "same-place",
                name = "Exact same place",
                direction = dir,
                nodes = listOf(
                    DiagramNode("a", DiagramNodeShape.STEP, "Alpha", x = 100.0, y = 100.0, w = 148.0, h = 52.0),
                    DiagramNode("b", DiagramNodeShape.STEP, "Beta", x = 100.0, y = 100.0, w = 148.0, h = 52.0),
                    DiagramNode("c", DiagramNodeShape.DECISION, "Gamma", x = 100.0, y = 100.0, w = 148.0, h = 52.0),
                    DiagramNode("d", DiagramNodeShape.STEP, "Outside", x = 400.0, y = 100.0, w = 148.0, h = 52.0),
                ),
                edges = listOf(
                    DiagramEdge("a", "b", text = "same"),
                    DiagramEdge("b", "a", text = "back"),
                    DiagramEdge("a", "b", fromSide = DiagramSide.RIGHT, toSide = DiagramSide.RIGHT, text = "same port"),
                    DiagramEdge("a", "b", fromSide = DiagramSide.LEFT, toSide = DiagramSide.LEFT, route = DiagramEdgeRoute.LINE),
                    DiagramEdge("a", "c", fromSide = DiagramSide.TOP, toSide = DiagramSide.TOP, route = DiagramEdgeRoute.CURVE, text = "curve"),
                    DiagramEdge("b", "d", text = "out"),
                ),
            ),
            "direct-dangling-edges-and-partial-xy" to DiagramPage(
                id = "defensive",
                name = "Direct unvalidated caller",
                direction = dir,
                nodes = listOf(
                    DiagramNode("a", DiagramNodeShape.STEP, "Only X", x = 50.0, y = null),
                    DiagramNode("b", DiagramNodeShape.STEP, "Only Y", x = null, y = 50.0),
                    DiagramNode("a", DiagramNodeShape.STEP, "Duplicate id"),
                ),
                edges = listOf(
                    DiagramEdge("a", "missing"),
                    DiagramEdge("missing", "b"),
                    DiagramEdge("a", "b"),
                ),
            ),
            "touching-and-overlapping-ports" to DiagramPage(
                id = "touching",
                name = "Touching ports",
                direction = dir,
                nodes = listOf(
                    DiagramNode("a", DiagramNodeShape.STEP, "Left", x = 0.0, y = 0.0, w = 100.0, h = 50.0),
                    DiagramNode("b", DiagramNodeShape.STEP, "Right", x = 100.0, y = 0.0, w = 100.0, h = 50.0),
                    DiagramNode("c", DiagramNodeShape.STEP, "Corner", x = 50.0, y = 25.0, w = 100.0, h = 50.0),
                ),
                edges = listOf(
                    DiagramEdge("a", "b", fromSide = DiagramSide.RIGHT, toSide = DiagramSide.LEFT, text = "zero gap"),
                    DiagramEdge("a", "c", fromSide = DiagramSide.RIGHT, toSide = DiagramSide.TOP, text = "same corner"),
                ),
            ),
            "tiny-16x16-all-shapes-with-long-text" to DiagramPage(
                id = "tiny-16",
                name = "Tiny nodes",
                direction = dir,
                nodes = listOf(
                    DiagramNode("l", DiagramNodeShape.LANE, "中文超长泳道标题", x = 0.0, y = 0.0, w = 16.0, h = 16.0),
                    DiagramNode("s", DiagramNodeShape.STEP, "Very long text inside minimum box", x = 20.0, y = 0.0, w = 16.0, h = 16.0),
                    DiagramNode("d", DiagramNodeShape.DECISION, "Decision?", x = 40.0, y = 0.0, w = 16.0, h = 16.0),
                    DiagramNode("e", DiagramNodeShape.START_END, "Start", x = 60.0, y = 0.0, w = 16.0, h = 16.0),
                    DiagramNode("db", DiagramNodeShape.DATA, "DB", x = 80.0, y = 0.0, w = 16.0, h = 16.0),
                    DiagramNode("t", DiagramNodeShape.TEXT, "Text", x = 100.0, y = 0.0, w = 16.0, h = 16.0),
                    DiagramNode("n", DiagramNodeShape.NOTE, "Note", x = 120.0, y = 0.0, w = 16.0, h = 16.0),
                ),
                edges = listOf(
                    DiagramEdge("s", "d", text = "tiny"),
                    DiagramEdge("d", "e"),
                    DiagramEdge("e", "db"),
                    DiagramEdge("db", "t"),
                    DiagramEdge("t", "n"),
                ),
            ),
            "two-node-cycle-no-start" to DiagramPage(
                id = "two-cycle",
                name = "2-node cycle",
                direction = dir,
                nodes = listOf(
                    DiagramNode("x", DiagramNodeShape.DECISION, "Ping"),
                    DiagramNode("y", DiagramNodeShape.DECISION, "Pong"),
                ),
                edges = listOf(
                    DiagramEdge("x", "y", text = "ping"),
                    DiagramEdge("y", "x", text = "pong"),
                ),
            ),
        )

        val failures = ArrayList<String>()
        for (dir in allDirections) {
            for ((label, page) in buildOddPages(dir)) {
                val tag = "$label (dir=${dir?.rawValue ?: "default"})"
                val drawing = try {
                    DiagramDrawing.drawPage(page)
                } catch (t: Throwable) {
                    failures.add("$tag threw ${t::class.simpleName}: ${t.message}")
                    continue
                }
                assertBoxFinite(drawing.bounds, "$tag bounds")
                for (lane in drawing.lanes) {
                    assertBoxFinite(lane.node.box, "$tag lane ${lane.node.id}")
                    assertBoxFinite(lane.strip, "$tag lane strip ${lane.node.id}")
                    for (part in lane.title) {
                        assertTrue(part.x.isFinite() && part.y.isFinite(), "$tag lane title ${lane.node.id}")
                    }
                }
                for (drawnNode in drawing.nodes) {
                    assertBoxFinite(drawnNode.node.box, "$tag node ${drawnNode.node.id}")
                    for (line in drawnNode.lines) {
                        assertTrue(line.x.isFinite() && line.y.isFinite(), "$tag node text ${drawnNode.node.id}")
                    }
                }
                for (edge in drawing.edges) {
                    assertBoxFinite(edge.bounds, "$tag edge ${edge.key}")
                    for (pt in edge.points) {
                        assertTrue(pt.x.isFinite() && pt.y.isFinite(), "$tag edge point ${edge.key}")
                    }
                    for (head in edge.heads) {
                        assertTrue(
                            head.tip.x.isFinite() && head.tip.y.isFinite() &&
                                head.leftWing.x.isFinite() && head.leftWing.y.isFinite() &&
                                head.rightWing.x.isFinite() && head.rightWing.y.isFinite(),
                            "$tag edge head ${edge.key}",
                        )
                    }
                    edge.label?.let { lbl ->
                        assertBoxFinite(lbl.box, "$tag edge label ${edge.key}")
                    }
                }
                val fit = DiagramCameraState.fitToViewport(drawing.bounds, 400.0, 800.0)
                assertTrue(
                    fit.x.isFinite() && fit.y.isFinite() && fit.zoom.isFinite() && fit.zoom > 0.0,
                    "$tag camera fit: $fit",
                )
            }
        }
        assertTrue(failures.isEmpty(), "Odd page failures:\n${failures.joinToString("\n")}")
    }

    private fun assertBoxFinite(box: DiagramBox, label: String) {
        assertTrue(
            box.x.isFinite() && box.y.isFinite() && box.w.isFinite() && box.h.isFinite() && box.w >= 0.0 && box.h >= 0.0,
            "$label must be finite non-negative box, got $box",
        )
    }

    private fun assertDoubleNear(expected: Double, actual: Double, eps: Double = 0.5) {
        assertTrue(abs(expected - actual) <= eps, "Expected $expected (±$eps) but got $actual")
    }

    private fun assertPointNear(expected: DiagramPoint, actual: DiagramPoint, eps: Double = 0.5) {
        assertTrue(
            abs(expected.x - actual.x) <= eps && abs(expected.y - actual.y) <= eps,
            "Expected point (${expected.x}, ${expected.y}) ±$eps but got (${actual.x}, ${actual.y})",
        )
    }

    private fun assertBoxNear(expected: DiagramBox, actual: DiagramBox, eps: Double = 0.5) {
        assertTrue(
            abs(expected.x - actual.x) <= eps &&
                abs(expected.y - actual.y) <= eps &&
                abs(expected.w - actual.w) <= eps &&
                abs(expected.h - actual.h) <= eps,
            "Expected box $expected ±$eps but got $actual",
        )
    }
}
