package cn.sparkon.tutti.ui.requests

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class DecisionHtmlPreviewTest {

    @Test
    fun `decision HTML preview document enforces offline script-free CSP before page content`() {
        val fragmentDoc = buildSandboxedDecisionHtmlDocument("<div class='box'>Option A</div>")
        assertTrue(fragmentDoc.contains("""content="$DECISION_PREVIEW_CSP""""))
        assertTrue(fragmentDoc.contains("script-src 'none'"))
        assertTrue(fragmentDoc.contains("connect-src 'none'"))
        assertTrue(fragmentDoc.contains("""http-equiv="x-dns-prefetch-control" content="off""""))
        assertTrue(fragmentDoc.indexOf("Content-Security-Policy") < fragmentDoc.indexOf("Option A"))

        val commentedFullDoc =
            "<!-- <head> -->\n<!doctype html><html><head><title>Preview</title></head><body><p>B</p></body></html>"
        val wrapped = buildSandboxedDecisionHtmlDocument(commentedFullDoc)
        val commentEnd = wrapped.indexOf("-->")
        val cspIndex = wrapped.indexOf("Content-Security-Policy")
        assertTrue(commentEnd >= 0)
        assertTrue(cspIndex > commentEnd)
        assertTrue(cspIndex < wrapped.indexOf("<title>Preview</title>"))
    }

    @Test
    fun `decision HTML preview interception allows only virtual document and inline schemes`() {
        assertEquals(
            DecisionPreviewInterceptDecision.SERVE_DOCUMENT,
            planDecisionPreviewIntercept("https", DECISION_PREVIEW_SANDBOX_HOST, -1, "/preview.html"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.SERVE_DOCUMENT,
            planDecisionPreviewIntercept("https", DECISION_PREVIEW_SANDBOX_HOST, 443, "/preview.html"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.PASS_THROUGH,
            planDecisionPreviewIntercept("data", null, -1, null),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.PASS_THROUGH,
            planDecisionPreviewIntercept("blob", null, -1, null),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.PASS_THROUGH,
            planDecisionPreviewIntercept("about", null, -1, null),
        )

        assertEquals(
            DecisionPreviewInterceptDecision.BLOCK,
            planDecisionPreviewIntercept("https", "example.com", -1, "/track.png"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.BLOCK,
            planDecisionPreviewIntercept("http", "example.com", -1, "/style.css"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.BLOCK,
            planDecisionPreviewIntercept("file", "", -1, "/etc/hosts"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.BLOCK,
            planDecisionPreviewIntercept("content", "media", -1, "/1"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.BLOCK,
            planDecisionPreviewIntercept("https", DECISION_PREVIEW_SANDBOX_HOST, 8443, "/preview.html"),
        )
        assertEquals(
            DecisionPreviewInterceptDecision.BLOCK,
            planDecisionPreviewIntercept("https", DECISION_PREVIEW_SANDBOX_HOST, -1, "/other.html"),
        )
    }
}
