package cn.sparkon.tutti.ui.artifacts

import kotlin.math.max
import kotlin.math.min

/**
 * Pure geometry, typography, zoom/pan, link-extraction, and landscape-chrome state helpers
 * for `SlidesArtifactView`.
 */
internal const val SLIDE_MIN_ZOOM = 1f
internal const val SLIDE_MAX_ZOOM = 5f
internal const val SLIDE_DOUBLE_TAP_ZOOM = 2.5f
internal const val SLIDE_ZOOM_EPSILON = 0.01f

internal val SLIDE_STEP_ZOOM_LEVELS = floatArrayOf(1f, 1.5f, 2f, 2.5f, 3.5f, 5f)

/**
 * Desktop slide coordinate metrics aligned with `slides.css` and `artifact-slides.ts`
 * (measured in slide logical pixels on a 1280x720 or 960x720 deck).
 */
internal object SlideTypography {
    const val BASE_LINE_HEIGHT = 1.3f
    const val ELEMENT_TEXT_LINE_HEIGHT = 1.2f
    const val BULLET_LINE_HEIGHT = 1.35f
    const val TABLE_LINE_HEIGHT = 1.3f
    const val TITLE_LINE_HEIGHT = 1.15f
    const val DISPLAY_LINE_HEIGHT = 1.08f
    const val QUOTE_LINE_HEIGHT = 1.25f
    const val STAT_VALUE_LINE_HEIGHT = 1.1f

    const val DEFAULT_ELEMENT_TEXT_PX = 28f
    const val DEFAULT_ELEMENT_TABLE_PX = 20f

    const val LAYOUT_TITLE_PX = 50f
    const val LAYOUT_COVER_TITLE_PX = 71f
    const val LAYOUT_SECTION_TITLE_PX = 60f
    const val LAYOUT_SUBTITLE_PX = 36f
    const val LAYOUT_BULLET_PX = 32f
    const val LAYOUT_SUB_BULLET_PX = 28f
    const val LAYOUT_COLUMN_HEADING_PX = 36f
    const val LAYOUT_COLUMN_TEXT_PX = 32f
    const val LAYOUT_CAPTION_PX = 21f
    const val LAYOUT_QUOTE_PX = 53f
    const val LAYOUT_ATTRIBUTION_PX = 28f
    const val LAYOUT_STAT_VALUE_PX = 78f
    const val LAYOUT_STAT_LABEL_PX = 28f
    const val LAYOUT_TABLE_PX = 25f
    const val LAYOUT_TABLE_DENSE_PX = 20f
    const val LAYOUT_TABLE_DENSE_ROW_THRESHOLD = 10

    const val SLIDE_PAD_TOP_PX = 51f
    const val SLIDE_PAD_HORIZONTAL_PX = 77f
    const val SLIDE_PAD_BOTTOM_PX = 64f
    const val TITLE_MIN_HEIGHT_PX = 115f
    const val TITLE_MARGIN_BOTTOM_PX = 20f
    const val BODY_GAP_PX = 38f
    const val COLUMN_GAP_PX = 14f
    const val COVER_GAP_PX = 20f
    const val ACCENT_WIDTH_PX = 102f
    const val ACCENT_HEIGHT_PX = 8f
    const val QUOTE_MARGIN_X_PX = 51f
    const val QUOTE_GAP_PX = 28f
    const val FIGURE_GAP_PX = 14f
    const val STAT_GAP_PX = 8f
}

internal data class SlideFittedSize(
    val width: Float,
    val height: Float,
    val scale: Float,
)

internal data class SlideZoomTransform(
    val scale: Float = SLIDE_MIN_ZOOM,
    val offsetX: Float = 0f,
    val offsetY: Float = 0f,
)

internal data class SlideLinkMatch(
    val start: Int,
    val endExclusive: Int,
    val url: String,
)

/**
 * Fits a slide of logical size [slideWidth] x [slideHeight] into [availableWidth] x [availableHeight]
 * while preserving aspect ratio and never overflowing either axis.
 */
