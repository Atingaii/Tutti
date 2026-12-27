package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.addTheme
import sh.kettu.kit.client.addThemeZip
import sh.kettu.kit.client.hostThemes
import sh.kettu.kit.client.installMarketplaceTheme
import sh.kettu.kit.client.removeTheme
import sh.kettu.kit.client.replaceTheme
import sh.kettu.kit.client.themeAsset
import sh.kettu.kit.client.themeCss
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.str
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Path
import java.util.Base64
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class ThemePackagesTest {

    private fun fakePngBytes(): ByteArray = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    )

    private fun fakeTtfBytes(): ByteArray = byteArrayOf(
        0x00, 0x01, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x80.toByte(),
    )

    private fun fakeWoff2Bytes(): ByteArray = "wOF2\u0000\u0001\u0000\u0000".toByteArray(Charsets.ISO_8859_1)

    private fun fakeWavBytes(): ByteArray =
        "RIFF\u0024\u0000\u0000\u0000WAVEfmt ".toByteArray(Charsets.ISO_8859_1)

    private fun zipFiles(entries: Map<String, ByteArray>): ByteArray {
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zos ->
            for ((name, bytes) in entries) {
                zos.putNextEntry(ZipEntry(name))
                zos.write(bytes)
                zos.closeEntry()
            }
        }
        return out.toByteArray()
    }

    @Test
    fun `format 1 manifest parses JSONC and rejects missing mode or reserved name`() {
        val validJsonc = """
            {
              // Format 1 theme with comments and trailing commas
              "kettuTheme": 1,
              "name": "Solar Paper",
              "author": "Open Source",
              "version": "1.0.0",
              /* light and dark variants */
              "light": {
                "colors": {
                  "bg-app": "#fdf6e3",
                  "text-primary": "#073642",
                },
              },
              "dark": {
                "colors": {
                  "bg-app": "#002b36",
                  "text-primary": "#eee8d5",
                },
              },
            }
        """.trimIndent()

        val parsed = KettuThemeManifestParser.parseManifest(validJsonc)
        assertTrue(parsed is KettuThemeParseResult.Ok)
        val ok = parsed as KettuThemeParseResult.Ok
        assertEquals(1, ok.manifest.format)
        assertEquals("Solar Paper", ok.manifest.theme.name)
        assertNull(ok.manifest.theme.pinnedMode)

        val missingDark = """
            {
              "kettuTheme": 1,
              "name": "Half",
              "light": { "colors": { "bg-app": "#ffffff" } }
            }
        """.trimIndent()
        val missingRes = KettuThemeManifestParser.parseManifest(missingDark)
        assertTrue(missingRes is KettuThemeParseResult.Error)
        assertEquals("missing-variant", (missingRes as KettuThemeParseResult.Error).error.code)

        val reserved = """
            {
              "kettuTheme": 1,
              "name": "  kettu ",
              "light": { "colors": { "bg-app": "#ffffff" } },
              "dark": { "colors": { "bg-app": "#000000" } }
            }
        """.trimIndent()
        val reservedRes = KettuThemeManifestParser.parseManifest(reserved)
        assertTrue(reservedRes is KettuThemeParseResult.Error)
        assertEquals("reserved-name", (reservedRes as KettuThemeParseResult.Error).error.code)

        val futureVersion = """
            {
              "kettuTheme": 3,
              "name": "Future",
              "dark": { "colors": { "bg-app": "#000000" } }
            }
        """.trimIndent()
        val futureRes = KettuThemeManifestParser.parseManifest(futureVersion)
        assertTrue(futureRes is KettuThemeParseResult.Error)
        assertEquals("newer-format", (futureRes as KettuThemeParseResult.Error).error.code)
    }

    @Test
    fun `format 1 package rejects extra files while format 2 zip validates single-mode assets and desktop css`() {
        val v1Json = """
            {
              "kettuTheme": 1,
              "name": "Classic",
              "light": { "colors": { "bg-app": "#ffffff" } },
              "dark": { "colors": { "bg-app": "#111111" } }
            }
        """.trimIndent().toByteArray(Charsets.UTF_8)

        val v1Extra = KettuThemeManifestParser.validatePackage(
            listOf(
                KettuThemePackageFile("theme.json", v1Json),
                KettuThemePackageFile("theme.css", "body {}".toByteArray(Charsets.UTF_8)),
            ),
        )
        assertTrue(v1Extra is KettuThemePackageResult.Error)
        assertEquals("disallowed-file", (v1Extra as KettuThemePackageResult.Error).error.code)

        val v2Manifest = """
            {
              "kettuTheme": 2,
              "name": "Midnight Forest",
              "author": "Pine",
              "version": "2.1.0",
              "fonts": {
                "ui": "CustomSans",
                "code": "jetbrains-mono",
                "faces": [
                  { "family": "CustomSans", "src": "assets/fonts/sans.ttf", "weight": 400 },
                  { "family": "WebOnly", "src": "assets/fonts/web.woff2", "weight": 400 }
                ]
              },
              "tokens": {
                "radius": 10,
                "radius-card": 18,
                "button-radius": 12
              },
              "backgrounds": {
                "window": {
                  "src": "assets/bg/forest.png",
                  "fit": "cover",
                  "opacity": 0.45,
                  "blur": 8,
                  "overlay": "#09120e",
                  "overlayOpacity": 0.3
                }
              },
              "window": { "material": "vibrancy", "opacity": 0.9 },
              "icons": { "files": { "kt": "assets/icons/kt.svg" } },
              "sounds": { "turnEnded": "assets/sounds/chime.wav" },
              "dark": {
                "colors": {
                  "bg-app": "linear-gradient(135deg, #0b1612 0%, #142820 100%)",
                  "bg-surface": "#13231d",
                  "text-primary": "#e8f5ee",
                  "syntax-keyword": "#7ee787",
                  "terminal-background": "#08110e",
                  "ansi-green": "#4ade80"
                }
              }
            }
        """.trimIndent().toByteArray(Charsets.UTF_8)

        val safeSvg = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><circle cx="8" cy="8" r="6"/></svg>"""
            .toByteArray(Charsets.UTF_8)

        // Wrap all files inside a top-level folder and add macOS metadata to test wrapper stripping.
        val zipBytes = zipFiles(
            mapOf(
                "__MACOSX/._theme.json" to byteArrayOf(0x00),
                "midnight-forest/.DS_Store" to byteArrayOf(0x00),
                "midnight-forest/theme.json" to v2Manifest,
                "midnight-forest/theme.css" to "/* desktop only */".toByteArray(Charsets.UTF_8),
                "midnight-forest/assets/fonts/sans.ttf" to fakeTtfBytes(),
                "midnight-forest/assets/fonts/web.woff2" to fakeWoff2Bytes(),
                "midnight-forest/assets/bg/forest.png" to fakePngBytes(),
                "midnight-forest/assets/icons/kt.svg" to safeSvg,
                "midnight-forest/assets/sounds/chime.wav" to fakeWavBytes(),
            ),
        )

        val (extracted, extractError) = KettuThemeManifestParser.extractZipPackage(zipBytes)
        assertNull(extractError)
        assertNotNull(extracted)

        val validated = KettuThemeManifestParser.validatePackage(extracted!!)
        assertTrue(validated is KettuThemePackageResult.Ok)
        val pkg = (validated as KettuThemePackageResult.Ok).pkg
        assertEquals(2, pkg.format)
        assertTrue(pkg.hasCss)
        assertEquals(KettuThemeMode.DARK, pkg.theme.pinnedMode)
        assertEquals(KettuThemeAssetKind.IMAGE, pkg.assets["assets/bg/forest.png"])
        assertEquals(KettuThemeAssetKind.FONT, pkg.assets["assets/fonts/sans.ttf"])
        assertEquals(KettuThemeAssetKind.AUDIO, pkg.assets["assets/sounds/chime.wav"])
        assertEquals(KettuThemeAssetKind.SVG, pkg.assets["assets/icons/kt.svg"])

        // Android-applicable assets include raster image, .ttf font, and .wav sound,
        // while excluding desktop-only SVG file icons and .woff2 web fonts.
        val androidAssets = pkg.theme.androidApplicableAssetPaths()
        assertTrue("assets/bg/forest.png" in androidAssets)
        assertTrue("assets/fonts/sans.ttf" in androidAssets)
        assertTrue("assets/sounds/chime.wav" in androidAssets)
        assertFalse("assets/icons/kt.svg" in androidAssets)
        assertFalse("assets/fonts/web.woff2" in androidAssets)
    }

    @Test
    fun `package validation rejects missing assets, path traversal, unsafe SVG and unsafe CSS gradients`() {
        val manifestWithMissingAsset = """
            {
              "kettuTheme": 2,
              "name": "Missing Asset",
              "dark": { "colors": { "bg-app": "#111111" } },
              "sounds": { "error": "assets/sounds/missing.wav" }
            }
        """.trimIndent().toByteArray(Charsets.UTF_8)

        val missingRes = KettuThemeManifestParser.validatePackage(
            listOf(KettuThemePackageFile("theme.json", manifestWithMissingAsset)),
        )
        assertTrue(missingRes is KettuThemePackageResult.Error)
        assertEquals("missing-asset", (missingRes as KettuThemePackageResult.Error).error.code)
        assertEquals("assets/sounds/missing.wav", missingRes.error.asset)

        val traversalZip = zipFiles(
            mapOf(
                "theme.json" to """{"kettuTheme":2,"name":"Bad","dark":{"colors":{"bg-app":"#000"}}}""".toByteArray(),
                "../escape.png" to fakePngBytes(),
            ),
        )
        val (_, traversalErr) = KettuThemeManifestParser.extractZipPackage(traversalZip)
        assertNotNull(traversalErr)
        assertEquals("disallowed-file", traversalErr?.code)

        val scriptSvg = """<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>"""
            .toByteArray(Charsets.UTF_8)
        assertFalse(KettuThemePath.isSafeSvg(scriptSvg))

        val onloadSvg = """<svg xmlns="http://www.w3.org/2000/svg" onload="evil()"><rect width="1" height="1"/></svg>"""
            .toByteArray(Charsets.UTF_8)
        assertFalse(KettuThemePath.isSafeSvg(onloadSvg))

        val externalHrefSvg = """<svg xmlns="http://www.w3.org/2000/svg"><image href="https://example.com/a.png"/></svg>"""
            .toByteArray(Charsets.UTF_8)
        assertFalse(KettuThemePath.isSafeSvg(externalHrefSvg))

        // Gradients are allowed on background tokens only, and never with url() or var().
        assertNotNull(ThemeColorRGBA.parseOrGradientFallback("linear-gradient(90deg, #112233, #445566)"))
        assertNull(ThemeColorRGBA.parseOrGradientFallback("linear-gradient(90deg, var(--x), #445566)"))
        assertNull(ThemeColorRGBA.parseOrGradientFallback("url(https://evil.example/bg.png)"))

        val badGradientOnText = """
            {
              "kettuTheme": 2,
              "name": "Gradient Text",
              "dark": { "colors": { "text-primary": "linear-gradient(#111, #222)" } }
            }
        """.trimIndent()
        val badGradRes = KettuThemeManifestParser.parseManifest(badGradientOnText)
        assertTrue(badGradRes is KettuThemeParseResult.Error)
        assertEquals("invalid-color", (badGradRes as KettuThemeParseResult.Error).error.code)
    }

    @Test
    fun `CommunityItem and CommunityListing decode MarketThemeSummary and top-level themeImage`() {
        val rawItem = KettuJson.parseToJsonElement(
            """
            {
              "id": "kettu-theme-nord",
              "handle": "arctic",
              "slug": "nord-v2",
              "name": "Nord v2",
              "kind": "theme",
              "description": "Cool arctic palette",
              "version": "2.0.1",
              "theme": {
                "modes": ["light", "dark"],
                "preview": {
                  "light": { "bg-app": "#eceff4", "text-primary": "#2e3440", "accent": "#5e81ac" },
                  "dark": { "bg-app": "#2e3440", "text-primary": "#eceff4", "accent": "#88c0d0" }
                },
                "image": { "url": "https://cdn.kettu.sh/themes/nord.png", "sha256": "abc", "type": "image/png" },
                "parts": ["colors", "shape", "fonts", "background", "sounds", "css"],
                "contrast": { "light": 1, "dark": 0 },
                "css": true
              },
              "themeImage": "data:image/png;base64,iVBORw0KGgo="
            }
            """.trimIndent(),
        )
        val item = ModelJson.decodeFromJsonElement<CommunityItem>(rawItem)
        assertEquals("theme", item.kind)
        assertNotNull(item.theme)
        assertNull(item.theme!!.pinnedMode)
        assertEquals(1, item.theme!!.totalContrastIssues)
        assertTrue(item.theme!!.css)
        assertEquals("data:image/png;base64,iVBORw0KGgo=", item.themeImage)
        assertEquals("https://cdn.kettu.sh/themes/nord.png", item.theme!!.image?.url)

        val rawListed = KettuJson.parseToJsonElement(
            """
            {
              "state": "listed",
              "listing": {
                "id": "kettu-theme-nord",
                "handle": "arctic",
                "slug": "nord-v2",
                "name": "Nord v2",
                "kind": "theme",
                "description": "Cool arctic palette",
                "version": "2.0.1",
                "theme": {
                  "modes": ["dark"],
                  "parts": ["colors", "backgrounds"],
                  "contrast": { "dark": 3 }
                }
              },
              "themeImage": "data:image/webp;base64,UklGRg=="
            }
            """.trimIndent(),
        )
        val listed = ModelJson.decodeFromJsonElement<CommunityListing>(rawListed)
        assertTrue(listed is CommunityListing.Listed)
        val detail = (listed as CommunityListing.Listed).listing
        assertEquals("data:image/webp;base64,UklGRg==", detail.resolvedThemeImage)
        assertEquals(KettuThemeMode.DARK, detail.theme?.pinnedMode)
        assertEquals(3, detail.theme?.totalContrastIssues)
    }

    @Test
    fun `KettuThemeResolver maps colors, clamped radii, fonts, backgrounds, sounds and ignores desktop parts`() {
        val installed = InstalledTheme(
            id = "obsidian-glow",
            hasCss = true,
            theme = KettuThemeDefinition(
                format = 2,
                name = "Obsidian Glow",
                fonts = KettuThemeFonts(
                    ui = "CustomUI",
                    prose = "WebOnlyWoff2",
                    code = "jetbrains-mono",
                    heading = "system",
                    faces = listOf(
                        KettuThemeFontFace(family = "CustomUI", src = "assets/fonts/ui.ttf"),
                        KettuThemeFontFace(family = "WebOnlyWoff2", src = "assets/fonts/prose.woff2"),
                    ),
                ),
                tokens = mapOf(
                    "radius" to KettuThemeTokenValue.Number(99.0), // clamped to 24 -> scale 2.5
                    "radius-card" to KettuThemeTokenValue.Number(20.0),
                    "button-radius" to KettuThemeTokenValue.Number(-4.0), // clamped to 0
                ),
                backgrounds = mapOf(
                    "window" to KettuThemeBackground(
                        src = "assets/bg/hero.png",
                        fit = KettuThemeBackgroundFit.COVER,
                        opacity = 0.7,
                        blur = 100.0, // clamped to 64
                        overlay = "#000000",
                        overlayOpacity = 0.25,
                    ),
                    "thread" to KettuThemeBackground(
                        src = "assets/bg/loop.mp4", // desktop video -> ignored cleanly
                    ),
                ),
                window = KettuThemeWindowStyle(material = "vibrancy", opacity = 0.8),
                icons = KettuThemeIcons(files = mapOf("kt" to "assets/icons/kt.svg")),
                sounds = mapOf(
                    "turnEnded" to "assets/sounds/done.wav",
                    "approval" to "assets/sounds/bad.exe",
                ),
                dark = KettuThemeVariant(
                    colors = mapOf(
                        "bg-app" to "linear-gradient(180deg, #101520 0%, #202530 100%)",
                        "text-primary" to "#f0f4ff",
                        "attention" to "#ffaa00",
                        "syntax-keyword" to "#7aa2f7",
                        "ansi-red" to "#f7768e",
                    ),
                ),
            ),
        )

        val resolved = KettuThemeResolver.resolve(
            installed = installed,
            mode = KettuThemeMode.LIGHT, // single-mode dark theme pins to dark
            reduceTransparency = false,
            reduceMotion = true,
        )

        assertEquals(KettuThemeMode.DARK, resolved.pinnedMode)
        // Background gradient falls back cleanly to first solid color stop (#101520).
        val bgApp = resolved.colors["bg-app"]
        assertNotNull(bgApp)
        assertEquals(0x10 / 255.0, bgApp!!.r, 1e-3)
        assertEquals(0x15 / 255.0, bgApp.g, 1e-3)
        assertEquals(0x20 / 255.0, bgApp.b, 1e-3)
        // Fallback chain works inside resolver: switch-on -> control-on -> attention.
        assertEquals(resolved.colors["attention"], resolved.colors["switch-on"])
        assertNotNull(resolved.colors["syntax-keyword"])
        assertNotNull(resolved.colors["ansi-red"])

        // Clamped radii.
        assertTrue(resolved.radii.hasCustomRadius)
        assertEquals(20.0, resolved.radii.card, 1e-6)
        assertEquals(0.0, resolved.radii.control, 1e-6)
        assertEquals(24.0, resolved.radii.banner, 1e-6)

        // Fonts: .ttf package font resolves; .woff2 silently falls back to Default; bundled & system resolve.
        assertEquals(KettuResolvedFontChoice.PackageFont("CustomUI", "assets/fonts/ui.ttf"), resolved.fonts.ui)
        assertEquals(KettuResolvedFontChoice.Default, resolved.fonts.prose)
        assertEquals(KettuResolvedFontChoice.BuiltIn("jetbrains-mono"), resolved.fonts.code)
        assertEquals(KettuResolvedFontChoice.System, resolved.fonts.heading)

        // Backgrounds: PNG resolves with clamped blur & staticOnly=true (reduced motion); .mp4 ignored.
        val windowBg = resolved.backgrounds[KettuThemeBackgroundRegion.WINDOW]
        assertNotNull(windowBg)
        assertEquals("assets/bg/hero.png", windowBg!!.assetPath)
        assertEquals(64.0, windowBg.blur, 1e-6)
        assertTrue(windowBg.staticOnly)
        assertNull(resolved.backgrounds[KettuThemeBackgroundRegion.THREAD])

        // Reduced transparency disables image backgrounds cleanly.
        val reducedBg = KettuThemeResolver.resolve(
            installed = installed,
            mode = KettuThemeMode.DARK,
            reduceTransparency = true,
        )
        assertTrue(reducedBg.backgrounds.isEmpty())

        // Playable .wav sound resolves; invalid extension omitted cleanly.
        assertEquals("assets/sounds/done.wav", resolved.sounds[KettuNotificationSoundScenario.TURN_ENDED])
        assertNull(resolved.sounds[KettuNotificationSoundScenario.APPROVAL])
    }

    @Test
    fun `KettuColorModePolicy pins single-mode themes and restores user preference when switching back`() {
        val userPref = KettuColorModePreference.LIGHT

        // Dual-mode or built-in theme honors user's Light preference.
        val dualPolicy = KettuColorModePolicy(userPreference = userPref, pinnedMode = null)
        assertFalse(dualPolicy.isPinned)
        assertFalse(dualPolicy.isDark(systemIsDark = true))

        // Dark-only theme pins to dark while userPreference stays LIGHT.
        val darkPinned = KettuColorModePolicy(userPreference = userPref, pinnedMode = KettuThemeMode.DARK)
        assertTrue(darkPinned.isPinned)
        assertTrue(darkPinned.isDark(systemIsDark = false))

        // Light-only theme pins to light even when user prefers DARK.
        val lightPinned = KettuColorModePolicy(
            userPreference = KettuColorModePreference.DARK,
            pinnedMode = KettuThemeMode.LIGHT,
        )
        assertTrue(lightPinned.isPinned)
        assertFalse(lightPinned.isDark(systemIsDark = true))

        // Switching back to built-in restores user's underlying preference immediately.
        val restored = KettuColorModePolicy(userPreference = userPref, pinnedMode = null)
        assertFalse(restored.isDark(systemIsDark = true))
    }

    @Test
    fun `KettuThemeCache persists selection, snapshot, assets, rejects traversal and detects corruption`(
        @TempDir tempDir: Path,
    ) {
        val cache = KettuThemeCache(tempDir.toFile())
        val theme = InstalledTheme(
            id = "aurora",
            theme = KettuThemeDefinition(
                format = 2,
                name = "Aurora",
                dark = KettuThemeVariant(colors = mapOf("bg-app" to "#101828")),
            ),
            assets = listOf("assets/bg.png"),
        )
        val selection = KettuThemeSelectionRecord(
            selectedId = "aurora",
            sourceHostId = "host-1",
            sourceHostName = "Workstation",
            updatedAt = 1234L,
        )

        cache.saveSelection(selection)
        cache.saveHostThemes(HostThemes(installed = listOf(theme)))
        cache.saveThemeSnapshot(theme)
        val savedAsset = cache.saveAsset(fakePngBytes(), "aurora", "assets/bg.png")
        assertTrue(savedAsset.isFile)

        // Fresh cache instance loads everything cleanly offline.
        val reloaded = KettuThemeCache(tempDir.toFile()).load()
        assertNull(reloaded.cacheError)
        assertEquals("aurora", reloaded.selection.selectedId)
        assertEquals("Workstation", reloaded.selection.sourceHostName)
        assertEquals("Aurora", reloaded.resolvedActiveTheme?.theme?.name)
        assertArrayEquals(fakePngBytes(), cache.assetFile("aurora", "assets/bg.png")?.readBytes())

        // Path traversal is rejected.
        assertThrows(IllegalArgumentException::class.java) {
            cache.saveAsset(byteArrayOf(1, 2, 3), "aurora", "../outside.png")
        }
        assertNull(cache.assetFile("aurora", "../outside.png"))

        // Corrupt snapshot reports cacheError instead of crashing.
        val snapshotFile = File(tempDir.toFile(), "packages/aurora/installed-theme.json")
        snapshotFile.writeText("{corrupt-json", Charsets.UTF_8)
        val corrupted = KettuThemeCache(tempDir.toFile()).load()
        assertNotNull(corrupted.cacheError)

        // Prune and remove clean up cached package folders.
        cache.prunePackages(keeping = emptySet())
        assertFalse(snapshotFile.exists())
    }

    @Test
    fun `KettuThemeCache revision digest and invalidation evict stale assets on version or content update`(
        @TempDir tempDir: Path,
    ) {
        val cache = KettuThemeCache(tempDir.toFile())
        val baseV1 = InstalledTheme(
            id = "paper",
            theme = KettuThemeDefinition(
                format = 2,
                name = "Paper",
                version = "1.0.6",
                backgrounds = mapOf(
                    "window" to KettuThemeBackground(src = "assets/paper-grain-dark.png", opacity = 0.4),
                ),
                dark = KettuThemeVariant(
                    colors = mapOf("bg-app" to "#111111", "text-primary" to "#eeeeee"),
                ),
            ),
            marketplace = ThemeMarketplaceSource(listingId = "listing-paper", version = "1.0.6"),
            assets = listOf("assets/paper-grain-dark.png", "assets/font.ttf"),
        )
        // Reordered colors/assets and equivalent defaults must yield the exact same revision digest.
        val equivalentV1 = baseV1.copy(
            theme = baseV1.theme.copy(
                dark = KettuThemeVariant(
                    colors = mapOf("text-primary" to "#eeeeee", "bg-app" to "#111111"),
                ),
            ),
            hasCss = false,
            assets = listOf("./assets/font.ttf", "assets/paper-grain-dark.png"),
        )
        assertEquals(KettuThemeCache.revisionFor(baseV1), KettuThemeCache.revisionFor(equivalentV1))

        val v2VersionBump = baseV1.copy(
            theme = baseV1.theme.copy(version = "1.0.7"),
        )
        val v2MarketplaceBump = baseV1.copy(
            marketplace = baseV1.marketplace!!.copy(version = "1.0.7"),
        )
        val v2ContentEdit = baseV1.copy(
            theme = baseV1.theme.copy(
                backgrounds = mapOf(
                    "window" to KettuThemeBackground(src = "assets/paper-grain-dark.png", opacity = 0.65),
                ),
            ),
        )
        assertNotEquals(KettuThemeCache.revisionFor(baseV1), KettuThemeCache.revisionFor(v2VersionBump))
        assertNotEquals(KettuThemeCache.revisionFor(baseV1), KettuThemeCache.revisionFor(v2MarketplaceBump))
        assertNotEquals(KettuThemeCache.revisionFor(baseV1), KettuThemeCache.revisionFor(v2ContentEdit))

        val pngV1 = fakePngBytes()
        val pngV2 = fakePngBytes().copyOf().also { it[it.lastIndex] = 0x02 }

        cache.saveThemeSnapshot(baseV1)
        val savedV1 = cache.saveAsset(
            data = pngV1,
            themeId = "paper",
            relativePath = "assets/paper-grain-dark.png",
            revision = KettuThemeCache.revisionFor(baseV1),
        )
        assertTrue(savedV1.isFile)
        assertEquals(KettuThemeCache.revisionFor(baseV1), cache.assetRevision("paper"))

        // Unchanged revision keeps existing cached assets intact.
        assertFalse(cache.invalidateAssetsIfChanged(equivalentV1, previous = baseV1))
        assertArrayEquals(pngV1, cache.assetFile("paper", "assets/paper-grain-dark.png")?.readBytes())

        // Version change invalidates cached assets while leaving the snapshot file intact.
        assertTrue(cache.invalidateAssetsIfChanged(v2VersionBump, previous = baseV1))
        assertNull(cache.assetFile("paper", "assets/paper-grain-dark.png"))
        assertFalse(cache.hasCachedAssets("paper"))
        assertNotNull(cache.loadThemeSnapshot("paper"))

        // Re-saving under the new revision writes to a distinct path so downstream caches reload.
        val savedV2 = cache.saveAsset(
            data = pngV2,
            themeId = "paper",
            relativePath = "assets/paper-grain-dark.png",
            revision = KettuThemeCache.revisionFor(v2VersionBump),
        )
        assertNotEquals(savedV1.absolutePath, savedV2.absolutePath)
        assertArrayEquals(pngV2, cache.assetFile("paper", "assets/paper-grain-dark.png")?.readBytes())

        // Legacy flat `packages/<id>/assets/...` caches remain readable when unchanged and evict on update.
        val legacyDir = File(tempDir.toFile(), "packages/legacy-paper")
        val legacyAsset = File(legacyDir, "assets/paper-grain-dark.png")
        legacyAsset.parentFile.mkdirs()
        legacyAsset.writeBytes(pngV1)
        val legacyV1 = baseV1.copy(id = "legacy-paper")
        val legacyV2 = v2VersionBump.copy(id = "legacy-paper")
        cache.saveThemeSnapshot(legacyV1)

        assertArrayEquals(pngV1, cache.assetFile("legacy-paper", "assets/paper-grain-dark.png")?.readBytes())
        assertFalse(cache.invalidateAssetsIfChanged(legacyV1, previous = legacyV1))
        assertEquals(KettuThemeCache.revisionFor(legacyV1), cache.assetRevision("legacy-paper"))
        assertTrue(legacyAsset.isFile)

        assertTrue(cache.invalidateAssetsIfChanged(legacyV2, previous = legacyV1))
        assertFalse(legacyAsset.exists())
        assertNull(cache.assetFile("legacy-paper", "assets/paper-grain-dark.png"))
    }

    @Test
    fun `HostClient theme RPCs match desktop v0_1_67 wire contracts`() = runTest {
        val pngBase64 = Base64.getEncoder().encodeToString(fakePngBytes())
        val channel = FixtureChannel()
            .respondJson(
                "themes.get",
                """
                {
                  "installed": [
                    {
                      "id": "nord",
                      "theme": {
                        "kettuTheme": 2,
                        "name": "Nord",
                        "dark": { "colors": { "bg-app": "#2e3440" } }
                      },
                      "assets": ["assets/bg.png"]
                    }
                  ],
                  "failed": [],
                  "failedPlugins": []
                }
                """.trimIndent(),
            )
            .respondJson(
                "themes.installMarketplace",
                """{"status":"installed","id":"nord","name":"Nord"}""",
            )
            .respondJson(
                "themes.add",
                """{"status":"conflict","token":"tok-9","name":"Nord","installedName":"Nord Old","file":"nord.zip"}""",
            )
            .respondJson(
                "themes.replace",
                """{"status":"installed","id":"nord","name":"Nord"}""",
            )
            .respondJson(
                "themes.remove",
                """{"ok":true}""",
            )
            .respondJson(
                "themes.asset",
                """{"mimeType":"image/png","dataBase64":"$pngBase64"}""",
            )
            .respondJson(
                "themes.css",
                """"body { color: red; }"""",
            )

        val client = HostClient(channel)

        val themes = client.hostThemes()
        assertEquals(1, themes.installed.size)
        assertEquals("nord", themes.installed.first().id)

        val installed = client.installMarketplaceTheme(listingId = "listing-nord", update = true, use = false)
        assertEquals("installed", installed.status)
        assertEquals("themes.installMarketplace", channel.lastRequest?.method)
        assertEquals("listing-nord", channel.lastRequest?.params?.str("listingId"))
        assertEquals(true, channel.lastRequest?.params?.bool("update"))
        assertNull(channel.lastRequest?.params?.bool("use"))

        client.installMarketplaceTheme(listingId = "listing-nord", update = false, use = true)
        assertEquals(true, channel.lastRequest?.params?.bool("use"))
        assertNull(channel.lastRequest?.params?.bool("update"))

        val zipResp = client.addThemeZip(file = "nord.zip", zipBase64 = "UEsDBBQ=")
        assertEquals("conflict", zipResp.status)
        assertEquals("themes.add", channel.lastRequest?.method)
        assertEquals("nord.zip", channel.lastRequest?.params?.str("file"))
        assertEquals("UEsDBBQ=", channel.lastRequest?.params?.str("zipBase64"))

        client.addTheme(file = "nord.json", text = """{"kettuTheme":1}""")
        assertEquals("""{"kettuTheme":1}""", channel.lastRequest?.params?.str("text"))

        val replaced = client.replaceTheme("tok-9")
        assertEquals("installed", replaced.status)
        assertEquals("tok-9", channel.lastRequest?.params?.str("token"))

        client.removeTheme("nord")
        assertEquals("themes.remove", channel.lastRequest?.method)
        assertEquals("nord", channel.lastRequest?.params?.str("id"))

        val asset = client.themeAsset("nord", "assets/bg.png")
        assertNotNull(asset)
        assertEquals("image/png", asset!!.mimeType)
        assertArrayEquals(fakePngBytes(), asset.decodedBytes())

        val css = client.themeCss("nord")
        assertEquals("body { color: red; }", css)

        // Verify themes.changed event payload decodes into HostThemes cleanly.
        val changedPayload = KettuJson.parseToJsonElement(
            """{"installed":[],"failed":[{"id":"bad","failure":{"code":"invalid","error":{"code":"not-json"}}}],"failedPlugins":[]}""",
        ) as JsonObject
        val decodedEvent = ModelJson.decodeFromJsonElement<HostThemes>(changedPayload)
        assertEquals(1, decodedEvent.failed.size)
        assertEquals("bad", decodedEvent.failed.first().id)
    }

    @Test
    fun `value token spec table aligns to all 121 desktop tokens with legacy names removed`() {
        assertEquals(121, KettuThemeValueTokenSpec.all.size)

        val expectedAdded = listOf(
            "line-height-prose-user",
            "line-height-heading",
            "line-height-title",
            "line-height-tight",
            "letter-spacing-prose",
            "letter-spacing-title",
            "letter-spacing-code",
            "weight-normal",
            "weight-medium",
            "weight-semibold",
            "weight-bold",
            "spacing-scale",
            "row-height",
            "sidebar-row-height",
            "control-height",
            "control-height-sm",
            "control-height-lg",
            "button-height",
            "card-header",
            "top-bar",
            "sheet-gap",
            "composer-min",
        )
        for (key in expectedAdded) {
            assertNotNull(KettuThemeValueTokenSpec.all[key], "Expected value token '$key'")
        }

        val removedLegacy = listOf(
            "letter-spacing-mono",
            "font-weight-body",
            "font-weight-medium",
            "font-weight-semibold",
            "font-weight-heading",
            "density-scale",
            "space-unit",
            "content-max-width",
            "sidebar-width",
            "panel-gap",
        )
        for (key in removedLegacy) {
            assertNull(KettuThemeValueTokenSpec.all[key], "Legacy token '$key' should be removed")
        }

        assertEquals(
            KettuThemeValueTokenSpec.Number(1.25, 2.1, 1.65),
            KettuThemeValueTokenSpec.all["line-height-prose"],
        )
        assertEquals(
            KettuThemeValueTokenSpec.Number(1.2, 2.2, 1.7),
            KettuThemeValueTokenSpec.all["line-height-code"],
        )
        assertEquals(
            KettuThemeValueTokenSpec.Number(-0.04, 0.08, -0.003),
            KettuThemeValueTokenSpec.all["letter-spacing-ui"],
        )
        assertEquals(
            KettuThemeValueTokenSpec.Number(-0.05, 0.08, -0.008),
            KettuThemeValueTokenSpec.all["letter-spacing-heading"],
        )
    }

    @Test
    fun `isSafeSvg performs strict XML and CSS lexical validation and blocks bypasses`() {
        fun safe(svg: String): Boolean = KettuThemePath.isSafeSvg(svg.toByteArray(Charsets.UTF_8))

        // Valid static SVG with <?xml?> PI, comments, W3C namespaces, fragment url(#grad), and safe inline CSS.
        assertTrue(
            safe(
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <!-- Static mark -->
                <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 24 24">
                  <defs>
                    <linearGradient id="grad-1"><stop offset="0%" stop-color="#ff6b35"/></linearGradient>
                    <style>.mark { fill: url(#grad-1); stroke-width: 1.5px; }</style>
                  </defs>
                  <path class="mark" style="opacity: 0.9; fill: url('#grad-1')" d="M0 0h24v24H0z"/>
                  <use xlink:href="#grad-1"/>
                </svg>
                """.trimIndent(),
            ),
        )

        // NUL byte, non-root text, non-xml PI, PI after root, DOCTYPE, ENTITY.
        assertFalse(safe("<svg>\u0000</svg>"))
        assertFalse(safe("junk<svg/>"))
        assertFalse(safe("""<?xml-stylesheet type="text/xsl" href="evil.xsl"?><svg/>"""))
        assertFalse(safe("""<?xml version="1.0"?><svg><?xml version="1.0"?></svg>"""))
        assertFalse(safe("""<!DOCTYPE svg [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><svg>&xxe;</svg>"""))
        assertFalse(safe("""<!ENTITY foo "bar"><svg/>"""))
        assertFalse(safe("""<not-svg/>"""))

        // All 23 forbidden tags blocked (including namespaced variants).
        val forbiddenTags = listOf(
            "script", "foreignObject", "iframe", "object", "embed", "applet", "frame", "frameset",
            "meta", "link", "base", "form", "input", "button", "textarea", "select", "audio",
            "video", "html", "body", "head", "handler", "listener",
        )
        for (tag in forbiddenTags) {
            assertFalse(safe("<svg><$tag/></svg>"), "Tag <$tag> must be rejected")
            assertFalse(safe("<svg><x:$tag/></svg>"), "Namespaced tag <x:$tag> must be rejected")
        }

        // Event handlers, entity-encoded URIs, unsafe href/src, unsafe xmlns, animation attributeName.
        assertFalse(safe("""<svg onload="alert(1)"/>"""))
        assertFalse(safe("""<svg><a href="&#x6a;avascript:alert(1)"/></svg>"""))
        assertFalse(safe("""<svg><a href="java&#10;script:alert(1)"/></svg>"""))
        assertFalse(safe("""<svg><use xlink:href="https://evil.example/sprite.svg#a"/></svg>"""))
        assertFalse(safe("""<svg xmlns:evil="https://evil.example/ns"/>"""))
        assertFalse(safe("""<svg><set attributeName="href" to="https://evil.example/x"/></svg>"""))
        assertFalse(safe("""<svg><set attributeName="&#111;nload" to="x"/></svg>"""))
        assertFalse(safe("""<svg fill="url(https://evil.example/a.png)"/>"""))

        // Inline <style> and style="" attacks: @import, CSS escapes, CDATA, external url(), breakout.
        assertFalse(safe("""<svg><style>@import url("https://evil.example/a.css");</style></svg>"""))
        assertFalse(safe("""<svg><style>@\69 mport "https://evil.example/a.css";</style></svg>"""))
        assertFalse(safe("""<svg><style>&#64;import "https://evil.example/a.css";</style></svg>"""))
        assertFalse(safe("""<svg><style><![CDATA[@import "https://evil.example/a.css";]]></style></svg>"""))
        assertFalse(safe("""<svg><style>path { fill: url(https://evil.example/bg.png); }</style></svg>"""))
        assertFalse(safe("""<svg><style>path { fill: \75 rl(https://evil.example/bg.png); }</style></svg>"""))
        assertFalse(safe("""<svg><style>path { behavior: url(#x); }</style></svg>"""))
        assertFalse(safe("""<svg style="fill: url(https://evil.example/x.png)"/>"""))
        assertFalse(safe("""<svg style="} @import 'https://evil.example/x.css'; {"/>"""))
        assertFalse(safe("""<svg style="} behavior: none; {"/>"""))
        assertFalse(safe("""<svg><style>/* unclosed comment</style></svg>"""))
    }

    @Test
    fun `Format 2 declarative options parse, validate, classify desktop-only, and apply patches in order`() {
        val manifest = """
        {
          "kettuTheme": 2,
          "name": "Catppuccin",
          "version": "2.0.0",
          "backgrounds": {
            "window": { "src": "assets/bg-base.png", "opacity": 0.4, "overlay": "#000000", "overlayOpacity": 0.5 }
          },
          "light": {
            "colors": { "bg-app": "#eff1f5", "text-primary": "#4c4f69", "control-on": "#1e66f5" }
          },
          "dark": {
            "colors": { "bg-app": "#1e1e2e", "text-primary": "#cdd6f4", "control-on": "#89b4fa" }
          },
          "options": [
            {
              "id": "accent",
              "type": "choice",
              "label": { "en": "Accent", "zh-CN": "点缀色" },
              "default": "mauve",
              "choices": [
                {
                  "value": "mauve",
                  "label": { "en": "Mauve", "zh-CN": "藕紫" },
                  "swatch": { "light": "#8839ef", "dark": "#cba6f7" },
                  "patch": {
                    "light": { "colors": { "control-on": "#8839ef" } },
                    "dark": { "colors": { "control-on": "#cba6f7" } }
                  }
                },
                {
                  "value": "peach",
                  "label": { "en": "Peach", "zh-CN": "蜜桃" },
                  "swatch": "#fab387",
                  "patch": {
                    "light": { "colors": { "control-on": "#fe640b" } },
                    "dark": { "colors": { "control-on": "#fab387" } }
                  }
                }
              ]
            },
            {
              "id": "showBg",
              "type": "toggle",
              "label": { "en": "Show texture", "zh-CN": "显示纹理背景" },
              "default": true,
              "whenTrue": {
                "backgrounds": { "window": { "src": "assets/bg-alt.png" } }
              },
              "whenFalse": {
                "backgrounds": { "window": null }
              }
            },
            {
              "id": "dim",
              "type": "range",
              "label": { "en": "Dimming", "zh-CN": "遮罩浓度" },
              "default": 0.5,
              "min": 0,
              "max": 1,
              "step": 0.05,
              "unit": "%",
              "target": "backgrounds.window.overlayOpacity"
            },
            {
              "id": "windowOpacity",
              "type": "range",
              "label": "Window opacity",
              "default": 0.85,
              "min": 0.2,
              "max": 1,
              "target": "window.opacity"
            }
          ]
        }
        """.trimIndent()

        val parsed = KettuThemeManifestParser.parseManifest(manifest)
        assertTrue(parsed is KettuThemeParseResult.Ok, "Expected valid manifest with options: $parsed")
        val ok = (parsed as KettuThemeParseResult.Ok).manifest
        val options = ok.theme.options
        assertNotNull(options)
        assertEquals(4, options!!.size)

        // Localized labels resolve cleanly.
        assertEquals("点缀色", options[0].label.resolve("zh-CN"))
        assertEquals("Accent", options[0].label.resolve("en"))

        // Desktop-only classification hides `window.opacity` on mobile while keeping the other 3.
        assertFalse(options[0].isDesktopOnly)
        assertFalse(options[1].isDesktopOnly)
        assertFalse(options[2].isDesktopOnly)
        assertTrue(options[3].isDesktopOnly)
        assertEquals(3, KettuThemeOptions.mobileVisibleOptions(ok.theme).size)
        assertTrue(KettuThemeOptions.hasDesktopOnlyOptions(ok.theme))

        // Option background asset refs are tracked and included in Android applicable assets.
        assertTrue(ok.assetRefs.any { it.asset == "assets/bg-alt.png" })
        assertTrue("assets/bg-alt.png" in ok.theme.androidApplicableAssetPaths())

        // Serialization round-trip preserves explicit null in `whenFalse.backgrounds.window = null`.
        val encoded = ModelJson.encodeToString(KettuThemeDefinition.serializer(), ok.theme)
        val roundTripped = ModelJson.decodeFromString(KettuThemeDefinition.serializer(), encoded)
        assertEquals(ok.theme, roundTripped)

        // Default values apply choice "mauve" + whenTrue ("assets/bg-alt.png") + dim 0.5.
        val installed = InstalledTheme(id = "catppuccin", theme = roundTripped)
        val resolvedDefault = KettuThemeResolver.resolve(installed, KettuThemeMode.DARK)
        assertEquals(ThemeColorRGBA.parse("#cba6f7"), resolvedDefault.colors["control-on"])
        assertEquals("assets/bg-alt.png", resolvedDefault.backgrounds[KettuThemeBackgroundRegion.WINDOW]?.assetPath)
        assertEquals(0.5, resolvedDefault.backgrounds[KettuThemeBackgroundRegion.WINDOW]?.overlayOpacity ?: -1.0, 1e-6)

        // Overriding accent -> peach, showBg -> false (clears window bg), dim -> 0.8.
        val customValues = mapOf(
            "accent" to KettuThemeOptionValue.Text("peach"),
            "showBg" to KettuThemeOptionValue.Bool(false),
            "dim" to KettuThemeOptionValue.Num(0.8),
        )
        val resolvedCustom = KettuThemeResolver.resolve(installed, KettuThemeMode.DARK, optionValues = customValues)
        assertEquals(ThemeColorRGBA.parse("#fab387"), resolvedCustom.colors["control-on"])
        assertNull(resolvedCustom.backgrounds[KettuThemeBackgroundRegion.WINDOW])

        // Re-enabling showBg with dim = 0.8 updates overlayOpacity cleanly.
        val resolvedDimmed = KettuThemeResolver.resolve(
            installed,
            KettuThemeMode.DARK,
            optionValues = mapOf("dim" to KettuThemeOptionValue.Num(0.8)),
        )
        assertEquals(0.8, resolvedDimmed.backgrounds[KettuThemeBackgroundRegion.WINDOW]?.overlayOpacity ?: -1.0, 1e-6)

        // Rejects more than 8 options.
        val nineOptions = (1..9).joinToString(",") { i ->
            """{"id":"opt$i","type":"toggle","label":"Opt $i","default":false}"""
        }
        val tooMany = KettuThemeManifestParser.parseManifest(
            """{"kettuTheme":2,"name":"TooMany","dark":{"colors":{"bg-app":"#000"}},"options":[$nineOptions]}""",
        )
        assertTrue(tooMany is KettuThemeParseResult.Error)
    }

    @Test
    fun `PluginSetting deserializes both plain strings and localized object maps for title, description, and options`() {
        val localizedJson = """
        {
          "key": "region",
          "type": "select",
          "title": { "en": "Region", "zh-CN": "区域" },
          "description": { "en": "Pick nearest endpoint", "zh-CN": "选择最近的接入区域" },
          "default": "us",
          "required": true,
          "options": [
            { "value": "us", "title": { "en": "United States", "zh-CN": "美国" } },
            { "value": "eu", "title": "Europe", "titles": { "zh-CN": "欧洲" } }
          ]
        }
        """.trimIndent()

        val setting = ModelJson.decodeFromString(PluginSetting.serializer(), localizedJson)
        assertEquals("region", setting.key)
        assertEquals("Region", setting.shownTitle("en"))
        assertEquals("区域", setting.shownTitle("zh-CN"))
        assertEquals("Pick nearest endpoint", setting.shownDescription("en"))
        assertEquals("选择最近的接入区域", setting.shownDescription("zh-CN"))
        assertEquals("United States", setting.options!![0].shownTitle("en"))
        assertEquals("美国", setting.options!![0].shownTitle("zh-CN"))
        assertEquals("Europe", setting.options!![1].shownTitle("en"))
        assertEquals("欧洲", setting.options!![1].shownTitle("zh-CN"))

        // Plain string format continues to deserialize identically.
        val plainJson = """
        {
          "key": "token",
          "type": "secret",
          "title": "API Token",
          "description": "Personal token"
        }
        """.trimIndent()
        val plain = ModelJson.decodeFromString(PluginSetting.serializer(), plainJson)
        assertEquals("API Token", plain.shownTitle("zh-CN"))
        assertEquals("Personal token", plain.shownDescription("en"))
    }
}
