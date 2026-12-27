package cn.sparkon.tutti.ui.marketplace

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.theme.BrokenThemeNotice
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuProtectedSurface
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemePreviewColors
import cn.sparkon.tutti.theme.ThemeStore
import cn.sparkon.tutti.theme.ThemeStoreState
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.BoundedFileRead
import cn.sparkon.tutti.ui.common.DataUrlImageProfile
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.readPickedUriBounded
import cn.sparkon.tutti.ui.settings.SettingsGroupSection
import cn.sparkon.tutti.ui.settings.SettingsLazyPage
import cn.sparkon.tutti.ui.settings.SettingsRowDivider
import cn.sparkon.tutti.ui.settings.ThemeDiagonalBottomRightShape
import cn.sparkon.tutti.ui.settings.ThemeMiniPhonePreview
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.FailedPluginTheme
import sh.kettu.kit.model.FailedThemeEntry
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.KettuThemeConstants
import sh.kettu.kit.model.KettuThemeMode
import sh.kettu.kit.model.KettuThemeOptionValue
import sh.kettu.kit.model.MarketThemePart
import sh.kettu.kit.model.MarketThemeSummary
import sh.kettu.kit.model.ThemeFileError

// ============================================================================
// Marketplace Themes UI:
// - Discover > Themes cards rendered from MarketThemeSummary without package download
// - Theme listing detail preview (Light/Dark toggle, parts, amber contrast warnings)
// - Installed > Themes (built-in Kettu, Marketplace, plugin-provided, file import, recovery)
// - Standalone offline Installed Themes screen when unpaired
// ============================================================================

/** Shared display labels and icons for Kettu theme packages across Marketplace and Settings. */
internal object ThemePresentation {
    fun modeBadge(mode: KettuThemeMode): String = when (mode) {
        KettuThemeMode.LIGHT -> KettuStrings.t("Light only")
        KettuThemeMode.DARK -> KettuStrings.t("Dark only")
    }

    fun modesDescription(modes: List<KettuThemeMode>): String =
        if (modes.size == 1) modeBadge(modes.first()) else KettuStrings.t("Light and Dark")

    fun partLabel(part: MarketThemePart): String = when (part) {
        MarketThemePart.COLORS -> KettuStrings.t("Colors")
        MarketThemePart.FONTS -> KettuStrings.t("Fonts")
        MarketThemePart.SHAPE -> KettuStrings.t("Shape")
        MarketThemePart.TYPE -> KettuStrings.t("Typography")
        MarketThemePart.DENSITY -> KettuStrings.t("Density")
        MarketThemePart.COMPONENTS -> KettuStrings.t("Components")
        MarketThemePart.BACKGROUND -> KettuStrings.t("Background")
        MarketThemePart.ICONS -> KettuStrings.t("Icons")
        MarketThemePart.SOUNDS -> KettuStrings.t("Sounds")
        MarketThemePart.CODE -> KettuStrings.t("Code (theme)")
        MarketThemePart.CSS -> KettuStrings.t("Custom CSS")
        MarketThemePart.UNKNOWN -> ""
    }

    fun partIcon(part: MarketThemePart): KettuIcon = when (part) {
        MarketThemePart.COLORS -> KettuIcon.Paint
        MarketThemePart.FONTS, MarketThemePart.TYPE -> KettuIcon.Font
        MarketThemePart.SHAPE, MarketThemePart.COMPONENTS -> KettuIcon.Shapes
        MarketThemePart.DENSITY -> KettuIcon.Sliders
        MarketThemePart.BACKGROUND -> KettuIcon.Image
        MarketThemePart.ICONS -> KettuIcon.Apps
        MarketThemePart.SOUNDS -> KettuIcon.VolumeUp
        MarketThemePart.CODE -> KettuIcon.Code
        MarketThemePart.CSS -> KettuIcon.SourceCode
        MarketThemePart.UNKNOWN -> KettuIcon.Appearance
    }

    fun partAndroidNote(part: MarketThemePart): String? = when (part) {
        MarketThemePart.CSS -> KettuStrings.t("Applies on desktop Kettu; safely ignored on Android.")
        MarketThemePart.ICONS -> KettuStrings.t("File and tray icon packs apply on desktop; ignored on Android.")
        MarketThemePart.BACKGROUND -> KettuStrings.t("Image backgrounds apply on Android; video backgrounds and translucency are ignored.")
        MarketThemePart.FONTS -> KettuStrings.t("Bundled and package TTF/OTF fonts apply; unsupported font formats fall back cleanly.")
        else -> null
    }

