package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CommunityDirectory
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.WorkflowEntry

/** Renders the redesigned Discover space (search bar, kind chips, use-case sections, search results). */
internal fun LazyListScope.discoverSectionItems(
    locale: String,
    searchQuery: String,
    onSearchQueryChange: (String) -> Unit,
    kindFilter: DiscoverKindFilter,
    onKindFilterChange: (DiscoverKindFilter) -> Unit,
    expandedSection: DiscoverSectionId?,
    onExpandSection: (DiscoverSectionId?) -> Unit,
    installingKeys: Set<String>,
    loading: Boolean,
    catalog: MarketCatalog?,
    searchResults: List<CatalogServer>?,
    skillsCatalog: MarketSkills?,
    community: CommunityDirectory?,
    communityItems: List<CommunityItem>,
    communityNext: String?,
    loadingMoreCommunity: Boolean,
    communityInstalled: CommunityInstalled?,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    onOpenEntry: (DiscoverEntry) -> Unit,
    onQuickInstallEntry: (DiscoverEntry) -> Unit,
    onAddManually: () -> Unit,
    onLoadMoreCommunity: () -> Unit,
    onRetryCatalog: () -> Unit,
) {
    val query = searchQuery.trim()
    val searchBundle = if (query.isNotEmpty()) {
        buildDiscoverSearchResult(
            locale = locale,
            query = query,
            activeFilter = kindFilter,
            catalog = catalog,
            searchResults = searchResults,
            skillsCatalog = skillsCatalog,
            communityItems = communityItems,
            communityInstalled = communityInstalled,
            settings = settings,
            installedPlugins = installedPlugins,
            workflows = workflows,
        )
    } else {
        null
    }

    // 1. Search bar + single row of M3 FilterChips
    item(key = "discover_controls") {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            MarketSearchField(
                value = searchQuery,
                onValueChange = {
                    if (expandedSection != null) onExpandSection(null)
                    onSearchQueryChange(it)
                },
                placeholder = if (kindFilter == DiscoverKindFilter.Workflows && query.isEmpty()) {
                    KettuStrings.t("Search workflows")
                } else {
                    KettuStrings.t("Search the Marketplace")
                },
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val chipOrder = listOf(
                    DiscoverKindFilter.All to KettuStrings.t("All"),
                    DiscoverKindFilter.Plugins to KettuStrings.t("Plugins"),
                    DiscoverKindFilter.Skills to KettuStrings.t("Skills"),
                    DiscoverKindFilter.Mcp to KettuStrings.t("MCP servers"),
                    DiscoverKindFilter.Workflows to KettuStrings.t("Workflows"),
                )
                chipOrder.forEach { (kind, label) ->
                    val count = searchBundle?.countsByKind?.get(kind)
                    val enabled = count == null || count > 0 || kind == DiscoverKindFilter.All
                    MarketFilterChip(
                        label = label,
                        selected = kindFilter == kind,
                        count = count,
                        enabled = enabled,
                        showZeroCount = searchBundle != null,
                        onClick = {
                            if (expandedSection != null) onExpandSection(null)
                            onKindFilterChange(kind)
                        },
                    )
                }
            }
        }
    }

    if (loading && catalog == null && community == null && skillsCatalog == null) {
        item(key = "discover_loading") {
            MarketLoadingCard(KettuStrings.t("Loading Marketplace…"))
        }
        return
    }

    // 2. Search results mode (single-column version of search layout with bottom Add manually prompt)
    if (searchBundle != null) {
        if (searchBundle.items.isEmpty()) {
            item(key = "discover_search_empty") {
                MarketGroupedCard(padding = PaddingValues(16.dp)) {
                    Text(
                        text = KettuStrings.tf("No results for \"%@\"", query),
                        style = KettuType.rowTitle,
                        color = Palette.colors.ink,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = KettuStrings.t("Try another search term, or add an MCP server or skill manually."),
                        style = KettuType.facts,
                        color = Palette.colors.ink2,
                    )
                }
            }
        } else {
            item(key = "discover_search_list") {
                MarketGroupedCard {
                    searchBundle.items.forEachIndexed { idx, entry ->
                        if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                        MarketDiscoverRow(
                            entry = entry,
                            omitKindInMeta = kindFilter != DiscoverKindFilter.All,
                            installing = entry.key in installingKeys,
                            onOpen = { onOpenEntry(entry) },
                            onInstallClick = { onQuickInstallEntry(entry) },
                        )
                    }
                }
            }
        }
        item(key = "discover_search_manual_hint") {
            DiscoverManualAddHintCard(onAddManually = onAddManually)
        }
        return
    }

    // 3. Expanded "See all" section view
    if (kindFilter == DiscoverKindFilter.All && expandedSection != null) {
        val sections = buildDiscoverHomeSections(
            locale = locale,
            catalog = catalog,
            skillsCatalog = skillsCatalog,
            communityItems = communityItems,
            communityInstalled = communityInstalled,
            settings = settings,
            installedPlugins = installedPlugins,
            workflows = workflows,
        )
        val target = sections.firstOrNull { it.id == expandedSection }
        if (target != null) {
            item(key = "discover_see_all_header") {
                val colors = Palette.colors
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { onExpandSection(null) }
                        .padding(vertical = 4.dp, horizontal = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.ChevronLeft, size = 16.dp, tint = colors.control)
                    Text(
                        text = KettuStrings.t("All sections"),
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium),
                        color = colors.control,
                    )
                }
                Spacer(Modifier.height(6.dp))
                MarketSectionHeader(
                    title = sectionTitle(target.id),
                    count = target.totalCount,
                    subtitle = sectionSubtitle(target.id),
                )
            }
            item(key = "discover_see_all_list") {
                MarketGroupedCard {
                    target.allItems.forEachIndexed { idx, entry ->
                        if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                        MarketDiscoverRow(
                            entry = entry,
                            omitKindInMeta = false,
                            installing = entry.key in installingKeys,
                            onOpen = { onOpenEntry(entry) },
                            onInstallClick = { onQuickInstallEntry(entry) },
                        )
                    }
                }
            }
            if (target.id == DiscoverSectionId.FromTheCommunity && !communityNext.isNullOrBlank()) {
                item(key = "discover_see_all_load_more") {
                    CommunityLoadMoreButton(
                        loadingMore = loadingMoreCommunity,
                        onLoadMore = onLoadMoreCommunity,
                    )
                }
            }
            return
        }
    }

    // 4. All home view: semantic use-case sections built strictly from real catalog data
    if (kindFilter == DiscoverKindFilter.All) {
        val sections = buildDiscoverHomeSections(
            locale = locale,
            catalog = catalog,
            skillsCatalog = skillsCatalog,
            communityItems = communityItems,
            communityInstalled = communityInstalled,
            settings = settings,
            installedPlugins = installedPlugins,
            workflows = workflows,
        )
        if (sections.isEmpty()) {
            item(key = "discover_empty_error") {
                DiscoverCatalogErrorCard(
                    message = catalog?.error
                        ?: community?.error
                        ?: skillsCatalog?.error
                        ?: KettuStrings.t("No Marketplace listings available right now."),
                    onRetry = onRetryCatalog,
                )
            }
            return
        }
        sections.forEach { section ->
            item(key = "discover_section_${section.id.name}") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    MarketSectionHeader(
                        title = sectionTitle(section.id),
                        count = if (section.id == DiscoverSectionId.Featured) null else section.totalCount,
                        subtitle = sectionSubtitle(section.id),
                        seeAllLabel = if (section.showSeeAll) KettuStrings.t("See all") else null,
                        onSeeAll = if (section.showSeeAll) {
                            { onExpandSection(section.id) }
                        } else {
                            null
                        },
                    )
                    MarketGroupedCard {
                        section.previewItems.forEachIndexed { idx, entry ->
                            if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                            MarketDiscoverRow(
                                entry = entry,
                                omitKindInMeta = false,
                                installing = entry.key in installingKeys,
                                onOpen = { onOpenEntry(entry) },
                                onInstallClick = { onQuickInstallEntry(entry) },
                            )
                        }
                    }
                }
            }
        }
        return
    }

    // 5. Workflows filtered view: intro note + From Kettu + From the community
    if (kindFilter == DiscoverKindFilter.Workflows) {
        val workflowEntries = communityItems
            .filter { it.kind == "workflow" }
            .map { it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled) }
        val fromKettu = workflowEntries.filter { it.verified }
        val fromCommunity = workflowEntries.filterNot { it.verified }

        item(key = "discover_workflows_intro") {
            val colors = Palette.colors
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Info,
                    size = 18.dp,
                    tint = colors.ink2,
                    modifier = Modifier.padding(top = 1.dp),
                )
                Text(
                    text = KettuStrings.t("A workflow splits a task into steps run by different agents, and stops where you need to decide. Pick one from the Workflow menu when you start a session."),
                    style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                    color = colors.ink2,
                )
            }
        }

        if (workflowEntries.isEmpty()) {
            item(key = "discover_workflows_empty") {
                DiscoverCatalogErrorCard(
                    message = community?.error ?: KettuStrings.t("No workflows available yet."),
                    onRetry = onRetryCatalog,
                )
            }
            return
        }

        if (fromKettu.isNotEmpty()) {
            item(key = "discover_workflows_kettu") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    MarketSectionHeader(
                        title = KettuStrings.t("From Kettu"),
                        count = fromKettu.size,
                    )
                    MarketGroupedCard {
                        fromKettu.forEachIndexed { idx, entry ->
                            if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                            MarketDiscoverRow(
                                entry = entry,
                                omitKindInMeta = true,
                                installing = entry.key in installingKeys,
                                onOpen = { onOpenEntry(entry) },
                                onInstallClick = { onQuickInstallEntry(entry) },
                            )
                        }
                    }
                }
            }
        }

        if (fromCommunity.isNotEmpty()) {
            item(key = "discover_workflows_community") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    MarketSectionHeader(
                        title = KettuStrings.t("From the community"),
                        count = fromCommunity.size,
                    )
                    MarketGroupedCard {
                        fromCommunity.forEachIndexed { idx, entry ->
                            if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                            MarketDiscoverRow(
                                entry = entry,
                                omitKindInMeta = true,
                                installing = entry.key in installingKeys,
                                onOpen = { onOpenEntry(entry) },
                                onInstallClick = { onQuickInstallEntry(entry) },
                            )
                        }
                    }
                }
            }
        }

        if (!communityNext.isNullOrBlank()) {
            item(key = "discover_workflows_more") {
                CommunityLoadMoreButton(loadingMore = loadingMoreCommunity, onLoadMore = onLoadMoreCommunity)
            }
        }
        return
    }

    // 6. Single-kind filtered views (Plugins / Skills / MCP servers): kind omitted inside row meta
    val kindEntries = buildList {
        when (kindFilter) {
            DiscoverKindFilter.Plugins -> {
                communityItems
                    .filter { it.kind == "agent-plugin" || it.kind == "plugin" }
                    .forEach { add(it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled)) }
            }
            DiscoverKindFilter.Skills -> {
                skillsCatalog?.catalog.orEmpty().forEach { add(it.toDiscoverEntry(locale, settings)) }
                communityItems
                    .filter { it.kind == "skill" }
                    .forEach { add(it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled)) }
            }
            DiscoverKindFilter.Mcp -> {
                catalog?.sections.orEmpty()
                    .flatMap { it.items }
                    .distinctBy { it.id }
                    .forEach { add(it.toDiscoverEntry(locale, settings)) }
                communityItems
                    .filter { it.kind == "mcp-server" }
                    .forEach { add(it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalled)) }
            }
            else -> Unit
        }
    }.distinctBy { it.key }

    val kindError = when (kindFilter) {
        DiscoverKindFilter.Plugins -> community?.error
        DiscoverKindFilter.Skills -> skillsCatalog?.error ?: community?.error
        DiscoverKindFilter.Mcp -> catalog?.error ?: community?.error
        else -> null
    }

    if (kindEntries.isEmpty()) {
        item(key = "discover_kind_empty_${kindFilter.name}") {
            DiscoverCatalogErrorCard(
                message = kindError ?: KettuStrings.t("No listings match this filter."),
                onRetry = onRetryCatalog,
            )
        }
    } else {
        item(key = "discover_kind_list_${kindFilter.name}") {
            MarketGroupedCard {
                kindEntries.forEachIndexed { idx, entry ->
                    if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                    MarketDiscoverRow(
                        entry = entry,
                        omitKindInMeta = true,
                        installing = entry.key in installingKeys,
                        onOpen = { onOpenEntry(entry) },
                        onInstallClick = { onQuickInstallEntry(entry) },
                    )
                }
            }
        }
        if (!communityNext.isNullOrBlank()) {
            item(key = "discover_kind_load_more_${kindFilter.name}") {
                CommunityLoadMoreButton(loadingMore = loadingMoreCommunity, onLoadMore = onLoadMoreCommunity)
            }
        }
    }
}

