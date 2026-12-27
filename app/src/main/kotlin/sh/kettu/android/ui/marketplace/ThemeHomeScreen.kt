package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemePreviewColors
import cn.sparkon.tutti.theme.ThemeStore
import cn.sparkon.tutti.theme.rememberThemeStore
import cn.sparkon.tutti.theme.toComposeColor
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.settings.ThemeMiniPhonePreview
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.KettuThemeMode
import sh.kettu.kit.model.KettuThemeOption
import sh.kettu.kit.model.KettuThemeOptionChoice
import sh.kettu.kit.model.KettuThemeOptionValue
import sh.kettu.kit.model.KettuThemeOptions
import sh.kettu.kit.model.ThemeColorRGBA
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Installed theme detail & customization home screen:
 * - Live Light/Dark miniature preview reflecting active declarative `options` in real time.
 * - "Theme options" section (swatch choice pills / sheet picker, KettuSwitch toggles, range sliders)
 *   with automatic hiding of desktop-only options and complete section hiding when none apply.
 * - Overflow `…` menu with Check for updates, View in Discover, Open plugin, and Remove.
 */
@Composable
fun ThemeHomeScreen(
    app: AppModel,
    host: HostModel?,
    themeId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    themeStore: ThemeStore = rememberThemeStore(),
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val themeState by themeStore.state.collectAsState()
    val hostUi = host?.state?.collectAsState()?.value
    val isOnline = host?.isOnline == true
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"

    val installed: InstalledTheme? = remember(themeState.installed, themeState.activeSnapshot, themeId) {
        themeState.installed.firstOrNull { it.id == themeId }
            ?: themeState.activeSnapshot?.takeIf { it.id == themeId }
    }

    var communityInstalled by remember(host?.id) {
        mutableStateOf(host?.marketplaceState?.state?.value?.communityInstalledState)
    }
    var showMoreMenu by remember { mutableStateOf(false) }
    var checkingUpdate by remember { mutableStateOf(false) }
    var updating by remember { mutableStateOf(false) }
    var confirmRemove by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(host?.id, isOnline) {
        if (host != null && isOnline && communityInstalled == null) {
            runCatching {
                val res = host.client.communityInstalled(refresh = false)
                communityInstalled = res
                host.marketplaceState.update { it.copy(communityInstalledState = res) }
            }
        }
    }

    val listingId = installed?.marketplace?.listingId
    val updateVersion = remember(communityInstalled, listingId, installed?.marketplace?.version) {
        if (listingId != null) {
            communityInstalled?.standings?.get(listingId)?.updateFrom(installed.marketplace?.version)
        } else {
            null
        }
    }
    val isActive = installed != null &&
        themeState.selectedId == installed.id &&
        themeState.brokenActiveTheme == null
    val storedOptions = remember(themeState.optionValuesByTheme, themeId) {
        themeState.optionValuesFor(themeId)
    }

    fun checkForUpdates() {
        val activeHost = host
        if (activeHost == null || !activeHost.isOnline) {
            app.showToast(KettuStrings.t("Computer is offline"))
            return
        }
        checkingUpdate = true
        error = null
        scope.launch {
            runCatching {
                val refreshedInstalled: CommunityInstalled? = runCatching {
                    activeHost.client.communityInstalled(refresh = true).also { res ->
                        communityInstalled = res
                        activeHost.marketplaceState.update { it.copy(communityInstalledState = res) }
                    }
                }.getOrNull()
                themeStore.refresh(activeHost)
                val latestVersion = listingId?.let { id ->
                    refreshedInstalled?.standings?.get(id)?.updateFrom(installed?.marketplace?.version)
                }
                if (latestVersion != null) {
                    app.showToast(KettuStrings.tf("Update v%@ available", latestVersion))
                } else {
                    app.showToast(KettuStrings.t("Up to date"))
                }
            }.onFailure { err ->
                error = err.message ?: KettuStrings.t("Couldn't check for updates")
            }
            checkingUpdate = false
        }
    }

    fun applyThemeUpdate() {
        val activeHost = host ?: return
        val lid = listingId ?: return
        val current = installed ?: return
        updating = true
        error = null
        scope.launch {
            runCatching {
                val res = themeStore.installMarketplace(
                    listingId = lid,
                    host = activeHost,
                    update = true,
                    use = false,
                )
                if (res.status == "installed") {
                    runCatching {
                        val refreshed = activeHost.client.communityInstalled(refresh = true)
                        communityInstalled = refreshed
                        activeHost.marketplaceState.update { it.copy(communityInstalledState = refreshed) }
                    }
                    app.showToast(KettuStrings.tf("Updated \"%@\"", current.theme.name))
                } else {
                    error = res.error?.let { ThemeStore.describeThemeError(it) }
                        ?: KettuStrings.t("Couldn't update theme")
                }
            }.onFailure { err ->
                error = err.message ?: KettuStrings.t("Couldn't update theme")
            }
            updating = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = installed?.theme?.name ?: KettuStrings.t("Theme"),
            onBack = onBack,
            trailing = {
                if (installed != null) {
                    Box {
                        MarketIconButton(
                            icon = KettuIcon.More,
                            enabled = !checkingUpdate && !updating,
                            onClick = { showMoreMenu = true },
                        )
                        DropdownMenu(
                            expanded = showMoreMenu,
                            onDismissRequest = { showMoreMenu = false },
                            containerColor = colors.raised,
                        ) {
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = if (checkingUpdate) {
                                            KettuStrings.t("Checking for updates…")
                                        } else {
                                            KettuStrings.t("Check for updates")
                                        },
                                        color = if (isOnline) colors.ink else colors.ink3,
                                    )
                                },
                                leadingIcon = {
                                    KettuIconView(
                                        icon = KettuIcon.Refresh,
                                        size = 18.dp,
                                        tint = if (isOnline) colors.ink2 else colors.ink3,
                                    )
                                },
                                enabled = isOnline && !checkingUpdate,
                                onClick = {
                                    showMoreMenu = false
                                    checkForUpdates()
                                },
                            )
                            if (listingId != null && host != null) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("View in Discover"), color = colors.ink) },
                                    leadingIcon = { KettuIconView(KettuIcon.Marketplace, size = 18.dp, tint = colors.ink2) },
                                    onClick = {
                                        showMoreMenu = false
                                        onNavigate(AppRoute.MarketItem(host.id, "community", listingId))
                                    },
                                )
                            }
                            installed.plugin?.let { plugin ->
                                if (host != null) {
                                    DropdownMenuItem(
                                        text = {
                                            Text(
                                                KettuStrings.tf("Plugin: %@", plugin.title),
                                                color = colors.ink,
                                            )
                                        },
                                        leadingIcon = {
                                            KettuIconView(KettuIcon.Puzzle, size = 18.dp, tint = colors.ink2)
                                        },
                                        onClick = {
                                            showMoreMenu = false
                                            onNavigate(AppRoute.PluginHome(host.id, plugin.id))
                                        },
                                    )
                                }
                            }
                            if (!installed.isFromPlugin && host != null && isOnline) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Remove"), color = colors.dangerStrong) },
                                    leadingIcon = {
                                        KettuIconView(KettuIcon.Trash, size = 18.dp, tint = colors.dangerStrong)
                                    },
                                    onClick = {
                                        showMoreMenu = false
                                        confirmRemove = true
                                    },
                                )
                            }
                        }
                    }
                }
            },
        )

        if (installed == null) {
            Box(
                modifier = Modifier.fillMaxSize().padding(24.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = KettuStrings.t("This theme is no longer installed."),
                    style = KettuType.body,
                    color = colors.ink3,
                )
            }
            return@Column
        }

        val initialPreviewMode = installed.theme.pinnedMode
            ?: if (colors.isDark) KettuThemeMode.DARK else KettuThemeMode.LIGHT
        var previewMode by remember(installed.id) { mutableStateOf(initialPreviewMode) }
        val activePreviewMode = installed.theme.pinnedMode ?: previewMode
        val livePreview = remember(installed, activePreviewMode, storedOptions) {
            ThemePreviewColors.from(
                installed = installed,
                dark = activePreviewMode == KettuThemeMode.DARK,
                optionValues = storedOptions,
            )
        }
        val visibleOptions = remember(installed.theme.options) {
            KettuThemeOptions.mobileVisibleOptions(installed.theme)
        }
        val hasDesktopOnlyOptions = remember(installed.theme.options) {
            KettuThemeOptions.hasDesktopOnlyOptions(installed.theme)
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "theme_home_error") {
                    MarketBanner(text = error!!, tone = "danger")
                }
            }

            if (updateVersion != null && isOnline) {
                item(key = "theme_home_update") {
                    MarketGroupedCard(padding = PaddingValues(14.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(
                                modifier = Modifier.weight(1f).padding(end = 12.dp),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Update available"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.tf("Update v%@ available", updateVersion),
                                    style = KettuType.facts.copy(fontSize = 13.sp),
                                    color = colors.ink2,
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("Update"),
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                loading = updating,
                                enabled = !updating,
                                onClick = { applyThemeUpdate() },
                            )
                        }
                    }
                }
            }

            // 1. Live theme preview & identity header
            item(key = "theme_home_preview") {
                val pinned = installed.theme.pinnedMode
                val meta = buildList {
                    installed.theme.author?.takeIf { it.isNotBlank() }?.let { add(it) }
                    if (pinned != null) {
                        add(ThemePresentation.modeBadge(pinned))
                    } else {
                        add(KettuStrings.t("Light and Dark"))
                    }
                    installed.marketplace?.version?.takeIf { it.isNotBlank() }?.let { add("v$it") }
                        ?: installed.theme.version?.takeIf { it.isNotBlank() }?.let { add("v$it") }
                }.joinToString(" \u00B7 ")

                MarketGroupedCard(padding = PaddingValues(14.dp)) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(
                                modifier = Modifier.weight(1f).padding(end = 10.dp),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = installed.theme.name,
                                    style = KettuType.rowTitle.copy(fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (meta.isNotEmpty()) {
                                    Text(
                                        text = meta,
                                        style = KettuType.facts.copy(fontSize = 13.sp),
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            if (isActive) {
                                KettuTag(
                                    text = KettuStrings.t("Active"),
                                    color = colors.success,
                                    background = colors.successTint,
                                )
                            } else {
                                KettuButton(
                                    text = KettuStrings.t("Use"),
                                    style = KettuButtonStyle.Primary,
                                    compact = true,
                                    onClick = {
                                        themeStore.select(installed.id, host = host)
                                        app.showToast(KettuStrings.tf("Switched to \"%@\"", installed.theme.name))
                                    },
                                )
                            }
                        }

                        installed.theme.description?.takeIf { it.isNotBlank() }?.let { desc ->
                            Text(
                                text = desc,
                                style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                                color = colors.ink2,
                            )
                        }

                        if (installed.theme.supportedModes.size > 1) {
                            KettuSegmentedControl(
                                options = listOf(
                                    KettuThemeMode.LIGHT to KettuStrings.t("Light"),
                                    KettuThemeMode.DARK to KettuStrings.t("Dark"),
                                ),
                                selected = previewMode,
                                onSelect = { previewMode = it },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val phoneShape = RoundedCornerShape(16.dp)
                            Box(
                                modifier = Modifier
                                    .width(128.dp)
                                    .height(176.dp)
                                    .clip(phoneShape)
                                    .border(0.75.dp, colors.lineStrong, phoneShape),
                            ) {
                                ThemeMiniPhonePreview(preview = livePreview)
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(9.dp),
                            ) {
                                ThemeHomeSwatchRow(label = KettuStrings.t("Background"), color = livePreview.bg)
                                ThemeHomeSwatchRow(label = KettuStrings.t("Surface"), color = livePreview.card)
                                ThemeHomeSwatchRow(label = KettuStrings.t("Subtle"), color = livePreview.subtle)
                                ThemeHomeSwatchRow(label = KettuStrings.t("Accent"), color = livePreview.accent)
                                ThemeHomeSwatchRow(label = KettuStrings.t("Border"), color = livePreview.line)
                            }
                        }
                    }
                }
            }

            // 2. Declarative Theme options (completely hidden when theme has no mobile-visible options)
            if (visibleOptions.isNotEmpty()) {
                item(key = "theme_home_options") {
                    ThemeOptionsSection(
                        installed = installed,
                        storedValues = storedOptions,
                        locale = locale,
                        previewMode = activePreviewMode,
                        onSetOption = { optionId, value ->
                            themeStore.setThemeOption(installed.id, optionId, value)
                        },
                        onReset = {
                            themeStore.resetThemeOptions(installed.id)
                        },
                    )
                }
            } else if (hasDesktopOnlyOptions) {
                item(key = "theme_home_desktop_only_note") {
                    Text(
                        text = KettuStrings.t("Desktop-only options (such as window translucency) are hidden on mobile."),
                        style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 18.sp),
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }
        }
    }

    if (confirmRemove && installed != null && host != null) {
        ThemeRemoveDialog(
            theme = installed,
            hostName = hostUi?.name ?: themeState.sourceHostName ?: host.id,
            onConfirmRemove = {
                confirmRemove = false
                scope.launch {
                    runCatching {
                        themeStore.remove(installed, host)
                        app.showToast(KettuStrings.tf("Removed \"%@\"", installed.theme.name))
                        onBack()
                    }.onFailure { err ->
                        error = err.message ?: KettuStrings.t("Couldn't remove theme")
                    }
                }
            },
            onDismiss = { confirmRemove = false },
        )
    }
}

