package cn.sparkon.tutti.ui.bots

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.ui.common.ProjectIconSvgParser
import cn.sparkon.tutti.ui.common.SvgTransform
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.CachedLists
import sh.kettu.kit.model.DeviceCache
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost
import kotlinx.coroutines.flow.MutableSharedFlow
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import java.util.Base64

class BotAvatarImageTest {
    private fun pack(file: String) = BotAvatar.Pack(jsonObj("kind" to "pack", "file" to file))

    private fun svgUrl(svg: String) =
        "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(svg.toByteArray())

    private class AvatarChannel : HostChannel {
        var reads = 0
        var failing = false
        override val events: Flow<HostEvent> = emptyFlow()

        override suspend fun request(method: String, params: JsonObject): JsonElement? {
            if (method != "bots.readAvatar") return JsonArray(emptyList())
            reads += 1
            yield()
            if (failing) throw HostRpcException("internal", "busy")
            return jsonObj("dataUrl" to "data:image/png;base64,AAA$reads")
        }
    }

    @Test
    fun `a pack avatar is asked for again when its file, version, or connection changes`() {
        val offline = botAvatarLoadKey("bot-1", pack("idle-1.svg"), onlineEpoch = null)
        val firstOnline = botAvatarLoadKey("bot-1", pack("idle-1.svg"), onlineEpoch = 1L)
        val secondOnline = botAvatarLoadKey("bot-1", pack("idle-1.svg"), onlineEpoch = 2L)
        assertEquals("idle-1.svg", firstOnline?.file)
        assertNotEquals(offline, firstOnline)
        assertNotEquals(firstOnline, secondOnline)
        assertNotEquals(firstOnline, botAvatarLoadKey("bot-1", pack("idle-2.svg"), onlineEpoch = 1L))
        assertNotEquals(firstOnline, botAvatarLoadKey("bot-1", pack("idle-1.svg"), onlineEpoch = 1L, version = 1))
        assertNull(botAvatarLoadKey("bot-1", BotAvatar.Unknown(jsonObj("kind" to "later")), onlineEpoch = 1L))
    }