internal fun fitSlideSize(
    availableWidth: Float,
    availableHeight: Float,
    slideWidth: Float,
    slideHeight: Float,
): SlideFittedSize {
    if (!availableWidth.isFinite() || !availableHeight.isFinite() ||
        !slideWidth.isFinite() || !slideHeight.isFinite() ||
        availableWidth <= 0f || availableHeight <= 0f ||
        slideWidth <= 0f || slideHeight <= 0f
    ) {
        return SlideFittedSize(width = 0f, height = 0f, scale = 0f)
    }
    val scale = min(availableWidth / slideWidth, availableHeight / slideHeight)
    return SlideFittedSize(
        width = slideWidth * scale,
        height = slideHeight * scale,
        scale = scale,
    )
}

internal fun slideElementTextFontPx(explicitSizePx: Double?): Float =
    explicitSizePx?.toFloat()?.takeIf { it.isFinite() && it > 0f }
        ?: SlideTypography.DEFAULT_ELEMENT_TEXT_PX

internal fun slideTableFontPx(
    explicitSizePx: Double?,
    rowCount: Int,
    isElementTable: Boolean,
): Float {
    val explicit = explicitSizePx?.toFloat()?.takeIf { it.isFinite() && it > 0f }
    if (explicit != null) return explicit
    if (isElementTable) return SlideTypography.DEFAULT_ELEMENT_TABLE_PX
    return if (rowCount > SlideTypography.LAYOUT_TABLE_DENSE_ROW_THRESHOLD) {
        SlideTypography.LAYOUT_TABLE_DENSE_PX
    } else {
        SlideTypography.LAYOUT_TABLE_PX
    }
}

/**
 * Scales a slide-coordinate font size strictly with [slideScale], with no minimum or maximum clamp.
 * Rendered under a `fontScale = 1f` density inside the slide so system/app text scaling never
 * desynchronizes glyphs from slide geometry.
 */
internal fun slideScaledFontDp(sizePx: Float, slideScale: Float): Float {
    if (!sizePx.isFinite() || !slideScale.isFinite() || sizePx <= 0f || slideScale <= 0f) {
        return 0f
    }
    return sizePx * slideScale
}

internal fun slideScaledTableFontDp(sizePx: Float, slideScale: Float): Float =
    slideScaledFontDp(sizePx, slideScale)

internal fun slideScaledLineHeightDp(
    sizePx: Float,
    slideScale: Float,
    lineHeightMultiplier: Float,
): Float {
    if (!lineHeightMultiplier.isFinite() || lineHeightMultiplier <= 0f) return 0f
    val fontDp = slideScaledFontDp(sizePx, slideScale)
    return if (fontDp > 0f) fontDp * lineHeightMultiplier else 0f
}

internal fun slideScaledPxToDp(px: Float, slideScale: Float): Float {
    if (!px.isFinite() || !slideScale.isFinite() || slideScale <= 0f) return 0f
    return px * slideScale
}

internal fun isSlideZoomed(scale: Float): Boolean =
    scale.isFinite() && scale > SLIDE_MIN_ZOOM + SLIDE_ZOOM_EPSILON

/**
 * Clamps pan offsets so the scaled slide (`slideWidth * scale` x `slideHeight * scale`) never
 * drags past the bounds of its stage viewport (`stageWidth` x `stageHeight`).
 */
internal fun clampSlidePanOffset(
    offsetX: Float,
    offsetY: Float,
    scale: Float,
    slideWidth: Float,
    slideHeight: Float,
    stageWidth: Float,
    stageHeight: Float,
): Pair<Float, Float> {
    if (!isSlideZoomed(scale) ||
        !slideWidth.isFinite() || !slideHeight.isFinite() ||
        !stageWidth.isFinite() || !stageHeight.isFinite() ||
        slideWidth <= 0f || slideHeight <= 0f ||
        stageWidth <= 0f || stageHeight <= 0f
    ) {
        return 0f to 0f
    }
    val maxX = max(0f, (slideWidth * scale - stageWidth) / 2f)
    val maxY = max(0f, (slideHeight * scale - stageHeight) / 2f)
    val safeX = if (offsetX.isFinite()) offsetX else 0f
    val safeY = if (offsetY.isFinite()) offsetY else 0f
    return safeX.coerceIn(-maxX, maxX) to safeY.coerceIn(-maxY, maxY)
}

