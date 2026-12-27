package cn.sparkon.tutti.ui.genui

import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.lang.reflect.Proxy
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.answerAllows
import cn.sparkon.tutti.app.answerCall
import cn.sparkon.tutti.theme.DarkKettuColors
import cn.sparkon.tutti.theme.LightKettuColors
import cn.sparkon.tutti.theme.ThemeFontPreference
import cn.sparkon.tutti.theme.toCssFontFamily
import sh.kettu.kit.model.GenUiEntry
import sh.kettu.kit.model.GenUiMode
import sh.kettu.kit.model.GenUiStatus
import sh.kettu.kit.model.ThreadRequest

class GenUiHtmlSandboxTest {

    @Test
    fun `sandbox document injects strict CSP, theme CSS tokens, and window kettuGenUi bridge`() {
        val lightDoc = buildSandboxedGenUiDocument(
            rawHtml = "<div id='app'>Hi</div>",
            colors = LightKettuColors,
            initialStateJson = """{"step":1}""",
            readOnly = false,
        )
        assertTrue(lightDoc.contains("Content-Security-Policy"))
        assertTrue(lightDoc.contains("default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'"))
        assertTrue(lightDoc.contains("color-scheme: light"))
        assertTrue(lightDoc.contains("window.kettuGenUi = bridge"))
        assertTrue(lightDoc.contains("KettuGenUiBridge.saveState"))
        assertTrue(lightDoc.contains("KettuGenUiBridge.submit"))
        assertTrue(lightDoc.contains("KettuGenUiBridge.dismiss"))
        assertTrue(lightDoc.contains("KettuGenUiBridge.resize"))
        assertTrue(lightDoc.contains("readOnly: false"))

        val darkDoc = buildSandboxedGenUiDocument(
            rawHtml = "<!doctype html><html><head><title>App</title></head><body><main/></body></html>",
            colors = DarkKettuColors,
            initialStateJson = "{}",
            readOnly = true,
        )
        assertTrue(darkDoc.contains("color-scheme: dark"))
        assertTrue(darkDoc.contains("readOnly: true"))
        assertTrue(darkDoc.contains("<title>App</title>"))
        assertTrue(darkDoc.contains("font-family: ${ThemeFontPreference.Default.toCssFontFamily()};"))

        val serifDoc = buildSandboxedGenUiDocument(
            rawHtml = "<div>Serif preview</div>",
            colors = LightKettuColors,
            initialStateJson = "{}",
            readOnly = false,
            fontPreference = ThemeFontPreference.Serif,
        )
        assertTrue(serifDoc.contains("font-family: ${ThemeFontPreference.Serif.toCssFontFamily()};"))
        assertTrue(serifDoc.contains("serif"))

        val monoDoc = buildSandboxedGenUiDocument(
            rawHtml = "<div>Mono preview</div>",
            colors = LightKettuColors,
            initialStateJson = "{}",
            readOnly = false,
            fontPreference = ThemeFontPreference.Monospace,
        )
        assertTrue(monoDoc.contains("font-family: ${ThemeFontPreference.Monospace.toCssFontFamily()};"))
    }

    @Test
    fun `sandbox document places CSP and bridge outside leading HTML comments`() {
        val commented = "<!-- <head> -->\n<html><head><title>Card</title></head><body><button>OK</button></body></html>"
        val doc = buildSandboxedGenUiDocument(
            rawHtml = commented,
            colors = LightKettuColors,
            initialStateJson = """{"v":1}""",
            readOnly = false,
        )
        val commentEnd = doc.indexOf("-->")
        val cspIndex = doc.indexOf("Content-Security-Policy")
        val bridgeIndex = doc.indexOf("window.kettuGenUi = bridge")
        assertTrue(commentEnd >= 0)
        assertTrue(cspIndex > commentEnd, "CSP meta must not be placed inside a leading HTML comment")
        assertTrue(bridgeIndex > commentEnd, "Bridge script must not be placed inside a leading HTML comment")
        assertTrue(doc.contains("frame-src 'none'"))
        assertTrue(doc.contains("object-src 'none'"))
    }

