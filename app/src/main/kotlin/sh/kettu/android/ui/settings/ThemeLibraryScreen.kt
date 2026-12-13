package cn.sparkon.tutti.ui.settings

import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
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
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.hosts.HostBanner
import sh.kettu.kit.model.CatalogTheme
import sh.kettu.kit.model.KettuThemeConstants

/** Diagonal lower-right clip shape shared by System preview cards and dual light/dark theme tiles. */
internal val ThemeDiagonalBottomRightShape = GenericShape { size, _ ->
    moveTo(size.width, 0f)
    lineTo(size.width, size.height)
    lineTo(0f, size.height)
    close()
}

/**
 * Miniature Home screen preview rendered using a resolved [ThemePreviewColors] palette.
 * Used for Color Mode cards, Theme grid tiles, and dual Light/Dark catalog previews.
 */
@Composable
fun ThemeMiniPhonePreview(
    preview: ThemePreviewColors,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(preview.bg),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 9.dp, vertical = 10.dp),
        ) {
            // Top bar sketch: avatar + computer capsule
            Row(
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(modifier = Modifier.size(10.dp).clip(CircleShape).background(preview.ink.copy(alpha = 0.8f)))
                Box(modifier = Modifier.width(30.dp).height(10.dp).clip(CircleShape).background(preview.subtle))
            }
            Spacer(Modifier.height(9.dp))
            // Greeting bar
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.64f)
                    .height(5.5.dp)
                    .clip(RoundedCornerShape(3.dp))
                    .background(preview.ink),
            )
            Spacer(Modifier.height(4.dp))
            // Three session rows (first marked with theme accent)
            repeat(3) { idx ->
                Spacer(Modifier.height(7.dp))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(9.dp)
                            .clip(CircleShape)
                            .background(if (idx == 0) preview.accent else preview.subtle),
                    )
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(if (idx == 2) 0.62f else 0.92f)
                                .height(3.5.dp)
                                .clip(CircleShape)
                                .background(preview.line),
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(if (idx == 1) 0.50f else 0.72f)
                                .height(2.5.dp)
                                .clip(CircleShape)
                                .background(preview.subtle),
                        )
                    }
                }
            }
        }
        // Floating pill tab bar + circular action button
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 9.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(13.dp)
                    .clip(CircleShape)
                    .background(preview.bar)
                    .border(0.5.dp, preview.edge, CircleShape),
            )
            Box(
                modifier = Modifier
                    .size(13.dp)
                    .clip(CircleShape)
                    .background(preview.bar)
                    .border(0.5.dp, preview.edge, CircleShape),
            )
        }
    }
}

/** 40x40 diagonal split light/dark swatch tile for catalog list rows. */
@Composable
fun ThemeDiagonalSwatch(
    light: ThemePreviewColors,
    dark: ThemePreviewColors,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Box(
        modifier = modifier
            .size(40.dp)
            .clip(shape)
            .border(0.5.dp, colors.lineStrong, shape),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(light.bg),
        ) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(light.accent),
            )
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clip(ThemeDiagonalBottomRightShape)
                .background(dark.bg),
        ) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(dark.accent),
            )
        }
    }
}

