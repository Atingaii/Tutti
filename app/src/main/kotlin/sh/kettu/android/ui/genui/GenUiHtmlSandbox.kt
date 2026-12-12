package cn.sparkon.tutti.ui.genui

import android.annotation.SuppressLint
import android.graphics.Color as AndroidColor
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.GENUI_DEFAULT_HEIGHT_PX
import sh.kettu.kit.model.GenUiState
import sh.kettu.kit.model.decodeGenUiState
import sh.kettu.kit.model.encodeGenUiState
import java.io.ByteArrayInputStream
import java.util.Locale
import kotlin.math.roundToInt

private const val SANDBOX_MIN_HEIGHT_DP = 160
private const val SANDBOX_MAX_HEIGHT_DP = 560

private const val GENUI_CSP_META =
    """<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'">"""

/** Parsed submission event posted by a Tier-2 HTML micro-app through `window.kettuGenUi.submit`. */
data class GenUiHtmlSubmitEvent(
    val action: String,
    val label: String? = null,
    val summary: String? = null,
    val state: GenUiState,
    val payload: GenUiState? = null,
)

/**
 * Sandboxed Android WebView renderer for Tier-2 (`mode == "html"`) GenUI micro-apps.
 *
 * Security hardening:
 * - Blocks all network loads (`blockNetworkLoads = true`) and local file/content access.
 * - Enforces a strict inline-only CSP (`default-src 'none'`).
 * - Denies all external navigations and non-inline subresource requests in [WebViewClient].
 * - Injects Kettu semantic CSS variables and the `window.kettuGenUi` JS bridge.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun GenUiHtmlSandbox(
    entryId: String,
    html: String,
    initialHeightPx: Int?,
    state: GenUiState,
    readOnly: Boolean,
    onSaveState: (GenUiState) -> Unit,
    onSubmit: (GenUiHtmlSubmitEvent) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val mainHandler = remember { Handler(Looper.getMainLooper()) }
    val clampedInitial = (initialHeightPx ?: GENUI_DEFAULT_HEIGHT_PX)
        .coerceIn(SANDBOX_MIN_HEIGHT_DP, SANDBOX_MAX_HEIGHT_DP)
    var heightDp by remember(entryId, clampedInitial) { mutableIntStateOf(clampedInitial) }

    val currentState by rememberUpdatedState(state)
    val currentReadOnly by rememberUpdatedState(readOnly)
    val currentOnSaveState by rememberUpdatedState(onSaveState)
    val currentOnSubmit by rememberUpdatedState(onSubmit)
    val currentOnDismiss by rememberUpdatedState(onDismiss)

    val initialStateJson = remember(entryId) { encodeGenUiState(state).toString() }
    val documentHtml = remember(entryId, html, colors.isDark, readOnly) {
        buildSandboxedGenUiDocument(
            rawHtml = html,
            colors = colors,
            initialStateJson = encodeGenUiState(currentState).toString(),
            readOnly = readOnly,
        )
    }

    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var lastLoadedKey by remember(entryId) { mutableStateOf("") }

    // Forward host-driven state patches to the live WebView without reloading the micro-app.
    val latestStateJson = remember(state) { encodeGenUiState(state).toString() }
    LaunchedEffect(latestStateJson, readOnly, webViewRef) {
        val web = webViewRef ?: return@LaunchedEffect
        val safeState = latestStateJson
        val roLiteral = if (readOnly) "true" else "false"
        web.post {
            web.evaluateJavascript(
                "window.__kettuGenUiSync && window.__kettuGenUiSync($safeState, $roLiteral);",
                null,
            )
        }
    }

    AndroidView(
        modifier = modifier
            .fillMaxWidth()
            .height(heightDp.dp),
        factory = { ctx ->
            WebView(ctx).apply {
                setBackgroundColor(AndroidColor.TRANSPARENT)
                isVerticalScrollBarEnabled = true
                isHorizontalScrollBarEnabled = false
                settings.apply {
                    javaScriptEnabled = true
                    allowFileAccess = false
                    allowContentAccess = false
                    @Suppress("DEPRECATION")
                    allowFileAccessFromFileURLs = false
                    @Suppress("DEPRECATION")
                    allowUniversalAccessFromFileURLs = false
                    blockNetworkLoads = true
                    domStorageEnabled = false
                    databaseEnabled = false
                    mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                    setSupportMultipleWindows(false)
                    javaScriptCanOpenWindowsAutomatically = false
                    setSupportZoom(false)
                    builtInZoomControls = false
                    displayZoomControls = false
                }
                addJavascriptInterface(
                    object {
                        @JavascriptInterface
                        fun saveState(stateJson: String) {
                            if (currentReadOnly) return
                            val obj = runCatching { KettuJson.parseToJsonElement(stateJson) as? JsonObject }.getOrNull()
                                ?: return
                            val decoded = decodeGenUiState(obj)
                            mainHandler.post { currentOnSaveState(decoded) }
                        }

                        @JavascriptInterface
                        fun submit(payloadJson: String) {
                            if (currentReadOnly) return
                            val obj = runCatching { KettuJson.parseToJsonElement(payloadJson) as? JsonObject }.getOrNull()
                                ?: return
                            val action = obj.str("action")?.takeIf { it.isNotBlank() } ?: "submit"
                            val label = obj.str("label")?.takeIf { it.isNotBlank() }
                            val summary = obj.str("summary")?.takeIf { it.isNotBlank() }
                            val nextState = obj.obj("state")?.let(::decodeGenUiState) ?: currentState
                            val payload = obj.obj("payload")?.let(::decodeGenUiState)
                            val event = GenUiHtmlSubmitEvent(
                                action = action,
                                label = label,
                                summary = summary,
                                state = nextState,
                                payload = payload,
                            )
                            mainHandler.post { currentOnSubmit(event) }
                        }

                        @JavascriptInterface
                        fun dismiss() {
                            if (currentReadOnly) return
                            mainHandler.post { currentOnDismiss() }
                        }

                        @JavascriptInterface
                        fun resize(heightPx: Double) {
                            if (!heightPx.isFinite()) return
                            val next = heightPx.roundToInt().coerceIn(SANDBOX_MIN_HEIGHT_DP, SANDBOX_MAX_HEIGHT_DP)
                            mainHandler.post {
                                if (heightDp != next) heightDp = next
                            }
                        }
                    },
                    "KettuGenUiBridge",
                )
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                        // Block every external or in-page navigation inside the sandbox.
                        return true
                    }

                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): WebResourceResponse? {
                        val scheme = request?.url?.scheme?.lowercase(Locale.US) ?: return forbiddenResponse()
                        return when (scheme) {
                            "about", "data", "blob" -> null
                            else -> forbiddenResponse()
                        }
                    }
                }
                webViewRef = this
            }
        },
        update = { web ->
            val key = "$entryId|${colors.isDark}|${html.hashCode()}|$readOnly|${initialStateJson.hashCode()}"
            if (lastLoadedKey != key) {
                lastLoadedKey = key
                web.loadDataWithBaseURL("about:blank", documentHtml, "text/html", "UTF-8", null)
            }
        },
    )

    DisposableEffect(entryId) {
        onDispose {
            webViewRef?.apply {
                stopLoading()
                removeJavascriptInterface("KettuGenUiBridge")
                destroy()
            }
            webViewRef = null
        }
    }
}

private fun forbiddenResponse(): WebResourceResponse = WebResourceResponse(
    "text/plain",
    "UTF-8",
    403,
    "Forbidden",
    emptyMap(),
    ByteArrayInputStream(ByteArray(0)),
)

/** Builds the complete sandboxed HTML document with CSP, Kettu CSS tokens, and JS bridge. */
internal fun buildSandboxedGenUiDocument(
    rawHtml: String,
    colors: KettuColors,
    initialStateJson: String,
    readOnly: Boolean,
): String {
    val themeName = if (colors.isDark) "dark" else "light"
    val safeStateJson = initialStateJson.replace("</", "<\\/")
    val headInjection = """
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        $GENUI_CSP_META
        <style>
          :root {
            color-scheme: $themeName;
            --bg-app: ${colors.app.toCssColor()};
            --bg-surface: ${colors.card.toCssColor()};
            --bg-subtle: ${colors.subtle.toCssColor()};
            --bg-raised: ${colors.raised.toCssColor()};
            --bg-code-block: ${colors.codeBlock.toCssColor()};
            --text-primary: ${colors.ink.toCssColor()};
            --text-secondary: ${colors.ink2.toCssColor()};
            --text-tertiary: ${colors.ink3.toCssColor()};
            --border-default: ${colors.line.toCssColor()};
            --border-subtle: ${colors.lineSubtle.toCssColor()};
            --border-strong: ${colors.lineStrong.toCssColor()};
            --focus: ${colors.control.toCssColor()};
            --control-tint: ${colors.controlTint.toCssColor()};
            --success: ${colors.success.toCssColor()};
            --warning: ${colors.warning.toCssColor()};
            --danger: ${colors.danger.toCssColor()};
            --attention: ${colors.att.toCssColor()};
            --attention-dot: ${colors.attDot.toCssColor()};
            --merged: ${colors.merged.toCssColor()};
          }
          * { box-sizing: border-box; }
          html, body {
            margin: 0;
            padding: 0;
            background: transparent;
            color: var(--text-primary);
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
            font-size: 14px;
            line-height: 1.45;
            -webkit-font-smoothing: antialiased;
          }
        </style>
        <script>
          (function () {
            var listeners = [];
            var bridge = {
              state: $safeStateJson,
              readOnly: ${if (readOnly) "true" else "false"},
              theme: "$themeName",
              getState: function () { return bridge.state; },
              onStateChange: function (fn) {
                if (typeof fn === "function") listeners.push(fn);
                return function () {
                  var i = listeners.indexOf(fn);
                  if (i >= 0) listeners.splice(i, 1);
                };
              },
              saveState: function (nextState) {
                if (bridge.readOnly) return;
                if (nextState && typeof nextState === "object") {
                  bridge.state = Object.assign({}, bridge.state, nextState);
                }
                try {
                  if (window.KettuGenUiBridge && window.KettuGenUiBridge.saveState) {
                    window.KettuGenUiBridge.saveState(JSON.stringify(bridge.state || {}));
                  }
                } catch (_) {}
              },
              submit: function (actionOrOpts, payload) {
                if (bridge.readOnly) return;
                var req;
                if (typeof actionOrOpts === "string") {
                  req = {
                    action: actionOrOpts,
                    state: bridge.state || {},
                    payload: payload && typeof payload === "object" ? payload : undefined
                  };
                } else if (actionOrOpts && typeof actionOrOpts === "object") {
                  var nextState = actionOrOpts.state && typeof actionOrOpts.state === "object"
                    ? actionOrOpts.state
                    : (bridge.state || {});
                  bridge.state = nextState;
                  req = {
                    action: actionOrOpts.action || "submit",
                    label: actionOrOpts.label,
                    summary: actionOrOpts.summary,
                    state: nextState,
                    payload: actionOrOpts.payload
                  };
                } else {
                  req = { action: "submit", state: bridge.state || {} };
                }
                try {
                  if (window.KettuGenUiBridge && window.KettuGenUiBridge.submit) {
                    window.KettuGenUiBridge.submit(JSON.stringify(req));
                  }
                } catch (_) {}
              },
              dismiss: function () {
                if (bridge.readOnly) return;
                try {
                  if (window.KettuGenUiBridge && window.KettuGenUiBridge.dismiss) {
                    window.KettuGenUiBridge.dismiss();
                  }
                } catch (_) {}
              },
              resize: function (heightPx) {
                var n = Number(heightPx);
                if (!isFinite(n)) return;
                try {
                  if (window.KettuGenUiBridge && window.KettuGenUiBridge.resize) {
                    window.KettuGenUiBridge.resize(n);
                  }
                } catch (_) {}
              }
            };
            window.kettuGenUi = bridge;
            window.__kettuGenUiSync = function (nextState, nextReadOnly) {
              if (nextState && typeof nextState === "object") {
                bridge.state = nextState;
              }
              bridge.readOnly = Boolean(nextReadOnly);
              for (var i = 0; i < listeners.length; i++) {
                try { listeners[i](bridge.state, bridge.readOnly); } catch (_) {}
              }
            };
          })();
        </script>
    """.trimIndent()

    val trimmed = rawHtml.trim()
    val headMatch = Regex("""<head\b[^>]*>""", RegexOption.IGNORE_CASE).find(trimmed)
    val htmlMatch = Regex("""<html\b[^>]*>""", RegexOption.IGNORE_CASE).find(trimmed)
    return when {
        headMatch != null -> buildString {
            append(trimmed, 0, headMatch.range.last + 1)
            append('\n')
            append(headInjection)
            append('\n')
            append(trimmed, headMatch.range.last + 1, trimmed.length)
        }
        htmlMatch != null -> buildString {
            append(trimmed, 0, htmlMatch.range.last + 1)
            append("\n<head>\n")
            append(headInjection)
            append("\n</head>\n")
            append(trimmed, htmlMatch.range.last + 1, trimmed.length)
        }
        else -> "<!doctype html><html data-theme=\"$themeName\"><head>$headInjection</head><body>$trimmed</body></html>"
    }
}

private fun Color.toCssColor(): String {
    val argb = toArgb()
    val r = (argb shr 16) and 0xFF
    val g = (argb shr 8) and 0xFF
    val b = argb and 0xFF
    val a = ((argb ushr 24) and 0xFF) / 255f
    return if (a >= 0.995f) {
        String.format(Locale.US, "#%02X%02X%02X", r, g, b)
    } else {
        String.format(Locale.US, "rgba(%d,%d,%d,%.3f)", r, g, b, a)
    }
}