    fun contrastWarningText(summary: MarketThemeSummary): String {
        val light = summary.lightContrastIssues
        val dark = summary.darkContrastIssues
        return when {
            light > 0 && dark > 0 -> KettuStrings.tf(
                "Contrast checks flagged %lld low-contrast color pairs in Light mode and %lld in Dark mode. Some text may be harder to read.",
                light,
                dark,
            )
            light > 0 -> KettuStrings.tf(
                "Contrast checks flagged %lld low-contrast color pairs in Light mode. Some text may be harder to read.",
                light,
            )
            else -> KettuStrings.tf(
                "Contrast checks flagged %lld low-contrast color pairs in Dark mode. Some text may be harder to read.",
                dark,
            )
        }
    }
}

/** Pending name-conflict confirmation returned by `themes.installMarketplace` or `themes.add`. */
internal data class ThemeConflictPrompt(
    val token: String,
    val name: String,
    val installedName: String,
)

/** Compact swatch showing either a verified theme preview image (`data:` URL) or a dual/single swatch. */
@Composable
internal fun ThemeCardSwatch(
    light: ThemePreviewColors,
    dark: ThemePreviewColors,
    pinnedMode: KettuThemeMode? = null,
    imageUrl: String? = null,
    size: Dp = 52.dp,
    cornerRadius: Dp = 12.dp,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(cornerRadius)
    val trimmedImage = imageUrl?.trim()?.takeIf { it.isNotEmpty() }
    val isDataUrl = trimmedImage != null && trimmedImage.startsWith("data:image/", ignoreCase = true)

    val decodedBitmap by produceState<ImageBitmap?>(
        initialValue = if (isDataUrl) {
            MarketDataUrlImageCache.peek(trimmedImage!!, DataUrlImageProfile.THEME_SWATCH)
        } else {
            null
        },
        key1 = trimmedImage,
    ) {
        value = if (isDataUrl) {
            MarketDataUrlImageCache.decode(trimmedImage!!, DataUrlImageProfile.THEME_SWATCH)
        } else {
            null
        }
    }

    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .border(0.5.dp, colors.lineStrong, shape),
    ) {
        when {
            decodedBitmap != null -> {
                Image(
                    bitmap = decodedBitmap!!,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            trimmedImage != null && !isDataUrl && trimmedImage.startsWith("https://", ignoreCase = true) -> {
                AsyncImage(
                    model = trimmedImage,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            pinnedMode == KettuThemeMode.LIGHT -> SingleThemeSwatchBody(light)
            pinnedMode == KettuThemeMode.DARK -> SingleThemeSwatchBody(dark)
            else -> {
                SingleThemeSwatchBody(light)
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .clip(ThemeDiagonalBottomRightShape),
                ) {
                    SingleThemeSwatchBody(dark)
                }
            }
        }
    }
}

@Composable
private fun SingleThemeSwatchBody(preview: ThemePreviewColors) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(preview.bg)
            .padding(6.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(preview.accent),
            )
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(4.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(preview.ink.copy(alpha = 0.65f)),
            )
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .clip(RoundedCornerShape(4.dp))
                .background(preview.card)
                .border(0.5.dp, preview.line, RoundedCornerShape(4.dp)),
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(6.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(preview.subtle),
            )
            Box(
                modifier = Modifier
                    .width(14.dp)
                    .height(6.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(preview.bar),
            )
        }
    }
}

@Composable
private fun ThemeSmallChip(
    text: String,
    icon: KettuIcon? = null,
    isWarning: Boolean = false,
) {
    val colors = Palette.colors
    // Contrast warnings always use amber warning tones, never red danger tones.
    val bg = if (isWarning) colors.warningTint else colors.subtle
    val fg = if (isWarning) colors.warning else colors.ink2
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(bg)
            .padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        if (icon != null) {
            KettuIconView(icon = icon, size = 11.dp, tint = fg)
        }
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 11.sp),
            color = fg,
            maxLines = 1,
        )
    }
}

/**
 * Discover card for a Marketplace theme listing rendered strictly from [MarketThemeSummary]
 * and host-verified `themeImage` without downloading the theme package.
 */
