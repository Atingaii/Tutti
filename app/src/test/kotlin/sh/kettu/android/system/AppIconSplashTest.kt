package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.w3c.dom.Element
import cn.sparkon.tutti.R
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** Fails when a launcher icon is added without a splash theme that draws the same icon. */
class AppIconSplashTest {
    private val aliasIcons: Map<String, String> =
        elements("src/main/AndroidManifest.xml", "activity-alias").associate {
            "cn.sparkon.tutti" + it.getAttribute("android:name") to it.getAttribute("android:icon")
        }

    private val themeIcons: Map<String, String?> =
        elements("src/main/res/values/themes.xml", "style").associate { style ->
            style.getAttribute("name") to style.children("item")
                .firstOrNull { it.getAttribute("name") == "windowSplashScreenAnimatedIcon" }
                ?.textContent
        }

    @Test
    fun `every launcher alias is a selectable icon`() {
        assertEquals(KettuAppIcon.entries.map { it.aliasName }.toSet(), aliasIcons.keys)
    }

    @Test
    fun `every selectable icon has its own splash theme that draws the launcher icon`() {
        val themes = KettuAppIcon.entries.associateWith { styleName(it.splashThemeRes()) }
        assertEquals(KettuAppIcon.entries.size, themes.values.toSet().size)

        themes.forEach { (icon, theme) ->
            assertTrue(
                theme == "Theme.Kettu.Splash" || theme.startsWith("Theme.Kettu.Splash."),
                "$icon must inherit Theme.Kettu.Splash",
            )
            // The system draws the alias's icon itself when it brings a task back, so both name one drawable.
            val splashIcon = requireNotNull(themeIcons[theme]) { "$theme names no splash icon" }
            assertEquals(splashIcon, aliasIcons.getValue(icon.aliasName), "$icon")
            if (splashIcon.startsWith("@drawable/")) {
                // A plain picture would be shrunk onto a white plate.
                val file = "src/main/res/drawable-anydpi-v26/${splashIcon.removePrefix("@drawable/")}.xml"
                val art = (elements(file, "background") + elements(file, "inset")).map { it.getAttribute("android:drawable") }
                assertEquals(2, art.size)
                assertEquals(1, art.toSet().size, "$splashIcon must draw one picture")
            }
        }
    }

    /** The system falls back to the manifest theme for a task that outlived its process. */
    @Test
    fun `the manifest theme names no icon where the system can choose one`() {
        val activity = elements("src/main/AndroidManifest.xml", "activity")
            .single { it.getAttribute("android:name") == ".app.MainActivity" }
        val theme = activity.getAttribute("android:theme").removePrefix("@style/")
        val style = elements("src/main/res/values-v31/themes.xml", "style").single { it.getAttribute("name") == theme }
        val icon = style.children("item").single { it.getAttribute("name") == "android:windowSplashScreenAnimatedIcon" }
        assertEquals("@null", icon.textContent)
    }

    private fun styleName(id: Int): String =
        R.style::class.java.fields.single { it.getInt(null) == id }.name.replace('_', '.')

    private fun elements(path: String, tag: String): List<Element> =
        DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(path)).documentElement.children(tag)

    private fun Element.children(tag: String): List<Element> =
        getElementsByTagName(tag).let { nodes -> List(nodes.length) { nodes.item(it) as Element } }
}
