package cn.sparkon.tutti.ui.artifacts

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import sh.kettu.kit.model.ArtifactPaths
import sh.kettu.kit.model.ArtifactRuntime
import sh.kettu.kit.model.ArtifactSource
import sh.kettu.kit.model.Artifacts
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Artifact 本地沙箱虚拟域名（不走外网 DNS，所有请求均由 WebViewClient 拦截）。 */
internal const val ARTIFACT_SANDBOX_HOST: String = "kettu-artifact.local"

/**
 * 具备并发去重（in-flight coalescing）能力的同 Artifact 文件加载缓存。
 * 多个画布画框同时引用同一份 `kit.css` / `kettu-base.css` 时仅向主机发起一次 RPC；
 * 若请求失败则自动清理在途占位，允许后续重试。
 */
internal class CoalescingArtifactFileCache(
    private val fetcher: suspend (version: Int, path: String) -> ByteArray,
) {
    private val completed = ConcurrentHashMap<String, ByteArray>()
    private val inFlight = ConcurrentHashMap<String, CompletableDeferred<ByteArray>>()

    suspend fun get(version: Int, path: String): ByteArray {
        val cleanPath = path.trimStart('/')
        val key = "$version\u0000$cleanPath"
        completed[key]?.let { return it }

        val created = CompletableDeferred<ByteArray>()
        val existing: Deferred<ByteArray>? = inFlight.putIfAbsent(key, created)
        if (existing != null) {
            return existing.await()
        }

        return try {
            val bytes = fetcher(version, cleanPath)
            completed[key] = bytes
            created.complete(bytes)
            bytes
        } catch (t: Throwable) {
            created.completeExceptionally(t)
            throw t
        } finally {
            inFlight.remove(key, created)
        }
    }

    fun clear() {
        completed.clear()
    }
}

/** 规范化 MIME 类型：剥离 `; charset=...` 参数，避免配合 `nosniff` 被 WebView 拒收。 */
internal fun normalizeArtifactMimeType(rawContentType: String): String =
    rawContentType.substringBefore(';').trim().ifEmpty { "application/octet-stream" }

/** 仅文本/XML/SVG/JS/JSON 类响应声明 UTF-8 编码；二进制图片与字体保持 encoding = null。 */
internal fun artifactResponseEncoding(mimeType: String): String? {
    val lower = mimeType.lowercase()
    return if (
        lower.startsWith("text/") ||
        lower == "application/json" ||
        lower == "application/xml" ||
        lower == "application/javascript" ||
        lower == "application/manifest+json" ||
        lower == "image/svg+xml" ||
        lower == "model/gltf+json"
    ) {
        "UTF-8"
    } else {
        null
    }
}

/** 构造 Artifact 虚拟 HTTPS URL。 */
internal fun buildArtifactSandboxUrl(version: Int, entryPath: String): String {
    val clean = entryPath.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    return "https://$ARTIFACT_SANDBOX_HOST${ArtifactPaths.urlPath(version, clean)}"
}

/** Artifact 主文档与静态资源的标准安全响应头。 */
internal fun artifactSecurityHeaders(isHtml: Boolean): Map<String, String> = buildMap {
    put("Referrer-Policy", "no-referrer")
    put("Cache-Control", "no-store")
    put("X-Content-Type-Options", "nosniff")
    put("Cross-Origin-Resource-Policy", "same-origin")
    if (isHtml) {
        put("Content-Security-Policy", Artifacts.contentSecurityPolicy)
    }
}

private val VIEWPORT_META_REGEX = Regex(
    """<meta\b[^>]*\bname\s*=\s*["']?viewport["']?[^>]*>""",
    setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
)

/**
 * 在 HTML 头部末尾注入 viewport meta（最后一个 viewport 生效，避免被设计稿自带的
 * `width=device-width` 覆盖；参考 iOS `ArtifactWeb.swift`）。
 */
