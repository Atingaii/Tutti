package sh.kettu.kit.client

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentOwnPlugins
import sh.kettu.kit.model.BuiltinSkillsResult
import sh.kettu.kit.model.BundlePlan
import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CommandsAndRolesResult
import sh.kettu.kit.model.CommunityDirectory
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityListing
import sh.kettu.kit.model.CommunityWorkflow
import sh.kettu.kit.model.ConnectStart
import sh.kettu.kit.model.ExternalSkillConflictStrategy
import sh.kettu.kit.model.ExternalSkillImportResult
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.KettuCommand
import sh.kettu.kit.model.CommandOrigin
import sh.kettu.kit.model.KettuRole
import sh.kettu.kit.model.ListingChange
import sh.kettu.kit.model.PublishVisibility
import sh.kettu.kit.model.LocalSkillPreview
import sh.kettu.kit.model.MarketAccount
import sh.kettu.kit.model.MarketAgents
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketDirectorySort
import sh.kettu.kit.model.MarketOpenConnectResult
import sh.kettu.kit.model.MarketPublished
import sh.kettu.kit.model.MarketPublisher
import sh.kettu.kit.model.MarketSearch
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkill
import sh.kettu.kit.model.MarketSkillRepository
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.MarketVersionFiles
import sh.kettu.kit.model.McpStatus
import sh.kettu.kit.model.MineListing
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.PluginLinkResult
import sh.kettu.kit.model.PluginMentionResult
import sh.kettu.kit.model.PluginPlan
import sh.kettu.kit.model.PluginRefSource
import sh.kettu.kit.model.PluginSettingValue
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.PluginViewActionResult
import sh.kettu.kit.model.PluginViewResult
import sh.kettu.kit.model.PublishPlan
import sh.kettu.kit.model.PublishResult
import sh.kettu.kit.model.SkillFilesResult
import sh.kettu.kit.model.SkillSource
import sh.kettu.kit.model.SkillTerminalRow
import sh.kettu.kit.model.SkillUpdatesResult
import sh.kettu.kit.model.WorkflowEntry

// ============================================================================
// Marketplace、MCP、Skills、社区市场、发布与 Plugins 全量 RPC
// （1:1 对照 HostClient+Marketplace.swift / HostClient+Plugins.swift）
// ============================================================================

/** 旧版本主机不支持插件方法时返回的可操作提示文案。 */
object PluginsUnavailable {
    const val MESSAGE = "当前电脑上的 Kettu 版本不支持插件功能，请先更新主机端 Kettu 后重试。"
}

// ----------------------------------------------------------------------------
// MCP 状态、目录、Skills 与配置读写
// ----------------------------------------------------------------------------

suspend fun HostClient.mcpStatus(): McpStatus = call("mcp.status")

suspend fun HostClient.marketCatalog(refresh: Boolean = false): MarketCatalog =
    call("market.catalog", if (refresh) buildJsonObject { put("refresh", true) } else JsonObject(emptyMap()))

suspend fun HostClient.marketSearch(query: String): MarketSearch =
    call("market.search", buildJsonObject { put("query", query) })

suspend fun HostClient.marketKeys(): Map<String, List<String>> = call("market.keys")

suspend fun HostClient.marketConnections(): Map<String, MarketConnection> = call("market.connections")

suspend fun HostClient.marketSkills(refresh: Boolean = false): MarketSkills =
    call("market.skills", if (refresh) buildJsonObject { put("refresh", true) } else JsonObject(emptyMap()))

suspend fun HostClient.skillRepository(id: String, refresh: Boolean = false): MarketSkillRepository =
    call("market.skillRepository", buildJsonObject {
        put("id", id)
        if (refresh) put("refresh", true)
    })

suspend fun HostClient.marketplace(): MarketSettings {
    val settings = channel.request("settings.get") as? JsonObject
    val el = settings?.get("marketplace")
        ?: throw HostRpcException("internal", "主机 settings.get 缺少 marketplace 字段")
    return ModelJson.decodeFromJsonElement(el)
}