/**
 * Applies pinch zoom around ([centroidX], [centroidY]) in stage coordinates plus pan delta,
 * clamping scale into [[SLIDE_MIN_ZOOM], [SLIDE_MAX_ZOOM]] and pan within slide boundaries.
 */
internal fun applySlidePinchAndPan(
    current: SlideZoomTransform,
    zoomFactor: Float,
    panX: Float,
    panY: Float,
    centroidX: Float,
    centroidY: Float,
    slideWidth: Float,
    slideHeight: Float,
    stageWidth: Float,
    stageHeight: Float,
): SlideZoomTransform {
    val safeScale = current.scale.takeIf { it.isFinite() && it > 0f } ?: SLIDE_MIN_ZOOM
    val safeFactor = zoomFactor.takeIf { it.isFinite() && it > 0f } ?: 1f
    val nextScale = (safeScale * safeFactor).coerceIn(SLIDE_MIN_ZOOM, SLIDE_MAX_ZOOM)
    if (!isSlideZoomed(nextScale)) {
        return SlideZoomTransform(scale = SLIDE_MIN_ZOOM, offsetX = 0f, offsetY = 0f)
    }
    val ratio = nextScale / safeScale
    val fx = if (centroidX.isFinite() && stageWidth.isFinite()) centroidX - stageWidth / 2f else 0f
    val fy = if (centroidY.isFinite() && stageHeight.isFinite()) centroidY - stageHeight / 2f else 0f
    val safePanX = if (panX.isFinite()) panX else 0f
    val safePanY = if (panY.isFinite()) panY else 0f
    val rawX = current.offsetX * ratio + fx * (1f - ratio) + safePanX
    val rawY = current.offsetY * ratio + fy * (1f - ratio) + safePanY
    val (clampedX, clampedY) = clampSlidePanOffset(
        offsetX = rawX,
        offsetY = rawY,
        scale = nextScale,
        slideWidth = slideWidth,
        slideHeight = slideHeight,
        stageWidth = stageWidth,
        stageHeight = stageHeight,
    )
    return SlideZoomTransform(scale = nextScale, offsetX = clampedX, offsetY = clampedY)
}

/**
 * Toggles between 1x fit and [SLIDE_DOUBLE_TAP_ZOOM] centered on ([tapX], [tapY]) in stage coordinates.
 */
internal fun toggleSlideDoubleTapZoom(
    current: SlideZoomTransform,
    tapX: Float,
    tapY: Float,
    slideWidth: Float,
    slideHeight: Float,
    stageWidth: Float,
    stageHeight: Float,
): SlideZoomTransform {
    if (isSlideZoomed(current.scale)) {
        return SlideZoomTransform(scale = SLIDE_MIN_ZOOM, offsetX = 0f, offsetY = 0f)
    }
    return applySlidePinchAndPan(
        current = SlideZoomTransform(scale = SLIDE_MIN_ZOOM, offsetX = 0f, offsetY = 0f),
        zoomFactor = SLIDE_DOUBLE_TAP_ZOOM,
        panX = 0f,
        panY = 0f,
        centroidX = tapX,
        centroidY = tapY,
        slideWidth = slideWidth,
        slideHeight = slideHeight,
        stageWidth = stageWidth,
        stageHeight = stageHeight,
    )
}

/**
 * Moves zoom one discrete step up or down around stage center for non-gesture controls and TalkBack.
 */
internal fun stepSlideZoom(
    current: SlideZoomTransform,
    zoomIn: Boolean,
    slideWidth: Float,
    slideHeight: Float,
    stageWidth: Float,
    stageHeight: Float,
): SlideZoomTransform {
    val safeScale = current.scale.takeIf { it.isFinite() && it > 0f } ?: SLIDE_MIN_ZOOM
    val targetScale = if (zoomIn) {
        SLIDE_STEP_ZOOM_LEVELS.firstOrNull { it > safeScale + SLIDE_ZOOM_EPSILON } ?: SLIDE_MAX_ZOOM
    } else {
        SLIDE_STEP_ZOOM_LEVELS.lastOrNull { it < safeScale - SLIDE_ZOOM_EPSILON } ?: SLIDE_MIN_ZOOM
    }
    return applySlidePinchAndPan(
        current = current,
        zoomFactor = targetScale / safeScale,
        panX = 0f,
        panY = 0f,
        centroidX = stageWidth / 2f,
        centroidY = stageHeight / 2f,
        slideWidth = slideWidth,
        slideHeight = slideHeight,
        stageWidth = stageWidth,
        stageHeight = stageHeight,
    )
}

