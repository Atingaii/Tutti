package cn.sparkon.tutti.ui.genui

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.answerAllows
import cn.sparkon.tutti.app.answerCall
import cn.sparkon.tutti.theme.DarkKettuColors
import cn.sparkon.tutti.theme.LightKettuColors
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