private suspend fun HostClient.updateMarketplace(section: JsonObject): MarketSettings {
    val answer = channel.request(
        "settings.update",
        buildJsonObject {
            put("patch", buildJsonObject { put("marketplace", section) })
        },
    ) as? JsonObject
    val el = answer?.get("marketplace")
        ?: throw HostRpcException("internal", "主机 settings.update 缺少 marketplace 字段")
    return ModelJson.decodeFromJsonElement(el)
}

suspend fun HostClient.setMarketServers(servers: List<MarketServer>): MarketSettings =
    updateMarketplace(buildJsonObject { put("mcp", ModelJson.encodeToJsonElement(servers)) })

suspend fun HostClient.setMarketSkills(skills: List<MarketSkill>): MarketSettings =
    updateMarketplace(buildJsonObject { put("skills", ModelJson.encodeToJsonElement(skills)) })

/** 更新被关闭的 Kettu 内置 `kettu-*` Skills 名称列表。 */
suspend fun HostClient.setBuiltInSkillsOff(names: List<String>): MarketSettings =
    updateMarketplace(buildJsonObject { put("builtInSkillsOff", JsonArray(names.map { JsonPrimitive(it) })) })

suspend fun HostClient.setMarketKeys(serverId: String, values: Map<String, String?>): Map<String, List<String>> =
    call("marketplace.setKeys", buildJsonObject {
        put("patch", buildJsonObject {
            put("serverId", serverId)
            put("values", JsonObject(values.mapValues { it.value?.let { v -> JsonPrimitive(v) } ?: JsonNull }))
        })
    })

/** 发起托管 MCP 服务器的 OAuth 登录；移动端默认带 `openOnHost = true` 请求主机尝试本地拉起浏览器。 */
suspend fun HostClient.marketConnect(
    serverId: String,
    openOnHost: Boolean = true,
): ConnectStart = call("market.connect", buildJsonObject {
    put("serverId", serverId)
    if (openOnHost) put("openOnHost", true)
})

/** [marketConnect] 的兼容别名，默认 `openOnHost = true`。 */
suspend fun HostClient.connectServer(
    serverId: String,
    openOnHost: Boolean = true,
): ConnectStart = marketConnect(serverId = serverId, openOnHost = openOnHost)

/** 请求主机在本地浏览器重新打开进行中的 OAuth 登录链接（仅接受 loginId，由主机查表打开）。 */
suspend fun HostClient.marketOpenConnect(loginId: String): MarketOpenConnectResult =
    call("market.openConnect", buildJsonObject { put("loginId", loginId) })

suspend fun HostClient.cancelConnect(loginId: String) {
    send("market.cancelConnect", buildJsonObject { put("loginId", loginId) })
}

suspend fun HostClient.disconnectServer(serverId: String) {
    send("market.disconnect", buildJsonObject { put("serverId", serverId) })
}

suspend fun HostClient.addSkill(source: SkillSource): MarketSkill =
    call("market.addSkill", buildJsonObject { put("source", source.toJson()) })

/** Reads SKILL.md and file list for an installed, built-in, or local skill. */
suspend fun HostClient.skillFiles(
    id: String,
    kind: String? = null,
    path: String? = null,
): SkillFilesResult = call("market.skillFiles", buildJsonObject {
    put("id", id)
    if (kind != null) put("kind", kind)
    if (path != null) put("path", path)
})

/** Re-reads SKILL.md metadata for an installed skill and persists updates. */
suspend fun HostClient.reloadSkill(id: String): MarketSkill =
    call("market.reloadSkill", buildJsonObject { put("id", id) })

/** Pre-flight preview for a local skill folder without writing anything. */
suspend fun HostClient.previewLocalSkill(path: String): LocalSkillPreview =
    call("market.previewLocalSkill", buildJsonObject { put("path", path) })