@Composable
internal fun ThemeDiscoverRow(
    entry: DiscoverEntry,
    item: CommunityItem,
    themeState: ThemeStoreState,
    omitKindInMeta: Boolean,
    installing: Boolean,
    onOpen: () -> Unit,
    onUse: (InstalledTheme) -> Unit,
    onInstallOrUpdate: (update: Boolean) -> Unit,
) {
    val colors = Palette.colors
    val summary = item.theme
    val installed = remember(themeState.installed, item.id) {
        themeState.installedForListing(item.id)
    }
    val isActive = installed != null &&
        themeState.selectedId == installed.id &&
        themeState.brokenActiveTheme == null
    val hasUpdate = entry.updateVersion != null
    val isBusy = installing || themeState.installingListingId == item.id

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ThemeCardSwatch(
            light = ThemePreviewColors.from(summary, dark = false),
            dark = ThemePreviewColors.from(summary, dark = true),
            pinnedMode = summary?.pinnedMode,
            imageUrl = item.themeImage ?: summary?.image?.url,
            size = 52.dp,
            cornerRadius = 12.dp,
        )

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Text(
                    text = entry.title,
                    style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (entry.verified) {
                    MarketOfficialBadge(size = 14.dp)
                }
            }

            if (entry.description.isNotBlank()) {
                Text(
                    text = entry.description,
                    style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 18.sp),
                    color = colors.ink2,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            val meta = buildList {
                add(entry.publisher)
                if (!omitKindInMeta) add(KettuStrings.t("Theme"))
                summary?.pinnedMode?.let { add(ThemePresentation.modeBadge(it)) }
                entry.communityInstalls?.let { n ->
                    add(KettuStrings.tf("%@ installs", formatCompactInstalls(n)))
                }
            }.joinToString(" \u00B7 ")
            if (entry.isPrivate || meta.isNotEmpty()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (entry.isPrivate) {
                        MarketPrivateBadge()
                    }
                    if (meta.isNotEmpty()) {
                        Text(
                            text = meta,
                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                    }
                }
            }

            if (summary != null) {
                val visibleParts = summary.knownParts.filter { it != MarketThemePart.CSS }.take(4)
                val contrastTotal = summary.totalContrastIssues
                if (visibleParts.isNotEmpty() || summary.css || contrastTotal > 0) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .padding(top = 2.dp),
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        visibleParts.forEach { part ->
                            ThemeSmallChip(text = ThemePresentation.partLabel(part))
                        }
                        if (summary.css) {
                            ThemeSmallChip(text = KettuStrings.t("Custom CSS (desktop)"))
                        }
                        if (contrastTotal > 0) {
                            ThemeSmallChip(
                                text = KettuStrings.tf("Low contrast (%lld)", contrastTotal),
                                icon = KettuIcon.Alert,
                                isWarning = true,
                            )
                        }
                    }
                }
            }
        }

        Box(modifier = Modifier.padding(top = 4.dp)) {
            when {
                isBusy -> {
                    Box(modifier = Modifier.width(64.dp).height(34.dp), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 14.dp, color = colors.control, animated = true)
                    }
                }
                isActive -> {
                    KettuTag(
                        text = KettuStrings.t("Active"),
                        color = colors.success,
                        background = colors.successTint,
                    )
                }
                installed != null && hasUpdate -> {
                    MarketTonalSmallButton(
                        text = KettuStrings.t("Update"),
                        onClick = { onInstallOrUpdate(true) },
                    )
                }
                installed != null -> {
                    MarketTonalSmallButton(
                        text = KettuStrings.t("Use"),
                        onClick = { onUse(installed) },
                    )
                }
                else -> {
                    MarketTonalSmallButton(
                        text = KettuStrings.t("Install"),
                        onClick = { onInstallOrUpdate(false) },
                    )
                }
            }
        }
    }
}

/**
 * Interactive Light/Dark preview card for a theme listing detail page (`MarketItemScreen`).
 */
