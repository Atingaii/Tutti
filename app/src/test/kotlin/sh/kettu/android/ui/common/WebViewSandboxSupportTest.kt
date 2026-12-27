package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class WebViewSandboxSupportTest {

    @Test
    fun `head target locator skips leading BOM, whitespace, doctype, and HTML comments`() {
        val commented =
            "\uFEFF<!-- custom <head> -->\n<!doctype html>\n<!-- <html><head> -->\n" +
                """<html lang="en"><!-- <head> --><head data-real="1"><title>Hi</title></head><body>ok</body></html>"""
        val target = findDocumentHeadTarget(commented)
        assertEquals(
            DocumentHeadTarget(
                kind = DocumentHeadTargetKind.HEAD,
                end = commented.indexOf("""<head data-real="1">""") + """<head data-real="1">""".length,
            ),
            target,
        )

        // Abruptly-closed HTML5 comments still locate the following real <head>.
        assertEquals(
            DocumentHeadTarget(DocumentHeadTargetKind.HEAD, "<!--><head>".length),
            findDocumentHeadTarget("<!--><head></head><body>x</body>"),
        )
        assertEquals(
            DocumentHeadTarget(DocumentHeadTargetKind.HEAD, "<!---><head>".length),
            findDocumentHeadTarget("<!---><head></head><body>x</body>"),
        )

        // Real <html> without <head> returns HTML target so caller synthesizes <head> after <html>.
        val htmlOnly = """<!-- <head></head> --><html lang="zh"><body><p>Body</p></body></html>"""
        assertEquals(
            DocumentHeadTarget(
                kind = DocumentHeadTargetKind.HTML,
                end = htmlOnly.indexOf("""<html lang="zh">""") + """<html lang="zh">""".length,
            ),
            findDocumentHeadTarget(htmlOnly),
        )

        // Quoted '>' inside <head> attributes must not split the open tag.
        val quotedGt = """<head data-title="a>b"><title>Ok</title></head><body>hi</body>"""
        assertEquals(
            DocumentHeadTarget(DocumentHeadTargetKind.HEAD, """<head data-title="a>b">""".length),
            findDocumentHeadTarget(quotedGt),
        )
    }

    @Test
    fun `head target locator returns null for leading raw-text elements, fragments, and unclosed comments`() {
        val cases = listOf(
            """<script>const x = "<head></head>";</script><div>hi</div>""",
            """<style>/* <head> */</style><head></head><body>hi</body>""",
            """<textarea><head></head></textarea>""",
            """<div>body first</div><head></head>""",
            """leading text <html><head></head></html>""",
            """<!-- unclosed comment <head></head>""",
        )
        for (html in cases) {
            assertNull(findDocumentHeadTarget(html), "Expected null target for: $html")
            val wrapped = injectSandboxedHtmlHead(
                html = html,
                headContent = """<meta http-equiv="Content-Security-Policy" content="default-src 'none'">""",
                fragmentHeadPrefix = """<meta charset="utf-8">""",
            )
            assertTrue(wrapped.startsWith("""<!doctype html><html><head><meta charset="utf-8"><meta """))
            assertTrue(wrapped.endsWith("</head><body>$html</body></html>"))
        }
    }

    @Test
    fun `head injection preserves dollar sequences verbatim without regex replacement expansion`() {
        val html = """<!doctype html><html><head><title>Card</title></head><body>TAIL</body></html>"""
        val payload = """<meta name="k" content="cost $$100 $& $' $1">"""
        val result = injectSandboxedHtmlHead(html, payload)
        assertTrue(result.contains(payload))
        assertEquals(1, result.split("TAIL").size - 1)
    }

    @Test
    fun `inline JSON escaping neutralizes angle brackets and Unicode line separators`() {
        val escaped = escapeJsonForInlineScript("""{"s":"</script><!--\u2028\u2029-->"}""")
        assertFalse(escaped.contains('<'))
        assertFalse(escaped.contains('>'))
        assertFalse(escaped.contains('\u2028'))
        assertFalse(escaped.contains('\u2029'))
        assertTrue(escaped.contains("""\u003c/script\u003e"""))
    }

    @Test
    fun `security headers include CSP, Permissions-Policy, nosniff, and no-referrer`() {
        val headers = sandboxSecurityHeaders(csp = "default-src 'none'")
        assertEquals("default-src 'none'", headers["Content-Security-Policy"])
        assertEquals("no-referrer", headers["Referrer-Policy"])
        assertEquals("no-store", headers["Cache-Control"])
        assertEquals("nosniff", headers["X-Content-Type-Options"])
        assertEquals("same-origin", headers["Cross-Origin-Resource-Policy"])
        assertTrue(headers["Permissions-Policy"].orEmpty().contains("camera=()"))
        assertTrue(headers["Permissions-Policy"].orEmpty().contains("fullscreen=()"))

        assertTrue(isSafeInlinePreviewScheme("about"))
        assertTrue(isSafeInlinePreviewScheme("DATA"))
        assertTrue(isSafeInlinePreviewScheme("blob"))
        assertFalse(isSafeInlinePreviewScheme("https"))
        assertFalse(isSafeInlinePreviewScheme("file"))
        assertFalse(isSafeInlinePreviewScheme("content"))
        assertFalse(isSafeInlinePreviewScheme(null))
    }
}