/** Imports an external agent skill directory into Kettu's managed library. */
suspend fun HostClient.importExternalSkill(
    path: String,
    agents: MarketAgents? = null,
    conflict: ExternalSkillConflictStrategy? = null,
    newName: String? = null,
): ExternalSkillImportResult = call("market.importExternalSkill", buildJsonObject {
    put("path", path)
    if (agents != null) put("agents", ModelJson.encodeToJsonElement(agents))
    if (conflict != null) put("conflict", conflict.rawValue)
    if (newName != null) put("newName", newName)
})

/** Checks upstream updates for installed managed skills. */
suspend fun HostClient.checkSkillUpdates(ids: List<String>? = null): SkillUpdatesResult =
    call(
        "market.checkSkillUpdates",
        if (ids != null) buildJsonObject { put("ids", JsonArray(ids.map { JsonPrimitive(it) })) }
        else JsonObject(emptyMap()),
    )

/** Lists Kettu built-in skills with full metadata and SKILL.md contents. */
suspend fun HostClient.builtinSkills(): BuiltinSkillsResult = call("market.builtinSkills")

/** Lists terminal skills directory sync status per agent. */
suspend fun HostClient.skillTerminal(): List<SkillTerminalRow> = call("market.skillTerminal")

/** Toggles managed symlink sync for an agent's terminal skills directory. */
suspend fun HostClient.setSkillTerminal(agentId: String, on: Boolean): List<SkillTerminalRow> =
    call("market.setSkillTerminal", buildJsonObject {
        put("agentId", agentId)
        put("on", on)
    })

/** Lists installed custom commands and roles with origin metadata. */
suspend fun HostClient.commandsAndRoles(): CommandsAndRolesResult = call("market.commandsAndRoles")

/** 检测手动添加的远程 MCP URL 所需的 OAuth 流程（`browser`、`device` 或 null）。 */
suspend fun HostClient.detectSignIn(url: String, headers: List<Pair<String, String>>): String? {
    val answer = channel.request("market.detectSignIn", buildJsonObject {
        put("url", url)
        put(
            "headers",
            JsonArray(
                headers.map { (name, value) ->
                    buildJsonObject {
                        put("name", name)
                        put("value", value)
                    }
                },
            ),
        )
    }) as? JsonObject
    return (answer?.get("oauth") as? JsonObject)?.str("flow")
}

// ----------------------------------------------------------------------------
// Kettu 社区市场与 .mcpb 包安装流程
// ----------------------------------------------------------------------------

suspend fun HostClient.marketCommunity(
    query: String? = null,
    kind: String? = null,
    category: String? = null,
    publisher: String? = null,
    sort: MarketDirectorySort? = null,
    runtimeTier: String? = null,
    cursor: String? = null,
    refresh: Boolean = false,
): CommunityDirectory = call<CommunityDirectory>("market.community", buildJsonObject {
    if (!query.isNullOrEmpty()) put("q", query)
    if (!kind.isNullOrEmpty()) put("kind", kind)
    if (!category.isNullOrEmpty()) put("category", category)
    if (!publisher.isNullOrEmpty()) put("publisher", publisher)
    if (sort != null) put("sort", sort.rawValue)
    if (!runtimeTier.isNullOrEmpty()) put("runtimeTier", runtimeTier)
    if (!cursor.isNullOrEmpty()) put("cursor", cursor)
    if (refresh) put("refresh", true)
}).let { page ->
    page.copy(items = page.items.filter { item ->
        item.official == true && item.visibility == sh.kettu.kit.model.ListingVisibility.EVERYONE
    })
}

suspend fun HostClient.communityListing(id: String): CommunityListing =
    call("market.communityListing", buildJsonObject { put("id", id) })

suspend fun HostClient.communityWorkflow(id: String): CommunityWorkflow =
    call("market.communityWorkflow", buildJsonObject { put("id", id) })

