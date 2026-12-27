package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class MediaReferencesTest {

    @Test
    fun `extracts local media paths from ui gallery in document order alongside prose`() {
        val markdown = """
            Before screenshot: `shots/0-intro.png`.

            ```ui gallery
            title: UI verification
            | File | Caption | Size |
            |---|---|---|
            | /Users/alice/.local/brain/sidebar-12797-light.png | Sidebar light | 272×820 |
            | shots/1-desktop.png | Desktop | 1280 wide |
            | `shots/2-tablet.webp` | Tablet | 834 wide |
            | [Phone shot](</Users/alice/My Shots/3-phone+dark.jpg>) | Phone | 390 wide |
            | ![File URI](file:///Users/alice/My%20Shots/4-uri.png) | File URI | |
            | https://example.com/ignored.png | Remote HTTPS | |
            | http://example.com/also-ignored.jpg | Remote HTTP | |
            | docs/notes.md | Non-media ignored | |
            ```

            After screenshot: ![final](shots/5-final.png).
        """.trimIndent()

        assertEquals(
            listOf(
                "shots/0-intro.png",
                "/Users/alice/.local/brain/sidebar-12797-light.png",
                "shots/1-desktop.png",
                "shots/2-tablet.webp",
                "/Users/alice/My Shots/3-phone+dark.jpg",
                "file:///Users/alice/My%20Shots/4-uri.png",
                "shots/5-final.png",
            ),
            MediaReferences.inMarkdown(markdown),
        )
    }

    @Test
    fun `ignores ordinary code fences and ui gallery nested inside outer code fences`() {
        val markdown = """
            ```kotlin
            val path = "/Users/alice/code-block.png"
            ```

            ````markdown
            ```ui gallery
            | File | Caption |
            |---|---|
            | /Users/alice/nested-backticks.png | Nested in 4-backtick block |
            ```
            ````

            ~~~markdown
            ```ui gallery
            | File | Caption |
            |---|---|
            | /Users/alice/nested-tildes.png | Nested in tilde block |
            ```
            ~~~

            ```ui files
            | Path | Note |
            |---|---|
            | /Users/alice/other-card.png | Not a gallery card |
            ```

            ```ui gallery
            | File | Caption |
            |---|---|
            | ./shots/visible.png | Top-level gallery |
            | shots/visible.png | Duplicate normalized away |
            ```
        """.trimIndent()

        assertEquals(
            listOf("./shots/visible.png"),
            MediaReferences.inMarkdown(markdown),
        )
    }

    @Test
    fun `supports tilde fences, uppercase ui gallery info string, and Windows paths`() {
        val markdown = """
            ~~~UI GALLERY
            | File | Caption |
            |---|---|
            | C:\Users\alice\shots\win.png | Windows path |
            | https://cdn.example.com/remote.webp | Ignored |
            ~~~
        """.trimIndent()

        assertEquals(
            listOf("""C:\Users\alice\shots\win.png"""),
            MediaReferences.inMarkdown(markdown),
        )
    }
}