internal fun applyArtifactViewportMeta(html: String, viewportContent: String, overrideExisting: Boolean): String {
    val base = if (overrideExisting) VIEWPORT_META_REGEX.replace(html, "") else html
    if (!overrideExisting && VIEWPORT_META_REGEX.containsMatchIn(base)) {
        return base
    }
    val meta = """<meta name="viewport" content="$viewportContent">"""
    return Artifacts.withHeadEnd(base, meta)
}

/**
 * 为交互式沙箱 WebView（单页 HTML / 画布 Focus 聚焦页）准备最终 HTML：
 * - 对原始标签打 `data-kettu-src` 偏移标记
 * - 在 `<head>` 起始处注入 `page-runtime.js` 与 `@JavascriptInterface` 桥接垫片
 * - 按需在 `</head>` 前覆盖视口宽度（桌面视图 1024px 或画布聚焦页原始画板宽度）
 */
internal fun prepareSandboxedArtifactHtml(
    rawHtml: String,
    entryPath: String,
    runtimeScript: String,
    mark: String,
    targetViewportWidth: Int?,
): String {
    val cleanEntryPath = entryPath.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    val marked = ArtifactSource.markSources(rawHtml, mark)
    val escapedPath = cleanEntryPath.replace("\\", "\\\\").replace("'", "\\'")
    val bridgeShim = """
        <script>(function(){
          const pending = new Map();
          window.__kettuBridgeResolve = function(reqId, jsonStr) {
            const cb = pending.get(reqId);
            if (!cb) return;
            pending.delete(reqId);
            try { cb.resolve(new Response(jsonStr, { status: 200, headers: { 'Content-Type': 'application/json' } })); }
            catch (e) { cb.reject(e); }
          };
          const origFetch = window.fetch.bind(window);
          window.fetch = function(input, init) {
            const url = typeof input === 'string' ? input : (input && input.url) || '';
            if (url === '/_kettu/v1' || url.endsWith('/_kettu/v1')) {
              const body = (init && typeof init.body === 'string') ? init.body : '{}';
              if (window.KettuRuntimeBridge && typeof window.KettuRuntimeBridge.postRuntime === 'function') {
                return new Promise((resolve, reject) => {
                  const reqId = 'b_' + Date.now() + '_' + Math.random().toString(36).slice(2);
                  pending.set(reqId, { resolve, reject });
                  window.KettuRuntimeBridge.postRuntime(reqId, body);
                });
              }
            }
            return origFetch(input, init);
          };
          $runtimeScript
          if (typeof __kettuRuntime !== 'undefined' && __kettuRuntime.start) {
            __kettuRuntime.start({ v: ${ArtifactRuntime.VERSION}, transport: 'fetch', path: '$escapedPath', mark: '$mark' });
          }
          document.currentScript && document.currentScript.remove();
        })();</script>
    """.trimIndent()

    val withBridge = Artifacts.withHeadStart(marked, bridgeShim)
    return if (targetViewportWidth != null && targetViewportWidth > 0) {
        applyArtifactViewportMeta(
            html = withBridge,
            viewportContent = "width=$targetViewportWidth, minimum-scale=0.1, maximum-scale=5.0, user-scalable=yes",
            overrideExisting = true,
        )
    } else {
        applyArtifactViewportMeta(
            html = withBridge,
            viewportContent = "width=device-width, initial-scale=1.0",
            overrideExisting = false,
        )
    }
}

/**
 * 为画布总览画框准备只读预览 HTML：
 * - 强制将视口宽度设为设计稿原始宽度 `pageWidthCss`，防止设计稿自带 `width=device-width` 导致窄屏重排
 * - 锁定滚动与指针事件，防止抢占画布平移/缩放手势
 */
internal fun prepareCanvasFramePreviewHtml(
    rawHtml: String,
    pageWidthCss: Int,
): String {
    val safeWidth = pageWidthCss.coerceAtLeast(64)
    val lockStyle = """<style>html,body{overflow:hidden !important;pointer-events:none !important;}</style>"""
    val withViewport = applyArtifactViewportMeta(
        html = rawHtml,
        viewportContent = "width=$safeWidth, initial-scale=1.0, minimum-scale=0.05, maximum-scale=5.0, user-scalable=no",
        overrideExisting = true,
    )
    return Artifacts.withHeadEnd(withViewport, lockStyle)
}