/** Re-clamps an existing zoom transform when stage or slide dimensions change (e.g. rotation). */
internal fun reclampSlideTransform(
    current: SlideZoomTransform,
    slideWidth: Float,
    slideHeight: Float,
    stageWidth: Float,
    stageHeight: Float,
): SlideZoomTransform {
    if (!isSlideZoomed(current.scale)) {
        return SlideZoomTransform(scale = SLIDE_MIN_ZOOM, offsetX = 0f, offsetY = 0f)
    }
    val (clampedX, clampedY) = clampSlidePanOffset(
        offsetX = current.offsetX,
        offsetY = current.offsetY,
        scale = current.scale,
        slideWidth = slideWidth,
        slideHeight = slideHeight,
        stageWidth = stageWidth,
        stageHeight = stageHeight,
    )
    return current.copy(offsetX = clampedX, offsetY = clampedY)
}

internal fun shouldEnableSlidesImmersive(
    isSlides: Boolean,
    isLandscape: Boolean,
    chromeHidden: Boolean,
    hasModalOverlay: Boolean,
): Boolean = isSlides && isLandscape && chromeHidden && !hasModalOverlay

internal fun slidesChromeHiddenAfterTap(
    currentHidden: Boolean,
    isLandscape: Boolean,
): Boolean = if (isLandscape) !currentHidden else false

/**
 * Returns `(nextChromeHidden, consumedBack)` when pressing Back.
 * Leaves hidden-bars landscape mode first before allowing Back to exit the viewer.
 */
internal fun slidesChromeHiddenAfterBack(
    currentHidden: Boolean,
    isSlides: Boolean,
    isLandscape: Boolean,
    hasModalOverlay: Boolean,
): Pair<Boolean, Boolean> {
    if (shouldEnableSlidesImmersive(isSlides, isLandscape, currentHidden, hasModalOverlay)) {
        return false to true
    }
    return currentHidden to false
}

/**
 * Keeps hidden-bars mode only while viewing slides in landscape in the foreground;
 * rotating to portrait, backgrounding, or switching away always restores bars.
 */
internal fun slidesChromeHiddenAfterEnvironmentChange(
    currentHidden: Boolean,
    isSlides: Boolean,
    isLandscape: Boolean,
    isForeground: Boolean,
): Boolean = if (isSlides && isLandscape && isForeground) currentHidden else false

private val SLIDE_LINK_REGEX = Regex(
    """(?:https?://|kettu://)[^\s<>"'`\u3000-\u303F\u4E00-\u9FFF\uFF00-\uFFEF]+""",
    RegexOption.IGNORE_CASE,
)

private val TRAILING_LINK_PUNCTUATION = setOf(
    '.', ',', ';', ':', '!', '?', '。', '，', '；', '：', '！', '？', '、', '）', '】', '》', '”', '’',
)

/** Extracts clickable `http(s)://` and `kettu://` links inside slide text, trimming trailing punctuation. */
internal fun findSlideTextLinks(text: String): List<SlideLinkMatch> {
    if (text.isEmpty()) return emptyList()
    val matches = mutableListOf<SlideLinkMatch>()
    for (match in SLIDE_LINK_REGEX.findAll(text)) {
        val start = match.range.first
        var end = match.range.last + 1
        while (end > start) {
            val ch = text[end - 1]
            if (ch in TRAILING_LINK_PUNCTUATION) {
                end--
            } else if (ch == ')' || ch == ']') {
                val open = if (ch == ')') '(' else '['
                val slice = text.substring(start, end)
                val openCount = slice.count { it == open }
                val closeCount = slice.count { it == ch }
                if (closeCount > openCount) {
                    end--
                } else {
                    break
                }
            } else {
                break
            }
        }
        if (end > start) {
            val url = text.substring(start, end)
            if (url.length > "http://".length) {
                matches.add(SlideLinkMatch(start = start, endExclusive = end, url = url))
            }
        }
    }
    return matches
}
