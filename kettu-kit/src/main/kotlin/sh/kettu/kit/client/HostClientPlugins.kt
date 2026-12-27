package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.PluginFormValue
import sh.kettu.kit.model.PluginPanelId
import sh.kettu.kit.model.PluginViewActionResult
import sh.kettu.kit.model.PluginViewResult

/**
 * Panel-oriented plugin RPC helpers (`plugins.list`, `plugins.viewData`, `plugins.viewAction`,
 * `plugins.actionRun`) complementing [HostClientMarket].
 */

/**
 * Lists installed plugins on the host (`plugins.list`, wrapped as `{ "plugins": [...] }`),
 * returning an empty list on older hosts without `plugins.list` or when the payload/field is
 * empty or malformed.
 */
suspend fun HostClient.installedPanelPlugins(): List<InstalledKettuPlugin> = try {
    val result = channel.request("plugins.list") as? JsonObject
    val items = result?.get("plugins") as? JsonArray ?: return emptyList()
    items.mapNotNull { item ->
        runCatching { ModelJson.decodeFromJsonElement<InstalledKettuPlugin>(item) }.getOrNull()
    }
} catch (e: HostRpcException) {
    if (e.isMethodUnavailable) emptyList() else throw e
}

/** Loads the declarative view payload for a Workbench plugin panel (`plugins.viewData`). */
suspend fun HostClient.pluginPanelViewData(
    panelId: PluginPanelId,
    params: Map<String, JsonElement>? = null,
    sessionId: String? = null,
    projectPath: String? = null,
): PluginViewResult = call(
    "plugins.viewData",
    buildJsonObject {
        put("pluginId", panelId.pluginId)
        put("viewId", panelId.viewId)
        if (!params.isNullOrEmpty()) put("params", JsonObject(params))
        if (!sessionId.isNullOrEmpty()) put("sessionId", sessionId)
        if (!projectPath.isNullOrEmpty()) put("projectPath", projectPath)
    },
)

/** Convenience overload accepting string-valued open target parameters. */
suspend fun HostClient.pluginPanelViewDataStrings(
    panelId: PluginPanelId,
    params: Map<String, String> = emptyMap(),
    sessionId: String? = null,
    projectPath: String? = null,
): PluginViewResult = pluginPanelViewData(
    panelId = panelId,
    params = params.takeIf { it.isNotEmpty() }?.mapValues { JsonPrimitive(it.value) },
    sessionId = sessionId,
    projectPath = projectPath,
)

/** Invokes a declarative view action (`plugins.viewAction`) with optional row ID and form values. */
suspend fun HostClient.pluginPanelViewAction(
    panelId: PluginPanelId,
    action: String,
    row: String? = null,
    values: Map<String, PluginFormValue>? = null,
    params: Map<String, JsonElement>? = null,
    sessionId: String? = null,
    projectPath: String? = null,
): PluginViewActionResult = call(
    "plugins.viewAction",
    buildJsonObject {
        put("pluginId", panelId.pluginId)
        put("viewId", panelId.viewId)
        put("action", action)
        if (row != null) put("row", row)
        if (!values.isNullOrEmpty()) {
            put("values", JsonObject(values.mapValues { it.value.toJsonElement() }))
        }
        if (!params.isNullOrEmpty()) put("params", JsonObject(params))
        if (!sessionId.isNullOrEmpty()) put("sessionId", sessionId)
        if (!projectPath.isNullOrEmpty()) put("projectPath", projectPath)
    },
)

/** Runs a plugin command-palette action (`plugins.actionRun`). */
suspend fun HostClient.pluginPanelActionRun(
    pluginId: String,
    actionId: String,
    input: JsonElement? = null,
): PluginViewActionResult = call(
    "plugins.actionRun",
    buildJsonObject {
        put("pluginId", pluginId)
        put("actionId", actionId)
        if (input != null) put("input", input)
    },
)