/** 画布预览 WebView 的稳定逻辑/物理基准像素尺寸（用于等比缩放，避免频繁触发布局重排与显存超限）。 */
internal data class CanvasPreviewSurfaceSize(
    val widthPx: Int,
    val heightPx: Int,
    val initialScalePercent: Int,
)

/** 画布中某个画框在当前缩放和平移下的真实屏幕像素矩形（不受视口宽高钳制）。 */
internal data class CanvasWorldFrameBounds(
    val leftPx: Int,
    val topPx: Int,
    val widthPx: Int,
    val heightPx: Int,
)

/** 画布镜头缩放与平移状态。 */
internal data class CanvasCameraTransform(
    val zoom: Float,
    val panX: Float,
    val panY: Float,
)

/** 画布画框原生容器内 WebView 的等比缩放因子。 */
internal data class CanvasPreviewScale(
    val scaleX: Float,
    val scaleY: Float,
)

/**
 * 计算画布画框在当前镜头变换下的真实屏幕像素位置与尺寸：
 * - 不以屏幕可视区宽高截断画框，避免放大超过屏幕尺寸后右侧或底部被强行裁切。
 */
internal fun computeCanvasWorldFrameBounds(
    worldX: Double,
    worldY: Double,
    worldWidth: Double,
    worldHeight: Double,
    zoom: Float,
    panX: Float,
    panY: Float,
    minEdgePx: Int = 24,
): CanvasWorldFrameBounds {
    val safeMin = minEdgePx.coerceAtLeast(1)
    return CanvasWorldFrameBounds(
        leftPx = (worldX.toFloat() * zoom + panX).roundToInt(),
        topPx = (worldY.toFloat() * zoom + panY).roundToInt(),
        widthPx = (worldWidth.toFloat() * zoom).roundToInt().coerceAtLeast(safeMin),
        heightPx = (worldHeight.toFloat() * zoom).roundToInt().coerceAtLeast(safeMin),
    )
}

/**
 * 以指定屏幕锚点 `(anchorX, anchorY)` 为中心执行画布缩放（并可叠加本帧平移量），
 * 保证双指捏合与底部缩放按钮均不会让当前查看区域跑偏。
 */
internal fun computeCanvasZoomAroundAnchor(
    currentZoom: Float,
    currentPanX: Float,
    currentPanY: Float,
    zoomFactor: Float,
    anchorX: Float,
    anchorY: Float,
    panDeltaX: Float = 0f,
    panDeltaY: Float = 0f,
    minZoom: Float = 0.10f,
    maxZoom: Float = 3.0f,
): CanvasCameraTransform {
    val safeCurrent = currentZoom.coerceAtLeast(0.001f)
    val nextZoom = (safeCurrent * zoomFactor).coerceIn(minZoom, maxZoom)
    val ratio = nextZoom / safeCurrent
    return CanvasCameraTransform(
        zoom = nextZoom,
        panX = anchorX - (anchorX - currentPanX) * ratio + panDeltaX,
        panY = anchorY - (anchorY - currentPanY) * ratio + panDeltaY,
    )
}

/** 计算稳定基准尺寸的 WebView 填满当前画框像素尺寸所需的原生缩放系数。 */
internal fun computeCanvasPreviewScale(
    containerWidthPx: Int,
    containerHeightPx: Int,
    surfaceWidthPx: Int,
    surfaceHeightPx: Int,
): CanvasPreviewScale {
    val safeContainerW = containerWidthPx.coerceAtLeast(1).toFloat()
    val safeContainerH = containerHeightPx.coerceAtLeast(1).toFloat()
    val safeSurfaceW = surfaceWidthPx.coerceAtLeast(1).toFloat()
    val safeSurfaceH = surfaceHeightPx.coerceAtLeast(1).toFloat()
    return CanvasPreviewScale(
        scaleX = (safeContainerW / safeSurfaceW).coerceAtLeast(0.01f),
        scaleY = (safeContainerH / safeSurfaceH).coerceAtLeast(0.01f),
    )
}

