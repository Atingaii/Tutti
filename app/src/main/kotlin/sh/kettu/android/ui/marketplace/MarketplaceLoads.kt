package cn.sparkon.tutti.ui.marketplace

import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.runCatchingActive
import sh.kettu.kit.client.builtinSkills
import sh.kettu.kit.client.checkSkillUpdates
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.client.discoverMcp
import sh.kettu.kit.client.marketCatalog
import sh.kettu.kit.client.marketCommunity
import sh.kettu.kit.client.marketConnections
import sh.kettu.kit.client.marketKeys
import sh.kettu.kit.client.marketPublished
import sh.kettu.kit.client.marketSearch
import sh.kettu.kit.client.marketSkills
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.mcpChecks
import sh.kettu.kit.client.mcpInsight
import sh.kettu.kit.client.mcpStatus
import sh.kettu.kit.client.mcpTerminal
import sh.kettu.kit.client.mcpToolChanges
import sh.kettu.kit.client.ownPlugins
import sh.kettu.kit.client.plugins
import sh.kettu.kit.client.workflows
import sh.kettu.kit.model.BuiltInSkill

/** Reloads the MCP servers, checks and terminals the computer manages. */
internal suspend fun MarketplaceStateHolder.loadMcpManaged(host: HostModel) {
    val prev = state.value
    val nextStatus = runCatchingActive { host.client.mcpStatus() }.getOrNull()
    val nextChecks = runCatchingActive { host.client.mcpChecks() }.getOrDefault(prev.mcpChecks)
    val nextInsights = runCatchingActive { host.client.mcpInsight().associateBy { it.serverId } }
        .getOrDefault(prev.mcpInsights)
    val nextToolChanges = runCatchingActive { host.client.mcpToolChanges().associateBy { it.serverId } }
        .getOrDefault(prev.mcpToolChanges)
    val nextDiscovery = runCatchingActive { host.client.discoverMcp() }.getOrNull()
    val nextTerminalRows = runCatchingActive { host.client.mcpTerminal() }.getOrDefault(emptyList())
    update { cur ->
        cur.copy(
            mcpStatus = nextStatus,
            mcpChecks = nextChecks,
            mcpInsights = nextInsights,
            mcpToolChanges = nextToolChanges,
            mcpDiscovery = nextDiscovery,
            mcpTerminalRows = nextTerminalRows,
        )
    }
}

/** Reloads what is installed on [host] and keeps the catalog. */
internal suspend fun MarketplaceStateHolder.loadInstalled(host: HostModel, refreshThemes: suspend () -> Unit) {
    val prev = state.value
    val nextSettings = runCatchingActive { host.client.marketplace() }.getOrDefault(prev.settings)
    val nextConnections = runCatchingActive { host.client.marketConnections() }.getOrDefault(prev.connections)
    val nextKeyNames = runCatchingActive { host.client.marketKeys() }.getOrDefault(prev.keyNames)
    val nextPlugins = runCatchingActive { host.client.plugins() }.getOrDefault(prev.installedPlugins)
    val nextOwnPlugins = runCatchingActive { host.client.ownPlugins(refresh = false) }.getOrDefault(prev.ownPlugins)
    val nextWorkflows = runCatchingActive { host.client.workflows() }.getOrDefault(prev.workflowList)
    runCatchingActive { refreshThemes() }
    loadMcpManaged(host)
    val nextBuiltInSkills = runCatchingActive {
        host.client.builtinSkills().skills.map { info ->
            BuiltInSkill(
                name = info.name,
                description = info.description,
                enabled = info.enabled,
                group = info.group,
                disabledByGroup = info.disabledByGroup,
            )
        }
    }.getOrDefault(prev.builtInSkills)
    val nextSkillUpdates = runCatchingActive { host.client.checkSkillUpdates().updates.values.toList() }
        .getOrDefault(prev.skillUpdates)
    val nextCommunityInstalled = runCatchingActive { host.client.communityInstalled(refresh = false) }
        .getOrDefault(prev.communityInstalledState)
    update { cur ->
        cur.copy(
            settings = nextSettings,
            connections = nextConnections,
            keyNames = nextKeyNames,
            installedPlugins = nextPlugins,
            ownPlugins = nextOwnPlugins,
            workflowList = nextWorkflows,
            builtInSkills = nextBuiltInSkills,
            skillUpdates = nextSkillUpdates,
            communityInstalledState = nextCommunityInstalled,
            installedDirty = false,
            lastLoadedConnectionEpoch = host.state.value.connectionEpoch,
        )
    }
}

/**
 * Loads the catalog and what is installed on [host]. When the page closes first, this throws, stores
 * nothing and leaves [MarketplaceUiSnapshot.hasLoadedOnce] as it was, so the next visit loads again.
 */