@Composable
internal fun ThemeDetailPreviewCard(
    summary: MarketThemeSummary,
    imageUrl: String?,
) {
    val colors = Palette.colors
    val initialMode = summary.pinnedMode
        ?: if (colors.isDark) KettuThemeMode.DARK else KettuThemeMode.LIGHT
    var selectedMode by remember(summary) { mutableStateOf(initialMode) }
    val activeMode = summary.pinnedMode ?: selectedMode
    val activePreview = remember(summary, activeMode) {
        ThemePreviewColors.from(summary.previewColors(activeMode), dark = activeMode == KettuThemeMode.DARK)
    }
    val trimmedImage = imageUrl?.trim()?.takeIf { it.isNotEmpty() }
    val isDataUrl = trimmedImage != null && trimmedImage.startsWith("data:image/", ignoreCase = true)
    val decodedBitmap by produceState<ImageBitmap?>(
        initialValue = if (isDataUrl) {
            MarketDataUrlImageCache.peek(trimmedImage!!, DataUrlImageProfile.THEME_PREVIEW)
        } else {
            null
        },
        key1 = trimmedImage,
    ) {
        value = if (isDataUrl) {
            MarketDataUrlImageCache.decode(trimmedImage!!, DataUrlImageProfile.THEME_PREVIEW)
        } else {
            null
        }
    }
    val hasPreviewImage = decodedBitmap != null ||
        (trimmedImage != null && !isDataUrl && trimmedImage.startsWith("https://", ignoreCase = true))
    var showImageTab by remember(hasPreviewImage) { mutableStateOf(hasPreviewImage) }

    MarketGroupedCard(padding = PaddingValues(14.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                if (summary.modes.size > 1) {
                    KettuSegmentedControl(
                        options = listOf(
                            KettuThemeMode.LIGHT to KettuStrings.t("Light"),
                            KettuThemeMode.DARK to KettuStrings.t("Dark"),
                        ),
                        selected = selectedMode,
                        onSelect = {
                            selectedMode = it
                            showImageTab = false
                        },
                        modifier = Modifier.weight(1f),
                    )
                } else if (summary.pinnedMode != null) {
                    val pinned = summary.pinnedMode!!
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.subtle)
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(
                            icon = if (pinned == KettuThemeMode.DARK) KettuIcon.Moon else KettuIcon.Sun,
                            size = 13.dp,
                            tint = colors.ink2,
                        )
                        Text(
                            text = ThemePresentation.modeBadge(pinned),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                        )
                    }
                }
                if (hasPreviewImage) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = if (showImageTab) KettuStrings.t("Palette") else KettuStrings.t("Preview"),
                        style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                        color = colors.control,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable { showImageTab = !showImageTab }
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }

            if (showImageTab && hasPreviewImage) {
                val shape = RoundedCornerShape(14.dp)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(210.dp)
                        .clip(shape)
                        .border(0.5.dp, colors.lineStrong, shape),
                ) {
                    if (decodedBitmap != null) {
                        Image(
                            bitmap = decodedBitmap!!,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else if (trimmedImage != null) {
                        AsyncImage(
                            model = trimmedImage,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
            } else {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val phoneShape = RoundedCornerShape(16.dp)
                    Box(
                        modifier = Modifier
                            .width(142.dp)
                            .height(196.dp)
                            .clip(phoneShape)
                            .border(0.75.dp, colors.lineStrong, phoneShape),
                    ) {
                        ThemeMiniPhonePreview(preview = activePreview)
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        ThemeTokenSwatchRow(label = KettuStrings.t("Background"), color = activePreview.bg)
                        ThemeTokenSwatchRow(label = KettuStrings.t("Surface"), color = activePreview.card)
                        ThemeTokenSwatchRow(label = KettuStrings.t("Subtle"), color = activePreview.subtle)
                        ThemeTokenSwatchRow(label = KettuStrings.t("Accent"), color = activePreview.accent)
                        ThemeTokenSwatchRow(label = KettuStrings.t("Border"), color = activePreview.line)
                    }
                }
            }
        }
    }
}

@Composable
private fun ThemeTokenSwatchRow(label: String, color: Color) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(24.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(color)
                .border(0.5.dp, colors.lineStrong, RoundedCornerShape(6.dp)),
        )
        Text(
            text = label,
            style = KettuType.facts.copy(fontSize = 13.5.sp),
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Amber contrast warning banner for theme detail pages (always amber, never red). */
@Composable
internal fun ThemeContrastWarningBanner(summary: MarketThemeSummary) {
    if (summary.totalContrastIssues <= 0) return
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.warningTint)
            .border(0.5.dp, colors.warning.copy(alpha = 0.28f), RoundedCornerShape(12.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.Alert,
            size = 18.dp,
            tint = colors.warning,
            modifier = Modifier.padding(top = 1.dp),
        )
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = KettuStrings.t("Contrast warning"),
                style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                color = colors.warning,
            )
            Text(
                text = ThemePresentation.contrastWarningText(summary),
                style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                color = colors.ink2,
            )
        }
    }
}

