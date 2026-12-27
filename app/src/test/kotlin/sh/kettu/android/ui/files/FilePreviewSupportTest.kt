package cn.sparkon.tutti.ui.files

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class FilePreviewSupportTest {

    @Test
    fun `sandboxed HTML preview places CSP outside leading HTML comments and before page scripts`() {
        val raw = "<!-- <head> -->\n<html><head><script>console.log(1)</script></head><body>hi</body></html>"
        val doc = buildSandboxedHtmlPreviewDocument(raw)
        val commentEnd = doc.indexOf("-->")
        val cspIndex = doc.indexOf("Content-Security-Policy")
        val pageScriptIndex = doc.indexOf("console.log(1)")
        assertTrue(commentEnd >= 0)
        assertTrue(cspIndex > commentEnd, "CSP meta must not be placed inside a leading HTML comment")
        assertTrue(cspIndex < pageScriptIndex, "CSP meta must appear before page scripts")
        assertTrue(doc.contains("RTCPeerConnection"))
        assertTrue(doc.indexOf("RTCPeerConnection") < pageScriptIndex)

        val leadingScript = "<script>window.x=1</script><head></head><body>hi</body>"
        val wrapped = buildSandboxedHtmlPreviewDocument(leadingScript)
        assertTrue(wrapped.startsWith("<!doctype html><html><head>"))
        assertTrue(wrapped.indexOf("Content-Security-Policy") < wrapped.indexOf("window.x=1"))
    }

    @Test
    fun `file preview main document matching and response headers enforce header-level CSP`() {
        val baseUrl = buildFilePreviewBaseUrl("docs/demo.html")
        assertTrue(isFilePreviewMainDocumentRequest("docs/demo.html", baseUrl))
        assertFalse(isFilePreviewMainDocumentRequest("docs/demo.html", "https://$FILE_PREVIEW_SANDBOX_HOST/_kettu_file/docs/other.html"))
        assertFalse(isFilePreviewMainDocumentRequest("docs/demo.html", "https://example.com/docs/demo.html"))

        assertTrue(isFilePreviewSvgDocumentRequest(FILE_PREVIEW_SVG_SANDBOX_URL))
        assertFalse(isFilePreviewSvgDocumentRequest("https://example.com/preview.html"))

        val htmlHeaders = filePreviewDocumentHeaders(isSvg = false)
        assertEquals(FILE_PREVIEW_HTML_CSP, htmlHeaders["Content-Security-Policy"])
        assertEquals("nosniff", htmlHeaders["X-Content-Type-Options"])
        assertEquals("no-referrer", htmlHeaders["Referrer-Policy"])
        assertTrue(htmlHeaders["Permissions-Policy"].orEmpty().contains("camera=()"))

        val svgHeaders = filePreviewDocumentHeaders(isSvg = true)
        assertEquals(FILE_PREVIEW_SVG_CSP, svgHeaders["Content-Security-Policy"])
    }

    @Test
    fun `subresource classification allows same-directory assets and blocks parent escape or network`() {
        val cssUrl = "https://$FILE_PREVIEW_SANDBOX_HOST/_kettu_file/docs/styles/app.css"
        assertEquals(
            PreviewSubresourceDecision.ServeProjectFile("docs/styles/app.css", "text/css", isMedia = false),
            classifyPreviewSubresource("docs/index.html", cssUrl),
        )
        assertEquals(
            PreviewSubresourceDecision.Block,
            classifyPreviewSubresource("docs/index.html", "https://$FILE_PREVIEW_SANDBOX_HOST/_kettu_file/secret.js"),
        )
        assertEquals(
            PreviewSubresourceDecision.Block,
            classifyPreviewSubresource("docs/index.html", "https://example.com/app.css"),
        )
        assertEquals(
            PreviewSubresourceDecision.PassThrough,
            classifyPreviewSubresource("docs/index.html", "data:image/png;base64,AAAA"),
        )
    }
}
