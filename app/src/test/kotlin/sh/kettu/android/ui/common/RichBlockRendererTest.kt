package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RichBlockRendererTest {

    private fun mathKey(
        tex: String,
        display: Boolean = false,
        dark: Boolean = false,
        colorHex: String = "#1F1F1F",
        fontSizeCss: Int = 16,
    ): RichRenderKey = RichRenderKey(
        kind = if (display) RichRenderKind.DISPLAY_MATH else RichRenderKind.INLINE_MATH,
        source = tex,
        dark = dark,
        colorHex = colorHex,
        fontSizeCss = fontSizeCss,
        densityBucket = 300,
    )

    private fun diagramKey(code: String, svg: Boolean = false): RichRenderKey = RichRenderKey(
        kind = if (svg) RichRenderKind.SVG else RichRenderKind.MERMAID,
        source = code,
        dark = false,
        densityBucket = 300,
    )

    @Test
    fun `memory pressure reduces both pools without retaining an oversized last entry`() {
        val store = RichRenderCacheStore(sizeOf = { (it as RichRenderResult.Failed).errorStart.toLong() })
        val small = RichRenderResult.Failed(message = "", errorStart = 64)
        repeat(60) { store.put(mathKey("x$it"), small) }
        repeat(7) { store.put(diagramKey("d$it"), small) }
        store.trimMemory(aggressive = false)
        assertEquals(20, store.mathSize)
        assertEquals(4, store.diagramSize)
        assertEquals(20 * 64L, store.mathBytes)
        assertTrue(store.contains(mathKey("x59")))
        store.put(diagramKey("big"), RichRenderResult.Failed(message = "", errorStart = 12 * 1024 * 1024))
        store.trimMemory(aggressive = false)
        assertEquals(0L, store.diagramBytes)
        store.put(diagramKey("fresh"), small)
        store.trimMemory(aggressive = true)
        assertEquals(0L, store.mathBytes + store.diagramBytes)
        assertEquals(0, store.mathSize + store.diagramSize)
        store.put(mathKey("x59"), small)
        assertEquals(64L, store.mathBytes)
    }

    @Test
    fun `RichRenderLruCache promotes entries on get and enforces entry and byte budgets`() {
        val cache = RichRenderLruCache<String, Int>(
            maxEntries = 4,
            maxBytes = 100L,
            sizeOf = { it.toLong() },
        )

        assertEquals(emptyList<String>(), cache.put("a", 30))
        assertEquals(emptyList<String>(), cache.put("b", 30))
        assertEquals(emptyList<String>(), cache.put("c", 30))
        assertEquals(90L, cache.totalBytes)

        // Touch "a" so "b" becomes least-recently-used.
        assertEquals(30, cache.get("a"))

        // Adding 40 bytes pushes total to 130 > 100, evicting "b" first (leaving 100 bytes).
        val evicted = cache.put("d", 40)
        assertEquals(listOf("b"), evicted)
        assertEquals(100L, cache.totalBytes)
        assertTrue(cache.contains("a"))
        assertFalse(cache.contains("b"))
        assertTrue(cache.contains("c"))
        assertTrue(cache.contains("d"))

        // Updating an existing key recalculates totalBytes without double counting.
        assertEquals(emptyList<String>(), cache.put("d", 20))
        assertEquals(80L, cache.totalBytes)

        // Single oversized entry still remains cached instead of being evicted immediately.
        val evictedAllOthers = cache.put("huge", 500)
        assertEquals(listOf("c", "a", "d"), evictedAllOthers)
        assertEquals(1, cache.size)
        assertEquals(500L, cache.totalBytes)
        assertEquals(500, cache.get("huge"))
    }

    @Test
    fun `RichRenderCacheStore isolates math pool from large diagram entries and scales past 128 formulas`() {
        val store = RichRenderCacheStore(
            maxMathEntries = 512,
            maxMathBytes = 24L * 1024L * 1024L,
            maxDiagramEntries = 4,
            maxDiagramBytes = 8L * 1024L * 1024L,
            sizeOf = { result ->
                when (result) {
                    is RichRenderResult.Failed -> result.errorStart.toLong().coerceAtLeast(256L)
                    is RichRenderResult.Drawn -> estimateRichRenderResultBytes(result)
                }
            },
        )

        // Cache 300 distinct formulas (well above the previous 128-entry cap).
        for (i in 0 until 300) {
            val key = mathKey("x_$i + y_$i", display = i % 5 == 0)
            val evicted = store.put(key, RichRenderResult.Failed(message = "", errorStart = 16_384))
            assertEquals(emptyList<RichRenderKey>(), evicted)
        }
        assertEquals(300, store.mathSize)

        // Fill diagram pool beyond its byte cap; math entries must remain completely untouched.
        for (i in 0 until 6) {
            store.put(diagramKey("graph TD; A$i-->B$i"), RichRenderResult.Failed(message = "", errorStart = 4_000_000))
        }
        assertEquals(300, store.mathSize)
        assertTrue(store.diagramSize <= 2)
        assertNotNull(store.get(mathKey("x_0 + y_0", display = true)))
        assertNotNull(store.get(mathKey("x_299 + y_299", display = false)))
    }

    @Test
    fun `RichRenderQueue coalesces consecutive inline and display math keys up to batch limit`() {
        val queue = RichRenderQueue()
        val keys = (1..10).map { mathKey("a_$it", display = it % 3 == 0) }
        assertTrue(queue.acquireAll(keys) { false })

        val batch1 = queue.pollNextWork(maxMathBatchSize = 4) { false }
        assertEquals(RichRenderWork.MathBatch(keys.subList(0, 4)), batch1)

        val batch2 = queue.pollNextWork(maxMathBatchSize = 4) { false }
        assertEquals(RichRenderWork.MathBatch(keys.subList(4, 8)), batch2)

        val batch3 = queue.pollNextWork(maxMathBatchSize = 4) { false }
        assertEquals(RichRenderWork.MathBatch(keys.subList(8, 10)), batch3)

        assertNull(queue.pollNextWork(maxMathBatchSize = 4) { false })
    }

    @Test
    fun `RichRenderQueue stops batching at diagrams and emits Single for lone math items`() {
        val queue = RichRenderQueue()
        val m1 = mathKey("x")
        val diagram = diagramKey("graph LR; A-->B")
        val m2 = mathKey("y")
        val m3 = mathKey("z")

        queue.acquireAll(listOf(m1, diagram, m2, m3)) { false }

        assertEquals(RichRenderWork.Single(m1), queue.pollNextWork(maxMathBatchSize = 8) { false })
        assertEquals(RichRenderWork.Single(diagram), queue.pollNextWork(maxMathBatchSize = 8) { false })
        assertEquals(RichRenderWork.MathBatch(listOf(m2, m3)), queue.pollNextWork(maxMathBatchSize = 8) { false })
    }

    @Test
    fun `RichRenderQueue drops off-screen released formulas before rendering while keeping active ones`() {
        val queue = RichRenderQueue()
        val offScreen1 = mathKey("\\alpha")
        val offScreen2 = mathKey("\\beta")
        val visible1 = mathKey("\\gamma")
        val visible2 = mathKey("\\delta")

        queue.acquireAll(listOf(offScreen1, offScreen2, visible1, visible2)) { false }
        // Simulate fast scroll disposing off-screen paragraphs before the worker drains.
        queue.releaseAll(listOf(offScreen1, offScreen2))

        val next = queue.pollNextWork(maxMathBatchSize = 24) { false }
        assertEquals(RichRenderWork.MathBatch(listOf(visible1, visible2)), next)
        assertNull(queue.pollNextWork(maxMathBatchSize = 24) { false })
    }

    @Test
    fun `RichRenderQueue preserves order on synchronous release and re-acquire and deduplicates in-flight keys`() {
        val queue = RichRenderQueue()
        val k1 = mathKey("a")
        val k2 = mathKey("b")
        val k3 = mathKey("c")

        queue.acquireAll(listOf(k1, k2)) { false }
        // Simulate streaming recomposition replacing [k1, k2] with [k1, k2, k3] synchronously.
        queue.releaseAll(listOf(k1, k2))
        queue.acquireAll(listOf(k1, k2, k3)) { false }

        val work = queue.pollNextWork(maxMathBatchSize = 2) { false }
        assertEquals(RichRenderWork.MathBatch(listOf(k1, k2)), work)

        // Acquiring an in-flight key again must not re-enqueue a duplicate render.
        assertFalse(queue.acquire(k1, isResolved = false))
        assertEquals(RichRenderWork.Single(k3), queue.pollNextWork(maxMathBatchSize = 2) { false })

        queue.completeWork(listOf(k1, k2, k3))
        assertFalse(queue.hasPending())
    }

    @Test
    fun `RichRenderQueue requeueDeferred preserves order and isolates oversized formulas to Single`() {
        val queue = RichRenderQueue()
        val k1 = mathKey("short_1")
        val wide = mathKey("\\begin{pmatrix}1&2&3&4&5&6&7&8\\end{pmatrix}", display = true)
        val k3 = mathKey("short_3")
        val k4 = mathKey("short_4")

        queue.acquireAll(listOf(k1, wide, k3, k4)) { false }
        val batch = queue.pollNextWork(maxMathBatchSize = 4) { false }
        assertEquals(RichRenderWork.MathBatch(listOf(k1, wide, k3, k4)), batch)

        // k1 finished; wide was oversized; k3 and k4 overflowed the sheet height.
        queue.completeWork(listOf(k1))
        queue.requeueDeferred(listOf(k3, k4), markOversized = false)
        queue.requeueDeferred(listOf(wide), markOversized = true)

        assertEquals(RichRenderWork.Single(wide), queue.pollNextWork(maxMathBatchSize = 4) { false })
        assertEquals(RichRenderWork.MathBatch(listOf(k3, k4)), queue.pollNextWork(maxMathBatchSize = 4) { false })
    }

    @Test
    fun `RichRenderQueue retains untracked demand across deferred requeue until completeWork`() {
        val queue = RichRenderQueue()
        val k1 = mathKey("u_1")
        val k2 = mathKey("u_2")

        assertTrue(queue.requestUntracked(k1, isResolved = false))
        assertTrue(queue.requestUntracked(k2, isResolved = false))

        assertEquals(RichRenderWork.MathBatch(listOf(k1, k2)), queue.pollNextWork(maxMathBatchSize = 4) { false })
        queue.completeWork(listOf(k1))
        queue.requeueDeferred(listOf(k2), markOversized = false)

        assertTrue(queue.isDemanded(k2))
        assertEquals(RichRenderWork.Single(k2), queue.pollNextWork(maxMathBatchSize = 4) { false })
        queue.completeWork(listOf(k2))
        assertFalse(queue.isDemanded(k2))
    }

    @Test
    fun `computeMathBatchSheetLimits bounds physical side and pixel budget across densities`() {
        val densities = listOf(2f, 2.625f, 3f, 3.5f, 4f)
        for (dpr in densities) {
            val sidePx = defaultOffscreenViewportSidePx(dpr)
            val limits = computeMathBatchSheetLimits(
                viewportWidthPx = sidePx,
                viewportHeightPx = sidePx,
                pixelRatio = dpr,
            )
            assertTrue(limits.maxCssWidth in 160..MAX_MATH_BATCH_CSS_WIDTH, "dpr=$dpr width=${limits.maxCssWidth}")
            assertTrue(limits.maxCssHeight in 160..MAX_MATH_BATCH_CSS_HEIGHT, "dpr=$dpr height=${limits.maxCssHeight}")
            val maxPhysicalW = limits.maxCssWidth * dpr
            val maxPhysicalH = limits.maxCssHeight * dpr
            assertTrue(maxPhysicalW <= MAX_MATH_BATCH_SIDE_PX + 1f, "dpr=$dpr maxPhysicalW=$maxPhysicalW")
            assertTrue(maxPhysicalH <= MAX_MATH_BATCH_SIDE_PX + 1f, "dpr=$dpr maxPhysicalH=$maxPhysicalH")
            assertTrue(
                maxPhysicalW.toLong() * maxPhysicalH.toLong() <= MAX_MATH_BATCH_BITMAP_PIXELS + 10_000L,
                "dpr=$dpr pixels=${maxPhysicalW.toLong() * maxPhysicalH.toLong()}",
            )
            assertTrue(maxPhysicalW < sidePx, "dpr=$dpr must fit inside default viewport without resize")
            assertTrue(maxPhysicalH < sidePx, "dpr=$dpr must fit inside default viewport without resize")
        }
    }

    @Test
    fun `computeMathBatchCrop preserves sub-pixel bounds and baseline alignment`() {
        val dpr = 2.625f
        val crop = computeMathBatchCrop(
            leftCss = 100.3f,
            topCss = 50.6f,
            widthCss = 40.2f,
            heightCss = 20.1f,
            baselineCss = 14.5f,
            pixelRatio = dpr,
            sheetWidthPx = 2000,
            sheetHeightPx = 1000,
        )
        assertNotNull(crop)
        crop!!
        assertEquals(263, crop.srcX)
        assertEquals(132, crop.srcY)
        assertEquals(106, crop.widthPx)
        assertEquals(54, crop.heightPx)
        assertEquals(106f / dpr, crop.widthDp, 1e-4f)
        assertEquals(54f / dpr, crop.heightDp, 1e-4f)
        // Baseline in physical sheet coordinates is (50.6 + 14.5) * 2.625 = 170.8875 px;
        // relative to srcY = 132 that is 38.8875 px -> 38.8875 / 2.625 dp.
        assertEquals(38.8875f / dpr, crop.baselineDp, 1e-3f)

        assertNull(
            computeMathBatchCrop(
                leftCss = 0f,
                topCss = 0f,
                widthCss = 0f,
                heightCss = 10f,
                baselineCss = 5f,
                pixelRatio = dpr,
                sheetWidthPx = 100,
                sheetHeightPx = 100,
            ),
        )
    }

    @Test
    fun `shouldWaitForViewportPaint skips redundant sync when viewport already covers required bounds`() {
        assertFalse(
            shouldWaitForViewportPaint(
                viewportResized = false,
                reportedViewportWidthCss = 800f,
                reportedViewportHeightCss = 800f,
                requiredCssWidth = 740f,
                requiredCssHeight = 320f,
            ),
        )
        assertTrue(
            shouldWaitForViewportPaint(
                viewportResized = true,
                reportedViewportWidthCss = 800f,
                reportedViewportHeightCss = 800f,
                requiredCssWidth = 740f,
                requiredCssHeight = 320f,
            ),
        )
        assertTrue(
            shouldWaitForViewportPaint(
                viewportResized = false,
                reportedViewportWidthCss = 400f,
                reportedViewportHeightCss = 800f,
                requiredCssWidth = 740f,
                requiredCssHeight = 320f,
            ),
        )
        assertTrue(
            shouldWaitForViewportPaint(
                viewportResized = false,
                reportedViewportWidthCss = 0f,
                reportedViewportHeightCss = 800f,
                requiredCssWidth = 100f,
                requiredCssHeight = 40f,
            ),
        )
    }

    @Test
    fun `buildMathBatchInvocation serializes escaped LaTeX and mode flags accurately`() {
        val keys = listOf(
            mathKey(tex = "\\frac{a}{b}\n\"quoted\"\u2028", display = false, colorHex = "#1F1F1F", fontSizeCss = 16),
            mathKey(tex = "\\sum_{i=1}^n x_i", display = true, colorHex = "#E9E9EA", fontSizeCss = 18),
        )
        val script = buildMathBatchInvocation(keys, MathBatchSheetLimits(maxCssWidth = 760, maxCssHeight = 365))
        assertTrue(script.startsWith("window.kettuMathBatch(["))
        assertTrue(script.endsWith("],760,365)"))
        assertTrue(script.contains("\"t\":\"\\\\frac{a}{b}\\n\\\"quoted\\\"\\u2028\""))
        assertTrue(script.contains("\"d\":false"))
        assertTrue(script.contains("\"d\":true"))
        assertTrue(script.contains("\"c\":\"#E9E9EA\""))
        assertTrue(script.contains("\"s\":18"))

        val withSentinel = buildMathBatchInvocation(
            keys = keys,
            limits = MathBatchSheetLimits(maxCssWidth = 760, maxCssHeight = 365),
            sentinelHex = "#5890B8",
        )
        assertTrue(withSentinel.endsWith("],760,365,\"#5890B8\")"))
    }

    @Test
    fun `RichRenderKey isolates formulas by source, mode, theme, color, size, and density`() {
        val base = mathKey("O(m)")
        val otherFormula = mathKey("(n-1)!/2")
        val displaySame = mathKey("O(m)", display = true)
        val darkSame = mathKey("O(m)", dark = true)
        val boldColor = mathKey("O(m)", colorHex = "#111111")
        val biggerFont = mathKey("O(m)", fontSizeCss = 22)
        val otherDensity = base.copy(densityBucket = 263)

        val allKeys = listOf(base, otherFormula, displaySame, darkSame, boldColor, biggerFont, otherDensity)
        assertEquals(allKeys.size, allKeys.toSet().size)

        val store = RichRenderCacheStore()
        store.put(base, RichRenderResult.Failed(message = "err-om", errorStart = 1))
        store.put(otherFormula, RichRenderResult.Failed(message = "err-comb", errorStart = 2))
        assertEquals("err-om", (store.get(base) as RichRenderResult.Failed).message)
        assertEquals("err-comb", (store.get(otherFormula) as RichRenderResult.Failed).message)
        assertNull(store.get(displaySame))
        assertNull(store.get(darkSame))
        assertNull(store.get(boldColor))
        assertNull(store.get(biggerFont))
        assertNull(store.get(otherDensity))
    }

    @Test
    fun `render sentinel encodes distinct opaque RGB colors and rejects stale or transparent frames`() {
        val seen = HashSet<Int>()
        var prev = 0
        for (nonce in 1..200) {
            val rgb = encodeRenderSentinelRgb(nonce)
            assertEquals(0xFF, (rgb ushr 24) and 0xFF, "sentinel must be fully opaque")
            assertTrue(seen.add(rgb), "sentinel color must not collide across recent nonces")
            assertTrue(sentinelColorMatches(rgb, rgb))
            if (prev != 0) {
                assertFalse(
                    sentinelColorMatches(prev, rgb),
                    "adjacent renders must never match a stale previous sentinel",
                )
            }
            prev = rgb
        }

        val expected = encodeRenderSentinelRgb(42)
        // Transparent unpainted frame fails validation.
        assertEquals(
            CaptureValidationOutcome.STALE_OR_UNPAINTED_SENTINEL,
            validateCapturedFrame(
                sentinelActualArgb = 0x00000000,
                sentinelExpectedArgb = expected,
                expectsVisibleInk = true,
                hasVisibleInk = true,
            ),
        )
        // Previous render's sentinel (stale O(m) frame) fails validation even when ink pixels exist.
        assertEquals(
            CaptureValidationOutcome.STALE_OR_UNPAINTED_SENTINEL,
            validateCapturedFrame(
                sentinelActualArgb = encodeRenderSentinelRgb(41),
                sentinelExpectedArgb = expected,
                expectsVisibleInk = true,
                hasVisibleInk = true,
            ),
        )
        // Fresh sentinel + completely blank cropped formula fails with BLANK_FORMULA_INK.
        assertEquals(
            CaptureValidationOutcome.BLANK_FORMULA_INK,
            validateCapturedFrame(
                sentinelActualArgb = expected,
                sentinelExpectedArgb = expected,
                expectsVisibleInk = true,
                hasVisibleInk = false,
            ),
        )
        // Fresh sentinel + visible ink succeeds.
        assertEquals(
            CaptureValidationOutcome.VALID,
            validateCapturedFrame(
                sentinelActualArgb = expected,
                sentinelExpectedArgb = expected,
                expectsVisibleInk = true,
                hasVisibleInk = true,
            ),
        )
        assertTrue(formatRgbHex(expected).matches(Regex("^#[0-9A-F]{6}$")))
    }

    @Test
    fun `hasVisiblePixelsInGrid detects thin strokes and rejects transparent blank bitmaps`() {
        assertFalse(hasVisiblePixelsInGrid(120, 40) { _, _ -> 0x00000000 })
        // Thin horizontal minus sign at y=20, x in 30..60 is detected even on a wide bitmap.
        assertTrue(
            hasVisiblePixelsInGrid(200, 40) { x, y ->
                if (y == 20 && x in 30..60) 0xFF1F1F1F.toInt() else 0x00000000
            },
        )
        assertTrue(formulaExpectsVisibleInk("T(n) = 4T(n/2) + n"))
        assertTrue(formulaExpectsVisibleInk("-"))
        assertFalse(formulaExpectsVisibleInk("   "))
        assertFalse(formulaExpectsVisibleInk("\\quad\\;"))
    }

    @Test
    fun `transient render failures fall back to source without poisoning cache while syntax errors cache`() {
        val syntaxErr = RichRenderResult.Failed(
            message = "Expected '}'",
            errorStart = 8,
            isSyntaxError = true,
            transient = false,
        )
        val transientErr = RichRenderResult.Failed(
            message = "Render timed out",
            isSyntaxError = false,
            transient = true,
        )
        assertTrue(shouldCacheRichRenderResult(syntaxErr))
        assertFalse(shouldCacheRichRenderResult(transientErr))
        assertTrue(isRichRenderResultResolved(cached = true, slotValue = null))
        assertTrue(isRichRenderResultResolved(cached = false, slotValue = syntaxErr))
        // Transient failures in a live slot must stay unresolved so re-acquiring retries rendering.
        assertFalse(isRichRenderResultResolved(cached = false, slotValue = transientErr))
        assertFalse(isRichRenderResultResolved(cached = false, slotValue = null))

        // Cross-session cache isolation: unrelated formulas and distinct sizes/colors stay strictly separate.
        val store = RichRenderCacheStore()
        val sessionASet = mathKey("\\{n \\in \\mathbb{Z} \\mid n > 0\\}", colorHex = "#1F1F1F", fontSizeCss = 16)
        val sessionBMain = mathKey("T(n) = a \\cdot T(n/b) + f(n)", colorHex = "#1F1F1F", fontSizeCss = 16)
        val sessionBTable = mathKey("T(n) = a \\cdot T(n/b) + f(n)", colorHex = "#5C5C66", fontSizeCss = 13)
        store.put(sessionASet, RichRenderResult.Failed(message = "session-a", isSyntaxError = true))
        store.put(sessionBMain, RichRenderResult.Failed(message = "session-b-main", isSyntaxError = true))
        store.put(sessionBTable, RichRenderResult.Failed(message = "session-b-table", isSyntaxError = true))
        assertEquals("session-a", (store.get(sessionASet) as RichRenderResult.Failed).message)
        assertEquals("session-b-main", (store.get(sessionBMain) as RichRenderResult.Failed).message)
        assertEquals("session-b-table", (store.get(sessionBTable) as RichRenderResult.Failed).message)
        assertNull(store.get(sessionBMain.copy(fontSizeCss = 22)))
        assertNull(store.get(sessionBMain.copy(colorHex = "#E9E9EA", dark = true)))
    }

    @Test
    fun `computeSingleStageCrop excludes the top sentinel band at both native and scaled captures`() {
        val nativeCrop = computeSingleStageCrop(
            leftCss = 0f,
            topCss = RENDER_STAGE_TOP_CSS,
            widthCss = 80f,
            heightCss = 24f,
            baselineCss = 17f,
            pixelRatio = 2.625f,
            canvasScale = 1f,
            captureWidthPx = 220,
            captureHeightPx = 100,
        )
        assertNotNull(nativeCrop)
        nativeCrop!!
        val sentinelSample = computeSentinelSamplePoint(2.625f, 1f, 220, 100)!!
        assertTrue(nativeCrop.srcY > sentinelSample.second, "stage crop must start strictly below sentinel")
        assertTrue(nativeCrop.srcY >= 21, "stage crop must clear 8 CSS px sentinel at 2.625 dpr")

        val scaledCrop = computeSingleStageCrop(
            leftCss = 0f,
            topCss = RENDER_STAGE_TOP_CSS,
            widthCss = 3000f,
            heightCss = 2000f,
            baselineCss = 2000f,
            pixelRatio = 3f,
            canvasScale = 0.27f,
            captureWidthPx = 2430,
            captureHeightPx = 1629,
        )
        assertNotNull(scaledCrop)
        scaledCrop!!
        val scaledSample = computeSentinelSamplePoint(3f, 0.27f, 2430, 1629)!!
        assertTrue(scaledCrop.srcY > scaledSample.second, "scaled stage crop must stay below sentinel")
    }

    @Test
    fun `inlineMathPlaceholderSp scales linearly across fontScale and container width clamps nested items`() {
        // PlaceholderSpan multiplies sp linearly by density * fontScale; verify dp round-trip is exact.
        for (fontScale in listOf(1.0f, 1.3f, 1.5f, 2.0f)) {
            val targetDp = 312f
            val sp = inlineMathPlaceholderSp(targetDp, fontScale)
            assertEquals(targetDp, sp.value * fontScale, 1e-3f, "fontScale=$fontScale")
        }
        assertEquals(20f, inlineMathPlaceholderSp(20f, 0f).value, 1e-3f)

        // Nested bullet (294dp) and table cell (120dp) clamp below screenWidthDp - 48.
        assertEquals(290f, computeMaxInlineMathWidthDp(containerMaxWidthDp = 294f, screenWidthDp = 360), 1e-3f)
        assertEquals(116f, computeMaxInlineMathWidthDp(containerMaxWidthDp = 120f, screenWidthDp = 411), 1e-3f)
        assertEquals(363f, computeMaxInlineMathWidthDp(containerMaxWidthDp = null, screenWidthDp = 411), 1e-3f)

        // Content-derived inline ids stay distinct across formulas and repeated occurrences.
        val k1 = mathKey("O(m)")
        val k2 = mathKey("(n-1)!/2")
        assertFalse(inlineMathContentId(k1, 0) == inlineMathContentId(k2, 0))
        assertFalse(inlineMathContentId(k1, 0) == inlineMathContentId(k1, 1))

        // Distinct formulas with equal JVM 32-bit String.hashCode() ("Aa" vs "BB") and distinct themes must not collide.
        val hashCollideA = mathKey("Aa")
        val hashCollideB = mathKey("BB")
        assertEquals("Aa".hashCode(), "BB".hashCode())
        assertFalse(inlineMathContentId(hashCollideA, 0) == inlineMathContentId(hashCollideB, 0))
        assertFalse(
            inlineMathContentId(mathKey("x", dark = false, colorHex = "#888888"), 0) ==
                inlineMathContentId(mathKey("x", dark = true, colorHex = "#888888"), 0),
        )
        assertFalse(
            inlineMathContentId(mathKey("x", fontSizeCss = 14), 0) ==
                inlineMathContentId(mathKey("x", fontSizeCss = 16), 0),
        )
        assertFalse(
            inlineMathContentId(mathKey("x", colorHex = "#1F1F1F"), 0) ==
                inlineMathContentId(mathKey("x", colorHex = "#5C5C66"), 0),
        )
    }

    @Test
    fun `full-screen math viewer HTML escapes script breakouts, disables trust, and blocks network URLs`() {
        val malicious = "\\text{</script><img src=x onerror=alert(1)>}\\href{javascript:alert(2)}{click}"
        val html = buildFullScreenRenderHtml(kind = "math", source = malicious, isDark = false)
        assertFalse(html.contains("</script><img"), "raw </script> breakout must never appear in inline script")
        assertTrue(html.contains("\\u003c\\/script\\u003e"), "closing script tag must be unicode/slash escaped")
        assertTrue(html.contains("Content-Security-Policy"))
        assertTrue(html.contains("default-src 'none'"))
        assertTrue(html.contains("connect-src 'none'"))
        assertTrue(html.contains("trust:false"))
        assertTrue(html.contains("maxSize:20"))
        assertTrue(html.contains("maxExpand:1000"))

        assertTrue(isAllowedRenderAssetUrl("file:///android_asset/render/render.html"))
        assertTrue(isAllowedRenderAssetUrl("file:///android_asset/render/katex/fonts/KaTeX_Main-Regular.woff2"))
        assertTrue(isAllowedRenderAssetUrl("data:image/svg+xml;charset=utf-8,%3Csvg%3E%3C/svg%3E"))
        assertFalse(isAllowedRenderAssetUrl("https://evil.example/track.png"))
        assertFalse(isAllowedRenderAssetUrl("http://127.0.0.1:8080/x.js"))
        assertFalse(isAllowedRenderAssetUrl("file:///etc/hosts"))
        assertFalse(isAllowedRenderAssetUrl("javascript:alert(1)"))
        assertFalse(isAllowedRenderAssetUrl("file:///android_asset/render/../../etc/hosts"))
        assertFalse(isAllowedRenderAssetUrl("file:///android_asset/render/%2e%2e/secret"))

        assertFalse(shouldRecreateWebViewForDensityChange(2.625f, 2.625f))
        assertTrue(shouldRecreateWebViewForDensityChange(3.0f, 2.0f))
        assertFalse(shouldRecreateWebViewForDensityChange(0f, 2.0f))
    }

    @Test
    fun `full-screen SVG viewer HTML disables scripts and file-origin allowances`() {
        val html = buildFullScreenRenderHtml(
            kind = "svg",
            source = """<svg viewBox="0 0 100 100"><circle cx="50" cy="50" r="40"/></svg>""",
            isDark = false,
        )
        assertTrue(html.contains("Content-Security-Policy"))
        assertTrue(html.contains("script-src 'none'"))
        assertFalse(html.contains("<script"), "SVG full-screen HTML must not emit any script tag")
        assertFalse(html.contains("file:"), "SVG full-screen HTML must not allow file: sources")

        val svgPolicy = fullScreenRenderWebViewPolicy("svg")
        assertFalse(svgPolicy.javaScriptEnabled)
        assertFalse(svgPolicy.allowFileAccess)
        assertFalse(svgPolicy.allowFileAccessFromFileURLs)
        assertTrue(svgPolicy.blockNetworkLoads)
        assertFalse(svgPolicy.domStorageEnabled)

        assertEquals(
            FullScreenRenderInterceptDecision.SERVE_SVG_DOCUMENT,
            planFullScreenRenderIntercept(
                kind = "svg",
                scheme = "https",
                host = FULLSCREEN_SVG_SANDBOX_HOST,
                port = -1,
                encodedPath = "/svg.html",
                rawUrl = FULLSCREEN_SVG_SANDBOX_URL,
            ),
        )
        assertEquals(
            FullScreenRenderInterceptDecision.PASS_THROUGH,
            planFullScreenRenderIntercept(
                kind = "svg",
                scheme = "data",
                host = null,
                port = -1,
                encodedPath = null,
                rawUrl = "data:image/png;base64,AAAA",
            ),
        )
        assertEquals(
            FullScreenRenderInterceptDecision.BLOCK,
            planFullScreenRenderIntercept(
                kind = "svg",
                scheme = "file",
                host = "",
                port = -1,
                encodedPath = "/android_asset/render/render.html",
                rawUrl = "file:///android_asset/render/render.html",
            ),
        )
        assertEquals(
            FullScreenRenderInterceptDecision.BLOCK,
            planFullScreenRenderIntercept(
                kind = "svg",
                scheme = "https",
                host = "example.com",
                port = -1,
                encodedPath = "/pixel.png",
                rawUrl = "https://example.com/pixel.png",
            ),
        )
    }
}
