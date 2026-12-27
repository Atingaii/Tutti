package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.HostFolderBrowserSheet
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.checkFolder
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.plugins
import sh.kettu.kit.client.publishFolder
import sh.kettu.kit.client.setPublisher
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.MarketAccount
import sh.kettu.kit.model.MarketPublishEntry
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.PublishPlan
import sh.kettu.kit.model.PublishResult
import sh.kettu.kit.model.PublishVisibility

// ============================================================================
// MarketPublishWizardSheet: 3-step Publish bottom sheet (1 Choose > 2 Check > 3 Done)
// ============================================================================

private enum class PublishStep { Choose, Check, Done }

/**
 * Visibility options offered by the publish-folder wizard, aligned with desktop
 * `market.publishFolder` (`public` and `private` only; `unlisted` is reserved for
 * post-publish updates via `market.updateListing`).
 */
internal val PUBLISH_FOLDER_VISIBILITY_OPTIONS: List<PublishVisibility> = listOf(
    PublishVisibility.EVERYONE,
    PublishVisibility.ONLY_ME,
)

internal fun publishFolderVisibilityTitle(visibility: PublishVisibility): String = when (visibility) {
    PublishVisibility.EVERYONE -> KettuStrings.t("Everyone")
    PublishVisibility.ONLY_ME -> KettuStrings.t("Only you")
}

internal fun publishFolderVisibilitySubtitle(visibility: PublishVisibility): String = when (visibility) {
    PublishVisibility.EVERYONE -> KettuStrings.t("Listed in Discover after a quick review")
    PublishVisibility.ONLY_ME -> KettuStrings.t("Not listed; syncs to your other computers")
}

internal fun isFirstPublish(ask: MarketPublishEntry?): Boolean =
    ask != null && ask.listingId.isNullOrBlank()

internal fun initialPublishFolderVisibility(ask: MarketPublishEntry?): PublishVisibility =
    PublishVisibility.fromListingVisibility(ask?.visibility)

internal fun shouldShowPublishVisibilityPicker(ask: MarketPublishEntry?): Boolean =
    isFirstPublish(ask)

/**
 * Returns the `visibility` param submitted to desktop `market.publishFolder`:
 * - First publish (`ask.listingId == null`): submits the chosen [PublishVisibility] (`public` / `private`).
 * - New version (`ask.listingId != null`): omits `visibility` (`null`), matching desktop so existing
 *   listings (including `unlisted` ones) keep their visibility without failing parameter validation.
 */
internal fun publishFolderSubmitVisibility(
    ask: MarketPublishEntry?,
    selected: PublishVisibility,
): PublishVisibility? = if (isFirstPublish(ask)) selected else null

internal fun shouldShowPublishReviewNotice(
    ask: MarketPublishEntry?,
    selected: PublishVisibility,
): Boolean = when {
    ask == null -> false
    isFirstPublish(ask) -> selected == PublishVisibility.EVERYONE
    else -> ask.visibility == ListingVisibility.EVERYONE
}

