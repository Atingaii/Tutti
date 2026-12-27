package cn.sparkon.tutti.ui.marketplace

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.checkFolder
import sh.kettu.kit.client.publishFolder
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.MarketPublishEntry
import sh.kettu.kit.model.PublishVisibility

class MarketPublishWizardVisibilityTest {

    private fun sampleAsk(
        listingId: String? = null,
        visibility: ListingVisibility = ListingVisibility.EVERYONE,
    ): MarketPublishEntry = MarketPublishEntry(
        id = "folder",
        action = MarketPublishEntry.Action.PUBLISH,
        item = MarketPublishEntry.Item(
            name = "Release Helper",
            slug = "release-helper",
            kind = "skill",
            description = "Automates release checklists",
        ),
        listingId = listingId,
        version = if (listingId == null) "1.0.0" else "1.0.1",
        visibility = visibility,
        folder = "/Users/dev/skills/release-helper",
    )

    @Test
    fun `publish-folder wizard only offers Everyone and Only you and excludes unlisted`() {
        assertEquals(
            listOf(PublishVisibility.EVERYONE, PublishVisibility.ONLY_ME),
            PUBLISH_FOLDER_VISIBILITY_OPTIONS,
        )
        assertEquals(
            listOf("public", "private"),
            PUBLISH_FOLDER_VISIBILITY_OPTIONS.map { it.rawValue },
        )
        assertTrue(PUBLISH_FOLDER_VISIBILITY_OPTIONS.none { it.rawValue == ListingVisibility.UNLISTED.rawValue })

        for (option in PUBLISH_FOLDER_VISIBILITY_OPTIONS) {
            assertTrue(publishFolderVisibilityTitle(option).isNotBlank())
            assertTrue(publishFolderVisibilitySubtitle(option).isNotBlank())
        }
    }

    @Test
    fun `first publish shows visibility picker, normalizes ask visibility, and submits chosen visibility`() {
        val publicAsk = sampleAsk(listingId = null, visibility = ListingVisibility.EVERYONE)
        assertTrue(isFirstPublish(publicAsk))
        assertTrue(shouldShowPublishVisibilityPicker(publicAsk))
        assertEquals(PublishVisibility.EVERYONE, initialPublishFolderVisibility(publicAsk))
        assertEquals(PublishVisibility.EVERYONE, publishFolderSubmitVisibility(publicAsk, PublishVisibility.EVERYONE))
        assertEquals(PublishVisibility.ONLY_ME, publishFolderSubmitVisibility(publicAsk, PublishVisibility.ONLY_ME))

        val privateDraftAsk = sampleAsk(listingId = null, visibility = ListingVisibility.ONLY_ME)
        assertTrue(shouldShowPublishVisibilityPicker(privateDraftAsk))
        assertEquals(PublishVisibility.ONLY_ME, initialPublishFolderVisibility(privateDraftAsk))
        assertEquals(PublishVisibility.ONLY_ME, publishFolderSubmitVisibility(privateDraftAsk, PublishVisibility.ONLY_ME))

        // Defensive guard: even if checkFolder ever yields UNLISTED on a first publish, wizard normalizes to public.
        val unexpectedUnlistedAsk = sampleAsk(listingId = null, visibility = ListingVisibility.UNLISTED)
        assertEquals(PublishVisibility.EVERYONE, initialPublishFolderVisibility(unexpectedUnlistedAsk))
        assertEquals(
            PublishVisibility.EVERYONE,
            publishFolderSubmitVisibility(unexpectedUnlistedAsk, initialPublishFolderVisibility(unexpectedUnlistedAsk)),
        )
    }

    @Test
    fun `new version of an existing listing hides visibility picker and omits visibility even when unlisted`() {
        val existingUnlisted = sampleAsk(listingId = "lst-123", visibility = ListingVisibility.UNLISTED)
        assertFalse(isFirstPublish(existingUnlisted))
        assertFalse(shouldShowPublishVisibilityPicker(existingUnlisted))
        assertNull(publishFolderSubmitVisibility(existingUnlisted, PublishVisibility.EVERYONE))
        assertNull(publishFolderSubmitVisibility(existingUnlisted, PublishVisibility.ONLY_ME))

        val existingPublic = sampleAsk(listingId = "lst-123", visibility = ListingVisibility.EVERYONE)
        assertFalse(shouldShowPublishVisibilityPicker(existingPublic))
        assertNull(publishFolderSubmitVisibility(existingPublic, PublishVisibility.EVERYONE))

        val existingPrivate = sampleAsk(listingId = "lst-123", visibility = ListingVisibility.ONLY_ME)
        assertFalse(shouldShowPublishVisibilityPicker(existingPrivate))
        assertNull(publishFolderSubmitVisibility(existingPrivate, PublishVisibility.ONLY_ME))

        assertFalse(isFirstPublish(null))
        assertFalse(shouldShowPublishVisibilityPicker(null))
        assertNull(publishFolderSubmitVisibility(null, PublishVisibility.EVERYONE))
    }

