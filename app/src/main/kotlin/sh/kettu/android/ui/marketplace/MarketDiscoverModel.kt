package cn.sparkon.tutti.ui.marketplace

import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CatalogSkill
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketLocales
import sh.kettu.kit.model.MarketPublished
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.VersionStatus
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.WorkflowOrigin
import sh.kettu.kit.model.fingerprint
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/** Discover space kind filter chips. */
internal enum class DiscoverKindFilter { All, Plugins, Skills, Mcp, Workflows, Themes }

/** Semantic use-case section identifiers shown on Discover home. */
internal enum class DiscoverSectionId {
    Featured,
    Development,
    Design,
    DocumentsAndData,
    BotsAndAlerts,
    FromTheCommunity,
    Yours,

    /** Servers of catalog groups this version has no section for. */
    More,
}

/** Local installation match resolved for any Discover item. */
internal sealed interface DiscoverInstalledMatch {
    data class Plugin(val plugin: InstalledKettuPlugin) : DiscoverInstalledMatch
    data class Server(val server: MarketServer) : DiscoverInstalledMatch
    data class Skill(val skillId: String, val version: String?) : DiscoverInstalledMatch
    data class Workflow(val workflow: WorkflowEntry) : DiscoverInstalledMatch
    data class Theme(val theme: InstalledTheme) : DiscoverInstalledMatch
}

/** Source payload backing a unified Discover row or item page. */
internal sealed interface DiscoverPayload {
    data class RegistryServer(val server: CatalogServer) : DiscoverPayload
    data class CatalogSkillPayload(val skill: CatalogSkill) : DiscoverPayload
    data class Community(val item: CommunityItem) : DiscoverPayload
}

/** Unified presentation model for one Discover row. */
internal data class DiscoverEntry(
    val key: String,
    val itemKind: String,
    val itemId: String,
    val filterKind: DiscoverKindFilter,
    val title: String,
    val description: String,
    val publisher: String,
    val verified: Boolean,
    /** Shown only for non-verified community listings; never for verified publishers or registry MCP servers. */
    val communityInstalls: Int?,
    val iconUrl: String?,
    val siteUrl: String?,
    val payload: DiscoverPayload,
    val installedMatch: DiscoverInstalledMatch?,
    val updateVersion: String? = null,
    val isPrivate: Boolean = false,
) {
    val isInstalled: Boolean get() = installedMatch != null
}

/** One Discover home section with its real total count and preview items. */
internal data class DiscoverSection(
    val id: DiscoverSectionId,
    val totalCount: Int,
    val previewItems: List<DiscoverEntry>,
    val allItems: List<DiscoverEntry>,
    val showSeeAll: Boolean,
)

/** Search result bundle with per-kind counts so zero-count chips can be disabled. */
internal data class DiscoverSearchResult(
    val countsByKind: Map<DiscoverKindFilter, Int>,
    val items: List<DiscoverEntry>,
)

/** In-memory cache bridging MarketplaceScreen and pushed detail routes for instant first-frame rendering. */
internal object MarketRouteCache {
    private val servers = ConcurrentHashMap<String, CatalogServer>()
    private val skills = ConcurrentHashMap<String, CatalogSkill>()
    private val communityItems = ConcurrentHashMap<String, CommunityItem>()

    fun putServer(hostId: String, server: CatalogServer) {
        servers["$hostId:${server.id}"] = server
    }

    fun getServer(hostId: String, id: String): CatalogServer? = servers["$hostId:$id"]

    fun putSkill(hostId: String, skill: CatalogSkill) {
        skills["$hostId:${skill.id}"] = skill
    }

    fun getSkill(hostId: String, id: String): CatalogSkill? = skills["$hostId:$id"]

    fun putCommunity(hostId: String, item: CommunityItem) {
        communityItems["$hostId:${item.id}"] = item
    }

    fun getCommunity(hostId: String, id: String): CommunityItem? = communityItems["$hostId:$id"]