internal suspend fun MarketplaceStateHolder.loadAll(
    host: HostModel,
    refreshRemote: Boolean,
    refreshThemes: suspend () -> Unit,
) {
    cancelCommunityPagination()
    update { cur ->
        cur.copy(
            loading = if (refreshRemote) false else !cur.hasLoadedOnce,
            refreshing = refreshRemote,
            error = null,
            communityError = null,
        )
    }
    try {
        runCatchingActive {
            val prev = state.value
            val nextSettings = runCatchingActive { host.client.marketplace() }.getOrDefault(prev.settings)
            val nextConnections = runCatchingActive { host.client.marketConnections() }.getOrDefault(prev.connections)
            val nextKeyNames = runCatchingActive { host.client.marketKeys() }.getOrDefault(prev.keyNames)
            val nextPlugins = runCatchingActive { host.client.plugins() }.getOrDefault(emptyList())
            val nextOwnPlugins = runCatchingActive { host.client.ownPlugins(refresh = refreshRemote) }.getOrNull()
            val nextWorkflows = runCatchingActive { host.client.workflows() }.getOrDefault(emptyList())
            runCatchingActive { refreshThemes() }
            loadMcpManaged(host)
            val nextCatalog = runCatchingActive { host.client.marketCatalog(refresh = refreshRemote) }.getOrNull()
            val nextSkillsCatalog = runCatchingActive { host.client.marketSkills(refresh = refreshRemote) }.getOrNull()
            val nextBuiltInSkills = runCatchingActive {
                host.client.builtinSkills().skills.map { info ->
                    BuiltInSkill(
                        name = info.name,
                        description = info.description,
                        enabled = info.enabled,
                        group = info.group,
                        disabledByGroup = info.disabledByGroup,
                    )
                }
            }.getOrDefault(nextSkillsCatalog?.builtIn.orEmpty())
            val nextSkillUpdates = runCatchingActive { host.client.checkSkillUpdates().updates.values.toList() }
                .getOrDefault(prev.skillUpdates)
            val nextCommunityInstalled = runCatchingActive { host.client.communityInstalled(refresh = refreshRemote) }
                .getOrNull()
            val currentSnapshot = state.value
            val trimmedQuery = currentSnapshot.searchQuery.trim()
            val activeDiscoverFilter = currentSnapshot.discoverFilter
            val desiredQuery = desiredCommunityQuery(trimmedQuery, activeDiscoverFilter)
            val nextSearchResults = if (trimmedQuery.isNotEmpty()) {
                runCatchingActive { host.client.marketSearch(trimmedQuery).items }.getOrNull()
            } else {
                null
            }
            val commResult = runCatchingActive {
                host.client.marketCommunity(
                    query = trimmedQuery.ifBlank { null },
                    kind = desiredQuery.kind,
                    refresh = refreshRemote,
                )
            }
            val comm = commResult.getOrNull()
            // Fetch published summary in background so the top-right avatar badge dot stays accurate.
            val nextPublished = runCatchingActive { host.client.marketPublished() }.getOrNull()
            val nextCommunityItems = comm?.items ?: prev.communityItems
            val nextCommunityYours = comm?.yours ?: prev.communityYours
            val nextCommunityNext = if (comm != null) comm.next else prev.communityNext
            update { cur ->
                cur.copy(
                    settings = nextSettings,
                    connections = nextConnections,
                    keyNames = nextKeyNames,
                    installedPlugins = nextPlugins,
                    ownPlugins = nextOwnPlugins,
                    workflowList = nextWorkflows,
                    catalog = nextCatalog,
                    searchResults = nextSearchResults,
                    skillsCatalog = nextSkillsCatalog,
                    builtInSkills = nextBuiltInSkills,
                    skillUpdates = nextSkillUpdates,
                    communityInstalledState = nextCommunityInstalled,
                    community = comm ?: cur.community,
                    communityItems = nextCommunityItems,
                    communityYours = nextCommunityYours,
                    communityNext = nextCommunityNext,
                    loadingMoreCommunity = false,
                    communityQueryEpoch = cur.communityQueryEpoch + 1L,
                    published = nextPublished,
                    hasLoadedOnce = true,
                    loading = false,
                    refreshing = false,
                    error = null,
                    installedDirty = false,
                    catalogDirty = false,
                    lastLoadedConnectionEpoch = host.state.value.connectionEpoch,
                    // Without the page, the list is still the one an earlier category returned.
                    lastFetchedCommunityQuery = if (comm != null) desiredQuery else cur.lastFetchedCommunityQuery,
                    communityError = if (comm != null) {
                        null
                    } else {
                        commResult.exceptionOrNull()?.message?.takeIf { it.isNotBlank() }
                            ?: KettuStrings.t("Could not load Marketplace")
                    },
                    lastFetchedSearchQuery = trimmedQuery.ifEmpty { null },
                )
            }
            cancelInFlightCommunityLoadMore()
            MarketRouteCache.seedFromCatalog(
                hostId = host.id,
                catalog = nextCatalog,
                searchResults = nextSearchResults,
                skillsCatalog = nextSkillsCatalog,
                communityList = nextCommunityItems,
                communityYours = nextCommunityYours,
            )
        }.onFailure { err ->
            update { cur ->
                cur.copy(loading = false, error = err.message ?: KettuStrings.t("Could not load Marketplace"))
            }
        }
    } finally {
        update { cur -> cur.copy(refreshing = false) }
    }
}