    @Test
    fun `GenUI interception serves only the card root document and inline schemes`() {
        val host = buildGenUiSandboxHost("entry-1")
        assertEquals(
            GenUiInterceptDecision.SERVE_DOCUMENT,
            planGenUiIntercept("https", host, -1, "/", host),
        )
        assertEquals(
            GenUiInterceptDecision.PASS_THROUGH,
            planGenUiIntercept("data", null, -1, null, host),
        )
        assertEquals(
            GenUiInterceptDecision.PASS_THROUGH,
            planGenUiIntercept("blob", null, -1, null, host),
        )
        assertEquals(
            GenUiInterceptDecision.BLOCK,
            planGenUiIntercept("https", host, -1, "/other", host),
        )
        assertEquals(
            GenUiInterceptDecision.BLOCK,
            planGenUiIntercept("https", buildGenUiSandboxHost("entry-2"), -1, "/", host),
        )
        assertEquals(
            GenUiInterceptDecision.BLOCK,
            planGenUiIntercept("https", "example.com", -1, "/x.png", host),
        )
        assertEquals(
            GenUiInterceptDecision.BLOCK,
            planGenUiIntercept("file", "", -1, "/etc/hosts", host),
        )
    }

    @Test
    fun `user gesture gate requires genuine tap, allows script-processed clicks, and rejects scrolls or unprompted calls`() {
        var now = 1_000L
        val gate = GenUiUserGestureGate(activationWindowMs = 5_000L, nowMs = { now })

        // Unprompted submit/dismiss on load is blocked.
        assertFalse(gate.isActive())
        assertFalse(gate.consumeIfActive())

        // Vertical scroll drag exceeding touchSlop does not arm the gate.
        gate.onTouchDown(100f, 100f)
        gate.onTouchMove(100f, 160f, touchSlopPx = 24f)
        gate.onTouchUp(100f, 160f, touchSlopPx = 24f)
        assertFalse(gate.consumeIfActive())

        // Cancelled touch (parent list intercepted scroll) does not arm the gate.
        gate.onTouchDown(100f, 100f)
        gate.onTouchCancel()
        gate.onTouchUp(100f, 100f, touchSlopPx = 24f)
        assertFalse(gate.consumeIfActive())

        // Multi-touch gesture does not arm the gate.
        gate.onTouchDown(100f, 100f)
        gate.onPointerDown()
        gate.onTouchUp(100f, 100f, touchSlopPx = 24f)
        assertFalse(gate.consumeIfActive())

        // Genuine tap with minor finger jitter arms the gate and succeeds after async script handling.
        gate.onTouchDown(120f, 200f)
        gate.onTouchMove(124f, 205f, touchSlopPx = 24f)
        gate.onTouchUp(124f, 205f, touchSlopPx = 24f)
        assertTrue(gate.isActive())
        now += 350L // Script validates / animates before calling kettuGenUi.submit(...)
        assertTrue(gate.consumeIfActive())
        // Single tap is consumed after one submit/dismiss.
        assertFalse(gate.consumeIfActive())

        // Stale tap past the activation window expires.
        gate.onTouchDown(120f, 200f)
        gate.onTouchUp(120f, 200f, touchSlopPx = 24f)
        now += 5_001L
        assertFalse(gate.consumeIfActive())

        // Explicit keyboard / accessibility activation arms the gate, and reset() clears it on reload.
        gate.recordExplicitActivation()
        assertTrue(gate.isActive())
        gate.reset()
        assertFalse(gate.consumeIfActive())
        gate.recordExplicitActivation()
        assertTrue(gate.consumeIfActive())
    }

    @Test
    fun `the gesture connection forwards editor arguments once and returns the editor result`() {
        val calls = mutableListOf<List<Any?>>()
        val editor = Proxy.newProxyInstance(
            InputConnection::class.java.classLoader,
            arrayOf(InputConnection::class.java),
        ) { _, method, args ->
            calls.add(listOf(method.name) + args.orEmpty().toList())
            method.name == "commitText"
        } as InputConnection
        val gate = GenUiUserGestureGate(activationWindowMs = 5_000L, nowMs = { 1_000L })
        val connection = GenUiGestureInputConnection(editor, gate)
        assertTrue(connection.commitText("test", 1))
        assertFalse(gate.isActive())
        assertFalse(connection.performEditorAction(EditorInfo.IME_ACTION_SEND))
        assertEquals(listOf(listOf("commitText", "test", 1), listOf("performEditorAction", EditorInfo.IME_ACTION_SEND)), calls)
        assertTrue(gate.consumeIfActive())
        assertFalse(gate.consumeIfActive())
    }