/** Included parts section for a Marketplace theme listing detail page. */
@Composable
internal fun ThemeIncludedPartsSection(summary: MarketThemeSummary) {
    val parts = summary.knownParts
    if (parts.isEmpty()) return
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        MarketGroupHeader(title = KettuStrings.t("Included in this theme"))
        MarketGroupedCard {
            parts.forEachIndexed { idx, part ->
                if (idx > 0) MarketCardDivider(startIndent = 54.dp)
                val note = ThemePresentation.partAndroidNote(part)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(7.dp))
                            .background(colors.subtle),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = ThemePresentation.partIcon(part),
                            size = 15.dp,
                            tint = colors.ink2,
                        )
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = ThemePresentation.partLabel(part),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        if (note != null) {
                            Text(
                                text = note,
                                style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** Protected recovery banner displayed when the chosen theme fails to load. */
@Composable
internal fun BrokenThemeRecoveryCard(
    broken: BrokenThemeNotice,
    canReinstall: Boolean,
    reinstalling: Boolean,
    onUseKettu: () -> Unit,
    onReinstall: () -> Unit,
) {
    KettuProtectedSurface {
        val colors = Palette.colors
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.dp))
                .background(colors.warningTint)
                .border(0.5.dp, colors.warning.copy(alpha = 0.35f), RoundedCornerShape(14.dp))
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.AlertCircle,
                    size = 19.dp,
                    tint = colors.warning,
                    modifier = Modifier.padding(top = 1.dp),
                )
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(
                        text = KettuStrings.tf("Couldn't load \"%@\"", broken.name),
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.tf("Using the built-in Kettu theme instead. %@", broken.reason),
                        style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                        color = colors.ink2,
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                KettuButton(
                    text = KettuStrings.t("Use Kettu"),
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    onClick = onUseKettu,
                )
                if (canReinstall) {
                    KettuButton(
                        text = KettuStrings.t("Reinstall"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        loading = reinstalling,
                        enabled = !reinstalling,
                        onClick = onReinstall,
                    )
                }
            }
        }
    }
}

/**
 * Renders `Installed > Themes` inside the Marketplace LazyColumn:
 * built-in Kettu (non-removable), Marketplace themes, plugin-provided themes (linking to their
 * plugin), file-installed themes, broken-theme recovery banner, failed themes, and file import.
 */
internal fun LazyListScope.installedThemesSectionItems(
    host: HostModel,
    hostName: String,
    isOnline: Boolean,
    themeState: ThemeStoreState,
    communityInstalled: CommunityInstalled?,
    compactOverview: Boolean,
    reinstallingBroken: Boolean,
    onOpenTheme: (InstalledTheme) -> Unit,
    onUseTheme: (String) -> Unit,
    onUpdateTheme: (InstalledTheme, String) -> Unit,
    onRemoveTheme: (InstalledTheme) -> Unit,
    onOpenPlugin: (String) -> Unit,
    onImportFile: () -> Unit,
    onReinstallBroken: (BrokenThemeNotice) -> Unit,
) {
    val visibleInstalled = buildList {
        addAll(themeState.installed)
        val snap = themeState.activeSnapshot
        if (snap != null && none { it.id == snap.id }) {
            add(0, snap)
        }
    }

    if (!compactOverview && themeState.brokenActiveTheme != null) {
        val broken = themeState.brokenActiveTheme
        item(key = "installed_themes_broken") {
            BrokenThemeRecoveryCard(
                broken = broken,
                canReinstall = isOnline && broken.marketplace != null,
                reinstalling = reinstallingBroken,
                onUseKettu = { onUseTheme(KettuThemeConstants.BUILTIN_ID) },
                onReinstall = { onReinstallBroken(broken) },
            )
        }
    }

    if (!compactOverview && !isOnline) {
        item(key = "installed_themes_offline") {
            MarketBanner(
                text = KettuStrings.tf(
                    "%@ is offline. You can still switch between built-in Kettu and cached themes on this device.",
                    hostName,
                ),
                tone = "info",
            )
        }
    }

    item(key = "installed_group_themes") {
        val colors = Palette.colors
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                MarketSectionHeader(
                    title = KettuStrings.t("Themes"),
                    count = 1 + visibleInstalled.size,
                )
                if (!compactOverview && isOnline) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable(onClick = onImportFile)
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.FileAdd, size = 14.dp, tint = colors.control)
                        Text(
                            text = KettuStrings.t("Import file"),
                            style = KettuType.buttonSmall.copy(fontSize = 13.5.sp),
                            color = colors.control,
                        )
                    }
                }
            }

            MarketGroupedCard {
                BuiltInKettuThemeRow(
                    isActive = themeState.isDefaultTheme,
                    onUse = { onUseTheme(KettuThemeConstants.BUILTIN_ID) },
                )
                visibleInstalled.forEach { installed ->
                    MarketCardDivider(startIndent = 68.dp)
                    val listingId = installed.marketplace?.listingId
                    val updateVer = listingId?.let {
                        communityInstalled?.standings?.get(it)?.updateFrom(installed.marketplace?.version)
                    }
                    InstalledThemeRow(
                        installed = installed,
                        optionValues = themeState.optionValuesFor(installed.id),
                        isActive = themeState.selectedId == installed.id && themeState.brokenActiveTheme == null,
                        isOnline = isOnline,
                        updateVersion = updateVer,
                        updating = listingId != null && themeState.installingListingId == listingId,
                        onOpen = { onOpenTheme(installed) },
                        onUse = { onUseTheme(installed.id) },
                        onUpdate = if (listingId != null && updateVer != null) {
                            { onUpdateTheme(installed, listingId) }
                        } else {
                            null
                        },
                        onRemove = if (!installed.isFromPlugin && isOnline) {
                            { onRemoveTheme(installed) }
                        } else {
                            null
                        },
                        onOpenPlugin = installed.plugin?.let { plugin -> { onOpenPlugin(plugin.id) } },
                    )
                }
            }
        }
    }

    if (!compactOverview && (themeState.failed.isNotEmpty() || themeState.failedPlugins.isNotEmpty())) {
        item(key = "installed_themes_failed") {
            FailedThemesSection(
                failed = themeState.failed,
                failedPlugins = themeState.failedPlugins,
                isOnline = isOnline,
                onReinstallListing = { entry ->
                    val notice = BrokenThemeNotice(
                        id = entry.id,
                        name = entry.id,
                        reason = ThemeStore.describeLoadFailure(entry.failure),
                        marketplace = entry.marketplace,
                    )
                    onReinstallBroken(notice)
                },
                onOpenPlugin = onOpenPlugin,
            )
        }
    }
}

