package cn.sparkon.tutti.theme

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.addTheme
import sh.kettu.kit.client.hostThemes
import sh.kettu.kit.client.installCatalogTheme
import sh.kettu.kit.client.removeTheme
import sh.kettu.kit.client.replaceTheme
import sh.kettu.kit.client.themeCatalog
import sh.kettu.kit.model.CatalogTheme
import sh.kettu.kit.model.HostThemes
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.KettuThemeConstants
import sh.kettu.kit.model.ThemeCatalogState
import sh.kettu.kit.model.ThemeColorRGBA
import sh.kettu.kit.model.ThemeInstallResponse

/**
 * Local typography preference applied across reading and interface surfaces.
 * Defaults to [Default] (system sans-serif UI + Source Serif 4 editorial headings + JetBrains Mono code).
 */
enum class ThemeFontPreference(val key: String) {
    Default("default"),
    Serif("serif"),
    Monospace("mono");

    fun resolveBodyFontFamily(): FontFamily? = when (this) {
        Default -> null
        Serif -> KettuSerifFont
        Monospace -> KettuMonoFont
    }

    companion object {
        fun fromKey(key: String?): ThemeFontPreference =
            entries.firstOrNull { it.key == key } ?: Default
    }
}

/** Persistence abstraction so [ThemeStore] is cleanly unit-testable on JVM without Android runtime. */
interface ThemePersistence {
    fun getString(key: String): String?
    fun putString(key: String, value: String?)
}

private class SharedPreferencesThemePersistence(context: Context) : ThemePersistence {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    override fun getString(key: String): String? = prefs.getString(key, null)

    override fun putString(key: String, value: String?) {
        prefs.edit().apply {
            if (value == null) remove(key) else putString(key, value)
        }.apply()
    }

    companion object {
        private const val PREFS_NAME = "kettu_themes_store_v1"
    }
}

/** Immutable snapshot of the local theme engine state on this Android device. */
@Immutable
data class ThemeStoreState(
    val selectedId: String = KettuThemeConstants.BUILTIN_ID,
    val installed: List<InstalledTheme> = emptyList(),
    val catalog: ThemeCatalogState? = null,
    val loadingThemes: Boolean = false,
    val loadingCatalog: Boolean = false,
    val catalogError: String? = null,
    val installingId: String? = null,
    val sourceHostId: String? = null,
    val sourceHostName: String? = null,
    val fontPreference: ThemeFontPreference = ThemeFontPreference.Default,
    val generation: Int = 0,
) {
    /** Currently selected installed theme, or `null` when built-in Kettu is active. */
    val activeInstalledTheme: InstalledTheme?
        get() = if (selectedId == KettuThemeConstants.BUILTIN_ID) {
            null
        } else {
            installed.firstOrNull { it.id == selectedId }
        }

    /** Human-readable name of the active theme (`"Kettu"` or installed theme name). */
    val activeThemeName: String
        get() = activeInstalledTheme?.theme?.name ?: "Kettu"

    val isDefaultTheme: Boolean
        get() = activeInstalledTheme == null

    val isBuiltin: Boolean
        get() = selectedId == KettuThemeConstants.BUILTIN_ID

    /** Parsed light-mode CSS token overrides for the active theme (empty for built-in Kettu). */
    val lightOverrides: Map<String, ThemeColorRGBA>
        get() = activeInstalledTheme?.let {
            parseThemeColorOverrides(it.theme.light.resolvedColors())
        } ?: emptyMap()

    /** Parsed dark-mode CSS token overrides for the active theme (empty for built-in Kettu). */
    val darkOverrides: Map<String, ThemeColorRGBA>
        get() = activeInstalledTheme?.let {
            parseThemeColorOverrides(it.theme.dark.resolvedColors())
        } ?: emptyMap()

    /** Resolves the effective [KettuColors] palette for light or dark mode. */
    fun resolveColors(isDark: Boolean): KettuColors {
        val base = if (isDark) DarkKettuColors else LightKettuColors
        val overrides = if (isDark) darkOverrides else lightOverrides
        return base.withThemeOverrides(overrides)
    }
}

