package cn.sparkon.tutti.ui.genui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color as AndroidColor
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.TextAttribute
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.RequiresApi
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
import cn.sparkon.tutti.theme.LocalFontPreference
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeFontPreference
import cn.sparkon.tutti.theme.toCssFontFamily
import cn.sparkon.tutti.ui.common.DISABLE_WEBRTC_INLINE_SCRIPT
import cn.sparkon.tutti.ui.common.applyKettuSandboxDefaults
import cn.sparkon.tutti.ui.common.escapeJsonForInlineScript
import cn.sparkon.tutti.ui.common.injectSandboxedHtmlHead
import cn.sparkon.tutti.ui.common.isSafeInlinePreviewScheme
import cn.sparkon.tutti.ui.common.sandboxForbiddenResponse
import cn.sparkon.tutti.ui.common.sandboxHtmlResponse
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.GENUI_DEFAULT_HEIGHT_PX
import sh.kettu.kit.model.GenUiState
import sh.kettu.kit.model.decodeGenUiState
import sh.kettu.kit.model.encodeGenUiState
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.hypot
import kotlin.math.roundToInt

private const val SANDBOX_MIN_HEIGHT_DP = 160
private const val SANDBOX_MAX_HEIGHT_DP = 560
private const val GENUI_SANDBOX_HOST_PREFIX = "kettu-genui-"
private const val GENUI_HEX_CHARS = "0123456789abcdef"

/** Transient native user-activation window for GenUI HTML `submit()` and `dismiss()`. */
internal const val GENUI_USER_GESTURE_WINDOW_MS: Long = 5_000L

/** Strict offline Content-Security-Policy aligned with desktop `GENUI_SANDBOX_CSP`. */
internal const val GENUI_SANDBOX_CSP: String =
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; " +
        "img-src data: blob:; font-src data:; connect-src 'none'; form-action 'none'; " +
        "base-uri 'none'; frame-src 'none'; object-src 'none'"

private const val GENUI_CSP_META =
    """<meta http-equiv="Content-Security-Policy" content="$GENUI_SANDBOX_CSP">"""

/** Derives a per-card virtual HTTPS host (`kettu-genui-<26hex>.local`) for header-level CSP delivery. */
internal fun buildGenUiSandboxHost(entryId: String): String {
    val digest = MessageDigest.getInstance("SHA-256")
        .digest(entryId.toByteArray(StandardCharsets.UTF_8))
    val hex = buildString(26) {
        for (i in 0 until 13) {
            val b = digest[i].toInt() and 0xFF
            append(GENUI_HEX_CHARS[b ushr 4])
            append(GENUI_HEX_CHARS[b and 0x0F])
        }
    }
    return "$GENUI_SANDBOX_HOST_PREFIX$hex.local"
}

/** Builds the virtual HTTPS document root URL for a GenUI HTML card. */
internal fun buildGenUiSandboxUrl(entryId: String): String =
    "https://${buildGenUiSandboxHost(entryId)}/"

/** Interception decision for [GenUiHtmlSandbox]. */
internal enum class GenUiInterceptDecision {
    SERVE_DOCUMENT,
    PASS_THROUGH,
    BLOCK,
}

/** Classifies a request from [GenUiHtmlSandbox], allowing only its root document and inline schemes. */
internal fun planGenUiIntercept(
    scheme: String?,
    host: String?,
    port: Int,
    encodedPath: String?,
    expectedHost: String,
): GenUiInterceptDecision {
    val lowerScheme = scheme?.lowercase(Locale.ROOT)
    if (
        lowerScheme == "https" &&
        host.equals(expectedHost, ignoreCase = true) &&
        (port == -1 || port == 443) &&
        (encodedPath.isNullOrEmpty() || encodedPath == "/")
    ) {
        return GenUiInterceptDecision.SERVE_DOCUMENT
    }
    return if (isSafeInlinePreviewScheme(lowerScheme)) {
        GenUiInterceptDecision.PASS_THROUGH
    } else {
        GenUiInterceptDecision.BLOCK
    }
}

/**
 * Tracks native Android user taps, confirm keys, soft-keyboard submit actions, and accessibility
 * clicks on a GenUI WebView so `submit()` and `dismiss()` require genuine user interaction rather
 * than script execution on load or scrolling past the card.
 *
 * Touch callbacks run on the main thread, IME callbacks may run on Chromium's IME thread, and
 * [consumeIfActive] may be called from WebView's JavaBridge thread, so activation state is
 * coordinated atomically.
 */
