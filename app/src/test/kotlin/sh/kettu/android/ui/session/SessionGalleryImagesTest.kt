package cn.sparkon.tutti.ui.session

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.AgentEntry
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.SideChatEntry
import sh.kettu.kit.model.SideChatRoute
import sh.kettu.kit.model.ThreadEntry

class SessionGalleryImagesTest {

    @Test
    fun `conversationImages and buildViewerGallery include ui gallery images in thread order`() {
        val agent1 = ThreadEntry.Agent(
            AgentEntry(
                id = "a-1",
                markdown = """
                    ```ui gallery
                    title: Light and dark
                    | File | Caption |
                    |---|---|
                    | /Users/alice/shots/light.png | Light sidebar |
                    | https://example.com/remote.png | External link ignored |
                    | shots/dark.png | Dark sidebar |
                    ```
                """.trimIndent(),
                attachments = listOf(
                    ContentRef.Image(mimeType = "image/png", blob = "blob-1"),
                ),
            ),
        )
        val agent2 = ThreadEntry.Agent(
            AgentEntry(
                id = "a-2",
                markdown = """
                    ```ui gallery
                    | File | Caption |
                    |---|---|
                    | ./shots/dark.png | Duplicate normalized away |
                    | /Users/alice/shots/tablet.webp | |
                    ```
                """.trimIndent(),
            ),
        )

        val images = conversationImages(listOf(agent1, agent2), expandedTools = emptyMap())
        assertEquals(4, images.size)
        assertEquals(
            ConversationImage.RemoteMedia("/Users/alice/shots/light.png", "Light sidebar"),
            images[0],
        )
        assertEquals(
            ConversationImage.RemoteMedia("shots/dark.png", "Dark sidebar"),
            images[1],
        )
        assertTrue(images[2] is ConversationImage.Inline)
        assertEquals(
            ConversationImage.RemoteMedia("/Users/alice/shots/tablet.webp", "tablet.webp"),
            images[3],
        )

        val picked = ConversationImage.RemoteMedia("shots/dark.png", "Dark sidebar")
        val preloaded = byteArrayOf(1, 2, 3)
        val (viewerImages, startIndex) = buildViewerGallery(
            entries = listOf(agent1, agent2),
            expandedTools = emptyMap(),
            picked = picked,
            preloadedFullBytes = preloaded,
            loadBytes = { byteArrayOf(9) },
        )

        assertEquals(4, viewerImages.size)
        assertEquals(1, startIndex)
        assertEquals("Light sidebar", viewerImages[0].title)
        assertEquals("Dark sidebar", viewerImages[1].title)
        assertEquals(preloaded, viewerImages[1].bytes)
        assertEquals("image/png", viewerImages[1].mimeType)
        assertEquals("tablet.webp", viewerImages[3].title)
        assertEquals("image/webp", viewerImages[3].mimeType)
    }

    @Test
    fun `buildSideChatViewerGallery collects local gallery images across side chat turns`() {
        val entries = listOf(
            SideChatEntry(
                id = "sc-1",
                question = "Show screenshots",
                agentId = "claude-code",
                route = SideChatRoute.CLAUDE,
                status = SideChatEntry.Status.ANSWERED,
                answer = """
                    ```ui gallery
                    | File | Caption |
                    |---|---|
                    | /Users/alice/shots/one.png | First |
                    | https://example.com/skip.png | Skip |
                    ```
                """.trimIndent(),
            ),
            SideChatEntry(
                id = "sc-2",
                question = "Show another",
                agentId = "claude-code",
                route = SideChatRoute.CLAUDE,
                status = SideChatEntry.Status.ANSWERED,
                answer = """
                    ```ui gallery
                    | File | Caption |
                    |---|---|
                    | shots/two.jpg | Second |
                    ```
                """.trimIndent(),
            ),
        )

        val picked = ConversationImage.RemoteMedia("shots/two.jpg", "Second")
        val (viewerImages, startIndex) = buildSideChatViewerGallery(
            entries = entries,
            picked = picked,
            preloadedFullBytes = null,
            loadBytes = { byteArrayOf(4) },
        )
        assertEquals(2, viewerImages.size)
        assertEquals(1, startIndex)
        assertEquals("First", viewerImages[0].title)
        assertEquals("Second", viewerImages[1].title)
    }

    @Test
    fun `resolveGalleryMediaTarget resolves project paths across roots and preserves out-of-project paths`() {
        val roots = listOf("/Users/alice/work/main", "/Users/alice/work/extra")

        // Relative path resolves against primary root.
        assertEquals(
            "/Users/alice/work/main" to "shots/home.png",
            resolveGalleryMediaTarget("./shots/home.png", "/Users/alice/work/main", roots),
        )

        // Absolute path inside secondary root resolves to that root + relative path.
        assertEquals(
            "/Users/alice/work/extra" to "assets/logo.png",
            resolveGalleryMediaTarget("/Users/alice/work/extra/assets/logo.png", "/Users/alice/work/main", roots),
        )

        // Out-of-project absolute path stays untouched so media.read authorizes it via session.
        assertEquals(
            "/Users/alice/work/main" to "/Users/alice/.local/brain/sidebar-12797-light.png",
            resolveGalleryMediaTarget(
                "/Users/alice/.local/brain/sidebar-12797-light.png",
                "/Users/alice/work/main",
                roots,
            ),
        )

        // Out-of-project file:// URI stays intact for readMediaWithFallback candidates.
        assertEquals(
            "/Users/alice/work/main" to "file:///Users/alice/My%20Shots/shot.png",
            resolveGalleryMediaTarget(
                "file:///Users/alice/My%20Shots/shot.png",
                "/Users/alice/work/main",
                roots,
            ),
        )

        // Empty project path (e.g. bot chat) still preserves out-of-project path.
        assertEquals(
            "" to "/Users/alice/shot.png",
            resolveGalleryMediaTarget("/Users/alice/shot.png", "", emptyList()),
        )
    }
}