    @Test
    fun `an avatar is read once per file, and later when the computer was offline or failed`() = runBlocking {
        val channel = AvatarChannel()
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32)),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
            assertNull(host.loadBotAvatarDataUrl("bot-1", "a.svg"))
            assertEquals(0, channel.reads)

            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            channel.failing = true
            assertNull(host.loadBotAvatarDataUrl("bot-1", "a.svg"))
            channel.failing = false

            val first = List(3) { async { host.loadBotAvatarDataUrl("bot-1", "a.svg") } }.awaitAll()
            assertEquals(1, first.toSet().size)
            assertEquals(2, channel.reads)
            assertEquals(first.first(), host.cachedBotAvatarDataUrl("bot-1", "a.svg"))

            assertNotEquals(first.first(), host.loadBotAvatarDataUrl("bot-1", "b.svg"))
            assertEquals(3, channel.reads)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `an SVG avatar with a mask is read, larger than a project icon may be`() {
        val filler = "<path d=\"M0 0L1 1\"/>".repeat(1_000)
        val svg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 380 380">
              <mask id="m"><rect width="360" height="360" fill="#fff"/></mask>
              <g mask="url(#m)"><circle cx="9" cy="9" r="4"/>$filler</g>
            </svg>
        """.trimIndent()
        val source = botAvatarSource(svgUrl(svg)) as BotAvatarSource.Svg
        assertEquals("mask", source.document.byId["m"]?.tag)
        assertEquals("rect", source.document.byId["m"]?.children?.single()?.tag)
        assertNull(ProjectIconSvgParser.parse(svg.toByteArray()))
        // A mask alone draws nothing.
        assertNull(botAvatarSource(svgUrl("<svg><mask id=\"m\"><rect width=\"9\" height=\"9\"/></mask></svg>")))
    }

    @Test
    fun `an SVG avatar that runs or fetches something is refused or loses the reference`() {
        val refused = listOf(
            "<svg><script>alert(1)</script><circle r=\"4\"/></svg>",
            "<svg><foreignObject><iframe src=\"https://example.com\"/></foreignObject><circle r=\"4\"/></svg>",
            "<!DOCTYPE svg [<!ENTITY x SYSTEM \"file:///etc/hosts\">]><svg><circle r=\"4\"/></svg>",
            "<svg><circle r=\"4\"/>${" ".repeat(BOT_AVATAR_SVG_MAX_BYTES)}</svg>",
        )
        for (svg in refused) assertNull(botAvatarSource(svgUrl(svg)), svg.take(80))

        val source = botAvatarSource(
            svgUrl(
                """<svg><image href="https://example.com/a.png"/><use href="https://example.com/a.svg#x"/>
                <rect id="r" width="9" height="9" onload="go()" fill="url(https://example.com/p.svg#p)" mask="url(https://example.com/m.svg#m)"/></svg>""",
            ),
        ) as BotAvatarSource.Svg
        assertEquals(setOf("id", "width", "height"), source.document.byId["r"]?.attrs?.keys)
        assertTrue("https://" !in source.document.root.toString())
    }

    @Test
    fun `a raster avatar keeps its bytes and other data is refused`() {
        val raster = botAvatarSource("data:image/webp;base64,AAEC") as BotAvatarSource.Raster
        assertArrayEquals(byteArrayOf(0, 1, 2), raster.bytes)
        assertNull(botAvatarSource("data:text/html;base64,AAEC"))
        assertNull(botAvatarSource("https://example.com/a.png"))
    }

    @Test
    fun `transform-origin moves the centre of a transform`() {
        assertEquals(
            listOf(SvgTransform.Translate(64f, 54f), SvgTransform.Scale(2f, 2f), SvgTransform.Translate(-64f, -54f)),
            ProjectIconSvgParser.parseNodeTransforms(mapOf("transform" to "scale(2)", "transform-origin" to "64 54")),
        )
    }

    private fun digestOf(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .take(6).joinToString("") { "%02x".format(it) }

    private fun pngUrl(bytes: ByteArray): String =
        "data:image/png;base64," + Base64.getEncoder().encodeToString(bytes)

    @Test
    fun `a content-named avatar survives a cold start offline and is never read again`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bot-avatar-content").toFile()
        val cache = DeviceCache(folder = dir, delayMillis = 10L)
        val payload = "picture-bytes-v1".toByteArray()
        val file = "avatar.${digestOf(payload)}.png"
        val dataUrl = pngUrl(payload)
        val channel = object : HostChannel {
            var reads = 0
            override val events: Flow<HostEvent> = emptyFlow()
            override suspend fun request(method: String, params: JsonObject): JsonElement? {
                if (method != "bots.readAvatar") return JsonArray(emptyList())
                reads += 1
                return jsonObj("dataUrl" to dataUrl)
            }
        }
        val known = KnownHost(name = "Studio", publicKey = ByteArray(32))
        try {
            val firstLaunch = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                firstLaunch.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(dataUrl, firstLaunch.loadBotAvatarDataUrl("bot-1", file))
                assertEquals(1, channel.reads)
            } finally {
                firstLaunch.stop()
            }
            cache.flushNow()

            // Cold start with a fresh HostModel while offline: picture is available immediately.
            val coldStart = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                assertEquals(dataUrl, coldStart.cachedBotAvatarDataUrl("bot-1", file))
                assertEquals(dataUrl, coldStart.loadBotAvatarDataUrl("bot-1", file))
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(dataUrl, coldStart.loadBotAvatarDataUrl("bot-1", file))
                // Reconnecting again must still never re-read a content-named file.
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(dataUrl, coldStart.loadBotAvatarDataUrl("bot-1", file))
                assertEquals(1, channel.reads)
            } finally {
                coldStart.stop()
            }
        } finally {
            cache.close()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `a fixed-name avatar shows from disk offline and is read again once per connection`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bot-avatar-fixed").toFile()
        val cache = DeviceCache(folder = dir, delayMillis = 10L)
        val urlV1 = pngUrl("fixed-v1".toByteArray())
        val urlV2 = pngUrl("fixed-v2".toByteArray())
        val urlV3 = pngUrl("fixed-v3".toByteArray())
        var currentUrl = urlV1
        val channel = object : HostChannel {
            var reads = 0
            override val events: Flow<HostEvent> = emptyFlow()
            override suspend fun request(method: String, params: JsonObject): JsonElement? {
                if (method != "bots.readAvatar") return JsonArray(emptyList())
                reads += 1
                return jsonObj("dataUrl" to currentUrl)
            }
        }
        val known = KnownHost(name = "Studio", publicKey = ByteArray(32))
        try {
            val firstLaunch = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                firstLaunch.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(urlV1, firstLaunch.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(1, channel.reads)
            } finally {
                firstLaunch.stop()
            }
            cache.flushNow()

            // Cold start offline: shows v1 from disk without any network call.
            currentUrl = urlV2
            val coldStart = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                assertEquals(urlV1, coldStart.cachedBotAvatarDataUrl("bot-1", "avatar.png"))
                assertNull(coldStart.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(1, channel.reads)

                // Connection 1: re-reads once and updates memory + disk, then stays cached.
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(urlV2, coldStart.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(urlV2, coldStart.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(2, channel.reads)

                // Connection 2: marked stale on reconnect and re-read once.
                currentUrl = urlV3
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(urlV2, coldStart.cachedBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(urlV3, coldStart.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(urlV3, coldStart.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(3, channel.reads)
            } finally {
                coldStart.stop()
            }
        } finally {
            cache.close()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `a read crossing a change is not stored under a content-named file`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bot-avatar-mismatch").toFile()
        val cache = DeviceCache(folder = dir, delayMillis = 10L)
        val pictureA = "picture-A".toByteArray()
        val pictureB = "picture-B".toByteArray()
        val fileA = "avatar.${digestOf(pictureA)}.png"
        val urlA = pngUrl(pictureA)
        val urlB = pngUrl(pictureB)
        var currentUrl = urlB
        val channel = object : HostChannel {
            var reads = 0
            override val events: Flow<HostEvent> = emptyFlow()
            override suspend fun request(method: String, params: JsonObject): JsonElement? {
                if (method != "bots.readAvatar") return JsonArray(emptyList())
                reads += 1
                return jsonObj("dataUrl" to currentUrl)
            }
        }
        val known = KnownHost(name = "Studio", publicKey = ByteArray(32))
        try {
            val host = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                // Host returned B while we asked for A's content-named file: show it, never keep it under A.
                assertEquals(urlB, host.loadBotAvatarDataUrl("bot-1", fileA))
                cache.flushNow()
                assertNull(host.cachedBotAvatarDataUrl("bot-1", fileA))
                assertNull(cache.avatar(fileA, "bot-1", known.id))

                // Once the matching picture is returned, it is kept in memory and on disk.
                currentUrl = urlA
                assertEquals(urlA, host.loadBotAvatarDataUrl("bot-1", fileA))
                cache.flushNow()
                assertEquals(urlA, host.cachedBotAvatarDataUrl("bot-1", fileA))
                assertEquals(urlA, cache.avatar(fileA, "bot-1", known.id)?.toString(Charsets.UTF_8))
                assertEquals(2, channel.reads)
            } finally {
                host.stop()
            }
        } finally {
            cache.close()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `when a Bot avatar changes, fixed-name keeps old picture until refreshed and old files are pruned`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bot-avatar-change").toFile()
        val cache = DeviceCache(folder = dir, delayMillis = 10L)
        val oldBytes = "old-picture".toByteArray()
        val newBytes = "new-picture".toByteArray()
        val oldUrl = pngUrl(oldBytes)
        val newUrl = pngUrl(newBytes)
        val oldContentFile = "avatar.${digestOf(oldBytes)}.png"
        val newContentFile = "avatar.${digestOf(newBytes)}.png"
        var responseUrl = oldUrl
        val eventFlow = MutableSharedFlow<HostEvent>(extraBufferCapacity = 16)
        val channel = object : HostChannel {
            var reads = 0
            override val events: Flow<HostEvent> = eventFlow
            override suspend fun request(method: String, params: JsonObject): JsonElement? = when (method) {
                "bots.readAvatar" -> {
                    reads += 1
                    jsonObj("dataUrl" to responseUrl)
                }
                "bots.uploadAvatar" -> jsonObj(
                    "id" to "bot-fixed",
                    "name" to "Fixed",
                    "handle" to "fixed",
                    "updatedAt" to 2.0,
                    "avatar" to jsonObj("kind" to "image", "file" to "avatar.png"),
                )
                else -> JsonArray(emptyList())
            }
        }
        val known = KnownHost(name = "Studio", publicKey = ByteArray(32))
        try {
            val host = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))

                // 1) Fixed-name avatar uploaded again: old picture stays cached while marked stale + version bumped.
                assertEquals(oldUrl, host.loadBotAvatarDataUrl("bot-fixed", "avatar.png"))
                val versionBefore = host.botAvatarVersion("bot-fixed")
                responseUrl = newUrl
                assertTrue(host.uploadBotAvatar("bot-fixed", "image/png", "AAAA").isSuccess)
                assertEquals(oldUrl, host.cachedBotAvatarDataUrl("bot-fixed", "avatar.png"))
                assertTrue(host.botAvatarVersion("bot-fixed") > versionBefore)
                assertEquals(newUrl, host.loadBotAvatarDataUrl("bot-fixed", "avatar.png"))
                assertEquals(2, channel.reads)

                // 2) Content-named avatar receives a BotChanged event with a new file: old disk file is removed.
                responseUrl = oldUrl
                eventFlow.tryEmit(
                    HostEvent(
                        name = "bot.changed",
                        payload = jsonObj(
                            "bot" to jsonObj(
                                "id" to "bot-hash",
                                "name" to "Hash",
                                "handle" to "hash",
                                "updatedAt" to 1.0,
                                "avatar" to jsonObj("kind" to "image", "file" to oldContentFile),
                            ),
                        ),
                    ),
                )
                assertEquals(oldUrl, host.loadBotAvatarDataUrl("bot-hash", oldContentFile))
                cache.flushNow()
                assertEquals(oldUrl, cache.avatar(oldContentFile, "bot-hash", known.id)?.toString(Charsets.UTF_8))

                // Unrelated Bot update with the same content-named file keeps cache untouched.
                val hashVersionBefore = host.botAvatarVersion("bot-hash")
                eventFlow.tryEmit(
                    HostEvent(
                        name = "bot.changed",
                        payload = jsonObj(
                            "bot" to jsonObj(
                                "id" to "bot-hash",
                                "name" to "Hash Renamed",
                                "handle" to "hash",
                                "updatedAt" to 2.0,
                                "avatar" to jsonObj("kind" to "image", "file" to oldContentFile),
                            ),
                        ),
                    ),
                )
                assertEquals(hashVersionBefore, host.botAvatarVersion("bot-hash"))

                // Changing to a new content-named file prunes the old file from disk.
                eventFlow.tryEmit(
                    HostEvent(
                        name = "bot.changed",
                        payload = jsonObj(
                            "bot" to jsonObj(
                                "id" to "bot-hash",
                                "name" to "Hash Renamed",
                                "handle" to "hash",
                                "updatedAt" to 3.0,
                                "avatar" to jsonObj("kind" to "image", "file" to newContentFile),
                            ),
                        ),
                    ),
                )
                cache.flushNow()
                assertNull(cache.avatar(oldContentFile, "bot-hash", known.id))
            } finally {
                host.stop()
            }
        } finally {
            cache.close()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `forgetting a computer removes its saved avatar files`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bot-avatar-forget").toFile()
        val cache = DeviceCache(folder = dir, delayMillis = 10L)
        val payload = "forget-me".toByteArray()
        val file = "avatar.${digestOf(payload)}.png"
        val url = pngUrl(payload)
        val channel = object : HostChannel {
            override val events: Flow<HostEvent> = emptyFlow()
            override suspend fun request(method: String, params: JsonObject): JsonElement? =
                if (method == "bots.readAvatar") jsonObj("dataUrl" to url) else JsonArray(emptyList())
        }
        val known = KnownHost(name = "Studio", publicKey = ByteArray(32))
        try {
            val host = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(url, host.loadBotAvatarDataUrl("bot-1", file))
                cache.flushNow()
                assertEquals(url, cache.avatar(file, "bot-1", known.id)?.toString(Charsets.UTF_8))

                host.handleChannelMessage(ChannelMessage.Closing(ClosingReason.REMOVED))
                assertNull(host.cachedBotAvatarDataUrl("bot-1", file))
                assertNull(cache.avatar(file, "bot-1", known.id))
            } finally {
                host.stop()
            }
        } finally {
            cache.close()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `corrupted saved lists and avatar files do not crash cold start and heal when online`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bot-avatar-corrupt").toFile()
        val cache = DeviceCache(folder = dir, delayMillis = 10L)
        val payload = "healthy-picture".toByteArray()
        val contentFile = "avatar.${digestOf(payload)}.png"
        val healthyUrl = pngUrl(payload)
        val channel = object : HostChannel {
            var reads = 0
            override val events: Flow<HostEvent> = emptyFlow()
            override suspend fun request(method: String, params: JsonObject): JsonElement? {
                if (method != "bots.readAvatar") return JsonArray(emptyList())
                reads += 1
                return jsonObj("dataUrl" to healthyUrl)
            }
        }
        val known = KnownHost(name = "Studio", publicKey = ByteArray(32))
        try {
            // Write valid lists.json first, then corrupt it and store corrupted avatar files on disk.
            cache.save(CachedLists(savedAt = 1L), known.id)
            cache.saveAvatar(pngUrl("tampered".toByteArray()).toByteArray(Charsets.UTF_8), contentFile, "bot-1", known.id)
            cache.saveAvatar(byteArrayOf(0, -1, 42, 13), "avatar.png", "bot-1", known.id)
            cache.flushNow()
            dir.walkTopDown().single { it.isFile && it.name == "lists.json" }
                .writeText("{not valid json", Charsets.UTF_8)

            val coldStart = HostModel(known, channel, deviceCache = cache, dispatcher = Dispatchers.Unconfined)
            try {
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
                // Startup does not throw; corrupt avatar files are ignored.
                assertNull(coldStart.cachedBotAvatarDataUrl("bot-1", contentFile))
                assertNull(coldStart.cachedBotAvatarDataUrl("bot-1", "avatar.png"))

                // Once online, both heal from the computer and overwrite the corrupted copies.
                coldStart.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
                assertEquals(healthyUrl, coldStart.loadBotAvatarDataUrl("bot-1", contentFile))
                assertEquals(healthyUrl, coldStart.loadBotAvatarDataUrl("bot-1", "avatar.png"))
                assertEquals(2, channel.reads)
                cache.flushNow()
                assertEquals(healthyUrl, cache.avatar(contentFile, "bot-1", known.id)?.toString(Charsets.UTF_8))
                assertEquals(healthyUrl, cache.avatar("avatar.png", "bot-1", known.id)?.toString(Charsets.UTF_8))
            } finally {
                coldStart.stop()
            }
        } finally {
            cache.close()
            dir.deleteRecursively()
        }
    }
}