internal class GenUiUserGestureGate(
    private val activationWindowMs: Long = GENUI_USER_GESTURE_WINDOW_MS,
    private val nowMs: () -> Long = SystemClock::uptimeMillis,
) {
    private val lastActivationAtMs = AtomicLong(NO_ACTIVATION)
    private val imeEnterDown = AtomicBoolean(false)
    private val hardwareEnterDown = AtomicBoolean(false)
    private var tapActive = false
    private var tapDisqualified = false
    private var downX = 0f
    private var downY = 0f

    fun onTouchDown(x: Float, y: Float) {
        tapActive = true
        tapDisqualified = false
        downX = x
        downY = y
    }

    fun onTouchMove(x: Float, y: Float, touchSlopPx: Float) {
        if (!tapActive || tapDisqualified) return
        if (hypot((x - downX).toDouble(), (y - downY).toDouble()) > touchSlopPx.coerceAtLeast(0f)) {
            tapDisqualified = true
        }
    }

    fun onPointerDown() {
        // Multi-touch (e.g., pinch gesture) is not a button tap.
        tapDisqualified = true
    }

    fun onTouchUp(x: Float, y: Float, touchSlopPx: Float) {
        if (!tapActive) return
        val withinSlop = !tapDisqualified &&
            hypot((x - downX).toDouble(), (y - downY).toDouble()) <= touchSlopPx.coerceAtLeast(0f)
        tapActive = false
        tapDisqualified = false
        if (withinSlop) {
            recordExplicitActivation()
        }
    }

    fun onTouchCancel() {
        tapActive = false
        tapDisqualified = false
    }

    /** Records an explicit non-touch user activation (confirm key, IME action, or accessibility click). */
    fun recordExplicitActivation() {
        lastActivationAtMs.set(nowMs())
    }

    /**
     * Records activation for a soft-keyboard editor action (Go, Send, Search, Done, etc.).
     * Ordinary typing does not invoke editor actions; [EditorInfo.IME_ACTION_NONE] is ignored.
     */
    fun onImeEditorAction(editorAction: Int) {
        if (editorAction != EditorInfo.IME_ACTION_NONE) {
            recordExplicitActivation()
        }
    }

    /**
     * Records activation when the soft keyboard dispatches an Enter key through
     * [InputConnection.sendKeyEvent]. Ordinary character keys (including Space) are ignored.
     *
     * Arms on the initial `ACTION_DOWN` so `<form>` submission triggered on `keydown`/`keypress`
     * succeeds immediately, and suppresses re-arming on the matching `ACTION_UP` so a single Enter
     * press authorizes at most one submit or dismiss.
     */
    fun onImeKeyEvent(
        action: Int,
        keyCode: Int,
        repeatCount: Int = 0,
        isCanceled: Boolean = false,
    ) {
        if (keyCode != KeyEvent.KEYCODE_ENTER && keyCode != KeyEvent.KEYCODE_NUMPAD_ENTER) return
        when (action) {
            KeyEvent.ACTION_DOWN -> {
                if (repeatCount == 0 && !isCanceled) {
                    imeEnterDown.set(true)
                    recordExplicitActivation()
                }
            }
            KeyEvent.ACTION_UP -> {
                val hadDown = imeEnterDown.getAndSet(false)
                if (!hadDown && !isCanceled) {
                    recordExplicitActivation()
                }
            }
        }
    }

    /**
     * Records activation when the soft keyboard commits text containing a newline (`\n` or `\r`),
     * as some IMEs do for the Enter key. Ordinary committed characters do not count.
     */
    fun onImeCommitText(text: CharSequence?) {
        if (text != null && (text.contains('\n') || text.contains('\r'))) {
            recordExplicitActivation()
        }
    }

    /** Records activation for hardware confirm keys (Enter, Numpad Enter, Space, D-pad center). */
    fun onHardwareKeyEvent(
        action: Int,
        keyCode: Int,
        repeatCount: Int = 0,
        isCanceled: Boolean = false,
    ) {
        when (keyCode) {
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> {
                when (action) {
                    KeyEvent.ACTION_DOWN -> {
                        if (repeatCount == 0 && !isCanceled) {
                            hardwareEnterDown.set(true)
                            recordExplicitActivation()
                        }
                    }
                    KeyEvent.ACTION_UP -> {
                        val hadDown = hardwareEnterDown.getAndSet(false)
                        if (!hadDown && !isCanceled) {
                            recordExplicitActivation()
                        }
                    }
                }
            }
            KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_DPAD_CENTER -> {
                if (action == KeyEvent.ACTION_UP && !isCanceled) {
                    recordExplicitActivation()
                }
            }
        }
    }

    /** Returns true if an unconsumed user activation is currently within the freshness window. */
    fun isActive(): Boolean {
        val ts = lastActivationAtMs.get()
        if (ts == NO_ACTIVATION) return false
        val elapsed = nowMs() - ts
        return elapsed in 0..activationWindowMs
    }

    /**
     * Atomically verifies and consumes a recent native user activation. Returns false if no user
     * interaction occurred, the activation expired, or it was already consumed by a previous submit/dismiss.
     */
    fun consumeIfActive(): Boolean {
        while (true) {
            val ts = lastActivationAtMs.get()
            if (ts == NO_ACTIVATION) return false
            val elapsed = nowMs() - ts
            if (elapsed !in 0..activationWindowMs) {
                lastActivationAtMs.compareAndSet(ts, NO_ACTIVATION)
                return false
            }
            if (lastActivationAtMs.compareAndSet(ts, NO_ACTIVATION)) {
                return true
            }
        }
    }

    /** Clears pending touch/key tracking and any prior activation (for example, on document reload). */
    fun reset() {
        tapActive = false
        tapDisqualified = false
        imeEnterDown.set(false)
        hardwareEnterDown.set(false)
        lastActivationAtMs.set(NO_ACTIVATION)
    }

    companion object {
        private const val NO_ACTIVATION: Long = Long.MIN_VALUE
    }
}