    fun seedFromCatalog(
        hostId: String,
        catalog: MarketCatalog?,
        searchResults: List<CatalogServer>?,
        skillsCatalog: MarketSkills?,
        communityList: List<CommunityItem>,
        communityYours: List<CommunityItem> = emptyList(),
    ) {
        catalog?.sections.orEmpty().forEach { sec ->
            sec.items.forEach { putServer(hostId, it) }
        }
        searchResults.orEmpty().forEach { putServer(hostId, it) }
        skillsCatalog?.catalog.orEmpty().forEach { putSkill(hostId, it) }
        communityList.forEach { putCommunity(hostId, it) }
        communityYours.forEach { putCommunity(hostId, it) }
    }
}

/** Matches a catalog MCP server against installed servers by id or normalized transport fingerprint. */
internal fun findInstalledServerMatch(
    server: CatalogServer,
    keptServers: List<MarketServer>,
): MarketServer? {
    keptServers.firstOrNull { it.id == server.id }?.let { return it }
    val fp = server.spec.fingerprint ?: return null
    return keptServers.firstOrNull { it.spec.fingerprint == fp }
}

/** Matches a community Marketplace listing against locally installed items across all kinds. */
internal fun findInstalledCommunityMatch(
    item: CommunityItem,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    installedThemes: List<InstalledTheme> = emptyList(),
): DiscoverInstalledMatch? {
    val keptId = CommunityIds.kept(item.id)
    when (item.kind) {
        "agent-plugin", "plugin" -> {
            val plugin = installedPlugins.firstOrNull { p ->
                (p.source is PluginSource.Kettu && (p.source as PluginSource.Kettu).id == item.id) ||
                    p.origin == "@${item.handle}/${item.slug}" ||
                    p.id == item.id
            }
            if (plugin != null) return DiscoverInstalledMatch.Plugin(plugin)
        }
        "mcp-server" -> {
            val srv = settings.mcp.firstOrNull { it.id == keptId || it.id == item.id }
            if (srv != null) return DiscoverInstalledMatch.Server(srv)
        }
        "skill" -> {
            val sk = settings.skills.firstOrNull { it.id == keptId || it.id == item.id }
            if (sk != null) return DiscoverInstalledMatch.Skill(sk.id, sk.version)
        }
        "workflow" -> {
            val wf = workflows.firstOrNull { w ->
                (w.origin as? WorkflowOrigin.Community)?.listingId == item.id || w.id == keptId
            }
            if (wf != null) return DiscoverInstalledMatch.Workflow(wf)
        }
        "theme" -> {
            val theme = installedThemes.firstOrNull { it.marketplace?.listingId == item.id }
            if (theme != null) return DiscoverInstalledMatch.Theme(theme)
        }
    }
    return null
}

/** Formats install counts compactly (e.g. 640 -> "640", 1204 -> "1.2k"). */
internal fun formatCompactInstalls(count: Int): String = when {
    count >= 1_000_000 -> String.format(Locale.US, "%.1fm", count / 1_000_000.0).removeSuffix(".0m").let {
        if (it.endsWith("m")) it else "${it}m"
    }
    count >= 1_000 -> {
        val raw = String.format(Locale.US, "%.1f", count / 1_000.0)
        "${raw.removeSuffix(".0")}k"
    }
    else -> count.toString()
}

/** Counts items on Your page that need the publisher's action (refused versions or pending drafts). */
internal fun countYourPageAttention(published: MarketPublished?): Int {
    if (published == null || published.account == null) return 0
    val refusedListings = published.mine?.listings.orEmpty().count { listing ->
        listing.reviewVersions.any { it.status == VersionStatus.REFUSED }
    }
    return refusedListings + published.drafts.size
}

/** Maps a registry MCP server into a unified DiscoverEntry following D2 (never shows installs). */
internal fun CatalogServer.toDiscoverEntry(
    locale: String,
    settings: MarketSettings,
): DiscoverEntry {
    val match = findInstalledServerMatch(this, settings.mcp)
    return DiscoverEntry(
        key = "server:$id",
        itemKind = "server",
        itemId = id,
        filterKind = DiscoverKindFilter.Mcp,
        title = shownTitle(locale),
        description = shownDescription(locale),
        publisher = publisher.ifBlank { "MCP Registry" },
        verified = official,
        communityInstalls = null,
        iconUrl = null,
        siteUrl = website?.takeIf { it.isNotBlank() } ?: spec.url,
        payload = DiscoverPayload.RegistryServer(this),
        installedMatch = match?.let { DiscoverInstalledMatch.Server(it) },
    )
}

