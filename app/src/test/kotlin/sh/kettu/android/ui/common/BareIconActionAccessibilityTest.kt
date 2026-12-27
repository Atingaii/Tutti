package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.io.File

class BareIconActionAccessibilityTest {

    @Test
    fun `BareIconAction provides at least 48dp touch target, keeps 15dp icon, and merges label, Button role, and click`() {
        val sourceFile = locateSourceFile("app/src/main/kotlin/sh/kettu/android/ui/common/MarkdownAndRichViews.kt")
        val source = sourceFile.readText(Charsets.UTF_8)
        val start = source.indexOf("internal fun BareIconAction(")
        assertTrue(start >= 0, "Could not find BareIconAction definition")
        val end = source.indexOf("\n/** Sunken frameless code block", startIndex = start)
            .takeIf { it > start } ?: source.length
        val fnSource = source.substring(start, end)

        assertTrue(
            fnSource.contains("48.dp"),
            "BareIconAction must expand its touch target to at least 48.dp",
        )
        assertTrue(
            fnSource.contains("size = 15.dp"),
            "BareIconAction must keep the visual icon size at 15.dp",
        )
        assertTrue(
            fnSource.contains("Role.Button"),
            "BareIconAction must declare Role.Button on its interactive semantics node",
        )
        val semanticsIdx = fnSource.indexOf(".semantics(mergeDescendants = true)")
        val clickableIdx = fnSource.indexOf(".clickable(")
        assertTrue(
            semanticsIdx >= 0 && clickableIdx > semanticsIdx,
            "BareIconAction must merge contentDescription and Role.Button before clickable on the same node",
        )
    }

    private fun locateSourceFile(relativeFromRepoRoot: String): File {
        val direct = File(relativeFromRepoRoot)
        if (direct.exists()) return direct
        val fromAppModule = File("..", relativeFromRepoRoot)
        if (fromAppModule.exists()) return fromAppModule
        error("Could not locate $relativeFromRepoRoot from ${File(".").absolutePath}")
    }
}