suspend fun HostClient.communityInstalled(refresh: Boolean = false): CommunityInstalled =
    call("market.communityInstalled", if (refresh) buildJsonObject { put("refresh", true) } else JsonObject(emptyMap()))

/** 将社区 Workflow 写入本机库；传 `approve = true` 时在浏览流程图后一步完成安装并批准。 */
suspend fun HostClient.addCommunityWorkflow(id: String, approve: Boolean? = null): WorkflowEntry =
    call("market.addCommunityWorkflow", buildJsonObject {
        put("id", id)
        if (approve != null) put("approve", approve)
    })

suspend fun HostClient.reportCommunity(id: String, message: String) {
    send("market.reportCommunity", buildJsonObject {
        put("id", id)
        put("message", message)
    })
}

suspend fun HostClient.bundlePrepare(id: String): BundlePlan =
    call("market.bundlePrepare", buildJsonObject { put("id", id) })

/** Stages and validates a local `.mcpb` bundle file on the host without running it. */
suspend fun HostClient.bundlePrepareLocal(path: String): BundlePlan =
    call("market.bundlePrepareLocal", buildJsonObject { put("path", path) })

suspend fun HostClient.bundleCommit(token: String, values: Map<String, String>): CatalogServer =
    call("market.bundleCommit", buildJsonObject {
        put("token", token)
        put("values", JsonObject(values.mapValues { JsonPrimitive(it.value) }))
    })

suspend fun HostClient.bundleCancel(token: String) {
    send("market.bundleCancel", buildJsonObject { put("token", token) })
}

// ----------------------------------------------------------------------------
// Published 发布管理
// ----------------------------------------------------------------------------

suspend fun HostClient.marketAccount(): MarketAccount? {
    val result = channel.request("market.account") as? JsonObject
    val accountEl = result?.get("account")
    if (accountEl == null || accountEl is JsonNull) return null
    return ModelJson.decodeFromJsonElement(accountEl)
}

suspend fun HostClient.marketPublished(): MarketPublished = call("market.published")

suspend fun HostClient.setPublisher(handle: String): MarketPublisher =
    call("market.setPublisher", buildJsonObject { put("handle", handle) })

suspend fun HostClient.updateListing(id: String, change: ListingChange): MineListing =
    call("market.updateListing", buildJsonObject {
        put("id", id)
        put("change", change.toJson())
    })

suspend fun HostClient.withdrawVersion(id: String, version: String): MineListing =
    call("market.withdrawVersion", buildJsonObject {
        put("id", id)
        put("version", version)
    })

suspend fun HostClient.deleteListing(id: String) {
    send("market.deleteListing", buildJsonObject { put("id", id) })
}

suspend fun HostClient.versionFiles(id: String, version: String): MarketVersionFiles =
    call("market.versionFiles", buildJsonObject {
        put("id", id)
        put("version", version)
    })

suspend fun HostClient.discardPublishDraft(id: String) {
    send("market.discardPublishDraft", buildJsonObject { put("id", id) })
}

suspend fun HostClient.checkFolder(path: String, draftId: String? = null): PublishPlan =
    call("market.checkFolder", buildJsonObject {
        put("path", path)
        if (draftId != null) put("draftId", draftId)
    })

suspend fun HostClient.publishFolder(
    path: String,
    draftId: String? = null,
    visibility: PublishVisibility? = null,
    notes: String? = null,
    handle: String? = null,
): PublishResult = call("market.publishFolder", buildJsonObject {
    put("path", path)
    if (draftId != null) put("draftId", draftId)
    if (visibility != null) put("visibility", visibility.rawValue)
    if (notes != null) put("notes", notes)
    if (handle != null) put("handle", handle)
})

// ----------------------------------------------------------------------------
// Plugins、命令与角色
// ----------------------------------------------------------------------------

@Serializable
private data class PluginListWire(val plugins: List<InstalledKettuPlugin> = emptyList())

@Serializable
private data class PluginRefListWire(val plugins: List<PluginRefSource> = emptyList())