@Composable
private fun BuiltInKettuThemeRow(
    isActive: Boolean,
    onUse: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = !isActive, onClick = onUse)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ThemeCardSwatch(
            light = ThemePreviewColors.kettu(dark = false),
            dark = ThemePreviewColors.kettu(dark = true),
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = "Kettu",
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = KettuStrings.t("Built-in \u00B7 Light and Dark"),
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (isActive) {
            KettuTag(
                text = KettuStrings.t("Active"),
                color = colors.success,
                background = colors.successTint,
            )
        } else {
            MarketTonalSmallButton(
                text = KettuStrings.t("Use"),
                onClick = onUse,
            )
        }
    }
}

@Composable
private fun InstalledThemeRow(
    installed: InstalledTheme,
    optionValues: Map<String, KettuThemeOptionValue>,
    isActive: Boolean,
    isOnline: Boolean,
    updateVersion: String?,
    updating: Boolean,
    onOpen: () -> Unit,
    onUse: () -> Unit,
    onUpdate: (() -> Unit)?,
    onRemove: (() -> Unit)?,
    onOpenPlugin: (() -> Unit)?,
) {
    val colors = Palette.colors
    val pinned = installed.theme.pinnedMode
    val lightPreview = remember(installed, optionValues) {
        ThemePreviewColors.from(installed, dark = false, optionValues = optionValues)
    }
    val darkPreview = remember(installed, optionValues) {
        ThemePreviewColors.from(installed, dark = true, optionValues = optionValues)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ThemeCardSwatch(
            light = lightPreview,
            dark = darkPreview,
            pinnedMode = pinned,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(
                text = installed.theme.name,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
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
            Text(
                text = meta,
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (installed.plugin != null && onOpenPlugin != null) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(colors.subtle)
                        .clickable(onClick = onOpenPlugin)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Puzzle, size = 11.dp, tint = colors.control)
                    Text(
                        text = KettuStrings.tf("Plugin: %@", installed.plugin!!.title),
                        style = KettuType.tag.copy(fontSize = 11.sp),
                        color = colors.control,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            } else if (updateVersion != null && isOnline) {
                Text(
                    text = KettuStrings.tf("Update v%@ available", updateVersion),
                    style = KettuType.tag.copy(fontSize = 11.5.sp),
                    color = colors.primaryInk,
                    maxLines = 1,
                )
            }
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (onUpdate != null && isOnline) {
                MarketTonalSmallButton(
                    text = KettuStrings.t("Update"),
                    loading = updating,
                    enabled = !updating,
                    onClick = onUpdate,
                )
            }
            if (isActive) {
                KettuTag(
                    text = KettuStrings.t("Active"),
                    color = colors.success,
                    background = colors.successTint,
                )
            } else {
                MarketTonalSmallButton(
                    text = KettuStrings.t("Use"),
                    onClick = onUse,
                )
            }
            if (onRemove != null) {
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .clickable(onClick = onRemove),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.ink3)
                }
            }
        }
    }
}

