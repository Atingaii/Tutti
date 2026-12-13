package sh.kettu.kit.model

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

/**
 * Strongly typed identifier for a Workbench plugin panel (`"<pluginId>/<viewId>"`),
 * matching desktop and iOS `PluginPanelID`.
 */
data class PluginPanelId(
    val pluginId: String,
    val viewId: String,
) {
    val rawValue: String get() = "$pluginId/$viewId"

    companion object {
        fun parse(raw: String): PluginPanelId? {
            val slash = raw.indexOf('/')
            if (slash <= 0 || slash >= raw.lastIndex) return null
            val plugin = raw.substring(0, slash)
            val view = raw.substring(slash + 1)
            if (plugin.isEmpty() || view.isEmpty()) return null
            return PluginPanelId(pluginId = plugin, viewId = view)
        }
    }
}

/** Semantic tone for plugin view badges, mapping desktop/iOS tone tokens. */
enum class PluginViewTone(val rawValue: String) {
    NEUTRAL("neutral"),
    INFO("info"),
    ACCENT("accent"),
    OK("ok"),
    WARN("warn"),
    DANGER("danger");

    companion object {
        fun fromRaw(raw: String?): PluginViewTone = when (raw?.lowercase()) {
            "info" -> INFO
            "accent" -> ACCENT
            "ok", "success" -> OK
            "warn", "warning" -> WARN
            "danger", "error" -> DANGER
            else -> NEUTRAL
        }
    }
}

/** Structured error codes returned by `plugins.viewData` and `plugins.viewAction`. */
enum class PluginViewErrorCode(val rawValue: String) {
    NEEDS_SETUP("needs_setup"),
    OFFLINE("offline"),
    FAILED("failed"),
    NOT_FOUND("not_found"),
    DENIED("denied"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): PluginViewErrorCode = when (raw?.lowercase()) {
            "needs_setup" -> NEEDS_SETUP
            "offline" -> OFFLINE
            "failed" -> FAILED
            "not_found" -> NOT_FOUND
            "denied" -> DENIED
            else -> UNKNOWN
        }
    }
}

val PluginViewBadge.parsedTone: PluginViewTone
    get() = PluginViewTone.fromRaw(tone)

val PluginViewError.parsedCode: PluginViewErrorCode
    get() = PluginViewErrorCode.fromRaw(code)

/** Editable value for a plugin form field (`switch`, `choice`, or `text`). */
sealed class PluginFormValue {
    data class TextVal(val value: String) : PluginFormValue()
    data class BoolVal(val value: Boolean) : PluginFormValue()

    fun toSettingValue(): PluginSettingValue = when (this) {
        is TextVal -> PluginSettingValue.TextVal(value)
        is BoolVal -> PluginSettingValue.BoolVal(value)
    }

    fun toJsonElement(): JsonElement = when (this) {
        is TextVal -> JsonPrimitive(value)
        is BoolVal -> JsonPrimitive(value)
    }

    companion object {
        fun fromField(field: PluginFormField): PluginFormValue {
            val prim = field.value as? JsonPrimitive
            return when (field.type) {
                "switch" -> BoolVal(prim?.booleanOrNull ?: false)
                else -> TextVal(prim?.contentOrNull.orEmpty())
            }
        }
    }
}

/** A single Workbench-eligible plugin panel entry pairing an installed plugin with its pane view. */
data class PluginPanelEntry(
    val plugin: InstalledKettuPlugin,
    val view: PluginViewDecl,
) {
    val panelId: PluginPanelId get() = PluginPanelId(pluginId = plugin.id, viewId = view.id)
    val needsSetup: Boolean get() = plugin.state == InstalledKettuPlugin.State.NEEDS_SETUP

    fun displayTitle(locale: String): String {
        val pluginTitle = plugin.contents.shownTitle(locale)
        val viewTitle = view.shownTitle(locale)
        val panelCount = plugin.panelViews.size
        return if (panelCount <= 1) pluginTitle else viewTitle.ifBlank { pluginTitle }
    }
}

/** All views declared by this plugin that opt into the session Workbench (`pane == true`). */
val InstalledKettuPlugin.panelViews: List<PluginViewDecl>
    get() = contents.views.filter { it.pane == true }

/** Collects all enabled installed plugin panels eligible for the Workbench or Add-a-panel sheet. */
fun collectPluginPanels(plugins: List<InstalledKettuPlugin>): List<PluginPanelEntry> =
    plugins
        .filter { it.enabled }
        .flatMap { plugin ->
            plugin.panelViews.map { view -> PluginPanelEntry(plugin = plugin, view = view) }
        }