/** Maps a catalog skill into a unified DiscoverEntry following D2. */
internal fun CatalogSkill.toDiscoverEntry(
    locale: String,
    settings: MarketSettings,
): DiscoverEntry {
    val match = settings.skills.firstOrNull { it.id == id }
    return DiscoverEntry(
        key = "skill:$id",
        itemKind = "skill",
        itemId = id,
        filterKind = DiscoverKindFilter.Skills,
        title = shownName(locale),
        description = shownDescription(locale),
        publisher = publisher.ifBlank { "Community" },
        verified = isOfficial || isVerified,
        communityInstalls = null,
        iconUrl = null,
        siteUrl = null,
        payload = DiscoverPayload.CatalogSkillPayload(this),
        installedMatch = match?.let { DiscoverInstalledMatch.Skill(it.id, it.version) },
    )
}

/** Maps a community Marketplace listing into a unified DiscoverEntry following D2. */
internal fun CommunityItem.toDiscoverEntry(
    locale: String,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    communityInstalled: CommunityInstalled?,
    installedThemes: List<InstalledTheme> = emptyList(),
): DiscoverEntry {
    val filterKind = when (kind) {
        "agent-plugin", "plugin" -> DiscoverKindFilter.Plugins
        "skill" -> DiscoverKindFilter.Skills
        "mcp-server" -> DiscoverKindFilter.Mcp
        "workflow" -> DiscoverKindFilter.Workflows
        "theme" -> DiscoverKindFilter.Themes
        else -> DiscoverKindFilter.Plugins
    }
    val match = findInstalledCommunityMatch(this, settings, installedPlugins, workflows, installedThemes)
    val standing = communityInstalled?.standings?.get(id)
    val installedVer = when (match) {
        is DiscoverInstalledMatch.Server -> match.server.version
        is DiscoverInstalledMatch.Skill -> match.version
        is DiscoverInstalledMatch.Plugin -> match.plugin.contents.version
        is DiscoverInstalledMatch.Workflow -> (match.workflow.origin as? WorkflowOrigin.Community)?.version
        is DiscoverInstalledMatch.Theme -> match.theme.marketplace?.version ?: match.theme.theme.version
        null -> null
    }
    val isVerified = official == true
    val isPrivate = visibility == ListingVisibility.ONLY_ME
    val publisherName = if (isVerified && handle == "kettu-labs") "Tutti" else "@$handle"
    return DiscoverEntry(
        key = "community:$id",
        itemKind = "community",
        itemId = id,
        filterKind = filterKind,
        title = shownName(locale),
        description = shownDescription(locale),
        publisher = publisherName,
        verified = isVerified,
        // D2: show installs only for public community publishers, never for verified or private listings.
        communityInstalls = if (!isVerified && !isPrivate) installs?.takeIf { it > 0 } else null,
        iconUrl = icon,
        siteUrl = null,
        payload = DiscoverPayload.Community(this),
        installedMatch = match,
        updateVersion = standing?.updateFrom(installedVer),
        isPrivate = isPrivate,
    )
}

private fun CommunityItem.isBotOrAlertListing(): Boolean {
    val cat = category?.lowercase(Locale.ROOT).orEmpty()
    if (cat == "bots" || cat == "alerts" || cat == "notifications") return true
    if (adds.orEmpty().any { it.label == "botChannels" || it.label == "channels" }) return true
    if (tags.orEmpty().any { it.equals("bot", ignoreCase = true) || it.equals("bots", ignoreCase = true) }) return true
    return (kind == "agent-plugin" || kind == "plugin") &&
        name.contains("bot", ignoreCase = true)
}