@Composable
private fun FailedThemesSection(
    failed: List<FailedThemeEntry>,
    failedPlugins: List<FailedPluginTheme>,
    isOnline: Boolean,
    onReinstallListing: (FailedThemeEntry) -> Unit,
    onOpenPlugin: (String) -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        MarketSectionHeader(
            title = KettuStrings.t("Themes with errors"),
            count = failed.size + failedPlugins.size,
        )
        MarketGroupedCard {
            var shown = 0
            failed.forEach { entry ->
                if (shown > 0) MarketCardDivider()
                shown++
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    KettuIconView(icon = KettuIcon.AlertCircle, size = 20.dp, tint = colors.warning)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = entry.id,
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = ThemeStore.describeLoadFailure(entry.failure),
                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                            color = colors.ink3,
                        )
                    }
                    if (isOnline && entry.marketplace != null) {
                        MarketTonalSmallButton(
                            text = KettuStrings.t("Reinstall"),
                            onClick = { onReinstallListing(entry) },
                        )
                    }
                }
            }
            failedPlugins.forEach { entry ->
                if (shown > 0) MarketCardDivider()
                shown++
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpenPlugin(entry.plugin.id) }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Puzzle, size = 20.dp, tint = colors.warning)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = "${entry.id} (${entry.plugin.title})",
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = ThemeStore.describeLoadFailure(entry.failure),
                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                            color = colors.ink3,
                        )
                    }
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                }
            }
        }
    }
}

