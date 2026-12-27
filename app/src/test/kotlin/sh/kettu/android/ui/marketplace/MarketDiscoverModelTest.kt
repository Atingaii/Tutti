package cn.sparkon.tutti.ui.marketplace

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.CatalogSection
import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketLocales
import sh.kettu.kit.model.MarketLocalizedText
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.McpSpec

class MarketDiscoverModelTest {

    private fun communityItem(
        id: String,
        kind: String,
        name: String,
        slug: String = id,
        handle: String = "alice",
        description: String = "",
        visibility: ListingVisibility = ListingVisibility.EVERYONE,
        official: Boolean? = null,
        installs: Int? = null,
        category: String? = null,
        tags: List<String>? = null,
        locales: MarketLocales? = null,
    ): CommunityItem = CommunityItem(
        id = id,
        handle = handle,
        slug = slug,
        name = name,
        kind = kind,
        description = description,
        visibility = visibility,
        official = official,
        installs = installs,
        category = category,
        tags = tags,
        locales = locales,
    )

    @Test
    fun buildDiscoverHomeSections_addsYoursSectionAndDeduplicatesOverlap() {
        val publicSkill = communityItem(
            id = "pub-skill-1",
            kind = "skill",
            name = "Public Skill",
            handle = "bob",
            installs = 42,
        )
        val privateSkill = communityItem(
            id = "priv-skill-1",
            kind = "skill",
            name = "Internal Deploy",
            handle = "alice",
            visibility = ListingVisibility.ONLY_ME,
            installs = 7,
        )
        val privateWorkflow = communityItem(
            id = "priv-wf-1",
            kind = "workflow",
            name = "Release Pipeline",
            handle = "alice",
            visibility = ListingVisibility.ONLY_ME,
        )
        val privateMcp = communityItem(
            id = "priv-mcp-1",
            kind = "mcp-server",
            name = "Corp Wiki MCP",
            handle = "alice",
            visibility = ListingVisibility.ONLY_ME,
        )
        val privatePlugin = communityItem(
            id = "priv-plugin-1",
            kind = "agent-plugin",
            name = "Private Helper",
            handle = "alice",
            visibility = ListingVisibility.ONLY_ME,
        )

        val sections = buildDiscoverHomeSections(
            locale = "en",
            catalog = null,
            skillsCatalog = null,
            // Include privateSkill in both lists to verify it is deduplicated into Yours only.
            communityItems = listOf(publicSkill, privateSkill),
            communityInstalled = null,
            settings = MarketSettings(),
            installedPlugins = emptyList(),
            workflows = emptyList(),
            communityYours = listOf(privateSkill, privateWorkflow, privateMcp, privatePlugin),
            previewLimit = 3,
        )

        val communitySection = sections.firstOrNull { it.id == DiscoverSectionId.FromTheCommunity }
        assertNotNull(communitySection)
        assertEquals(listOf("community:pub-skill-1"), communitySection!!.allItems.map { it.key })

        val yoursSection = sections.firstOrNull { it.id == DiscoverSectionId.Yours }
        assertNotNull(yoursSection)
        assertEquals(4, yoursSection!!.totalCount)
        assertEquals(3, yoursSection.previewItems.size)
        assertEquals(4, yoursSection.allItems.size)
        assertTrue(yoursSection.showSeeAll)
        assertTrue(yoursSection.allItems.all { it.isPrivate })
        // Private listings never show public install counters.
        assertTrue(yoursSection.allItems.all { it.communityInstalls == null })
    }

    @Test
    fun buildDiscoverHomeSections_omitsYoursSectionWhenEmpty() {
        val publicItem = communityItem(id = "pub-1", kind = "workflow", name = "Public Flow")
        val sections = buildDiscoverHomeSections(
            locale = "en",
            catalog = null,
            skillsCatalog = null,
            communityItems = listOf(publicItem),
            communityInstalled = null,
            settings = MarketSettings(),
            installedPlugins = emptyList(),
            workflows = emptyList(),
            communityYours = emptyList(),
        )
        assertNull(sections.firstOrNull { it.id == DiscoverSectionId.Yours })
    }