private fun sectionTitle(id: DiscoverSectionId): String = when (id) {
    DiscoverSectionId.Featured -> KettuStrings.t("Featured")
    DiscoverSectionId.Development -> KettuStrings.t("Development")
    DiscoverSectionId.Design -> KettuStrings.t("Design")
    DiscoverSectionId.DocumentsAndData -> KettuStrings.t("Documents and data")
    DiscoverSectionId.BotsAndAlerts -> KettuStrings.t("Bots and alerts")
    DiscoverSectionId.FromTheCommunity -> KettuStrings.t("From the community")
}

private fun sectionSubtitle(id: DiscoverSectionId): String? = when (id) {
    DiscoverSectionId.Featured -> KettuStrings.t("Picked by the Kettu team this week")
    DiscoverSectionId.Development -> KettuStrings.t("Code, pull requests, issues, and testing")
    DiscoverSectionId.Design -> KettuStrings.t("Interfaces, prototypes, and visual assets")
    DiscoverSectionId.DocumentsAndData -> KettuStrings.t("Docs, spreadsheets, databases, and notes")
    DiscoverSectionId.BotsAndAlerts -> KettuStrings.t("Reach your Bots from the chat apps you already use")
    DiscoverSectionId.FromTheCommunity -> KettuStrings.t("Published by people who use Kettu")
}