@Serializable
private data class CommandListWire(val commands: List<KettuCommand> = emptyList())

@Serializable
private data class RoleListWire(val roles: List<KettuRole> = emptyList())

private suspend inline fun <reified T> HostClient.pluginCall(
    method: String,
    params: JsonObject = JsonObject(emptyMap()),
): T = try {
    call(method, params)
} catch (e: HostRpcException) {
    if (e.code == "unknown_method") throw HostRpcException(e.code, PluginsUnavailable.MESSAGE)
    throw e
}

private suspend fun HostClient.pluginSend(
    method: String,
    params: JsonObject = JsonObject(emptyMap()),
) {
    try {
        send(method, params)
    } catch (e: HostRpcException) {
        if (e.code == "unknown_method") throw HostRpcException(e.code, PluginsUnavailable.MESSAGE)
        throw e
    }
}

suspend fun HostClient.plugins(): List<InstalledKettuPlugin> =
    pluginCall<PluginListWire>("plugins.list").plugins

suspend fun HostClient.inspectPlugin(source: PluginSource): PluginPlan =
    pluginCall("plugins.inspect", buildJsonObject { put("source", ModelJson.encodeToJsonElement(source)) })

suspend fun HostClient.installPlugin(token: String): InstalledKettuPlugin =
    pluginCall("plugins.install", buildJsonObject { put("token", token) })

suspend fun HostClient.discardPlugin(token: String) {
    pluginSend("plugins.discard", buildJsonObject { put("token", token) })
}

suspend fun HostClient.uninstallPlugin(id: String) {
    pluginSend("plugins.uninstall", buildJsonObject { put("pluginId", id) })
}

suspend fun HostClient.setPluginEnabled(id: String, enabled: Boolean): InstalledKettuPlugin =
    pluginCall("plugins.setEnabled", buildJsonObject {
        put("pluginId", id)
        put("enabled", enabled)
    })

suspend fun HostClient.setPluginSetting(
    id: String,
    key: String,
    value: PluginSettingValue,
): InstalledKettuPlugin = pluginCall("plugins.setSetting", buildJsonObject {
    put("pluginId", id)
    put("key", key)
    put("value", value.toJson())
})

suspend fun HostClient.setPluginSecret(
    id: String,
    key: String,
    value: String?,
): InstalledKettuPlugin = pluginCall("plugins.setSecret", buildJsonObject {
    put("pluginId", id)
    put("key", key)
    put("value", value?.let { JsonPrimitive(it) } ?: JsonNull)
})

/** 更新插件单个通知渠道订阅的通知类型列表；传空列表即关闭该渠道。 */
suspend fun HostClient.setPluginChannelKinds(
    id: String,
    channel: String,
    kinds: List<String>,
): InstalledKettuPlugin = pluginCall("plugins.setChannelKinds", buildJsonObject {
    put("pluginId", id)
    put("channel", channel)
    put("kinds", JsonArray(kinds.map { JsonPrimitive(it) }))
})

/** 更新插件工具分配给哪些 Agent。 */
suspend fun HostClient.setPluginToolAgents(
    id: String,
    agents: MarketAgents,
): InstalledKettuPlugin = pluginCall("plugins.setToolAgents", buildJsonObject {
    put("pluginId", id)
    put("agents", ModelJson.encodeToJsonElement(agents))
})

/** 重新加载本地开发中的插件目录。 */
suspend fun HostClient.reloadPlugin(id: String): InstalledKettuPlugin =
    pluginCall("plugins.reload", buildJsonObject { put("pluginId", id) })

/** 拉取插件声明式视图的实时渲染数据（失败时返回 `PluginViewResult.Failed`，不抛异常）。 */
suspend fun HostClient.pluginViewData(
    pluginId: String,
    viewId: String,
    params: Map<String, String> = emptyMap(),
): PluginViewResult = pluginCall("plugins.viewData", buildJsonObject {
    put("pluginId", pluginId)
    put("viewId", viewId)
    if (params.isNotEmpty()) put("params", JsonObject(params.mapValues { JsonPrimitive(it.value) }))
})

