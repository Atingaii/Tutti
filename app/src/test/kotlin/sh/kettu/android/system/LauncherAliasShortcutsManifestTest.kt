package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class LauncherAliasShortcutsManifestTest {

    @Test
    fun `every launcher activity-alias in AndroidManifest declares android app shortcuts metadata`() {
        val manifestFile = locateManifest()
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }
        val doc = factory.newDocumentBuilder().parse(manifestFile)
        val aliases = doc.getElementsByTagName("activity-alias")

        val launcherAliases = mutableListOf<String>()
        val missingShortcuts = mutableListOf<String>()
        val wrongResource = mutableListOf<String>()

        for (i in 0 until aliases.length) {
            val alias = aliases.item(i) as? Element ?: continue
            if (!hasLauncherCategory(alias)) continue

            val rawName = alias.getAttributeNS(ANDROID_NS, "name").ifBlank { alias.getAttribute("android:name") }
            val fqcn = if (rawName.startsWith(".")) "cn.sparkon.tutti$rawName" else rawName
            launcherAliases += fqcn

            val shortcutsMeta = findMetaData(alias, "android.app.shortcuts")
            if (shortcutsMeta == null) {
                missingShortcuts += fqcn
            } else {
                val res = shortcutsMeta.getAttributeNS(ANDROID_NS, "resource")
                    .ifBlank { shortcutsMeta.getAttribute("android:resource") }
                if (res != "@xml/shortcuts") {
                    wrongResource += "$fqcn -> $res"
                }
            }
        }

        assertTrue(launcherAliases.isNotEmpty(), "Expected at least one LAUNCHER activity-alias in AndroidManifest.xml")
        assertTrue(
            missingShortcuts.isEmpty(),
            "Launcher activity-alias entries missing android.app.shortcuts meta-data: $missingShortcuts",
        )
        assertTrue(
            wrongResource.isEmpty(),
            "Launcher activity-alias entries with unexpected shortcuts resource: $wrongResource",
        )

        val declaredSet = launcherAliases.toSet()
        val expectedSet = KettuAppIcon.entries.map { it.aliasName }.toSet()
        assertEquals(
            expectedSet,
            declaredSet,
            "Manifest LAUNCHER activity-aliases must match KettuAppIcon.entries",
        )
    }

    private fun hasLauncherCategory(alias: Element): Boolean {
        val filters = alias.getElementsByTagName("intent-filter")
        for (i in 0 until filters.length) {
            val filter = filters.item(i) as? Element ?: continue
            val categories = filter.getElementsByTagName("category")
            for (j in 0 until categories.length) {
                val cat = categories.item(j) as? Element ?: continue
                val name = cat.getAttributeNS(ANDROID_NS, "name").ifBlank { cat.getAttribute("android:name") }
                if (name == "android.intent.category.LAUNCHER") return true
            }
        }
        return false
    }

    private fun findMetaData(alias: Element, targetName: String): Element? {
        val children = alias.childNodes
        for (i in 0 until children.length) {
            val child = children.item(i) as? Element ?: continue
            if (child.tagName != "meta-data") continue
            val name = child.getAttributeNS(ANDROID_NS, "name").ifBlank { child.getAttribute("android:name") }
            if (name == targetName) return child
        }
        return null
    }

    private fun locateManifest(): File {
        val direct = File("app/src/main/AndroidManifest.xml")
        if (direct.exists()) return direct
        val fromAppModule = File("src/main/AndroidManifest.xml")
        if (fromAppModule.exists()) return fromAppModule
        error("Could not locate AndroidManifest.xml from ${File(".").absolutePath}")
    }

    private companion object {
        const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
    }
}
