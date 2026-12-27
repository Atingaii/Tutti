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
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost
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
    fun `a pack avatar is asked for again when its file changes or the computer comes online`() {
        val offline = botAvatarLoadKey("bot-1", pack("idle-1.svg"), online = false)
        val online = botAvatarLoadKey("bot-1", pack("idle-1.svg"), online = true)
        assertEquals("idle-1.svg", online?.file)
        assertNotEquals(offline, online)
        assertNotEquals(online, botAvatarLoadKey("bot-1", pack("idle-2.svg"), online = true))
        assertNull(botAvatarLoadKey("bot-1", BotAvatar.Unknown(jsonObj("kind" to "later")), online = true))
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
}