/** 触发插件视图内的按钮或表单提交动作。 */
suspend fun HostClient.pluginViewAction(
    pluginId: String,
    viewId: String,
    action: String,
    row: String? = null,
    values: Map<String, PluginSettingValue>? = null,
    params: Map<String, String> = emptyMap(),
): PluginViewActionResult = pluginCall("plugins.viewAction", buildJsonObject {
    put("pluginId", pluginId)
    put("viewId", viewId)
    put("action", action)
    if (row != null) put("row", row)
    if (!values.isNullOrEmpty()) put("values", JsonObject(values.mapValues { it.value.toJson() }))
    if (params.isNotEmpty()) put("params", JsonObject(params.mapValues { JsonPrimitive(it.value) }))
})

/** 运行插件向命令/搜索面板注册的独立动作。 */
suspend fun HostClient.pluginActionRun(
    pluginId: String,
    actionId: String,
): PluginViewActionResult = pluginCall("plugins.actionRun", buildJsonObject {
    put("pluginId", pluginId)
    put("actionId", actionId)
})

suspend fun HostClient.checkPluginUpdates(id: String? = null): List<InstalledKettuPlugin> =
    pluginCall<PluginListWire>(
        "plugins.checkUpdates",
        if (id != null) buildJsonObject { put("pluginId", id) } else JsonObject(emptyMap()),
    ).plugins

suspend fun HostClient.applyPluginUpdate(id: String): InstalledKettuPlugin =
    pluginCall("plugins.applyUpdate", buildJsonObject { put("pluginId", id) })

suspend fun HostClient.declinePluginUpdate(id: String): InstalledKettuPlugin =
    pluginCall("plugins.declineUpdate", buildJsonObject { put("pluginId", id) })

suspend fun HostClient.rollBackPlugin(id: String): InstalledKettuPlugin =
    pluginCall("plugins.rollBack", buildJsonObject { put("pluginId", id) })

suspend fun HostClient.ownPlugins(refresh: Boolean = false): AgentOwnPlugins =
    call("market.ownPlugins", if (refresh) buildJsonObject { put("refresh", true) } else JsonObject(emptyMap()))

suspend fun HostClient.pluginRefs(): List<PluginRefSource> =
    pluginCall<PluginRefListWire>("plugins.refs").plugins

suspend fun HostClient.searchMentions(
    pluginId: String,
    source: String,
    query: String,
): PluginMentionResult = pluginCall("plugins.mentionSearch", buildJsonObject {
    put("pluginId", pluginId)
    put("source", source)
    put("query", query)
})

suspend fun HostClient.pluginLinkCard(
    pluginId: String,
    link: String,
    url: String,
): PluginLinkResult = pluginCall("plugins.linkCard", buildJsonObject {
    put("pluginId", pluginId)
    put("link", link)
    put("url", url)
})

suspend fun HostClient.kettuCommands(): List<KettuCommand> =
    pluginCall<CommandListWire>("commands.list").commands

suspend fun HostClient.kettuRoles(): List<KettuRole> =
    pluginCall<RoleListWire>("roles.list").roles

@Serializable
private data class BotTemplateWire(
    val slug: String,
    val title: String,
    val body: String,
    val version: String? = null,
)

/** A copy of the selected instructions only. Keep the Bot's own model and grants. */
suspend fun HostClient.botInstructions(role: KettuRole): String {
    val draft = call<BotTemplateWire>("roles.read", buildJsonObject { put("name", role.ref) })
    if ((draft.version != null) != (role.origin == CommandOrigin.User) ||
        (role.version != null && draft.version != role.version) ||
        (role.ref != draft.slug && role.ref != role.origin.qualifier + ":" + draft.slug) ||
        role.title != draft.title
    ) {
        throw HostRpcException("template_changed", "The role template has changed.")
    }
    return draft.body
}