private fun bucketForCommunityItem(item: CommunityItem): DiscoverSectionId? {
    if (item.kind == "theme") return DiscoverSectionId.Design
    if (item.isBotOrAlertListing()) return DiscoverSectionId.BotsAndAlerts
    val cat = item.category?.lowercase(Locale.ROOT).orEmpty()
    return when {
        cat in setOf("design", "frontend", "ui") -> DiscoverSectionId.Design
        cat in setOf("data", "documents", "docs", "productivity", "office", "research") -> DiscoverSectionId.DocumentsAndData
        cat in setOf("development", "dev", "backend", "cloud", "security", "coding", "git") -> DiscoverSectionId.Development
        item.official == true -> DiscoverSectionId.Development
        else -> null
    }
}

private fun bucketForSkillCategory(category: String?): DiscoverSectionId {
    return when (category?.lowercase(Locale.ROOT)) {
        "design", "frontend" -> DiscoverSectionId.Design
        "documents", "research", "automation" -> DiscoverSectionId.DocumentsAndData
        else -> DiscoverSectionId.Development
    }
}

internal fun CommunityItem.matchesDiscoverKind(kindFilter: DiscoverKindFilter): Boolean = when (kindFilter) {
    DiscoverKindFilter.All -> true
    DiscoverKindFilter.Plugins -> kind == "agent-plugin" || kind == "plugin"
    DiscoverKindFilter.Skills -> kind == "skill"
    DiscoverKindFilter.Mcp -> kind == "mcp-server"
    DiscoverKindFilter.Workflows -> kind == "workflow"
    DiscoverKindFilter.Themes -> kind == "theme"
}

internal fun CommunityItem.matchesSearchQuery(locale: String, query: String): Boolean {
    val q = query.trim()
    if (q.isEmpty()) return true
    if (shownName(locale).contains(q, ignoreCase = true) ||
        name.contains(q, ignoreCase = true) ||
        shownDescription(locale).contains(q, ignoreCase = true) ||
        description.contains(q, ignoreCase = true) ||
        slug.contains(q, ignoreCase = true) ||
        handle.contains(q, ignoreCase = true) ||
        tags.orEmpty().any { it.contains(q, ignoreCase = true) }
    ) {
        return true
    }
    val localized = (locales as? MarketLocales.Texts)?.map?.values.orEmpty()
    return localized.any { text ->
        text.name?.contains(q, ignoreCase = true) == true ||
            text.title?.contains(q, ignoreCase = true) == true ||
            text.description?.contains(q, ignoreCase = true) == true
    }
}

/** Filters and maps the current account's private (`yours`) entries for a single Discover kind tab. */
internal fun buildDiscoverKindYoursEntries(
    locale: String,
    kindFilter: DiscoverKindFilter,
    communityYours: List<CommunityItem>,
    communityInstalled: CommunityInstalled?,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    installedThemes: List<InstalledTheme> = emptyList(),
): List<DiscoverEntry> {
    if (communityYours.isEmpty()) return emptyList()
    return communityYours
        .asSequence()
        .filter { it.matchesDiscoverKind(kindFilter) }
        .distinctBy { it.id }
        .map {
            it.toDiscoverEntry(
                locale = locale,
                settings = settings,
                installedPlugins = installedPlugins,
                workflows = workflows,
                communityInstalled = communityInstalled,
                installedThemes = installedThemes,
            )
        }
        .toList()
}

/**
 * Builds Discover home sections strictly from real catalog data without inventing picks or counts.
 * Sections with zero matching items are omitted.
 */