    @Test
    fun `soft keyboard editor action, Enter key, and committed newline allow one submit after tap window expires while ordinary typing does not`() {
        var now = 1_000L
        val gate = GenUiUserGestureGate(activationWindowMs = 5_000L, nowMs = { now })

        // User taps the text input to focus it, then types for more than 5 seconds.
        gate.onTouchDown(100f, 150f)
        gate.onTouchUp(100f, 150f, touchSlopPx = 24f)
        now += 6_000L
        assertFalse(gate.isActive(), "Focus tap must have expired after >5s of typing")

        // Ordinary letter/word/space typing via InputConnection does not arm the gate.
        val dummyConnection = Proxy.newProxyInstance(
            InputConnection::class.java.classLoader,
            arrayOf(InputConnection::class.java),
        ) { _, method, _ ->
            when (method.returnType) {
                Boolean::class.javaPrimitiveType -> true
                Int::class.javaPrimitiveType -> 0
                else -> null
            }
        } as InputConnection
        val wrapped = GenUiGestureInputConnection(dummyConnection, gate)

        wrapped.commitText("hello", 1)
        wrapped.commitText(" ", 1)
        wrapped.commitText("world", 1)
        gate.onImeKeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_A)
        gate.onImeKeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_A)
        gate.onImeKeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_SPACE)
        gate.onImeKeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_SPACE)
        wrapped.performEditorAction(EditorInfo.IME_ACTION_NONE)
        assertFalse(gate.isActive(), "Ordinary typing must not arm submit")
        assertFalse(gate.consumeIfActive())

        // Pressing Go on the soft keyboard after >5s of typing allows one submit.
        wrapped.performEditorAction(EditorInfo.IME_ACTION_GO)
        assertTrue(gate.consumeIfActive(), "Editor action Go must allow one submit")
        assertFalse(gate.consumeIfActive(), "Second submit without a new action must be refused")

        // Pressing Send / Done also allows one submit each.
        wrapped.performEditorAction(EditorInfo.IME_ACTION_SEND)
        assertTrue(gate.consumeIfActive())
        assertFalse(gate.consumeIfActive())

        wrapped.performEditorAction(EditorInfo.IME_ACTION_DONE)
        assertTrue(gate.consumeIfActive())
        assertFalse(gate.consumeIfActive())

        // Soft-keyboard Enter key pair (DOWN then UP): form submits on DOWN, UP does not re-arm.
        gate.onImeKeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER, repeatCount = 0)
        assertTrue(gate.consumeIfActive(), "IME Enter ACTION_DOWN must allow submit on keydown/form submit")
        gate.onImeKeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER)
        assertFalse(gate.consumeIfActive(), "Matching ACTION_UP must not re-arm a second submit")

        // Repeated key-hold events do not re-arm.
        gate.onImeKeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER, repeatCount = 1)
        assertFalse(gate.consumeIfActive())

        // Numpad Enter allows one submit.
        gate.onImeKeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_NUMPAD_ENTER)
        assertTrue(gate.consumeIfActive())
        gate.onImeKeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_NUMPAD_ENTER)
        assertFalse(gate.consumeIfActive())

        // Committed newline ("\n") allows one submit; second submit is refused.
        wrapped.commitText("\n", 1)
        assertTrue(gate.consumeIfActive(), "Committed newline must allow one submit")
        assertFalse(gate.consumeIfActive(), "Second submit after newline without new action must be refused")

        // Ordinary typing again after submit still does not arm the gate.
        wrapped.commitText("more text", 1)
        assertFalse(gate.consumeIfActive())
    }

    @Test
    fun `waiting GenUi ThreadRequest supports dismiss without biometric allow prompt`() {
        val entry = GenUiEntry(
            id = "g-wait",
            mode = GenUiMode.SPEC,
            title = "Deploy Check",
            status = GenUiStatus.WAITING,
        )
        val req = ThreadRequest.GenUi(entry)
        assertNotNull(answerCall("sess-1", req, "dismiss", emptyMap()))
        assertNull(answerCall("sess-1", req, "unknown", emptyMap()))
        assertFalse(answerAllows(req, "dismiss", emptyMap()))
    }

    @Test
    fun `all GenUI UI labels translate cleanly in Simplified Chinese and English`() {
        val prev = KettuStrings.currentLocale
        try {
            KettuStrings.currentLocale = "zh-CN"
            assertEquals("交互界面", KettuStrings.t("Interactive UI"))
            assertEquals("等待中", KettuStrings.t("Waiting"))
            assertEquals("已提交", KettuStrings.t("Submitted"))
            assertEquals("已忽略", KettuStrings.t("Dismissed"))
            assertEquals("查看参数", KettuStrings.t("View params"))
            assertEquals("隐藏参数", KettuStrings.t("Hide params"))
            assertEquals("存为产物", KettuStrings.t("Save as Artifact"))
            assertEquals("打开产物", KettuStrings.t("Open Artifact"))
            assertEquals("定位到卡片", KettuStrings.t("Jump to card"))

            KettuStrings.currentLocale = "en"
            assertEquals("Interactive UI", KettuStrings.t("Interactive UI"))
            assertEquals("Save as Artifact", KettuStrings.t("Save as Artifact"))
        } finally {
            KettuStrings.currentLocale = prev
        }
    }
}