    @Test
    fun buildDiscoverKindYoursEntries_filtersEachKindAndDeduplicates() {
        val yours = listOf(
            communityItem(id = "p1", kind = "agent-plugin", name = "My Plugin", visibility = ListingVisibility.ONLY_ME),
            communityItem(id = "p2", kind = "plugin", name = "Legacy Plugin", visibility = ListingVisibility.ONLY_ME),
            communityItem(id = "s1", kind = "skill", name = "My Skill", visibility = ListingVisibility.ONLY_ME),
            communityItem(id = "s1", kind = "skill", name = "My Skill Dup", visibility = ListingVisibility.ONLY_ME),
            communityItem(id = "m1", kind = "mcp-server", name = "My MCP", visibility = ListingVisibility.ONLY_ME),
            communityItem(id = "w1", kind = "workflow", name = "My Workflow", visibility = ListingVisibility.ONLY_ME),
            communityItem(id = "t1", kind = "theme", name = "My Theme", visibility = ListingVisibility.ONLY_ME),
        )

        fun idsFor(kind: DiscoverKindFilter): List<String> = buildDiscoverKindYoursEntries(
            locale = "en",
            kindFilter = kind,
            communityYours = yours,
            communityInstalled = null,
            settings = MarketSettings(),
            installedPlugins = emptyList(),
            workflows = emptyList(),
        ).map { it.itemId }

        assertEquals(listOf("p1", "p2"), idsFor(DiscoverKindFilter.Plugins))
        assertEquals(listOf("s1"), idsFor(DiscoverKindFilter.Skills))
        assertEquals(listOf("m1"), idsFor(DiscoverKindFilter.Mcp))
        assertEquals(listOf("w1"), idsFor(DiscoverKindFilter.Workflows))
        assertEquals(listOf("t1"), idsFor(DiscoverKindFilter.Themes))
    }

    @Test
    fun buildDiscoverSearchResult_mergesYoursDeduplicatesMatchesLocalizedFieldsAndCountsKinds() {
        val privateSkill = communityItem(
            id = "priv-sk-1",
            kind = "skill",
            name = "Release Helper",
            slug = "corp-release",
            description = "Automates internal builds",
            visibility = ListingVisibility.ONLY_ME,
            locales = MarketLocales.Texts(
                mapOf(
                    "zh-CN" to MarketLocalizedText(
                        name = "内部发布助手",
                        description = "一键打包并校验签名",
                    ),
                ),
            ),
        )
        val privateWorkflow = communityItem(
            id = "priv-wf-1",
            kind = "workflow",
            name = "QA Signoff",
            description = "Internal release checklist",
            visibility = ListingVisibility.ONLY_ME,
            tags = listOf("release", "qa"),
        )
        val publicSkill = communityItem(
            id = "pub-sk-1",
            kind = "skill",
            name = "Release Notes",
            description = "Generate public changelogs",
            visibility = ListingVisibility.EVERYONE,
        )

        // Search English keyword hitting both private items (including duplicate in communityItems) + public item.
        val enResult = buildDiscoverSearchResult(
            locale = "en",
            query = "release",
            activeFilter = DiscoverKindFilter.All,
            catalog = null,
            searchResults = null,
            skillsCatalog = null,
            communityItems = listOf(privateSkill, publicSkill),
            communityYours = listOf(privateSkill, privateWorkflow),
            communityInstalled = null,
            settings = MarketSettings(),
            installedPlugins = emptyList(),
            workflows = emptyList(),
        )
        assertEquals(listOf("community:priv-sk-1", "community:priv-wf-1", "community:pub-sk-1"), enResult.items.map { it.key })
        assertTrue(enResult.items[0].isPrivate)
        assertTrue(enResult.items[1].isPrivate)
        assertFalse(enResult.items[2].isPrivate)
        assertEquals(3, enResult.countsByKind[DiscoverKindFilter.All])
        assertEquals(2, enResult.countsByKind[DiscoverKindFilter.Skills])
        assertEquals(1, enResult.countsByKind[DiscoverKindFilter.Workflows])
        assertEquals(0, enResult.countsByKind[DiscoverKindFilter.Mcp])

        // Filter to Workflows only: countsByKind stays global across kinds, items filtered to Workflows.
        val wfOnly = buildDiscoverSearchResult(
            locale = "en",
            query = "release",
            activeFilter = DiscoverKindFilter.Workflows,
            catalog = null,
            searchResults = null,
            skillsCatalog = null,
            communityItems = listOf(publicSkill),
            communityYours = listOf(privateSkill, privateWorkflow),
            communityInstalled = null,
            settings = MarketSettings(),
            installedPlugins = emptyList(),
            workflows = emptyList(),
        )
        assertEquals(listOf("community:priv-wf-1"), wfOnly.items.map { it.key })
        assertEquals(3, wfOnly.countsByKind[DiscoverKindFilter.All])
        assertEquals(1, wfOnly.countsByKind[DiscoverKindFilter.Workflows])

        // Localized Chinese title/description hits even when UI locale is English.
        val zhQueryResult = buildDiscoverSearchResult(
            locale = "en",
            query = "签名",
            activeFilter = DiscoverKindFilter.All,
            catalog = null,
            searchResults = null,
            skillsCatalog = null,
            communityItems = listOf(publicSkill),
            communityYours = listOf(privateSkill, privateWorkflow),
            communityInstalled = null,
            settings = MarketSettings(),
            installedPlugins = emptyList(),
            workflows = emptyList(),
        )
        assertEquals(listOf("community:priv-sk-1"), zhQueryResult.items.map { it.key })
        assertEquals(1, zhQueryResult.countsByKind[DiscoverKindFilter.Skills])
    }