internal fun buildDiscoverHomeSections(
    locale: String,
    catalog: MarketCatalog?,
    skillsCatalog: MarketSkills?,
    communityItems: List<CommunityItem>,
    communityInstalled: CommunityInstalled?,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    installedThemes: List<InstalledTheme> = emptyList(),
    communityYours: List<CommunityItem> = emptyList(),
    previewLimit: Int = 3,
): List<DiscoverSection> {
    val sections = mutableListOf<DiscoverSection>()
    val yoursById = linkedMapOf<String, CommunityItem>()
    communityYours.forEach { yoursById.putIfAbsent(it.id, it) }
    val publicCommunityItems = communityItems.filterNot { it.id in yoursById }

    // 1. Featured: balanced mix from real official/featured sources only.
    val featuredServers = catalog?.sections
        ?.firstOrNull { it.id.equals("featured", ignoreCase = true) }
        ?.items.orEmpty()
        .map { it.toDiscoverEntry(locale, settings) }
    val officialPlugins = publicCommunityItems
        .filter { (it.kind == "agent-plugin" || it.kind == "plugin") && it.official == true }
        .map { it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled) }
    val officialSkills = skillsCatalog?.catalog.orEmpty()
        .filter { it.isOfficial }
        .map { it.toDiscoverEntry(locale, settings) }
    val officialWorkflows = publicCommunityItems
        .filter { it.kind == "workflow" && it.official == true }
        .map { it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled) }

    val featured = buildList {
        featuredServers.firstOrNull()?.let { add(it) }
        officialPlugins.firstOrNull()?.let { add(it) }
        officialSkills.firstOrNull()?.let { add(it) }
        officialWorkflows.firstOrNull()?.let { add(it) }
        if (size < 4) {
            (featuredServers.drop(1) + officialPlugins.drop(1) + officialSkills.drop(1) + officialWorkflows.drop(1))
                .forEach { candidate ->
                    if (size < 4 && none { it.key == candidate.key }) add(candidate)
                }
        }
    }
    if (featured.isNotEmpty()) {
        sections += DiscoverSection(
            id = DiscoverSectionId.Featured,
            totalCount = featured.size,
            previewItems = featured,
            allItems = featured,
            showSeeAll = false,
        )
    }

    // 2. Use-case buckets derived from real catalog sections, skill categories, and community metadata.
    val devItems = linkedMapOf<String, DiscoverEntry>()
    val designItems = linkedMapOf<String, DiscoverEntry>()
    val docsDataItems = linkedMapOf<String, DiscoverEntry>()
    val botsAlertsItems = linkedMapOf<String, DiscoverEntry>()
    val moreItems = linkedMapOf<String, DiscoverEntry>()

    catalog?.sections.orEmpty().forEach { sec ->
        val bucket = when (sec.id.lowercase(Locale.ROOT)) {
            "development" -> devItems
            "design" -> designItems
            "data", "productivity" -> docsDataItems
            "featured" -> return@forEach
            else -> moreItems
        }
        sec.items.forEach { srv ->
            val entry = srv.toDiscoverEntry(locale, settings)
            bucket.putIfAbsent(entry.key, entry)
        }
    }

    skillsCatalog?.catalog.orEmpty().forEach { sk ->
        val entry = sk.toDiscoverEntry(locale, settings)
        val bucket = when (bucketForSkillCategory(sk.category)) {
            DiscoverSectionId.Design -> designItems
            DiscoverSectionId.DocumentsAndData -> docsDataItems
            else -> devItems
        }
        bucket.putIfAbsent(entry.key, entry)
    }

    publicCommunityItems.forEach { ci ->
        val entry = ci.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled, installedThemes)
        when (bucketForCommunityItem(ci)) {
            DiscoverSectionId.BotsAndAlerts -> botsAlertsItems.putIfAbsent(entry.key, entry)
            DiscoverSectionId.Design -> designItems.putIfAbsent(entry.key, entry)
            DiscoverSectionId.DocumentsAndData -> docsDataItems.putIfAbsent(entry.key, entry)
            DiscoverSectionId.Development -> devItems.putIfAbsent(entry.key, entry)
            else -> Unit
        }
    }

    fun addUseCase(id: DiscoverSectionId, map: LinkedHashMap<String, DiscoverEntry>) {
        if (map.isEmpty()) return
        val list = map.values.toList()
        sections += DiscoverSection(
            id = id,
            totalCount = list.size,
            previewItems = list.take(previewLimit),
            allItems = list,
            showSeeAll = list.size > previewLimit,
        )
    }

    addUseCase(DiscoverSectionId.Development, devItems)
    addUseCase(DiscoverSectionId.Design, designItems)
    addUseCase(DiscoverSectionId.DocumentsAndData, docsDataItems)
    addUseCase(DiscoverSectionId.BotsAndAlerts, botsAlertsItems)

    // 3. From the community: non-official listings published by Kettu users.
    val communityUserItems = publicCommunityItems
        .filter { it.official != true }
        .map { it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled, installedThemes) }
    if (communityUserItems.isNotEmpty()) {
        sections += DiscoverSection(
            id = DiscoverSectionId.FromTheCommunity,
            totalCount = communityUserItems.size,
            previewItems = communityUserItems.take(previewLimit),
            allItems = communityUserItems,
            showSeeAll = communityUserItems.size > previewLimit,
        )
    }

    // 4. Yours: current account's private listings (visible only to you).
    val yoursEntries = yoursById.values.map {
        it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled, installedThemes)
    }
    if (yoursEntries.isNotEmpty()) {
        sections += DiscoverSection(
            id = DiscoverSectionId.Yours,
            totalCount = yoursEntries.size,
            previewItems = yoursEntries.take(previewLimit),
            allItems = yoursEntries,
            showSeeAll = yoursEntries.size > previewLimit,
        )
    }

    // 5. More: the groups the catalog has and this version does not know, so none goes missing.
    val sorted = devItems.keys + designItems.keys + docsDataItems.keys
    sorted.forEach { moreItems.remove(it) }
    addUseCase(DiscoverSectionId.More, moreItems)

    return sections
}