/**
 * Manages color themes on this Android device: tracks the chosen theme (`kettu` or an installed
 * theme from a connected computer), caches installed themes locally across restarts, applies
 * light/dark CSS token overrides live through [KettuTheme], and manages remote theme catalog
 * browsing, `.json` file import, conflict replacement, and removal.
 *
 * Exported cleanly for Integration to pass into [KettuTheme] at the app root or read via
 * [LocalThemeStore] / [rememberThemeStore].
 */
class ThemeStore(
    private val persistence: ThemePersistence,
) {
    private val _state: MutableStateFlow<ThemeStoreState>

    val state: StateFlow<ThemeStoreState>
        get() = _state.asStateFlow()

    init {
        val savedId = persistence.getString(KEY_SELECTED_ID) ?: KettuThemeConstants.BUILTIN_ID
        val savedHostName = persistence.getString(KEY_SOURCE_HOST_NAME)
        val savedFont = ThemeFontPreference.fromKey(persistence.getString(KEY_FONT_PREF))
        val cachedInstalled = persistence.getString(KEY_INSTALLED_CACHE)?.let { raw ->
            runCatching { ThemeJson.decodeFromString<List<InstalledTheme>>(raw) }.getOrNull()
        } ?: emptyList()
        val effectiveId = if (savedId == KettuThemeConstants.BUILTIN_ID || cachedInstalled.any { it.id == savedId }) {
            savedId
        } else {
            KettuThemeConstants.BUILTIN_ID
        }
        _state = MutableStateFlow(
            ThemeStoreState(
                selectedId = effectiveId,
                installed = cachedInstalled,
                sourceHostName = savedHostName,
                fontPreference = savedFont,
            ),
        )
    }

    /**
     * Resolves which computer stores and fetches themes: the selected computer filter if online,
     * otherwise the first online computer owned by this user, otherwise any online computer.
     */
    fun targetHost(app: AppModel): HostModel? {
        val hosts = app.state.value.hosts
        val filterId = app.state.value.hostFilter
        if (filterId != null) {
            val preferred = hosts.firstOrNull { it.id == filterId && it.state.value.linkVisual == HostLinkVisual.Online }
            if (preferred != null) return preferred
        }
        return hosts.firstOrNull { it.state.value.linkVisual == HostLinkVisual.Online }
    }

    /** Fetches installed themes from [host] and caches them locally on this phone. */
    suspend fun refresh(host: HostModel?) {
        if (host == null || !host.isOnline) return
        _state.update { it.copy(loadingThemes = true) }
        try {
            val result = host.client.hostThemes()
            applyHostThemesSnapshot(result, hostId = host.id, hostName = host.state.value.name)
        } catch (_: Throwable) {
            // Older hosts without `themes.get` keep the local cache intact.
        } finally {
            _state.update { it.copy(loadingThemes = false) }
        }
    }

    /** Applies a newly received [HostThemes] snapshot (from `themes.get` or `themes.changed` event). */
    fun applyHostThemesSnapshot(
        themes: HostThemes,
        hostId: String? = _state.value.sourceHostId,
        hostName: String? = _state.value.sourceHostName,
    ) {
        val installed = themes.installed
        persistInstalled(installed)
        if (!hostName.isNullOrBlank()) {
            persistence.putString(KEY_SOURCE_HOST_NAME, hostName)
        }
        val currentSelected = _state.value.selectedId
        val nextSelected = if (
            currentSelected != KettuThemeConstants.BUILTIN_ID &&
            installed.none { it.id == currentSelected }
        ) {
            persistence.putString(KEY_SELECTED_ID, KettuThemeConstants.BUILTIN_ID)
            KettuThemeConstants.BUILTIN_ID
        } else {
            currentSelected
        }
        _state.update { cur ->
            cur.copy(
                selectedId = nextSelected,
                installed = installed,
                sourceHostId = hostId ?: cur.sourceHostId,
                sourceHostName = hostName ?: cur.sourceHostName,
                generation = cur.generation + 1,
            )
        }
    }

    /** Loads the remote theme catalog via [host] (`themes.catalog`). */
    suspend fun loadCatalog(host: HostModel?, refresh: Boolean = false) {
        if (host == null || !host.isOnline) {
            _state.update { it.copy(catalogError = KettuStrings.t("No computer is online right now.")) }
            return
        }
        _state.update { it.copy(loadingCatalog = true, catalogError = null) }
        try {
            val result = host.client.themeCatalog(refresh = refresh)
            val hostName = host.state.value.name
            persistence.putString(KEY_SOURCE_HOST_NAME, hostName)
            val err = if (!result.isOk) catalogProblemText(result.status, hostName) else null
            _state.update { cur ->
                cur.copy(
                    catalog = result,
                    sourceHostId = host.id,
                    sourceHostName = hostName,
                    catalogError = err,
                )
            }
        } catch (err: Throwable) {
            _state.update { it.copy(catalogError = err.message ?: KettuStrings.t("Couldn't load themes")) }
        } finally {
            _state.update { it.copy(loadingCatalog = false) }
        }
    }

    /** Selects a theme locally on this phone (`kettu` or an installed theme id) and updates UI immediately. */
    fun select(id: String) {
        val valid = id == KettuThemeConstants.BUILTIN_ID || _state.value.installed.any { it.id == id }
        val next = if (valid) id else KettuThemeConstants.BUILTIN_ID
        persistence.putString(KEY_SELECTED_ID, next)
        _state.update { it.copy(selectedId = next, generation = it.generation + 1) }
    }

    /** Resets the local device theme back to built-in Kettu. */
    fun resetToDefault() {
        select(KettuThemeConstants.BUILTIN_ID)
    }

    /** Sets the local typography preference and persists it across restarts. */
    fun setFontPreference(preference: ThemeFontPreference) {
        persistence.putString(KEY_FONT_PREF, preference.key)
        _state.update { it.copy(fontPreference = preference, generation = it.generation + 1) }
    }

    /** Installs a catalog theme onto [host], refreshes installed themes, and optionally activates it. */
    suspend fun installCatalog(
        theme: CatalogTheme,
        host: HostModel,
        activate: Boolean = true,
    ): ThemeInstallResponse {
        _state.update { it.copy(installingId = theme.id) }
        return try {
            val response = host.client.installCatalogTheme(id = theme.id)
            if (response.status == "installed" && !response.id.isNullOrBlank()) {
                refresh(host)
                loadCatalog(host, refresh = false)
                if (activate) {
                    select(response.id!!)
                }
            }
            response
        } finally {
            _state.update { it.copy(installingId = null) }
        }
    }

    /** Installs a `.json` theme file onto [host] (`themes.add`). */
    suspend fun installFile(
        fileName: String,
        text: String,
        host: HostModel,
        activate: Boolean = true,
    ): ThemeInstallResponse {
        val response = host.client.addTheme(file = fileName, text = text)
        if (response.status == "installed" && !response.id.isNullOrBlank()) {
            refresh(host)
            if (activate) {
                select(response.id!!)
            }
        }
        return response
    }

    /** Confirms replacing an existing theme after `themes.add` returned `conflict` (`themes.replace`). */
    suspend fun replaceConflict(
        token: String,
        host: HostModel,
        activate: Boolean = true,
    ): ThemeInstallResponse {
        val response = host.client.replaceTheme(token = token)
        if (response.status == "installed" && !response.id.isNullOrBlank()) {
            refresh(host)
            if (activate) {
                select(response.id!!)
            }
        }
        return response
    }

    /** Removes an installed theme from [host] (`themes.remove`) and falls back to Kettu if selected. */
    suspend fun remove(theme: InstalledTheme, host: HostModel) {
        host.client.removeTheme(id = theme.id)
        val remaining = _state.value.installed.filterNot { it.id == theme.id }
        persistInstalled(remaining)
        val nextSelected = if (_state.value.selectedId == theme.id) {
            persistence.putString(KEY_SELECTED_ID, KettuThemeConstants.BUILTIN_ID)
            KettuThemeConstants.BUILTIN_ID
        } else {
            _state.value.selectedId
        }
        _state.update { cur ->
            cur.copy(
                selectedId = nextSelected,
                installed = remaining,
                generation = cur.generation + 1,
            )
        }
        loadCatalog(host, refresh = false)
    }

    private fun persistInstalled(list: List<InstalledTheme>) {
        val encoded = runCatching { ThemeJson.encodeToString(list) }.getOrNull()
        persistence.putString(KEY_INSTALLED_CACHE, encoded)
    }

    companion object {
        private val ThemeJson = Json {
            ignoreUnknownKeys = true
            encodeDefaults = false
        }
        private const val KEY_SELECTED_ID = "kettu.theme.selectedId.v1"
        private const val KEY_INSTALLED_CACHE = "kettu.theme.installedCache.v1"
        private const val KEY_SOURCE_HOST_NAME = "kettu.theme.sourceHostName.v1"
        private const val KEY_FONT_PREF = "kettu.theme.fontPref.v1"

        @Volatile
        private var instance: ThemeStore? = null

        /** Returns the app-wide singleton [ThemeStore] backed by SharedPreferences. */
        fun getInstance(context: Context): ThemeStore =
            instance ?: synchronized(this) {
                instance ?: ThemeStore(SharedPreferencesThemePersistence(context.applicationContext)).also {
                    instance = it
                }
            }

        private fun catalogProblemText(status: String, hostName: String): String = when (status) {
            "unreachable" -> KettuStrings.tf(
                "%@ couldn't reach the theme catalog. Check its connection and try again.",
                hostName,
            )
            "newer-format" -> KettuStrings.tf(
                "Update Kettu on %@ to browse newer themes from the catalog.",
                hostName,
            )
            else -> KettuStrings.t("The theme catalog returned an unreadable response.")
        }
    }
}

