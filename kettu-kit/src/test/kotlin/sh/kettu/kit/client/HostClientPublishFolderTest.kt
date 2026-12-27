package sh.kettu.kit.client

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.PublishVisibility

class HostClientPublishFolderTest {

    private fun listingResponse(visibility: String): String =
        """
        {
          "id": "lst-demo-1",
          "handle": "kettu-labs",
          "slug": "my-skill",
          "name": "My Skill",
          "kind": "skill",
          "description": "Helpful skill",
          "visibility": "$visibility",
          "versions": [],
          "installs": { "total": 0, "week": 0, "days": [] }
        }
        """.trimIndent()

    @Test
    fun `PublishVisibility only defines public and private matching desktop market publishFolder`() {
        assertEquals(
            listOf("public", "private"),
            PublishVisibility.entries.map { it.rawValue },
        )
        assertFalse(PublishVisibility.entries.any { it.rawValue == ListingVisibility.UNLISTED.rawValue })
        assertEquals(ListingVisibility.EVERYONE, PublishVisibility.EVERYONE.toListingVisibility())
        assertEquals(ListingVisibility.ONLY_ME, PublishVisibility.ONLY_ME.toListingVisibility())
    }

    @Test
    fun `PublishVisibility fromListingVisibility preserves private and normalizes unlisted and null to public`() {
        assertEquals(PublishVisibility.EVERYONE, PublishVisibility.fromListingVisibility(ListingVisibility.EVERYONE))
        assertEquals(PublishVisibility.ONLY_ME, PublishVisibility.fromListingVisibility(ListingVisibility.ONLY_ME))
        assertEquals(PublishVisibility.EVERYONE, PublishVisibility.fromListingVisibility(ListingVisibility.UNLISTED))
        assertEquals(PublishVisibility.EVERYONE, PublishVisibility.fromListingVisibility(null))
    }

    @Test
    fun `publishFolder sends public or private visibility and omits visibility key when null`() = runTest {
        val channel = FixtureChannel()
            .handle("market.publishFolder") { params ->
                val rawVisibility = params["visibility"]
                if (rawVisibility != null) {
                    val vis = (rawVisibility as? JsonPrimitive)?.takeIf { it.isString }?.content
                    if (vis != "public" && vis != "private") {
                        throw HostRpcException("invalid_params", "visibility must be public or private")
                    }
                }
                val vis = params.str("visibility") ?: "unlisted"
                sh.kettu.kit.core.KettuJson.parseToJsonElement(listingResponse(vis))
            }
        val client = HostClient(channel)

        val pub = client.publishFolder(
            path = "/Users/dev/skills/my-skill",
            visibility = PublishVisibility.EVERYONE,
            notes = "Initial release",
            handle = "kettu-labs",
        )
        assertEquals("market.publishFolder", channel.lastRequest?.method)
        assertEquals("public", channel.lastRequest?.params?.str("visibility"))
        assertEquals("Initial release", channel.lastRequest?.params?.str("notes"))
        assertEquals("kettu-labs", channel.lastRequest?.params?.str("handle"))
        assertEquals(ListingVisibility.EVERYONE, pub.listing.visibility)

        val priv = client.publishFolder(
            path = "/Users/dev/skills/my-skill",
            draftId = "draft-1",
            visibility = PublishVisibility.ONLY_ME,
        )
        assertEquals("draft-1", channel.lastRequest?.params?.str("draftId"))
        assertEquals("private", channel.lastRequest?.params?.str("visibility"))
        assertEquals(ListingVisibility.ONLY_ME, priv.listing.visibility)

        val omitted = client.publishFolder(
            path = "/Users/dev/skills/my-skill",
            visibility = null,
            notes = "Bug fix update",
        )
        assertFalse("visibility" in channel.lastRequest!!.params)
        assertEquals("Bug fix update", channel.lastRequest?.params?.str("notes"))
        assertEquals(ListingVisibility.UNLISTED, omitted.listing.visibility)
    }

    @Test
    fun `demo fixture market publishFolder enforces desktop visibility validation`() = runTest {
        val channel = FixtureChannel.demo()
        val client = HostClient(channel)

        val publicRes = client.publishFolder(
            path = "/Users/dev/.kettu/workflows/worktree-cleanup.yaml",
            visibility = PublishVisibility.EVERYONE,
        )
        assertEquals(ListingVisibility.EVERYONE, publicRes.listing.visibility)

        val privateRes = client.publishFolder(
            path = "/Users/dev/.kettu/workflows/worktree-cleanup.yaml",
            visibility = PublishVisibility.ONLY_ME,
        )
        assertEquals(ListingVisibility.ONLY_ME, privateRes.listing.visibility)

        val omittedRes = client.publishFolder(
            path = "/Users/dev/.kettu/workflows/worktree-cleanup.yaml",
            visibility = null,
        )
        assertEquals(ListingVisibility.EVERYONE, omittedRes.listing.visibility)

        val err = assertThrows(HostRpcException::class.java) {
            kotlinx.coroutines.runBlocking {
                channel.request(
                    "market.publishFolder",
                    buildJsonObject {
                        put("path", "/Users/dev/.kettu/workflows/worktree-cleanup.yaml")
                        put("visibility", "unlisted")
                    },
                )
            }
        }
        assertEquals("invalid_params", err.code)
        assertTrue(err.message.contains("public or private"))
    }
}
