package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class KettuLinkTest {

    @Test
    fun `detects kettu scheme case-insensitively and rejects control chars or other schemes`() {
        assertTrue(KettuLink.isKettuUri("kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW"))
        assertTrue(KettuLink.isKettuUri("  KETTU://artifact/art_01M8YG41KWYR99RSENN8EMKZHW  "))
        assertTrue(KettuLink.isKettuUri("kettu://"))
        assertFalse(KettuLink.isKettuUri("https://kettu.sh"))
        assertFalse(KettuLink.isKettuUri("file:///tmp/a.html"))
        assertFalse(KettuLink.isKettuUri("kettu://artifact/art_1\nmalicious"))
        assertNull(KettuLink.parse("https://kettu.sh/artifact/1"))
    }

    @Test
    fun `parses artifact root links and all supported sub-locations`() {
        val id = "art_01M8YG41KWYR99RSENN8EMKZHW"

        assertEquals(
            KettuLink.Artifact(id, null),
            KettuLink.parse("kettu://artifact/$id"),
        )
        assertEquals(
            KettuLink.Artifact(id, null),
            KettuLink.parse("kettu://artifact/$id/"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Page("page_main")),
            KettuLink.parse("kettu://artifact/$id/page/page_main"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Frame("frame-2")),
            KettuLink.parse("kettu://artifact/$id/frame/frame-2"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.File("reports/q4 summary.html")),
            KettuLink.parse("kettu://artifact/$id/file/reports/q4%20summary.html"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Section("overview")),
            KettuLink.parse("kettu://artifact/$id/section/overview"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Section("overview", 3, "key-metrics")),
            KettuLink.parse("kettu://artifact/$id/section/overview/3-key-metrics"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Slide(4, "the-road-ahead")),
            KettuLink.parse("kettu://artifact/$id/slide/4-the-road-ahead"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Slide(2, null)),
            KettuLink.parse("kettu://artifact/$id/slide/2"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Range("Q4 Revenue", "B2:D10")),
            KettuLink.parse("kettu://artifact/$id/range/Q4%20Revenue/B2:D10"),
        )
    }

    @Test
    fun `rejects malformed artifact IDs, traversal file paths, and non-HTML artifact file places`() {
        val id = "art_01M8YG41KWYR99RSENN8EMKZHW"

        assertEquals(
            KettuLink.Invalid("kettu://artifact/", KettuLink.InvalidReason.INVALID_ARTIFACT_ID),
            KettuLink.parse("kettu://artifact/"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://artifact/..%2Fetc", KettuLink.InvalidReason.INVALID_ARTIFACT_ID),
            KettuLink.parse("kettu://artifact/..%2Fetc"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://artifact/$id/file/../../etc/passwd.html", KettuLink.InvalidReason.INVALID_ARTIFACT_PLACE),
            KettuLink.parse("kettu://artifact/$id/file/../../etc/passwd.html"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://artifact/$id/file/secret.js", KettuLink.InvalidReason.INVALID_ARTIFACT_PLACE),
            KettuLink.parse("kettu://artifact/$id/file/secret.js"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://artifact/$id/unknown/foo", KettuLink.InvalidReason.INVALID_ARTIFACT_PLACE),
            KettuLink.parse("kettu://artifact/$id/unknown/foo"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://artifact/$id/slide/0", KettuLink.InvalidReason.INVALID_ARTIFACT_PLACE),
            KettuLink.parse("kettu://artifact/$id/slide/0"),
        )
    }

    @Test
    fun `parses artifact, session, and provider links containing callback or code without misrouting`() {
        val id = "art_01M8YG41KWYR99RSENN8EMKZHW"

        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.Section("oauth-callback-handling")),
            KettuLink.parse("kettu://artifact/$id/section/oauth-callback-handling"),
        )
        assertEquals(
            KettuLink.Artifact(id, KettuLink.Artifact.Place.File("docs/callback.html")),
            KettuLink.parse("kettu://artifact/$id/file/docs/callback.html"),
        )
        assertEquals(
            KettuLink.Artifact(id, null),
            KettuLink.parse("kettu://artifact/$id?code=1"),
        )
        assertEquals(
            KettuLink.Session(sessionId = "callback-debug-1", hostId = null),
            KettuLink.parse("kettu://session/callback-debug-1"),
        )
        assertEquals(
            KettuLink.Session(sessionId = "sess_1", hostId = null),
            KettuLink.parse("kettu://session/sess_1?code=abc"),
        )
        val provider = KettuLink.parse("kettu://provider/import?preset=deepseek&name=callback")
        assertTrue(provider is KettuLink.ProviderImport)
        assertEquals(
            KettuLink.Invalid("kettu://callback?code=abc&state=xyz", KettuLink.InvalidReason.UNKNOWN_ROUTE),
            KettuLink.parse("kettu://callback?code=abc&state=xyz"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://auth/callback?state=123", KettuLink.InvalidReason.UNKNOWN_ROUTE),
            KettuLink.parse("kettu://auth/callback?state=123"),
        )
    }

    @Test
    fun `parses session links and unknown routes with explicit reasons`() {
        assertEquals(
            KettuLink.Session(sessionId = "sess_123", hostId = null),
            KettuLink.parse("kettu://session/sess_123"),
        )
        assertEquals(
            KettuLink.Session(sessionId = "sess_123", hostId = "host-1"),
            KettuLink.parse("kettu://session/host-1/sess_123"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://session/", KettuLink.InvalidReason.INVALID_SESSION_ID),
            KettuLink.parse("kettu://session/"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://settings/theme", KettuLink.InvalidReason.UNKNOWN_ROUTE),
            KettuLink.parse("kettu://settings/theme"),
        )
        assertEquals(
            KettuLink.Invalid("kettu://", KettuLink.InvalidReason.UNKNOWN_ROUTE),
            KettuLink.parse("kettu://"),
        )
    }

    @Test
    fun `round-trips artifact places and resolves slides by slug or number`() {
        val places = listOf(
            KettuLink.Artifact.Place.Page("p1"),
            KettuLink.Artifact.Place.Frame("f2"),
            KettuLink.Artifact.Place.File("nested/report page.html"),
            KettuLink.Artifact.Place.Section("summary", 2, "first-words"),
            KettuLink.Artifact.Place.Slide(3, "road-ahead"),
            KettuLink.Artifact.Place.Range("Sheet 1", "A1:C5"),
        )
        for (place in places) {
            assertEquals(place, KettuLink.parseArtifactPlace(place.toPathString()))
        }

        val slides = listOf(
            Slide(Slide.Layout.Title("Intro")),
            Slide(Slide.Layout.Section("The Road Ahead")),
            Slide(Slide.Layout.Bullets("Metrics", emptyList())),
            Slide(Slide.Layout.Section("The Road Ahead")),
        )
        assertEquals(1, KettuLink.resolveSlideIndex(slides, KettuLink.Artifact.Place.Slide(2, "the-road-ahead")))
        assertEquals(3, KettuLink.resolveSlideIndex(slides, KettuLink.Artifact.Place.Slide(4, "the-road-ahead")))
        assertEquals(2, KettuLink.resolveSlideIndex(slides, KettuLink.Artifact.Place.Slide(3, "renamed-title")))
    }
}