    @Test
    fun marketRouteCache_seedFromCatalogCachesYoursItems() {
        val privateItem = communityItem(
            id = "cache-priv-1",
            kind = "workflow",
            name = "Private Cache Flow",
            visibility = ListingVisibility.ONLY_ME,
        )
        MarketRouteCache.seedFromCatalog(
            hostId = "host-test-yours",
            catalog = null,
            searchResults = null,
            skillsCatalog = null,
            communityList = emptyList(),
            communityYours = listOf(privateItem),
        )
        val cached = MarketRouteCache.getCommunity("host-test-yours", "cache-priv-1")
        assertNotNull(cached)
        assertEquals("Private Cache Flow", cached!!.name)
        assertEquals(ListingVisibility.ONLY_ME, cached.visibility)
    }

    private fun server(id: String) =
        CatalogServer(id = id, title = id, publisher = "Acme", spec = McpSpec(buildJsonObject { put("command", id) }))

    private fun home(vararg groups: CatalogSection) = buildDiscoverHomeSections(
        locale = "en",
        catalog = MarketCatalog(sections = groups.toList()),
        skillsCatalog = null,
        communityItems = listOf(communityItem(id = "c1", kind = "skill", name = "Notes")),
        communityInstalled = null,
        settings = MarketSettings(),
        installedPlugins = emptyList(),
        workflows = emptyList(),
        communityYours = listOf(communityItem(id = "y1", kind = "skill", name = "Mine")),
    )

    @Test
    fun buildDiscoverHomeSections_putsGroupsItDoesNotKnowIntoMoreAtTheEnd() {
        val sections = home(
            CatalogSection("development", listOf(server("git"), server("both"))),
            CatalogSection("cloud", listOf(server("vercel"), server("cloudflare"), server("both"))),
            CatalogSection("search", listOf(server("web"), server("vercel"))),
            CatalogSection("later", listOf(server("new"))),
        )
        assertEquals(
            listOf(
                DiscoverSectionId.Development,
                DiscoverSectionId.FromTheCommunity,
                DiscoverSectionId.Yours,
                DiscoverSectionId.More,
            ),
            sections.map { it.id },
        )
        val more = sections.last()
        assertEquals(listOf("vercel", "cloudflare", "web", "new"), more.allItems.map { it.itemId })
        assertEquals(4, more.totalCount)
        assertEquals(3, more.previewItems.size)
        assertTrue(more.showSeeAll)
    }

    @Test
    fun buildDiscoverHomeSections_hasNoMoreWhenEveryGroupIsKnown() {
        val sections = home(
            CatalogSection("featured", listOf(server("star"))),
            CatalogSection("design", listOf(server("figma"))),
        )
        assertFalse(sections.any { it.id == DiscoverSectionId.More })
    }
}