/**
 * Exported full-screen Theme Library screen (1:1 parity with iOS `ThemeLibrarySheet` in `AppearanceView.swift`).
 * Browses the connected computer's theme catalog, previews Light & Dark palettes, installs/updates
 * catalog themes, and imports custom `.json` theme files (up to 256 KB) with conflict replacement.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ThemeLibraryScreen(
    app: AppModel,
    onBack: () -> Unit,
    themeStore: ThemeStore = rememberThemeStore(),
    onInstalled: (String) -> Unit = { name ->
        app.showToast(KettuStrings.tf("Installed \"%@\" and switched to it.", name))
    },
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val themeState by themeStore.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    val targetHost = remember(ui.hosts, ui.hostFilter) { themeStore.targetHost(app) }
    val hostUi = targetHost?.state?.collectAsState()?.value

    var query by remember { mutableStateOf("") }
    var previewing by remember { mutableStateOf<CatalogTheme?>(null) }
    var conflictToken by remember { mutableStateOf<String?>(null) }
    var conflictName by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(targetHost?.id) {
        if (targetHost != null) {
            themeStore.loadCatalog(targetHost, refresh = themeState.catalog == null)
        }
    }

    val filteredThemes = remember(themeState.catalog, query) {
        val list = themeState.catalog?.themes.orEmpty()
        val q = query.trim()
        if (q.isEmpty()) list
        else list.filter {
            it.name.contains(q, ignoreCase = true) || it.author.contains(q, ignoreCase = true)
        }
    }

    fun resolveDisplayName(uri: Uri): String {
        val fromCursor = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull()
        return fromCursor?.takeIf { it.isNotBlank() } ?: uri.lastPathSegment?.substringAfterLast('/') ?: "theme.json"
    }

    val filePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        val host = targetHost ?: return@rememberLauncherForActivityResult
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                val fileName = resolveDisplayName(uri)
                val bytes = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                } ?: error(KettuStrings.t("Couldn't read this theme file."))
                if (bytes.size > KettuThemeConstants.MAX_BYTES) {
                    errorMessage = KettuStrings.t("Theme files must be 256 KB or smaller.")
                    return@launch
                }
                val text = bytes.toString(Charsets.UTF_8)
                val response = themeStore.installFile(fileName = fileName, text = text, host = host, activate = true)
                when (response.status) {
                    "installed" -> {
                        val name = response.name ?: fileName.removeSuffix(".json")
                        onInstalled(name)
                        onBack()
                    }
                    "conflict" -> {
                        conflictToken = response.token
                        conflictName = response.installedName ?: response.name ?: fileName.removeSuffix(".json")
                    }
                    else -> {
                        errorMessage = response.error?.code ?: KettuStrings.t("Couldn't read this theme file.")
                    }
                }
            }.onFailure { err ->
                errorMessage = err.message ?: KettuStrings.t("Couldn't read this theme file.")
            }
        }
    }

    fun installCatalogItem(item: CatalogTheme) {
        val host = targetHost ?: return
        scope.launch {
            runCatching { themeStore.installCatalog(theme = item, host = host, activate = true) }
                .onSuccess { response ->
                    if (response.status == "installed") {
                        onInstalled(item.name)
                        onBack()
                    } else if (response.error != null) {
                        errorMessage = response.error!!.code
                    }
                }
                .onFailure { err ->
                    errorMessage = err.message ?: KettuStrings.t("Install failed.")
                }
        }
    }

    SettingsLazyPage(
        title = KettuStrings.t("Themes"),
        onBack = onBack,
        trailing = if (targetHost != null) {
            {
                KettuGlassIconButton(
                    icon = KettuIcon.Refresh,
                    contentDescription = KettuStrings.t("Refresh catalog"),
                    onClick = {
                        if (!themeState.loadingCatalog) {
                            scope.launch { themeStore.loadCatalog(targetHost, refresh = true) }
                        }
                    },
                    badgeCutoutColor = colors.desk,
                )
            }
        } else {
            null
        },
    ) {
        if (targetHost == null) {
            item(key = "themes_no_host") {
                HostBanner(
                    title = KettuStrings.t("No computer online"),
                    text = KettuStrings.t("Connect to one of your computers to browse and install themes from the catalog."),
                    icon = KettuIcon.Computer,
                    tone = "neutral",
                )
            }
        } else if (!themeState.catalogError.isNullOrBlank() && themeState.catalog?.themes.isNullOrEmpty()) {
            item(key = "themes_error") {
                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(18.dp)) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.AlertCircle, size = 28.dp, tint = colors.ink3)
                        Text(
                            text = KettuStrings.t("Couldn't reach the theme catalog"),
                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                        Text(
                            text = themeState.catalogError!!,
                            style = KettuType.facts,
                            color = colors.ink2,
                            textAlign = TextAlign.Center,
                        )
                        KettuButton(
                            text = KettuStrings.t("Try again"),
                            onClick = {
                                scope.launch { themeStore.loadCatalog(targetHost, refresh = true) }
                            },
                        )
                    }
                }
            }
        } else {
            // Search input
            item(key = "themes_search") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Search, size = 16.dp, tint = colors.ink3)
                    Box(modifier = Modifier.weight(1f)) {
                        if (query.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Search themes"),
                                style = KettuType.body,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            textStyle = KettuType.body.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (query.isNotEmpty()) {
                        KettuIconView(
                            icon = KettuIcon.Close,
                            size = 15.dp,
                            tint = colors.ink3,
                            modifier = Modifier.clickable { query = "" },
                        )
                    }
                }
            }

            if (themeState.loadingCatalog && filteredThemes.isEmpty()) {
                item(key = "themes_loading") {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(18.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            DotMatrix(size = 18.dp, color = colors.control)
                            Spacer(Modifier.width(10.dp))
                            Text(
                                text = KettuStrings.t("Loading theme catalog…"),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                    }
                }
            } else {
                item(key = "themes_catalog") {
                    val hostName = hostUi?.name ?: targetHost.state.value.name
                    SettingsGroupSection(
                        header = KettuStrings.t("Catalog"),
                        headerTrailing = {
                            Text(
                                text = KettuStrings.tf("Installs on %@", hostName),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        },
                    ) {
                        if (filteredThemes.isEmpty()) {
                            Text(
                                text = KettuStrings.t("No matching themes."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(14.dp),
                            )
                        } else {
                            filteredThemes.forEachIndexed { idx, item ->
                                if (idx > 0) SettingsRowDivider()
                                CatalogThemeRow(
                                    item = item,
                                    themeState = themeState,
                                    onPreview = { previewing = item },
                                    onUse = { installedId ->
                                        themeStore.select(installedId)
                                        onBack()
                                    },
                                    onInstall = { installCatalogItem(item) },
                                )
                            }
                        }
                    }
                }
            }

            // Custom .json theme import
            item(key = "themes_custom_import") {
                val hostName = hostUi?.name ?: targetHost.state.value.name
                SettingsGroupSection(
                    header = KettuStrings.t("Custom theme"),
                    footer = KettuStrings.tf(
                        "Pick a Kettu theme .json file (up to 256 KB) to install on %@.",
                        hostName,
                    ),
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Install from a file…"),
                        icon = KettuIcon.File,
                        showChevron = true,
                        onClick = { filePickerLauncher.launch(arrayOf("application/json", "*/*")) },
                    )
                }
            }
        }
    }

    // Dual Light & Dark theme preview modal bottom sheet
    previewing?.let { item ->
        ThemePreviewSheet(
            item = item,
            themeStore = themeStore,
            host = targetHost,
            onDismiss = { previewing = null },
            onDone = { installedName ->
                previewing = null
                if (installedName != null) onInstalled(installedName)
                onBack()
            },
        )
    }

    // File import conflict confirmation dialog
    conflictToken?.let { token ->
        AlertDialog(
            onDismissRequest = { conflictToken = null },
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
                        "A theme named \"%@\" is already installed. Replace it with this file?",
                        conflictName.orEmpty(),
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val host = targetHost
                        val nameFallback = conflictName
                        conflictToken = null
                        if (host != null) {
                            scope.launch {
                                runCatching { themeStore.replaceConflict(token = token, host = host, activate = true) }
                                    .onSuccess { res ->
                                        if (res.status == "installed") {
                                            onInstalled(res.name ?: nameFallback ?: KettuStrings.t("Theme"))
                                            onBack()
                                        } else {
                                            errorMessage = res.error?.code ?: KettuStrings.t("Couldn't replace this theme.")
                                        }
                                    }
                                    .onFailure { errorMessage = it.message }
                            }
                        }
                    },
                ) { Text(KettuStrings.t("Replace"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { conflictToken = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Error alert dialog
    errorMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { errorMessage = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Couldn't install theme"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = { Text(text = msg, style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(onClick = { errorMessage = null }) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
        )
    }
}

@Composable
private fun CatalogThemeRow(
    item: CatalogTheme,
    themeState: cn.sparkon.tutti.theme.ThemeStoreState,
    onPreview: () -> Unit,
    onUse: (String) -> Unit,
    onInstall: () -> Unit,
) {
    val colors = Palette.colors
    val installed = remember(themeState.installed, item.id) {
        themeState.installed.firstOrNull { it.catalog == item.id || it.id == item.id }
    }
    val isBusy = themeState.installingId == item.id

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onPreview)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ThemeDiagonalSwatch(
            light = ThemePreviewColors.from(item.preview.light, dark = false),
            dark = ThemePreviewColors.from(item.preview.dark, dark = true),
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = item.name,
                style = KettuType.rowTitle,
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = "${item.author} · ${item.license}",
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        when {
            isBusy -> DotMatrix(size = 16.dp, color = colors.control)
            item.action == "installed" && installed != null -> {
                if (themeState.selectedId == installed.id) {
                    KettuTag(
                        text = KettuStrings.t("Active"),
                        color = colors.success,
                        background = colors.successTint,
                    )
                } else {
                    KettuButton(
                        text = KettuStrings.t("Use"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = { onUse(installed.id) },
                    )
                }
            }
            item.action == "update" -> {
                KettuButton(
                    text = KettuStrings.t("Update"),
                    compact = true,
                    onClick = onInstall,
                )
            }
            else -> {
                KettuButton(
                    text = KettuStrings.t("Install"),
                    compact = true,
                    onClick = onInstall,
                )
            }
        }
    }
}

/** Dual Light & Dark theme preview modal bottom sheet (1:1 parity with iOS `ThemePreviewSheet`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ThemePreviewSheet(
    item: CatalogTheme,
    themeStore: ThemeStore,
    host: HostModel?,
    onDismiss: () -> Unit,
    onDone: (installedName: String?) -> Unit,
) {
    val colors = Palette.colors
    val themeState by themeStore.state.collectAsState()
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    val installedEntry = remember(themeState.installed, item.id) {
        themeState.installed.firstOrNull { it.catalog == item.id || it.id == item.id }
    }
    val lightColors = remember(installedEntry, item) {
        if (installedEntry != null) ThemePreviewColors.from(installedEntry, dark = false)
        else ThemePreviewColors.from(item.preview.light, dark = false)
    }
    val darkColors = remember(installedEntry, item) {
        if (installedEntry != null) ThemePreviewColors.from(installedEntry, dark = true)
        else ThemePreviewColors.from(item.preview.dark, dark = true)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = item.name,
                    style = KettuType.pageTitle.copy(fontSize = 21.sp),
                    color = colors.ink,
                )
                Text(
                    text = "${item.author} · v${item.version} · ${item.license}",
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                PreviewPhoneColumn(
                    title = KettuStrings.t("Light"),
                    preview = lightColors,
                    modifier = Modifier.weight(1f),
                )
                PreviewPhoneColumn(
                    title = KettuStrings.t("Dark"),
                    preview = darkColors,
                    modifier = Modifier.weight(1f),
                )
            }

            if (!errorMessage.isNullOrBlank()) {
                HostBanner(
                    title = KettuStrings.t("Couldn't install"),
                    text = errorMessage!!,
                    icon = KettuIcon.AlertCircle,
                    tone = "danger",
                )
            }

            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                when {
                    item.action == "installed" && installedEntry != null -> {
                        if (themeState.selectedId == installedEntry.id) {
                            KettuButton(
                                text = KettuStrings.t("Active on this device"),
                                style = KettuButtonStyle.Subtle,
                                enabled = false,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {},
                            )
                        } else {
                            KettuButton(
                                text = KettuStrings.t("Use this theme"),
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    themeStore.select(installedEntry.id)
                                    onDone(null)
                                },
                            )
                        }
                    }
                    else -> {
                        KettuButton(
                            text = when {
                                busy -> KettuStrings.t("Installing…")
                                item.action == "update" -> KettuStrings.t("Update and use")
                                else -> KettuStrings.t("Install and use")
                            },
                            enabled = !busy && host != null,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                val h = host ?: return@KettuButton
                                busy = true
                                errorMessage = null
                                scope.launch {
                                    runCatching { themeStore.installCatalog(theme = item, host = h, activate = true) }
                                        .onSuccess { res ->
                                            if (res.status == "installed") {
                                                onDone(item.name)
                                            } else {
                                                errorMessage = res.error?.code ?: KettuStrings.t("Install failed.")
                                            }
                                        }
                                        .onFailure { errorMessage = it.message ?: KettuStrings.t("Install failed.") }
                                    busy = false
                                }
                            },
                        )
                    }
                }
                if (host != null) {
                    Text(
                        text = KettuStrings.tf(
                            "Installs on %@ and applies to this device.",
                            host.state.value.name,
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

@Composable
private fun PreviewPhoneColumn(
    title: String,
    preview: ThemePreviewColors,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(206.dp)
                .clip(shape)
                .border(0.75.dp, colors.lineStrong, shape),
        ) {
            ThemeMiniPhonePreview(preview = preview)
        }
        Text(
            text = title,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink2,
        )
    }
}