/**
 * 计算画布画框内部 WebView 的稳定基准渲染尺寸：
 * - 维持与 `pageWidthCss : pageHeightCss` 严格一致的纵横比；
 * - 物理像素边长限制在 `maxSurfaceEdgePx` 以内（默认 960px，远低于 GL_MAX_TEXTURE_SIZE），
 *   避免 8 个实时画框并发挂载时超出显存上限；
 * - 返回对应的 `initialScalePercent`（物理像素 / CSS 像素 × 100），让整页设计稿恰好 100% 铺满基准画布。
 */
internal fun computeCanvasPreviewSurfaceSize(
    pageWidthCss: Int,
    pageHeightCss: Int,
    density: Float,
    maxSurfaceEdgePx: Int = 960,
): CanvasPreviewSurfaceSize {
    val safeW = pageWidthCss.coerceAtLeast(64).toFloat()
    val safeH = pageHeightCss.coerceAtLeast(64).toFloat()
    val safeDensity = density.coerceIn(1f, 4f)
    val maxEdge = maxSurfaceEdgePx.coerceAtLeast(256).toFloat()

    // 目标按 1.5x~density 渲染以保证总览及适度放大时的文字清晰度，同时不超出 maxEdge 上限
    val preferredScale = min(safeDensity, 2.0f)
    val rawW = safeW * preferredScale
    val rawH = safeH * preferredScale
    val clampFactor = min(1f, min(maxEdge / max(rawW, 1f), maxEdge / max(rawH, 1f)))

    val widthPx = (rawW * clampFactor).roundToInt().coerceAtLeast(64)
    val heightPx = (rawH * clampFactor).roundToInt().coerceAtLeast(64)
    val initialScalePercent = ((widthPx.toFloat() * 100f) / safeW).roundToInt().coerceIn(5, 300)
    return CanvasPreviewSurfaceSize(
        widthPx = widthPx,
        heightPx = heightPx,
        initialScalePercent = initialScalePercent,
    )
}

/** WebView 拦截请求的分类决策，便于纯单元测试覆盖所有边界路径。 */
internal sealed interface ArtifactInterceptPlan {
    /** 拒绝非法本地协议（`file://` / `content://`）。 */
    data object Forbidden : ArtifactInterceptPlan

    /** 返回主文档预处理的 HTML。 */
    data object MainDocument : ArtifactInterceptPlan

    /** 按版本号和相对路径从主机/缓存读取静态资源。 */
    data class StaticFile(val version: Int, val path: String) : ArtifactInterceptPlan

    /** 同虚拟域名下的未命中请求（如 `/favicon.ico`），严禁回落到真实网络 DNS 查询。 */
    data class LocalEmpty(val statusCode: Int, val reason: String) : ArtifactInterceptPlan

    /** 非虚拟域名的外部请求（交由系统网络层按 CSP 规则处理）。 */
    data object PassThrough : ArtifactInterceptPlan
}

/** 解析 WebView 请求对应的沙箱拦截计划。 */
internal fun planArtifactIntercept(
    scheme: String?,
    host: String?,
    encodedPath: String?,
    expectedVersion: Int,
    expectedEntryPath: String,
): ArtifactInterceptPlan {
    val lowerScheme = scheme?.lowercase()
    if (lowerScheme == "file" || lowerScheme == "content") {
        return ArtifactInterceptPlan.Forbidden
    }
    if (host != ARTIFACT_SANDBOX_HOST) {
        return ArtifactInterceptPlan.PassThrough
    }
    val rawPath = encodedPath.orEmpty()
    if (rawPath == "/favicon.ico") {
        return ArtifactInterceptPlan.LocalEmpty(204, "No Content")
    }
    val served = ArtifactPaths.served(rawPath)
        ?: return ArtifactInterceptPlan.LocalEmpty(404, "Not Found")
    val cleanEntry = expectedEntryPath.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    if (served.version == expectedVersion && served.path == cleanEntry) {
        return ArtifactInterceptPlan.MainDocument
    }
    return ArtifactInterceptPlan.StaticFile(served.version, served.path)
}