private data class LocalPublishCandidate(
    val title: String,
    val kindLabel: String,
    val path: String,
    val icon: KettuIcon,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MarketPublishWizardSheet(
    app: AppModel,
    host: HostModel,
    hostName: String,
    account: MarketAccount?,
    existingHandle: String?,
    initialPath: String? = null,
    draftId: String? = null,
    onPublished: (PublishResult) -> Unit,
    onViewListing: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var step by remember { mutableStateOf(PublishStep.Choose) }
    var pathDraft by remember(initialPath) { mutableStateOf(initialPath.orEmpty()) }
    var plan by remember { mutableStateOf<PublishPlan?>(null) }
    var visibility by remember { mutableStateOf(PublishVisibility.EVERYONE) }
    var notesDraft by remember { mutableStateOf("") }
    var handleDraft by remember(existingHandle, account) {
        mutableStateOf(existingHandle?.takeIf { it.isNotBlank() } ?: suggestDefaultHandle(account))
    }
    var result by remember { mutableStateOf<PublishResult?>(null) }
    var candidates by remember(host.id) { mutableStateOf<List<LocalPublishCandidate>>(emptyList()) }
    var showFolderBrowser by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun runCheck(targetPath: String) {
        val trimmed = targetPath.trim()
        if (trimmed.isEmpty()) return
        busy = true
        error = null
        runCatching {
            val checked = host.client.checkFolder(trimmed, draftId)
            plan = checked
            checked.ask?.let { ask ->
                visibility = initialPublishFolderVisibility(ask)
                notesDraft = ask.notes.orEmpty()
                if (existingHandle.isNullOrBlank() && !ask.suggestedPublisher.isNullOrBlank()) {
                    handleDraft = ask.suggestedPublisher!!
                }
            }
            step = PublishStep.Check
        }.onFailure { err ->
            error = err.message ?: KettuStrings.t("Could not check folder")
        }
        busy = false
    }

    // Load local publishable candidates and auto-check when an initial path was supplied.
    LaunchedEffect(host.id, initialPath) {
        val localList = mutableListOf<LocalPublishCandidate>()
        runCatching { host.client.marketplace() }.getOrNull()?.skills?.forEach { sk ->
            if (sk.source == "local" && sk.origin.isNotBlank()) {
                localList += LocalPublishCandidate(
                    title = sk.name,
                    kindLabel = KettuStrings.t("Skill"),
                    path = sk.origin,
                    icon = KettuIcon.Sparkles,
                )
            }
        }
        runCatching { host.client.plugins() }.getOrNull()?.forEach { pl ->
            val localPath = (pl.source as? PluginSource.Local)?.path
            if (!localPath.isNullOrBlank()) {
                localList += LocalPublishCandidate(
                    title = pl.contents.title.ifBlank { pl.contents.name },
                    kindLabel = KettuStrings.t("Plugin"),
                    path = localPath,
                    icon = KettuIcon.Puzzle,
                )
            }
        }
        candidates = localList.distinctBy { it.path }

        if (!initialPath.isNullOrBlank()) {
            runCheck(initialPath)
        }
    }

    val headerTitle = when (plan?.ask?.item?.kind) {
        "workflow" -> KettuStrings.t("Publish a workflow")
        "skill" -> KettuStrings.t("Publish a skill")
        "plugin", "agent-plugin" -> KettuStrings.t("Publish a plugin")
        "mcp-server" -> KettuStrings.t("Publish an MCP server")
        else -> KettuStrings.t("Publish")
    }

    ModalBottomSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        sheetState = sheetState,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MarketSheetHeader(
                title = headerTitle,
                subtitleContent = {
                    PublishStepBreadcrumb(current = step)
                },
                onClose = { if (!busy) onDismiss() },
            )

            if (!error.isNullOrBlank()) {
                MarketBanner(text = error!!, tone = "danger")
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                when (step) {
                    PublishStep.Choose -> {
                        if (candidates.isNotEmpty()) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                MarketSectionHeader(title = KettuStrings.tf("On %@", hostName))
                                MarketGroupedCard {
                                    candidates.forEachIndexed { idx, cand ->
                                        if (idx > 0) MarketCardDivider()
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable(enabled = !busy) {
                                                    pathDraft = cand.path
                                                    scope.launch { runCheck(cand.path) }
                                                }
                                                .padding(horizontal = 14.dp, vertical = 12.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            MarketIconTile(
                                                title = cand.title,
                                                fallbackIcon = cand.icon,
                                                size = 40.dp,
                                                cornerRadius = 10.dp,
                                            )
                                            Column(
                                                modifier = Modifier.weight(1f),
                                                verticalArrangement = Arrangement.spacedBy(2.dp),
                                            ) {
                                                Text(
                                                    text = cand.title,
                                                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                                                    color = colors.ink,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                Text(
                                                    text = "${cand.kindLabel} · ${shortenPublishPath(cand.path)}",
                                                    style = KettuType.facts,
                                                    color = colors.ink3,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.ink3)
                                        }
                                    }
                                }
                            }
                        }

                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            MarketSectionHeader(title = KettuStrings.tf("Folder on %@", hostName))
                            MarketTextField(
                                value = pathDraft,
                                onValueChange = {
                                    pathDraft = it
                                    error = null
                                },
                                placeholder = "/path/to/skill-or-plugin-folder",
                                mono = true,
                            )
                            MarketTonalSmallButton(
                                text = KettuStrings.t("Browse folder"),
                                enabled = !busy,
                                onClick = { showFolderBrowser = true },
                            )
                        }
                    }

                    PublishStep.Check -> {
                        val currentPlan = plan
                        val ask = currentPlan?.ask
                        val problems = currentPlan?.problems.orEmpty()

                        if (ask != null) {
                            val kindIcon = when (ask.item.kind) {
                                "workflow" -> KettuIcon.Workflow
                                "skill" -> KettuIcon.Sparkles
                                "mcp-server" -> KettuIcon.Mcp
                                else -> KettuIcon.Puzzle
                            }
                            // Summary card
                            MarketGroupedCard {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    MarketIconTile(
                                        title = ask.item.name,
                                        fallbackIcon = kindIcon,
                                        size = 44.dp,
                                        cornerRadius = 11.dp,
                                    )
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        Text(
                                            text = ask.item.name,
                                            style = KettuType.rowTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        val pathLine = KettuStrings.tf(
                                            "On %@ · %@",
                                            hostName,
                                            shortenPublishPath(ask.folder.ifBlank { pathDraft }),
                                        )
                                        Text(
                                            text = pathLine,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                            }

                            // Description card (read-only from manifest, plus optional release notes)
                            if (ask.item.description.isNotBlank()) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    MarketSectionHeader(title = KettuStrings.t("What it does, in one line"))
                                    MarketGroupedCard {
                                        Box(modifier = Modifier.padding(14.dp)) {
                                            Text(
                                                text = ask.item.description,
                                                style = KettuType.body.copy(fontSize = 15.sp, lineHeight = 21.sp),
                                                color = colors.ink,
                                            )
                                        }
                                    }
                                }
                            }

                            // Optional version notes when updating or publishing
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                MarketSectionHeader(title = KettuStrings.t("Version notes (optional)"))
                                MarketTextField(
                                    value = notesDraft,
                                    onValueChange = { notesDraft = it },
                                    placeholder = KettuStrings.t("What changed in this version?"),
                                )
                            }

                            // First-time handle input if publisher has not claimed a handle yet
                            if (existingHandle.isNullOrBlank()) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    MarketSectionHeader(title = KettuStrings.t("Your publisher handle"))
                                    MarketTextField(
                                        value = handleDraft,
                                        onValueChange = { handleDraft = it },
                                        placeholder = "your-handle",
                                        mono = true,
                                    )
                                }
                            }

                            // Who can find it (RadioButton leading) — first publish only; desktop
                            // market.publishFolder accepts only public/private.
                            if (shouldShowPublishVisibilityPicker(ask)) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    MarketSectionHeader(title = KettuStrings.t("Who can find it"))
                                    MarketGroupedCard {
                                        PUBLISH_FOLDER_VISIBILITY_OPTIONS.forEachIndexed { idx, option ->
                                            if (idx > 0) MarketCardDivider()
                                            MarketRadioRow(
                                                selected = visibility == option,
                                                title = publishFolderVisibilityTitle(option),
                                                subtitle = publishFolderVisibilitySubtitle(option),
                                                onClick = { visibility = option },
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        // Checks card (real pre-flight checks & problems)
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            MarketSectionHeader(title = KettuStrings.t("Checks"))
                            MarketGroupedCard {
                                var idx = 0
                                if (ask != null) {
                                    idx++
                                    PublishCheckRow(
                                        ok = true,
                                        text = KettuStrings.tf(
                                            "Package checked · %lld files (%@)",
                                            ask.files.size,
                                            formatMarketBytes(ask.bytes),
                                        ),
                                    )
                                }
                                if (problems.isEmpty() && ask != null) {
                                    if (idx++ > 0) MarketCardDivider()
                                    PublishCheckRow(
                                        ok = true,
                                        text = KettuStrings.t("Ready to publish — no blocking issues found"),
                                    )
                                }
                                problems.forEach { prob ->
                                    if (idx++ > 0) MarketCardDivider()
                                    val msg = listOfNotNull(prob.path?.takeIf { it.isNotBlank() }, prob.message)
                                        .joinToString(": ")
                                    SelectionContainer {
                                        PublishCheckRow(ok = false, text = msg)
                                    }
                                }
                            }
                        }

                        if (shouldShowPublishReviewNotice(ask, visibility)) {
                            Text(
                                text = KettuStrings.t("Usually reviewed within a day. You'll see the result on your page."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }

                    PublishStep.Done -> {
                        val res = result
                        val heldVer = res?.held
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(56.dp)
                                    .clip(CircleShape)
                                    .background(colors.successTint),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Check, size = 26.dp, tint = colors.success)
                            }
                            Text(
                                text = if (heldVer != null) {
                                    KettuStrings.t("Submitted for review")
                                } else {
                                    KettuStrings.tf("%@ is live", res?.listing?.name ?: KettuStrings.t("Listing"))
                                },
                                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                                textAlign = TextAlign.Center,
                            )
                            Text(
                                text = if (heldVer != null) {
                                    KettuStrings.tf(
                                        "Version %@ is waiting for Kettu review. Usually reviewed within a day.",
                                        heldVer,
                                    )
                                } else {
                                    KettuStrings.t("Your listing is published and synced to your Marketplace page.")
                                },
                                style = KettuType.facts,
                                color = colors.ink3,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                }
            }

            // Primary bottom action bar
            when (step) {
                PublishStep.Choose -> {
                    MarketPillButton(
                        text = KettuStrings.t("Check folder"),
                        variant = MarketPillButtonVariant.Primary,
                        loading = busy,
                        enabled = !busy && pathDraft.trim().isNotEmpty(),
                        modifier = Modifier.fillMaxWidth(),
                        onClick = { scope.launch { runCheck(pathDraft) } },
                    )
                }
                PublishStep.Check -> {
                    val currentPlan = plan
                    val canPublish = currentPlan?.ask != null &&
                        currentPlan.problems.isEmpty() &&
                        (!existingHandle.isNullOrBlank() || handleDraft.trim().length >= 2)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (initialPath.isNullOrBlank()) {
                            MarketPillButton(
                                text = KettuStrings.t("Back"),
                                variant = MarketPillButtonVariant.Plain,
                                enabled = !busy,
                                onClick = { step = PublishStep.Choose },
                            )
                        }
                        MarketPillButton(
                            text = KettuStrings.t("Publish"),
                            variant = MarketPillButtonVariant.Primary,
                            loading = busy,
                            enabled = !busy && canPublish,
                            modifier = Modifier.weight(1f),
                            onClick = {
                                busy = true
                                error = null
                                scope.launch {
                                    runCatching {
                                        val handleToUse = existingHandle?.takeIf { it.isNotBlank() }
                                            ?: handleDraft.trim().takeIf { it.length >= 2 }
                                        if (existingHandle.isNullOrBlank() && handleToUse != null) {
                                            host.client.setPublisher(handleToUse)
                                        }
                                        val publishedRes = host.client.publishFolder(
                                            path = currentPlan?.ask?.folder?.ifBlank { pathDraft.trim() } ?: pathDraft.trim(),
                                            draftId = draftId,
                                            visibility = publishFolderSubmitVisibility(currentPlan?.ask, visibility),
                                            notes = notesDraft.trim().ifBlank { null },
                                            handle = handleToUse,
                                        )
                                        result = publishedRes
                                        host.marketplaceState.markCatalogDirty()
                                        step = PublishStep.Done
                                        onPublished(publishedRes)
                                    }.onFailure { err ->
                                        error = err.message ?: KettuStrings.t("Could not publish")
                                    }
                                    busy = false
                                }
                            },
                        )
                    }
                }
                PublishStep.Done -> {
                    val listingId = result?.listing?.id
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        MarketPillButton(
                            text = KettuStrings.t("Done"),
                            variant = MarketPillButtonVariant.Plain,
                            onClick = onDismiss,
                        )
                        if (!listingId.isNullOrBlank()) {
                            MarketPillButton(
                                text = KettuStrings.t("View listing"),
                                variant = MarketPillButtonVariant.Primary,
                                modifier = Modifier.weight(1f),
                                onClick = {
                                    onDismiss()
                                    onViewListing(listingId)
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    if (showFolderBrowser) {
        HostFolderBrowserSheet(
            host = host,
            actionLabel = KettuStrings.t("Choose"),
            verbLabel = KettuStrings.t("Choose"),
            onDismiss = { showFolderBrowser = false },
            onChoose = { picked ->
                pathDraft = picked
                showFolderBrowser = false
                scope.launch { runCheck(picked) }
            },
        )
    }
}

@Composable
private fun PublishStepBreadcrumb(current: PublishStep) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val steps = listOf(
            PublishStep.Choose to KettuStrings.t("1 Choose"),
            PublishStep.Check to KettuStrings.t("2 Check"),
            PublishStep.Done to KettuStrings.t("3 Done"),
        )
        steps.forEachIndexed { idx, (st, label) ->
            if (idx > 0) {
                Text(text = "›", style = KettuType.tag, color = colors.ink3)
            }
            val active = st == current
            Text(
                text = label,
                style = KettuType.tag.copy(
                    fontSize = if (active) 13.sp else 12.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                ),
                color = if (active) colors.ink else colors.ink3,
            )
        }
    }
}

@Composable
private fun PublishCheckRow(
    ok: Boolean,
    text: String,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(
            icon = if (ok) KettuIcon.Check else KettuIcon.Alert,
            size = 16.dp,
            tint = if (ok) colors.success else colors.att,
            modifier = Modifier.padding(top = 2.dp),
        )
        Text(
            text = text,
            style = KettuType.facts.copy(fontSize = 14.sp, lineHeight = 20.sp),
            color = colors.ink,
            modifier = Modifier.weight(1f),
        )
    }
}

private fun shortenPublishPath(path: String): String =
    path.replace(Regex("""^/(Users|home)/[^/]+/"""), "~/")