/**
 * Renders declarative Format 2 `options` for an installed theme (`choice` with swatch pills or sheet,
 * `toggle` with Kettu blue `KettuSwitch`, and `range` with slider). Automatically filters out
 * desktop-only options and renders nothing when no mobile-visible options exist.
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
internal fun ThemeOptionsSection(
    installed: InstalledTheme,
    storedValues: Map<String, KettuThemeOptionValue>,
    locale: String,
    previewMode: KettuThemeMode,
    onSetOption: (optionId: String, value: KettuThemeOptionValue) -> Unit,
    onReset: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val visibleOptions = remember(installed.theme.options) {
        KettuThemeOptions.mobileVisibleOptions(installed.theme)
    }
    if (visibleOptions.isEmpty()) return

    val colors = Palette.colors
    val resolved = remember(installed.theme, storedValues) {
        KettuThemeOptions.resolveValues(installed.theme, storedValues)
    }
    val customized = remember(installed.theme, storedValues) {
        KettuThemeOptions.isCustomized(installed.theme, storedValues)
    }
    val hasDesktopOnly = remember(installed.theme.options) {
        KettuThemeOptions.hasDesktopOnlyOptions(installed.theme)
    }
    var sheetChoiceOption by remember { mutableStateOf<KettuThemeOption.Choice?>(null) }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            MarketSectionHeader(title = KettuStrings.t("Theme options"))
            if (customized) {
                Text(
                    text = KettuStrings.t("Reset"),
                    style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onReset)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }

        MarketGroupedCard {
            visibleOptions.forEachIndexed { idx, option ->
                if (idx > 0) MarketCardDivider()
                val currentValue = resolved[option.id]
                val label = option.label.resolve(locale)
                val description = option.description?.resolve(locale)?.takeIf { it.isNotBlank() }

                when (option) {
                    is KettuThemeOption.Toggle -> {
                        val checked = (currentValue as? KettuThemeOptionValue.Bool)?.value ?: option.default
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = checked,
                                    onCheckedChange = { on ->
                                        onSetOption(option.id, KettuThemeOptionValue.Bool(on))
                                    },
                                )
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = label,
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                                if (description != null) {
                                    Text(
                                        text = description,
                                        style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                        color = colors.ink3,
                                    )
                                }
                            }
                            KettuSwitch(
                                checked = checked,
                                onCheckedChange = { on ->
                                    onSetOption(option.id, KettuThemeOptionValue.Bool(on))
                                },
                                decorative = true,
                            )
                        }
                    }

                    is KettuThemeOption.Choice -> {
                        val selectedVal = (currentValue as? KettuThemeOptionValue.Text)?.value ?: option.default
                        val usePills = option.choices.any { it.swatch != null } || option.choices.size <= 4
                        if (usePills) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        text = label,
                                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                        color = colors.ink,
                                    )
                                    if (description != null) {
                                        Text(
                                            text = description,
                                            style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                            color = colors.ink3,
                                        )
                                    }
                                }
                                FlowRow(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    option.choices.forEach { choice ->
                                        ThemeOptionChoiceChip(
                                            choice = choice,
                                            locale = locale,
                                            mode = previewMode,
                                            selected = choice.value == selectedVal,
                                            onClick = {
                                                onSetOption(option.id, KettuThemeOptionValue.Text(choice.value))
                                            },
                                        )
                                    }
                                }
                            }
                        } else {
                            val selectedLabel = option.choices.firstOrNull { it.value == selectedVal }
                                ?.label?.resolve(locale) ?: selectedVal
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { sheetChoiceOption = option }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = label,
                                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                        color = colors.ink,
                                    )
                                    if (description != null) {
                                        Text(
                                            text = description,
                                            style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                            color = colors.ink3,
                                        )
                                    }
                                }
                                Text(
                                    text = selectedLabel,
                                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                            }
                        }
                    }

                    is KettuThemeOption.Range -> {
                        val numVal = ((currentValue as? KettuThemeOptionValue.Num)?.value ?: option.default)
                            .coerceIn(option.min, option.max)
                        val step = effectiveRangeStep(option.min, option.max, option.step)
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = label,
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f).padding(end = 10.dp),
                                )
                                Text(
                                    text = formatOptionRangeValue(numVal, option.max, option.unit),
                                    style = KettuType.facts.copy(
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Medium,
                                        fontFeatureSettings = "tnum",
                                    ),
                                    color = colors.ink2,
                                )
                            }
                            if (description != null) {
                                Text(
                                    text = description,
                                    style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                    color = colors.ink3,
                                )
                            }
                            Slider(
                                value = numVal.toFloat(),
                                onValueChange = { raw ->
                                    val snapped = snapRangeValue(raw.toDouble(), option.min, option.max, step)
                                    if (kotlin.math.abs(snapped - numVal) > 1e-6) {
                                        onSetOption(option.id, KettuThemeOptionValue.Num(snapped))
                                    }
                                },
                                valueRange = option.min.toFloat()..option.max.toFloat(),
                                colors = SliderDefaults.colors(
                                    thumbColor = colors.control,
                                    activeTrackColor = colors.control,
                                    inactiveTrackColor = colors.track,
                                ),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                }
            }
        }

        if (hasDesktopOnly) {
            Text(
                text = KettuStrings.t("Desktop-only options (such as window translucency) are hidden on mobile."),
                style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 18.sp),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }
    }

    sheetChoiceOption?.let { choiceOpt ->
        val selectedVal = (resolved[choiceOpt.id] as? KettuThemeOptionValue.Text)?.value ?: choiceOpt.default
        ModalBottomSheet(
            onDismissRequest = { sheetChoiceOption = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.desk,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = choiceOpt.label.resolve(locale),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
                MarketGroupedCard {
                    choiceOpt.choices.forEachIndexed { idx, choice ->
                        if (idx > 0) MarketCardDivider()
                        val isSelected = choice.value == selectedVal
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    onSetOption(choiceOpt.id, KettuThemeOptionValue.Text(choice.value))
                                    sheetChoiceOption = null
                                }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = choice.label.resolve(locale),
                                style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                color = colors.ink,
                            )
                            if (isSelected) {
                                KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }
}

@Composable
private fun ThemeOptionChoiceChip(
    choice: KettuThemeOptionChoice,
    locale: String,
    mode: KettuThemeMode,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(999.dp)
    val bg = if (selected) colors.control.copy(alpha = 0.14f) else colors.subtle
    val border = if (selected) colors.control else colors.line
    val fg = if (selected) colors.control else colors.ink
    val swatchColor = remember(choice.swatch, mode) {
        choice.swatch?.colorFor(mode)?.let { ThemeColorRGBA.parse(it)?.toComposeColor() }
    }

    Row(
        modifier = Modifier
            .clip(shape)
            .background(bg)
            .border(if (selected) 1.dp else 0.5.dp, border, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (swatchColor != null) {
            Box(
                modifier = Modifier
                    .size(11.dp)
                    .clip(CircleShape)
                    .background(swatchColor)
                    .border(0.5.dp, colors.lineStrong, CircleShape),
            )
        }
        Text(
            text = choice.label.resolve(locale),
            style = KettuType.facts.copy(
                fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = fg,
            maxLines = 1,
        )
    }
}

@Composable
private fun ThemeHomeSwatchRow(label: String, color: androidx.compose.ui.graphics.Color) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(22.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(color)
                .border(0.5.dp, colors.lineStrong, RoundedCornerShape(6.dp)),
        )
        Text(
            text = label,
            style = KettuType.facts.copy(fontSize = 13.sp),
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

internal fun effectiveRangeStep(min: Double, max: Double, step: Double?): Double =
    if (step != null && step.isFinite() && step > 0.0) step
    else if (max - min <= 2.0) 0.05 else 1.0

internal fun snapRangeValue(raw: Double, min: Double, max: Double, step: Double): Double {
    val clamped = raw.coerceIn(min, max)
    if (step <= 0.0) return clamped
    val steps = ((clamped - min) / step).roundToLong()
    val snapped = (min + steps * step).coerceIn(min, max)
    return BigDecimal.valueOf(snapped).setScale(4, RoundingMode.HALF_UP).toDouble()
}

internal fun formatOptionRangeValue(value: Double, max: Double, unit: String?): String {
    if (unit == "%" && max <= 1.0) {
        return "${(value * 100.0).roundToInt()}%"
    }
    val bd = BigDecimal.valueOf(value).setScale(2, RoundingMode.HALF_UP).stripTrailingZeros()
    val numStr = if (bd.scale() <= 0) bd.toPlainString() else bd.toPlainString()
    return if (unit.isNullOrEmpty()) numStr else "$numStr$unit"
}