/** Protected confirmation dialog for replacing a conflicting theme package. */
@Composable
internal fun ThemeConflictDialog(
    conflict: ThemeConflictPrompt,
    onConfirmReplace: () -> Unit,
    onDismiss: () -> Unit,
) {
    KettuProtectedSurface {
        val colors = Palette.colors
        AlertDialog(
            onDismissRequest = onDismiss,
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Replace existing theme?"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "A theme named \"%@\" is already installed. Replace it with \"%@\"?",
                        conflict.installedName,
                        conflict.name,
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(onClick = onConfirmReplace) {
                    Text(KettuStrings.t("Replace"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

/** Protected confirmation dialog for removing an installed theme from a computer. */
@Composable
internal fun ThemeRemoveDialog(
    theme: InstalledTheme,
    hostName: String,
    onConfirmRemove: () -> Unit,
    onDismiss: () -> Unit,
) {
    KettuProtectedSurface {
        val colors = Palette.colors
        AlertDialog(
            onDismissRequest = onDismiss,
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Remove \"%@\"?", theme.theme.name),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "This removes the theme from %@. Any device using it switches back to Kettu.",
                        hostName,
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(onClick = onConfirmRemove) {
                    Text(KettuStrings.t("Remove"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

internal fun themeImportMaxBytes(fileName: String): Int =
    if (fileName.endsWith(".json", ignoreCase = true)) {
        KettuThemeConstants.MAX_BYTES
    } else {
        KettuThemeConstants.MAX_PACKAGE_BYTES
    }

/** Reusable file picker launcher supporting `.json` manifests and format 2 `.zip` theme packages. */
@Composable
internal fun rememberThemePackageImportLauncher(
    host: HostModel?,
    themeStore: ThemeStore,
    onInstalled: (String) -> Unit,
    onConflict: (ThemeConflictPrompt) -> Unit,
    onError: (String) -> Unit,
): () -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val launcher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        val activeHost = host ?: return@rememberLauncherForActivityResult
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                val readResult = withContext(Dispatchers.IO) {
                    readPickedUriBounded(
                        context = context,
                        uri = uri,
                        maxBytes = KettuThemeConstants.MAX_PACKAGE_BYTES,
                        fallbackName = "theme.zip",
                        maxBytesForName = ::themeImportMaxBytes,
                    )
                }
                when (readResult) {
                    is BoundedFileRead.TooLarge -> {
                        onError(ThemeStore.describeThemeError(ThemeFileError("too-large", file = readResult.name, line = 1)))
                        return@launch
                    }
                    is BoundedFileRead.Unreadable -> {
                        onError(KettuStrings.t("Couldn't read this theme file."))
                        return@launch
                    }
                    is BoundedFileRead.Ok -> Unit
                }
                val fileName = readResult.name
                val bytes = readResult.bytes
                val response = themeStore.installPackageBytes(
                    fileName = fileName,
                    bytes = bytes,
                    host = activeHost,
                    activate = true,
                )
                when (response.status) {
                    "installed" -> {
                        val name = response.name ?: fileName.removeSuffix(".zip").removeSuffix(".json")
                        onInstalled(name)
                    }
                    "conflict" -> {
                        val token = response.token
                        if (!token.isNullOrBlank()) {
                            onConflict(
                                ThemeConflictPrompt(
                                    token = token,
                                    name = response.name ?: fileName.removeSuffix(".zip").removeSuffix(".json"),
                                    installedName = response.installedName ?: response.name ?: fileName,
                                ),
                            )
                        } else {
                            onError(KettuStrings.t("Couldn't install this theme package."))
                        }
                    }
                    else -> {
                        onError(
                            response.error?.let { ThemeStore.describeThemeError(it) }
                                ?: KettuStrings.t("Couldn't install this theme package."),
                        )
                    }
                }
            }.onFailure { err ->
                onError(err.message ?: KettuStrings.t("Couldn't read this theme file."))
            }
        }
    }

    return {
        launcher.launch(arrayOf("application/zip", "application/json", "application/octet-stream", "*/*"))
    }
}

/**
 * Standalone local Installed Themes screen shown when no computer is paired yet (or when
 * navigated from offline Settings > Appearance). Allows switching between built-in Kettu and any
 * cached themes on this device, and opens Marketplace > Installed > Themes once a computer exists.
 */
@Composable
fun StandaloneInstalledThemesScreen(
    app: AppModel,
    themeStore: ThemeStore,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val appState by app.state.collectAsState()
    val themeState by themeStore.state.collectAsState()
    val targetHost = remember(appState.hosts, appState.hostFilter) {
        themeStore.targetHost(app) ?: appState.hosts.firstOrNull()
    }
    val cachedThemes = remember(themeState.installed, themeState.activeSnapshot) {
        buildList {
            addAll(themeState.installed)
            val snap = themeState.activeSnapshot
            if (snap != null && none { it.id == snap.id }) add(0, snap)
        }
    }

    SettingsLazyPage(
        title = KettuStrings.t("Themes"),
        onBack = onBack,
    ) {
        if (themeState.brokenActiveTheme != null) {
            item(key = "standalone_broken_theme") {
                BrokenThemeRecoveryCard(
                    broken = themeState.brokenActiveTheme!!,
                    canReinstall = false,
                    reinstalling = false,
                    onUseKettu = { themeStore.resetToDefault() },
                    onReinstall = {},
                )
            }
        }

        item(key = "standalone_themes_list") {
            SettingsGroupSection(
                header = KettuStrings.t("On this device"),
                footer = KettuStrings.t(
                    "Connect to a computer to browse, install, update, or remove theme packages in Marketplace.",
                ),
            ) {
                BuiltInKettuThemeRow(
                    isActive = themeState.isDefaultTheme,
                    onUse = { themeStore.resetToDefault() },
                )
                cachedThemes.forEach { installed ->
                    SettingsRowDivider(startIndent = 68.dp)
                    InstalledThemeRow(
                        installed = installed,
                        optionValues = themeState.optionValuesFor(installed.id),
                        isActive = themeState.selectedId == installed.id && themeState.brokenActiveTheme == null,
                        isOnline = false,
                        updateVersion = null,
                        updating = false,
                        onOpen = {
                            onNavigate(AppRoute.InstalledThemeDetail(targetHost?.id, installed.id))
                        },
                        onUse = { themeStore.select(installed.id) },
                        onUpdate = null,
                        onRemove = null,
                        onOpenPlugin = null,
                    )
                }
            }
        }

        if (targetHost != null) {
            item(key = "standalone_open_marketplace") {
                KettuButton(
                    text = KettuStrings.t("Browse Themes in Marketplace"),
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        onNavigate(
                            AppRoute.Marketplace(
                                hostId = targetHost.id,
                                tab = MarketTabKind.Discover,
                                initialFilter = "themes",
                            ),
                        )
                    },
                )
            }
        }
    }
}