/** CompositionLocal exposing the active [ThemeStore] throughout the Compose tree. */
val LocalThemeStore = staticCompositionLocalOf<ThemeStore?> { null }

/** CompositionLocal exposing the active [ThemeFontPreference]. */
val LocalFontPreference = staticCompositionLocalOf { ThemeFontPreference.Default }

/** Returns the active [ThemeStore] from composition or lazily initializes the singleton. */
@Composable
fun rememberThemeStore(): ThemeStore {
    val provided = LocalThemeStore.current
    if (provided != null) return provided
    val context = LocalContext.current
    return ThemeStore.getInstance(context)
}

/** Preview colors extracted for a built-in, installed, or catalog theme in one color mode. */
@Immutable
data class ThemePreviewColors(
    val bg: Color,
    val card: Color,
    val subtle: Color,
    val ink: Color,
    val line: Color,
    val accent: Color,
    val bar: Color,
    val edge: Color,
) {
    companion object {
        fun kettu(dark: Boolean): ThemePreviewColors = ThemePreviewColors(
            bg = if (dark) Color(0xFF141416) else Color(0xFFFFFFFF),
            card = if (dark) Color(0xFF212124) else Color(0xFFFFFFFF),
            subtle = if (dark) Color(0xFF2A2A2D) else Color(0xFFEEEEF0),
            ink = if (dark) Color.White.copy(alpha = 0.86f) else Color.Black.copy(alpha = 0.78f),
            line = if (dark) Color.White.copy(alpha = 0.17f) else Color.Black.copy(alpha = 0.13f),
            accent = Color(0xFFF2581B),
            bar = if (dark) Color(0xFF343438).copy(alpha = 0.90f) else Color.White.copy(alpha = 0.85f),
            edge = if (dark) Color.White.copy(alpha = 0.14f) else Color.Black.copy(alpha = 0.10f),
        )

        fun from(colors: Map<String, String>, dark: Boolean): ThemePreviewColors {
            val base = kettu(dark)
            fun pick(vararg keys: String): Color? {
                for (key in keys) {
                    val css = colors[key] ?: continue
                    val rgba = ThemeColorRGBA.parse(css) ?: continue
                    return rgba.toComposeColor()
                }
                return null
            }
            val bg = pick("bg-app") ?: base.bg
            val card = pick("bg-surface") ?: bg
            val subtle = pick("bg-subtle", "bg-sidebar") ?: base.subtle
            val ink = pick("text-primary") ?: base.ink
            val line = pick("border-default") ?: base.line
            val accent = pick("attention-dot", "attention", "control-on") ?: base.accent
            val bar = pick("bg-raised", "bg-surface") ?: base.bar
            val edge = pick("border-strong", "border-default") ?: base.edge
            return ThemePreviewColors(
                bg = bg,
                card = card,
                subtle = subtle,
                ink = ink,
                line = line,
                accent = accent,
                bar = bar,
                edge = edge,
            )
        }

        fun from(installed: InstalledTheme?, dark: Boolean): ThemePreviewColors {
            if (installed == null) return kettu(dark)
            val variant = if (dark) installed.theme.dark else installed.theme.light
            return from(variant.resolvedColors(), dark)
        }
    }
}
