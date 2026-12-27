package sh.kettu.kit.model

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson
import java.util.Base64

class ProjectIconTest {

    private val samplePngFile = "0123456789abcdef.png"
    private val sampleWebpFile = "0123456789abcdef0123456789abcdef.webp"
    private val sampleSvgFile = "a".repeat(64) + ".svg"
    private val samplePngDataUrl = "data:image/png;base64,iVBORw0KGgo="
    private val sampleWebpDataUrl = "data:image/webp;base64,UklGRh4AAABXRUJQVlA4"
    private val sampleSvgDataUrl =
        "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(
            """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/></svg>"""
                .toByteArray(Charsets.UTF_8),
        )

    @Test
    fun `validate accepts valid image icons and rejects color, bad filenames, bad MIME, and oversize dataUrls`() {
        assertEquals(
            ProjectIconValidation.Valid(ProjectIcon.Image(samplePngFile, null)),
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", samplePngFile)
            }),
        )
        assertEquals(
            ProjectIconValidation.Valid(ProjectIcon.Image(sampleWebpFile, sampleWebpDataUrl)),
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", sampleWebpFile)
                put("dataUrl", sampleWebpDataUrl)
            }),
        )
        assertEquals(
            ProjectIconValidation.Valid(ProjectIcon.Image(sampleSvgFile, sampleSvgDataUrl)),
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", sampleSvgFile)
                put("dataUrl", sampleSvgDataUrl)
            }),
        )
        // Desktop allows empty filename on upload when a valid dataUrl is supplied.
        assertEquals(
            ProjectIconValidation.Valid(ProjectIcon.Image("", samplePngDataUrl)),
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", "")
                put("dataUrl", samplePngDataUrl)
            }),
        )

        // Empty filename without dataUrl must fail.
        assertTrue(
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", "")
            }) is ProjectIconValidation.Invalid,
        )

        // Color field is forbidden on image icons.
        val withColor = ProjectIcon.validate(buildJsonObject {
            put("kind", "image")
            put("value", samplePngFile)
            put("color", "blue")
        })
        assertTrue(withColor is ProjectIconValidation.Invalid)

        // Reject unsafe / malformed filenames.
        val badFilenames = listOf(
            "../secret.png",
            "/etc/passwd",
            "nested/0123456789abcdef.png",
            "ABCDEF0123456789.png",
            "0123456789abcde.png",
            "a".repeat(65) + ".png",
            "0123456789abcdef.ico",
            "0123456789abcdef.jpg",
            "logo.png",
            samplePngDataUrl,
        )
        for (bad in badFilenames) {
            assertFalse(ProjectIcon.isValidImageFile(bad), "Expected invalid filename: $bad")
            assertTrue(
                ProjectIcon.validate(buildJsonObject {
                    put("kind", "image")
                    put("value", bad)
                }) is ProjectIconValidation.Invalid,
                "Expected validate() failure for filename: $bad",
            )
        }

        // Reject unsupported MIME types, invalid base64, and non-string dataUrls.
        val badDataUrls = listOf(
            "data:image/jpeg;base64,/9j/4AAQ",
            "data:text/html;base64,PHNjcmlwdD48L3NjcmlwdD4=",
            "data:image/png;base64,",
            "data:image/png;base64,not-valid-base64!",
            "data:image/png;base64,abc",
            "https://example.com/icon.png",
        )
        for (bad in badDataUrls) {
            assertFalse(ProjectIcon.isValidImageDataUrl(bad), "Expected invalid dataUrl: $bad")
            assertTrue(
                ProjectIcon.validate(buildJsonObject {
                    put("kind", "image")
                    put("value", samplePngFile)
                    put("dataUrl", bad)
                }) is ProjectIconValidation.Invalid,
                "Expected validate() failure for dataUrl: $bad",
            )
        }

        // Exact raw-byte boundary checks: <= 32 KiB for PNG/WebP, <= 16 KiB for SVG.
        val maxPng = "data:image/png;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_IMAGE_MAX_BYTES))
        val overPng = "data:image/png;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_IMAGE_MAX_BYTES + 1))
        val maxWebp = "data:image/webp;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_IMAGE_MAX_BYTES))
        val overWebp = "data:image/webp;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_IMAGE_MAX_BYTES + 1))
        val maxSvg = "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_SVG_MAX_BYTES))
        val overSvg = "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_SVG_MAX_BYTES + 1))

        assertTrue(ProjectIcon.isValidImageDataUrl(maxPng))
        assertFalse(ProjectIcon.isValidImageDataUrl(overPng))
        assertTrue(ProjectIcon.isValidImageDataUrl(maxWebp))
        assertFalse(ProjectIcon.isValidImageDataUrl(overWebp))
        assertTrue(ProjectIcon.isValidImageDataUrl(maxSvg))
        assertFalse(ProjectIcon.isValidImageDataUrl(overSvg))
        assertTrue(
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", "")
                put("dataUrl", overPng)
            }) is ProjectIconValidation.Invalid,
        )
        assertTrue(
            ProjectIcon.validate(buildJsonObject {
                put("kind", "image")
                put("value", "")
                put("dataUrl", overSvg)
            }) is ProjectIconValidation.Invalid,
        )
    }

    @Test
    fun `parse preserves valid image icons, strips invalid dataUrl gracefully, and drops invalid filenames`() {
        assertEquals(
            ProjectIcon.Image(samplePngFile, samplePngDataUrl),
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", samplePngFile)
                put("dataUrl", samplePngDataUrl)
            }),
        )

        // Omitted or null dataUrl still preserves ProjectIcon.Image.
        assertEquals(
            ProjectIcon.Image(samplePngFile, null),
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", samplePngFile)
            }),
        )
        assertEquals(
            ProjectIcon.Image(samplePngFile, null),
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", samplePngFile)
                put("dataUrl", JsonNull)
            }),
        )

        // Invalid or oversized dataUrl is stripped gracefully while keeping ProjectIcon.Image.
        val overSvg = "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(ByteArray(PROJECT_ICON_SVG_MAX_BYTES + 1))
        assertEquals(
            ProjectIcon.Image(sampleSvgFile, null),
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", sampleSvgFile)
                put("dataUrl", overSvg)
            }),
        )
        assertEquals(
            ProjectIcon.Image(samplePngFile, null),
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", samplePngFile)
                put("dataUrl", "data:image/jpeg;base64,/9j/4AAQ")
                put("color", "red")
            }),
        )

        // Invalid filename drops the whole icon cleanly to null.
        assertNull(
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", "../escape.png")
                put("dataUrl", samplePngDataUrl)
            }),
        )
        assertNull(
            ProjectIcon.parse(buildJsonObject {
                put("kind", "image")
                put("value", "")
                put("dataUrl", samplePngDataUrl)
            }),
        )
    }

    @Test
    fun `toWireJson, withoutDataUrl, equalsNormalized, and Project JSON round-trip stay canonical`() {
        val hydrated = ProjectIcon.Image(samplePngFile, samplePngDataUrl)
        val bare = ProjectIcon.Image(samplePngFile, null)

        val hydratedWire = hydrated.toWireJson()
        assertEquals(JsonPrimitive("image"), hydratedWire["kind"])
        assertEquals(JsonPrimitive(samplePngFile), hydratedWire["value"])
        assertEquals(JsonPrimitive(samplePngDataUrl), hydratedWire["dataUrl"])

        val bareWire = bare.toWireJson()
        assertEquals(JsonPrimitive("image"), bareWire["kind"])
        assertEquals(JsonPrimitive(samplePngFile), bareWire["value"])
        assertFalse(bareWire.containsKey("dataUrl"))

        assertEquals(bare, hydrated.withoutDataUrl())
        assertEquals(bare, bare.withoutDataUrl())

        assertTrue(ProjectIcon.equalsNormalized(hydrated, ProjectIcon.Image(samplePngFile, samplePngDataUrl)))
        assertTrue(ProjectIcon.equalsNormalized(bare, ProjectIcon.Image(samplePngFile, null)))
        assertTrue(ProjectIcon.equalsNormalized(bare, ProjectIcon.Image(samplePngFile, "")))
        assertFalse(ProjectIcon.equalsNormalized(hydrated, bare))
        assertFalse(ProjectIcon.equalsNormalized(hydrated, ProjectIcon.Image(sampleWebpFile, samplePngDataUrl)))
        assertFalse(ProjectIcon.equalsNormalized(hydrated, null))
        assertFalse(ProjectIcon.equalsNormalized(hydrated, ProjectIcon.Icon(ProjectIconName.Folder)))
        assertFalse(ProjectIcon.equalsNormalized(hydrated, ProjectIcon.Emoji("🚀")))

        // ProjectSerializer round-trip preserves hydrated image icons for offline DeviceCache.
        val project = Project(path = "/work/demo", name = "demo", icon = hydrated)
        val encoded = KettuJson.encodeToString(project)
        val decoded = KettuJson.decodeFromString<Project>(encoded)
        assertEquals(hydrated, decoded.icon)

        val bareProject = Project(path = "/work/demo", name = "demo", icon = bare)
        val decodedBare = KettuJson.decodeFromString<Project>(KettuJson.encodeToString(bareProject))
        assertEquals(bare, decodedBare.icon)
    }

    @Test
    fun `inspectRasterImage verifies PNG and WebP magic bytes and enforces 64px bounds`() {
        val png64 = makePngHeaderBytes(64, 32)
        val pngInfo = ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Png, png64)
        assertEquals(ProjectIconRasterInfo(ProjectIconImageMimeType.Png, 64, 32), pngInfo)

        // Oversized or zero-dimension PNG must fail.
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Png, makePngHeaderBytes(65, 64)))
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Png, makePngHeaderBytes(64, 65)))
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Png, makePngHeaderBytes(0, 16)))

        // MIME mismatch (PNG bytes declared as WebP) must fail.
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, png64))

        // WebP VP8 (lossy), VP8L (lossless), and VP8X (extended) within 64px.
        val vp8 = makeWebpVp8HeaderBytes(48, 64)
        assertEquals(
            ProjectIconRasterInfo(ProjectIconImageMimeType.Webp, 48, 64),
            ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, vp8),
        )
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, makeWebpVp8HeaderBytes(65, 32)))
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Png, vp8))

        val vp8l = makeWebpVp8lHeaderBytes(32, 64)
        assertEquals(
            ProjectIconRasterInfo(ProjectIconImageMimeType.Webp, 32, 64),
            ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, vp8l),
        )
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, makeWebpVp8lHeaderBytes(64, 65)))

        val vp8x = makeWebpVp8xHeaderBytes(64, 64)
        assertEquals(
            ProjectIconRasterInfo(ProjectIconImageMimeType.Webp, 64, 64),
            ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, vp8x),
        )
        assertNull(ProjectIcon.inspectRasterImage(ProjectIconImageMimeType.Webp, makeWebpVp8xHeaderBytes(128, 64)))

        // SVG is not a raster image.
        assertNotNull(ProjectIcon.parseImageDataUrl(sampleSvgDataUrl))
        assertNull(
            ProjectIcon.inspectRasterImage(
                ProjectIconImageMimeType.Svg,
                "<svg/>".toByteArray(Charsets.UTF_8),
            ),
        )
    }

    private fun makePngHeaderBytes(width: Int, height: Int): ByteArray {
        val out = ByteArray(24)
        val sig = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        sig.copyInto(out, 0)
        out[11] = 13 // IHDR length
        "IHDR".toByteArray(Charsets.US_ASCII).copyInto(out, 12)
        out[16] = ((width ushr 24) and 0xFF).toByte()
        out[17] = ((width ushr 16) and 0xFF).toByte()
        out[18] = ((width ushr 8) and 0xFF).toByte()
        out[19] = (width and 0xFF).toByte()
        out[20] = ((height ushr 24) and 0xFF).toByte()
        out[21] = ((height ushr 16) and 0xFF).toByte()
        out[22] = ((height ushr 8) and 0xFF).toByte()
        out[23] = (height and 0xFF).toByte()
        return out
    }

    private fun makeWebpVp8HeaderBytes(width: Int, height: Int): ByteArray {
        val out = ByteArray(30)
        "RIFF".toByteArray(Charsets.US_ASCII).copyInto(out, 0)
        "WEBP".toByteArray(Charsets.US_ASCII).copyInto(out, 8)
        "VP8 ".toByteArray(Charsets.US_ASCII).copyInto(out, 12)
        out[23] = 0x9D.toByte()
        out[24] = 0x01
        out[25] = 0x2A
        out[26] = (width and 0xFF).toByte()
        out[27] = ((width ushr 8) and 0x3F).toByte()
        out[28] = (height and 0xFF).toByte()
        out[29] = ((height ushr 8) and 0x3F).toByte()
        return out
    }

    private fun makeWebpVp8lHeaderBytes(width: Int, height: Int): ByteArray {
        val out = ByteArray(30)
        "RIFF".toByteArray(Charsets.US_ASCII).copyInto(out, 0)
        "WEBP".toByteArray(Charsets.US_ASCII).copyInto(out, 8)
        "VP8L".toByteArray(Charsets.US_ASCII).copyInto(out, 12)
        out[20] = 0x2F
        val w = width - 1
        val h = height - 1
        val bits = (w and 0x3FFF) or ((h and 0x3FFF) shl 14)
        out[21] = (bits and 0xFF).toByte()
        out[22] = ((bits ushr 8) and 0xFF).toByte()
        out[23] = ((bits ushr 16) and 0xFF).toByte()
        out[24] = ((bits ushr 24) and 0xFF).toByte()
        return out
    }

    private fun makeWebpVp8xHeaderBytes(width: Int, height: Int): ByteArray {
        val out = ByteArray(30)
        "RIFF".toByteArray(Charsets.US_ASCII).copyInto(out, 0)
        "WEBP".toByteArray(Charsets.US_ASCII).copyInto(out, 8)
        "VP8X".toByteArray(Charsets.US_ASCII).copyInto(out, 12)
        val w = width - 1
        val h = height - 1
        out[24] = (w and 0xFF).toByte()
        out[25] = ((w ushr 8) and 0xFF).toByte()
        out[26] = ((w ushr 16) and 0xFF).toByte()
        out[27] = (h and 0xFF).toByte()
        out[28] = ((h ushr 8) and 0xFF).toByte()
        out[29] = ((h ushr 16) and 0xFF).toByte()
        return out
    }
}