    @Test
    fun `review notice matches selected visibility on first publish and listing visibility on new version`() {
        val firstAsk = sampleAsk(listingId = null, visibility = ListingVisibility.EVERYONE)
        assertTrue(shouldShowPublishReviewNotice(firstAsk, PublishVisibility.EVERYONE))
        assertFalse(shouldShowPublishReviewNotice(firstAsk, PublishVisibility.ONLY_ME))

        val existingPublic = sampleAsk(listingId = "lst-1", visibility = ListingVisibility.EVERYONE)
        assertTrue(shouldShowPublishReviewNotice(existingPublic, PublishVisibility.ONLY_ME))

        val existingPrivate = sampleAsk(listingId = "lst-2", visibility = ListingVisibility.ONLY_ME)
        assertFalse(shouldShowPublishReviewNotice(existingPrivate, PublishVisibility.EVERYONE))

        val existingUnlisted = sampleAsk(listingId = "lst-3", visibility = ListingVisibility.UNLISTED)
        assertFalse(shouldShowPublishReviewNotice(existingUnlisted, PublishVisibility.EVERYONE))

        assertFalse(shouldShowPublishReviewNotice(null, PublishVisibility.EVERYONE))
    }

    @Test
    fun `checkFolder to publishFolder flow satisfies desktop visibility validation for first publish and unlisted update`() = runTest {
        var checkResponseListingId: String? = null
        var checkResponseVisibility = "public"

        val channel = FixtureChannel()
            .handle("market.checkFolder") { params ->
                buildJsonObject {
                    put("problems", kotlinx.serialization.json.JsonArray(emptyList()))
                    put(
                        "ask",
                        buildJsonObject {
                            put("action", "publish")
                            checkResponseListingId?.let { put("listingId", it) }
                            put("version", if (checkResponseListingId == null) "1.0.0" else "1.0.1")
                            put("visibility", checkResponseVisibility)
                            put("folder", params.str("path").orEmpty())
                            put(
                                "item",
                                buildJsonObject {
                                    put("slug", "release-helper")
                                    put("name", "Release Helper")
                                    put("kind", "skill")
                                    put("description", "Automates release checklists")
                                },
                            )
                        },
                    )
                }
            }
            .handle("market.publishFolder") { params ->
                // Exact desktop validate.ts rule for market.publishFolder:
                val rawVisibility = params["visibility"]
                if (rawVisibility != null) {
                    val vis = (rawVisibility as? JsonPrimitive)?.takeIf { it.isString }?.content
                    if (vis != "public" && vis != "private") {
                        throw HostRpcException("invalid_params", "visibility must be public or private")
                    }
                }
                val resultVisibility = params.str("visibility") ?: checkResponseVisibility
                KettuJson.parseToJsonElement(
                    """
                    {
                      "id": "${checkResponseListingId ?: "lst-new-1"}",
                      "handle": "kettu-labs",
                      "slug": "release-helper",
                      "name": "Release Helper",
                      "kind": "skill",
                      "description": "Automates release checklists",
                      "visibility": "$resultVisibility",
                      "versions": [],
                      "installs": { "total": 0, "week": 0, "days": [] }
                    }
                    """.trimIndent(),
                )
            }

        val client = HostClient(channel)

        // 1. First publish: check -> pick private -> submit sends "private" and succeeds.
        val freshPlan = client.checkFolder("/Users/dev/skills/release-helper")
        val initialFreshVis = initialPublishFolderVisibility(freshPlan.ask)
        assertEquals(PublishVisibility.EVERYONE, initialFreshVis)
        assertTrue(shouldShowPublishVisibilityPicker(freshPlan.ask))

        val freshResult = client.publishFolder(
            path = freshPlan.ask!!.folder,
            visibility = publishFolderSubmitVisibility(freshPlan.ask, PublishVisibility.ONLY_ME),
        )
        assertEquals("private", channel.lastRequest?.params?.str("visibility"))
        assertEquals(ListingVisibility.ONLY_ME, freshResult.listing.visibility)

        // 2. New version of an existing UNLISTED listing: check returns "unlisted" -> wizard hides picker
        // and omits visibility so desktop accepts the update and preserves "unlisted".
        checkResponseListingId = "lst-existing-unlisted"
        checkResponseVisibility = "unlisted"
        val updatePlan = client.checkFolder("/Users/dev/skills/release-helper")
        assertEquals(ListingVisibility.UNLISTED, updatePlan.ask?.visibility)
        assertFalse(shouldShowPublishVisibilityPicker(updatePlan.ask))

        val adoptedUpdateVis = initialPublishFolderVisibility(updatePlan.ask)
        val submitUpdateVis = publishFolderSubmitVisibility(updatePlan.ask, adoptedUpdateVis)
        assertNull(submitUpdateVis)

        val updateResult = client.publishFolder(
            path = updatePlan.ask!!.folder,
            visibility = submitUpdateVis,
            notes = "Fix edge case",
        )
        assertFalse("visibility" in channel.lastRequest!!.params)
        assertEquals(ListingVisibility.UNLISTED, updateResult.listing.visibility)
    }
}