/** Filters unified Discover entries for search queries and computes per-kind match counts. */
internal fun buildDiscoverSearchResult(
    locale: String,
    query: String,
    activeFilter: DiscoverKindFilter,
    catalog: MarketCatalog?,
    searchResults: List<CatalogServer>?,
    skillsCatalog: MarketSkills?,
    communityItems: List<CommunityItem>,
    communityInstalled: CommunityInstalled?,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    installedThemes: List<InstalledTheme> = emptyList(),
    communityYours: List<CommunityItem> = emptyList(),
): DiscoverSearchResult {
    val q = query.trim()
    val allEntries = linkedMapOf<String, DiscoverEntry>()

    // Current account's private listings + public community listings (deduplicated by entry key).
    (communityYours + communityItems).forEach { ci ->
        if (ci.matchesSearchQuery(locale, q)) {
            val entry = ci.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled, installedThemes)
            allEntries.putIfAbsent(entry.key, entry)
        }
    }

    // Registry MCP servers (prefer live market.search results when present)
    val mcpPool = searchResults ?: catalog?.sections.orEmpty().flatMap { it.items }.distinctBy { it.id }
    mcpPool.forEach { srv ->
        val matches = searchResults != null || q.isEmpty() ||
            srv.shownTitle(locale).contains(q, ignoreCase = true) ||
            srv.shownDescription(locale).contains(q, ignoreCase = true) ||
            srv.publisher.contains(q, ignoreCase = true) ||
            srv.id.contains(q, ignoreCase = true)
        if (matches) {
            val entry = srv.toDiscoverEntry(locale, settings)
            allEntries.putIfAbsent(entry.key, entry)
        }
    }

    // Catalog Skills
    skillsCatalog?.catalog.orEmpty().forEach { sk ->
        val matches = q.isEmpty() ||
            sk.shownName(locale).contains(q, ignoreCase = true) ||
            sk.shownDescription(locale).contains(q, ignoreCase = true) ||
            sk.publisher.contains(q, ignoreCase = true) ||
            sk.category?.contains(q, ignoreCase = true) == true
        if (matches) {
            val entry = sk.toDiscoverEntry(locale, settings)
            allEntries.putIfAbsent(entry.key, entry)
        }
    }

    val list = allEntries.values.toList()
    val counts = mapOf(
        DiscoverKindFilter.All to list.size,
        DiscoverKindFilter.Plugins to list.count { it.filterKind == DiscoverKindFilter.Plugins },
        DiscoverKindFilter.Skills to list.count { it.filterKind == DiscoverKindFilter.Skills },
        DiscoverKindFilter.Mcp to list.count { it.filterKind == DiscoverKindFilter.Mcp },
        DiscoverKindFilter.Workflows to list.count { it.filterKind == DiscoverKindFilter.Workflows },
        DiscoverKindFilter.Themes to list.count { it.filterKind == DiscoverKindFilter.Themes },
    )
    val filtered = if (activeFilter == DiscoverKindFilter.All) {
        list
    } else {
        list.filter { it.filterKind == activeFilter }
    }
    return DiscoverSearchResult(countsByKind = counts, items = filtered)
}