/**
 * [InputConnectionWrapper] that records explicit soft-keyboard submit signals (editor actions,
 * Enter key events, and committed newlines) in [gestureGate] before forwarding to WebView.
 * Ordinary text typing is ignored.
 */
internal open class GenUiGestureInputConnection(
    target: InputConnection,
    protected val gestureGate: GenUiUserGestureGate,
) : InputConnectionWrapper(target, /* mutable = */ false) {
    override fun performEditorAction(editorAction: Int): Boolean {
        gestureGate.onImeEditorAction(editorAction)
        return super.performEditorAction(editorAction)
    }

    override fun sendKeyEvent(event: KeyEvent): Boolean {
        gestureGate.onImeKeyEvent(
            action = event.action,
            keyCode = event.keyCode,
            repeatCount = event.repeatCount,
            isCanceled = event.isCanceled,
        )
        return super.sendKeyEvent(event)
    }

    override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
        gestureGate.onImeCommitText(text)
        return super.commitText(text, newCursorPosition)
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class GenUiGestureInputConnectionApi33(
    target: InputConnection,
    gestureGate: GenUiUserGestureGate,
) : GenUiGestureInputConnection(target, gestureGate) {
    override fun commitText(
        text: CharSequence,
        newCursorPosition: Int,
        textAttribute: TextAttribute?,
    ): Boolean {
        gestureGate.onImeCommitText(text)
        return super.commitText(text, newCursorPosition, textAttribute)
    }
}

/**
 * WebView subclass that records genuine native taps, keyboard confirm presses, soft-keyboard
 * submit actions, and accessibility clicks in [gestureGate] without altering WebView handling.
 */
@SuppressLint("ViewConstructor")
private class GenUiSandboxedWebView(
    context: Context,
    private val gestureGate: GenUiUserGestureGate,
) : WebView(context) {
    private val touchSlopPx: Float = ViewConfiguration.get(context).scaledTouchSlop.toFloat()

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> gestureGate.onTouchDown(ev.x, ev.y)
            MotionEvent.ACTION_MOVE -> gestureGate.onTouchMove(ev.x, ev.y, touchSlopPx)
            MotionEvent.ACTION_POINTER_DOWN -> gestureGate.onPointerDown()
            MotionEvent.ACTION_UP -> gestureGate.onTouchUp(ev.x, ev.y, touchSlopPx)
            MotionEvent.ACTION_CANCEL -> gestureGate.onTouchCancel()
        }
        return super.dispatchTouchEvent(ev)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        gestureGate.onHardwareKeyEvent(
            action = event.action,
            keyCode = event.keyCode,
            repeatCount = event.repeatCount,
            isCanceled = event.isCanceled,
        )
        return super.dispatchKeyEvent(event)
    }

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val base = super.onCreateInputConnection(outAttrs) ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            GenUiGestureInputConnectionApi33(base, gestureGate)
        } else {
            GenUiGestureInputConnection(base, gestureGate)
        }
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if (action == AccessibilityNodeInfo.ACTION_CLICK) {
            gestureGate.recordExplicitActivation()
        }
        return super.performAccessibilityAction(action, arguments)
    }
}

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
    val fontPreference = LocalFontPreference.current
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
    val sandboxHost = remember(entryId) { buildGenUiSandboxHost(entryId) }
    val sandboxUrl = remember(sandboxHost) { "https://$sandboxHost/" }
    val gestureGate = remember(entryId) { GenUiUserGestureGate() }
    val documentHtml = remember(entryId, html, colors.isDark, readOnly, fontPreference) {
        buildSandboxedGenUiDocument(
            rawHtml = html,
            colors = colors,
            initialStateJson = encodeGenUiState(currentState).toString(),
            readOnly = readOnly,
            fontPreference = fontPreference,
        )
    }
    val documentBytesRef = remember(entryId) { AtomicReference(documentHtml.toByteArray(Charsets.UTF_8)) }
    documentBytesRef.set(documentHtml.toByteArray(Charsets.UTF_8))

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
            GenUiSandboxedWebView(ctx, gestureGate).apply {
                setBackgroundColor(AndroidColor.TRANSPARENT)
                isVerticalScrollBarEnabled = true
                isHorizontalScrollBarEnabled = false
                settings.applyKettuSandboxDefaults(
                    javaScriptEnabled = true,
                    domStorageEnabled = false,
                    blockNetworkLoads = true,
                    allowFileAccess = false,
                    allowFileAccessFromFileURLs = false,
                )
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
                            if (!gestureGate.consumeIfActive()) return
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
                            if (!gestureGate.consumeIfActive()) return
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
                        val uri = request?.url ?: return sandboxForbiddenResponse()
                        return when (
                            planGenUiIntercept(
                                scheme = uri.scheme,
                                host = uri.host,
                                port = uri.port,
                                encodedPath = uri.encodedPath,
                                expectedHost = sandboxHost,
                            )
                        ) {
                            GenUiInterceptDecision.SERVE_DOCUMENT ->
                                sandboxHtmlResponse(documentBytesRef.get(), GENUI_SANDBOX_CSP)
                            GenUiInterceptDecision.PASS_THROUGH -> null
                            GenUiInterceptDecision.BLOCK -> sandboxForbiddenResponse()
                        }
                    }
                }
                webViewRef = this
            }
        },
        update = { web ->
            val key = "$entryId|${colors.isDark}|${html.hashCode()}|$readOnly|${fontPreference.key}|${initialStateJson.hashCode()}"
            if (lastLoadedKey != key) {
                lastLoadedKey = key
                gestureGate.reset()
                web.loadUrl(sandboxUrl)
            }
        },
    )

    DisposableEffect(entryId) {
        onDispose {
            gestureGate.reset()
            webViewRef?.apply {
                stopLoading()
                removeJavascriptInterface("KettuGenUiBridge")
                destroy()
            }
            webViewRef = null
        }
    }
}

/** Builds the complete sandboxed HTML document with CSP, Kettu CSS tokens, and JS bridge. */
internal fun buildSandboxedGenUiDocument(
    rawHtml: String,
    colors: KettuColors,
    initialStateJson: String,
    readOnly: Boolean,
    fontPreference: ThemeFontPreference = ThemeFontPreference.Default,
): String {
    val themeName = if (colors.isDark) "dark" else "light"
    val safeStateJson = escapeJsonForInlineScript(initialStateJson)
    val headInjection = """
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        $GENUI_CSP_META
        <meta http-equiv="x-dns-prefetch-control" content="off">
        $DISABLE_WEBRTC_INLINE_SCRIPT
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
            font-family: ${fontPreference.toCssFontFamily()};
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
            document.documentElement.setAttribute("data-theme", "$themeName");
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

    return injectSandboxedHtmlHead(
        html = rawHtml.trim(),
        headContent = headInjection,
        fragmentHtmlAttributes = """ data-theme="$themeName"""",
    )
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
