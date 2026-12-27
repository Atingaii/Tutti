package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.security.MessageDigest
import java.util.Base64

class BotAvatarCacheTest {
    private fun regularFileCount(folder: File): Int {
        if (!folder.exists()) return 0
        return folder.walkTopDown().count { it.isFile }
    }

    private fun populatedCache(folder: File, files: List<String>): DeviceCache {
        val cache = DeviceCache(folder = folder, delayMillis = 10L)
        for (file in files) {
            cache.saveAvatar("picture".toByteArray(), file = file, botId = "bot", hostId = "mac")
        }
        cache.flushNow()
        return cache
    }

    @Test
    fun `a changed avatar leaves only the files it uses`(@TempDir folder: File) {
        val cache = populatedCache(folder, listOf("avatar-idle.webp", "avatar-working.webp"))
        try {
            assertEquals(2, regularFileCount(folder))
            assertArrayEquals("picture".toByteArray(), cache.avatar("avatar-idle.webp", "bot", "mac"))

            cache.removeAvatars(botId = "bot", hostId = "other")
            cache.removeAvatars(botId = "bot", hostId = "mac", except = setOf("avatar-idle.webp"))
            cache.flushNow()
            assertEquals(1, regularFileCount(folder))
            assertArrayEquals("picture".toByteArray(), cache.avatar("avatar-idle.webp", "bot", "mac"))
            assertNull(cache.avatar("avatar-working.webp", "bot", "mac"))

            cache.removeAvatars(botId = "bot", hostId = "mac")
            cache.flushNow()
            assertEquals(0, regularFileCount(folder))
        } finally {
            cache.close()
        }
    }

    @Test
    fun `removing the host removes its pictures`(@TempDir folder: File) {
        val cache = populatedCache(folder, listOf("avatar.png"))
        try {
            assertEquals(1, regularFileCount(folder))
            assertTrue(cache.size() > 0L)
            cache.remove("mac")
            assertEquals(0, regularFileCount(folder))
            assertNull(cache.avatar("avatar.png", "bot", "mac"))
            assertEquals(0L, cache.size())
        } finally {
            cache.close()
        }
    }

    @Test
    fun `clearing all cache removes every host's pictures`(@TempDir folder: File) {
        val cache = populatedCache(folder, listOf("avatar.png"))
        try {
            cache.saveAvatar("other".toByteArray(), file = "avatar.png", botId = "bot-2", hostId = "linux")
            cache.flushNow()
            assertEquals(2, regularFileCount(folder))
            cache.removeAll()
            assertEquals(0, regularFileCount(folder))
        } finally {
            cache.close()
        }
    }

    @Test
    fun `only a name with the contents digest is never out of date`() {
        assertTrue(BotAvatar.isNamedByContent("avatar.0123456789ab.png"))
        assertTrue(BotAvatar.isNamedByContent("avatar-needs_you.abcdef012345.svg"))
        assertTrue(BotAvatar.isNamedByContent("avatar.ABCDEF012345.webp"))
        for (file in listOf("avatar.png", "avatar-idle.webp", "avatar.v2.png", "avatar.0123456789xy.png", "")) {
            assertFalse(BotAvatar.isNamedByContent(file), "expected fixed name for '$file'")
        }
    }

    @Test
    fun `another picture is not kept under a name with a digest`() {
        val data = "picture".toByteArray()
        val digest = MessageDigest.getInstance("SHA-256").digest(data)
            .take(6).joinToString("") { "%02x".format(it) }
        assertEquals("2cea274d0bed", digest)
        assertTrue(BotAvatar.isContent(data, "avatar.2cea274d0bed.png"))
        assertFalse(BotAvatar.isContent("other".toByteArray(), "avatar.2cea274d0bed.png"))
        assertTrue(BotAvatar.isContent("other".toByteArray(), "avatar.png"))
    }

    @Test
    fun `decodeDataUrlBytes validates image data urls and rejects corrupt payloads`() {
        val raw = byteArrayOf(1, 2, 3, 4)
        val b64 = Base64.getEncoder().encodeToString(raw)
        assertArrayEquals(raw, BotAvatar.decodeDataUrlBytes("data:image/png;base64,$b64"))
        assertArrayEquals(raw, BotAvatar.decodeDataUrlBytes("data:image/svg+xml;base64,$b64"))
        assertNull(BotAvatar.decodeDataUrlBytes("data:text/html;base64,$b64"))
        assertNull(BotAvatar.decodeDataUrlBytes("data:image/png;base64,!!!not-base64!!!"))
        assertNull(BotAvatar.decodeDataUrlBytes("data:image/png;base64,"))
        assertNull(BotAvatar.decodeDataUrlBytes("not a data url"))
    }

    @Test
    fun `corrupt or empty avatar files on disk return null safely`(@TempDir folder: File) {
        val cache = DeviceCache(folder = folder, delayMillis = 10L)
        try {
            val hostDir = File(folder, DeviceCache.hashId("mac"))
            val botDir = File(File(hostDir, "avatars"), DeviceCache.hashId("bot"))
            botDir.mkdirs()

            // Empty file
            val emptyFile = File(botDir, DeviceCache.hashId("empty.png"))
            emptyFile.writeBytes(ByteArray(0))
            assertNull(cache.avatar("empty.png", "bot", "mac"))

            // Directory where a file is expected
            val dirAtTarget = File(botDir, DeviceCache.hashId("dir.png"))
            dirAtTarget.mkdirs()
            assertNull(cache.avatar("dir.png", "bot", "mac"))
        } finally {
            cache.close()
        }
    }
}