@Composable
private fun DiscoverManualAddHintCard(onAddManually: () -> Unit) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(colors.subtle)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(
                icon = KettuIcon.Search,
                size = 18.dp,
                tint = colors.ink2,
                modifier = Modifier.padding(top = 1.dp),
            )
            Text(
                text = KettuStrings.t("Not what you were looking for? You can add any MCP server by its address or command, or a skill from a GitHub repository."),
                style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                color = colors.ink2,
            )
        }
        MarketTonalSmallButton(
            text = KettuStrings.t("Add manually…"),
            onClick = onAddManually,
        )
    }
}

@Composable
private fun CommunityLoadMoreButton(
    loadingMore: Boolean,
    onLoadMore: () -> Unit,
) {
    if (loadingMore) {
        MarketLoadingCard(KettuStrings.t("Loading more…"))
    } else {
        KettuButton(
            text = KettuStrings.t("Load more"),
            style = KettuButtonStyle.Subtle,
            modifier = Modifier.fillMaxWidth(),
            onClick = onLoadMore,
        )
    }
}

@Composable
private fun DiscoverCatalogErrorCard(
    message: String,
    onRetry: () -> Unit,
) {
    MarketGroupedCard(padding = PaddingValues(16.dp)) {
        SelectionContainer {
            Text(text = message, style = KettuType.facts, color = Palette.colors.ink2)
        }
        Spacer(Modifier.height(10.dp))
        KettuButton(
            text = KettuStrings.t("Try again"),
            style = KettuButtonStyle.Subtle,
            compact = true,
            onClick = onRetry,
        )
    }
}
