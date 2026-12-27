package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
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
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.YouSubPage
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AccountAvatar
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.addCommunityWorkflow
import sh.kettu.kit.client.addSkill
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.client.discardPublishDraft
import sh.kettu.kit.client.marketCommunity
import sh.kettu.kit.client.marketPublished
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.plugins
import sh.kettu.kit.client.setPublisher
import sh.kettu.kit.client.workflows
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.MarketPublished
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MineListing
import sh.kettu.kit.model.SkillSource
import sh.kettu.kit.model.WorkflowEntry

/**
 * Publisher's own Marketplace page reached from the top-right avatar button (D1).
 * Shows the creator profile, stats, Needs you items (refused versions & agent drafts),
 * Your listings with + Publish, or the signed-out onboarding view when signed out.
 */
@Composable
fun MarketYouScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val agentNames = remember(hostUi.agents) { hostUi.agents.associate { it.id to it.name } }

    var published by remember(host.id) { mutableStateOf<MarketPublished?>(null) }
    var loading by remember(host.id) { mutableStateOf(true) }
    var error by remember(host.id) { mutableStateOf<String?>(null) }
    var showEditProfileSheet by remember { mutableStateOf(false) }
    var publishWizardReq by remember { mutableStateOf<Pair<String?, String?>?>(null) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            published = host.client.marketPublished()
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load your page") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    val account = published?.account
    val handle = published?.mine?.publisher?.handle?.takeIf { it.isNotBlank() }
    val phoneProfile = accountStatus.accountOrNull?.profile
    val displayName = account?.name?.takeIf { it.isNotBlank() }
        ?: phoneProfile?.displayName?.takeIf { it.isNotBlank() }
        ?: account?.email?.substringBefore('@')
        ?: handle
        ?: ""
    val stats = remember(published) { computeYouPageStats(published) }
    val needsItems = remember(published) { buildYouNeedsItems(published) }
    val listings = published?.mine?.listings.orEmpty()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = "",
            onBack = onBack,
            showDivider = false,
            trailing = if (handle != null) {
                {
                    MarketIconButton(
                        icon = KettuIcon.Share,
                        onClick = {
                            clipboard.setText(AnnotatedString("https://marketplace.kettu.sh/@$handle"))
                            app.showToast(KettuStrings.t("Link copied"))
                        },
                    )
                }
            } else {
                null
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "you_error") { MarketBanner(text = error!!, tone = "danger") }
            }

            if (loading && published == null) {
                item(key = "you_loading") { MarketLoadingCard(KettuStrings.t("Loading your page…")) }
                return@LazyColumn
            }

            // Signed-out onboarding view instructing sign-in on this computer (matches g10-market)
            if (account == null) {
                item(key = "you_signed_out_hero") {
                    SignedOutYouSection(
                        hostName = hostUi.name,
                        checking = loading,
                        onCheckStatus = { scope.launch { reload() } },
                    )
                }
                return@LazyColumn
            }

            if (!published?.error.isNullOrBlank()) {
                item(key = "you_host_warn") { MarketBanner(text = published!!.error!!, tone = "warn") }
            }

            // 1. Centered creator profile header (m-and-you)
            item(key = "you_profile_header") {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    AccountAvatar(
                        name = displayName.ifBlank { account.email },
                        avatarUrl = phoneProfile?.avatarUrl,
                        size = 76.dp,
                    )
                    Text(
                        text = displayName.ifBlank { account.email },
                        style = KettuType.pageTitle.copy(fontSize = 24.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        textAlign = TextAlign.Center,
                    )
                    Text(
                        text = handle?.let { "@$it" } ?: account.email,
                        style = KettuType.facts.copy(fontSize = 14.sp),
                        color = colors.ink2,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(2.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        MarketTonalSmallButton(
                            text = if (handle != null) KettuStrings.t("Edit profile") else KettuStrings.t("Choose handle"),
                            onClick = { showEditProfileSheet = true },
                        )
                        if (handle != null) {
                            Row(
                                modifier = Modifier
                                    .clickable { onNavigate(AppRoute.MarketPublisher(host.id, handle)) }
                                    .padding(horizontal = 6.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.primaryInk)
                                Text(
                                    text = KettuStrings.t("View public page"),
                                    style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                                    color = colors.primaryInk,
                                )
                            }
                        }
                    }
                }
            }

            // 2. 3-column stats card (Listings / Installs / This week)
            item(key = "you_stats_card") {
                MarketGroupedCard(padding = PaddingValues(vertical = 14.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = stats.listings.toString(),
                                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Listings"),
                                style = KettuType.facts.copy(fontSize = 12.sp),
                                color = colors.ink3,
                            )
                        }
                        Box(modifier = Modifier.width(0.5.dp).height(34.dp).background(colors.lineSubtle))
                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = formatCompactInstalls(stats.totalInstalls),
                                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Installs"),
                                style = KettuType.facts.copy(fontSize = 12.sp),
                                color = colors.ink3,
                            )
                        }
                        Box(modifier = Modifier.width(0.5.dp).height(34.dp).background(colors.lineSubtle))
                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = "+${stats.weekInstalls}",
                                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                                color = if (stats.weekInstalls > 0) colors.added else colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("This week"),
                                style = KettuType.facts.copy(fontSize = 12.sp),
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }

            // 3. Needs you card (refused versions + agent-prepared drafts, no left accent stripe)
            if (needsItems.isNotEmpty()) {
                item(key = "you_needs_you") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        MarketSectionHeader(
                            title = KettuStrings.t("Needs you"),
                            count = needsItems.size,
                        )
                        MarketGroupedCard {
                            needsItems.forEachIndexed { idx, item ->
                                if (idx > 0) MarketCardDivider()
                                when (item) {
                                    is YouNeedsItem.RefusedVersion -> {
                                        YouRefusedVersionRow(
                                            item = item,
                                            iconUrl = published?.icons?.get(item.listing.id),
                                            onFixInSession = {
                                                val prompt = buildFixInSessionPrompt(
                                                    item.listing,
                                                    item.version,
                                                    item.originPath,
                                                )
                                                onNavigate(
                                                    AppRoute.NewSession(
                                                        NewSessionTarget(
                                                            hostId = host.id,
                                                            projectPath = item.originPath,
                                                            draft = prompt,
                                                        ),
                                                    ),
                                                )
                                            },
                                            onOpenListing = {
                                                onNavigate(AppRoute.MarketListing(host.id, item.listing.id))
                                            },
                                        )
                                    }
                                    is YouNeedsItem.DraftReady -> {
                                        YouDraftReadyRow(
                                            draft = item.draft,
                                            agentName = item.draft.agentId?.let { agentNames[it] ?: it },
                                            onReviewAndPublish = {
                                                publishWizardReq = item.draft.path to item.draft.id
                                            },
                                            onDiscard = {
                                                scope.launch {
                                                    runCatching {
                                                        host.client.discardPublishDraft(item.draft.id)
                                                        app.showToast(KettuStrings.t("Draft discarded"))
                                                        reload()
                                                    }.onFailure { error = it.message }
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 4. Your listings + "+ Publish" header action
            item(key = "you_listings_section") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            modifier = Modifier.weight(1f),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Your listings"),
                                style = KettuType.navTitle.copy(fontSize = 17.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = listings.size.toString(),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        Row(
                            modifier = Modifier
                                .clickable { publishWizardReq = null to null }
                                .padding(horizontal = 4.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Plus, size = 15.dp, tint = colors.primaryInk)
                            Text(
                                text = KettuStrings.t("Publish"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.primaryInk,
                                maxLines = 1,
                            )
                        }
                    }

                    if (listings.isEmpty()) {
                        MarketGroupedCard {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 18.dp, vertical = 22.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("No listings yet"),
                                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Publish a skill, workflow, plugin, or MCP server from this computer."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    textAlign = TextAlign.Center,
                                )
                                Spacer(Modifier.height(2.dp))
                                MarketTonalSmallButton(
                                    text = KettuStrings.t("Publish"),
                                    onClick = { publishWizardReq = null to null },
                                )
                            }
                        }
                    } else {
                        MarketGroupedCard {
                            listings.forEachIndexed { idx, listing ->
                                if (idx > 0) MarketCardDivider()
                                YouListingRow(
                                    listing = listing,
                                    iconUrl = published?.icons?.get(listing.id),
                                    onClick = { onNavigate(AppRoute.MarketListing(host.id, listing.id)) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showEditProfileSheet && account != null) {
        EditPublisherHandleSheet(
            host = host,
            initialHandle = handle ?: suggestDefaultHandle(account),
            email = account.email,
            onSaved = {
                showEditProfileSheet = false
                app.showToast(KettuStrings.t("Publisher handle saved"))
                scope.launch { reload() }
            },
            onDismiss = { showEditProfileSheet = false },
        )
    }

    publishWizardReq?.let { (initialPath, draftId) ->
        MarketPublishWizardSheet(
            app = app,
            host = host,
            hostName = hostUi.name,
            account = account,
            existingHandle = handle,
            initialPath = initialPath,
            draftId = draftId,
            onPublished = { scope.launch { reload() } },
            onViewListing = { listingId ->
                publishWizardReq = null
                onNavigate(AppRoute.MarketListing(host.id, listingId))
            },
            onDismiss = { publishWizardReq = null },
        )
    }
}

@Composable
private fun SignedOutYouSection(
    hostName: String,
    checking: Boolean,
    onCheckStatus: () -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        MarketGroupedCard {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 26.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(56.dp)
                        .clip(CircleShape)
                        .background(colors.subtle),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.User, size = 26.dp, tint = colors.ink2)
                }
                Text(
                    text = KettuStrings.tf("Sign in to Kettu on %@", hostName),
                    style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    textAlign = TextAlign.Center,
                )
                Text(
                    text = KettuStrings.tf(
                        "Sign in on %@ to publish skills, workflows, plugins and MCP servers, and to see how they're used. Browsing and installing work without an account.",
                        hostName,
                    ),
                    style = KettuType.facts.copy(fontSize = 14.sp, lineHeight = 20.sp),
                    color = colors.ink2,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(4.dp))
                MarketPillButton(
                    text = KettuStrings.t("Check sign-in status"),
                    variant = MarketPillButtonVariant.Primary,
                    loading = checking,
                    enabled = !checking,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = onCheckStatus,
                )
            }
        }

        val benefits = listOf(
            Triple(
                KettuIcon.Upload,
                KettuStrings.t("Publish in one step"),
                KettuStrings.t("Pick a skill or workflow you already use; Kettu checks it before it goes out."),
            ),
            Triple(
                KettuIcon.Key,
                KettuStrings.t("Keep some private"),
                KettuStrings.t("Private listings sync to your other computers and nobody else sees them."),
            ),
            Triple(
                KettuIcon.Activity,
                KettuStrings.t("See who uses it"),
                KettuStrings.t("Installs per day, per version, and what reviewers asked you to change."),
            ),
        )
        MarketGroupedCard {
            benefits.forEachIndexed { idx, (icon, title, body) ->
                if (idx > 0) MarketCardDivider()
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(colors.subtle),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = icon, size = 17.dp, tint = colors.ink2)
                    }
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = title,
                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                        Text(
                            text = body,
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun YouRefusedVersionRow(
    item: YouNeedsItem.RefusedVersion,
    iconUrl: String?,
    onFixInSession: () -> Unit,
    onOpenListing: () -> Unit,
) {
    val colors = Palette.colors
    val kindIcon = when (item.listing.kind) {
        "workflow" -> KettuIcon.Workflow
        "skill" -> KettuIcon.Sparkles
        "mcp-server" -> KettuIcon.Mcp
        else -> KettuIcon.Puzzle
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpenListing)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = item.listing.name,
            iconUrl = iconUrl,
            fallbackIcon = kindIcon,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(
                text = KettuStrings.tf("%@ %@ wasn't approved", item.listing.name, item.version.version),
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            MarketWarningInline(text = KettuStrings.t("Changes requested"))
            val reason = item.version.refusal?.reason?.takeIf { it.isNotBlank() }
            if (reason != null) {
                SelectionContainer {
                    Text(
                        text = "\"$reason\"",
                        style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                        color = colors.ink2,
                    )
                }
            }
            Spacer(Modifier.height(2.dp))
            MarketTonalSmallButton(
                text = KettuStrings.t("Fix in a session"),
                onClick = onFixInSession,
            )
        }
    }
}

@Composable
private fun YouDraftReadyRow(
    draft: sh.kettu.kit.model.PublishDraft,
    agentName: String?,
    onReviewAndPublish: () -> Unit,
    onDiscard: () -> Unit,
) {
    val colors = Palette.colors
    val kindIcon = when (draft.manifest.kind) {
        "workflow" -> KettuIcon.Workflow
        "skill" -> KettuIcon.Sparkles
        "mcp-server" -> KettuIcon.Mcp
        else -> KettuIcon.Puzzle
    }
    val itemLabel = listOfNotNull(
        draft.manifest.name.ifBlank { draft.manifest.slug },
        draft.manifest.version?.takeIf { it.isNotBlank() },
    ).joinToString(" ")
    val bodyText = when {
        !agentName.isNullOrBlank() && !draft.sessionTitle.isNullOrBlank() ->
            KettuStrings.tf("%@ prepared %@ in \"%@\"", agentName, itemLabel, draft.sessionTitle!!)
        !agentName.isNullOrBlank() ->
            KettuStrings.tf("%@ prepared %@", agentName, itemLabel)
        else -> itemLabel
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onReviewAndPublish)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = draft.manifest.name,
            fallbackIcon = kindIcon,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(
                text = KettuStrings.t("A new version is ready"),
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Text(
                text = bodyText,
                style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                color = colors.ink2,
            )
            Spacer(Modifier.height(2.dp))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                MarketTonalSmallButton(
                    text = KettuStrings.t("Review and publish"),
                    onClick = onReviewAndPublish,
                )
                TextButton(onClick = onDiscard) {
                    Text(KettuStrings.t("Discard"), color = colors.ink3)
                }
            }
        }
    }
}

@Composable
private fun YouListingRow(
    listing: MineListing,
    iconUrl: String?,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val kindIcon = when (listing.kind) {
        "workflow" -> KettuIcon.Workflow
        "skill" -> KettuIcon.Sparkles
        "mcp-server" -> KettuIcon.Mcp
        else -> KettuIcon.Puzzle
    }
    val (pillLabel, pillTone) = listingRedesignPill(listing)
    val metaLine = buildList {
        add(formatListingKindLabel(listing.kind))
        add(formatVisibilityLabel(listing.visibility))
        listing.current?.takeIf { it.isNotBlank() }?.let { v ->
            val hasPending = listing.reviewVersions.isNotEmpty()
            add(if (hasPending) KettuStrings.tf("%@ live", v) else v)
        }
        if (listing.visibility == ListingVisibility.ONLY_ME) {
            add(KettuStrings.t("only you (listing)"))
        } else {
            add(KettuStrings.tf("%@ installs", formatCompactInstalls(listing.installs.total)))
        }
    }.joinToString(" · ")

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = listing.name,
            iconUrl = iconUrl,
            fallbackIcon = kindIcon,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(
                text = listing.name,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = metaLine,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                MarketStatusPill(text = pillLabel, tone = pillTone)
                if (listing.installs.week > 0) {
                    Text(
                        text = KettuStrings.tf("+%lld this week", listing.installs.week),
                        style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
                        color = colors.added,
                    )
                }
            }
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.ink3)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EditPublisherHandleSheet(
    host: HostModel,
    initialHandle: String,
    email: String,
    onSaved: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var draft by remember(initialHandle) { mutableStateOf(initialHandle) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(onDismissRequest = { if (!busy) onDismiss() }, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MarketSheetHeader(
                title = KettuStrings.t("Publisher handle"),
                onClose = { if (!busy) onDismiss() },
            )
            Text(
                text = KettuStrings.tf("Publishing as %@. Your public page lives at marketplace.kettu.sh/@<handle>.", email),
                style = KettuType.facts,
                color = colors.ink2,
            )
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            MarketTextField(
                value = draft,
                onValueChange = {
                    draft = it
                    error = null
                },
                placeholder = "your-handle",
                mono = true,
            )
            MarketPillButton(
                text = KettuStrings.t("Save"),
                variant = MarketPillButtonVariant.Primary,
                loading = busy,
                enabled = !busy && draft.trim().length >= 2,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    busy = true
                    error = null
                    scope.launch {
                        runCatching {
                            host.client.setPublisher(draft.trim())
                            onSaved()
                        }.onFailure { err ->
                            error = err.message ?: KettuStrings.t("Could not save handle")
                        }
                        busy = false
                    }
                },
            )
        }
    }
}

/** Public publisher profile page (single-column phone layout for @handle listings). */
@Composable
fun MarketPublisherScreen(
    app: AppModel,
    host: HostModel,
    handle: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"

    var items by remember(host.id, handle) { mutableStateOf<List<CommunityItem>>(emptyList()) }
    var settings by remember(host.id) { mutableStateOf(MarketSettings()) }
    var installedPlugins by remember(host.id) { mutableStateOf<List<InstalledKettuPlugin>>(emptyList()) }
    var workflows by remember(host.id) { mutableStateOf<List<WorkflowEntry>>(emptyList()) }
    var communityInstalledState by remember(host.id) { mutableStateOf<CommunityInstalled?>(null) }
    var selectedKind by remember(handle) { mutableStateOf(DiscoverKindFilter.All) }
    var installingKeys by remember { mutableStateOf<Set<String>>(emptySet()) }
    var loading by remember(host.id, handle) { mutableStateOf(true) }
    var error by remember(host.id, handle) { mutableStateOf<String?>(null) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            settings = runCatching { host.client.marketplace() }.getOrDefault(settings)
            installedPlugins = runCatching { host.client.plugins() }.getOrDefault(emptyList())
            workflows = runCatching { host.client.workflows() }.getOrDefault(emptyList())
            communityInstalledState = runCatching { host.client.communityInstalled() }.getOrNull()
            val dir = host.client.marketCommunity(publisher = handle)
            items = dir.items
            dir.items.forEach { MarketRouteCache.putCommunity(host.id, it) }
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load publisher") }
        loading = false
    }

    LaunchedEffect(host.id, handle) { reload() }

    val entries = remember(items, locale, settings, installedPlugins, workflows, communityInstalledState) {
        items.map { it.toDiscoverEntry(locale, settings, installedPlugins, workflows, communityInstalledState) }
    }
    val isOfficial = remember(items) { items.any { it.official == true } }
    val displayName = if (isOfficial && handle == "kettu-labs") "Tutti" else "@$handle"
    val totalInstalls = remember(items) { items.sumOf { it.installs ?: 0 } }
    val visibleEntries = remember(entries, selectedKind) {
        if (selectedKind == DiscoverKindFilter.All) entries else entries.filter { it.filterKind == selectedKind }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = "",
            onBack = onBack,
            showDivider = false,
            trailing = {
                MarketIconButton(
                    icon = KettuIcon.Share,
                    onClick = {
                        clipboard.setText(AnnotatedString("https://marketplace.kettu.sh/@$handle"))
                        app.showToast(KettuStrings.t("Link copied"))
                    },
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "pub_error") { MarketBanner(text = error!!, tone = "danger") }
            }

            // Profile header
            item(key = "pub_header") {
                Column(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (isOfficial && handle == "kettu-labs") {
                        MarketKettuTile(size = 72.dp)
                    } else {
                        AccountAvatar(name = handle, avatarUrl = null, size = 72.dp)
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = displayName,
                            style = KettuType.pageTitle.copy(fontSize = 24.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink,
                        )
                        if (isOfficial) MarketOfficialBadge(size = 18.dp)
                    }
                    Text(
                        text = "@$handle",
                        style = KettuType.facts.copy(fontSize = 14.sp),
                        color = colors.ink2,
                    )
                }
            }

            // Stats card
            item(key = "pub_stats") {
                MarketGroupedCard(padding = PaddingValues(vertical = 14.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(modifier = Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(
                                text = entries.size.toString(),
                                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            Text(text = KettuStrings.t("Listings"), style = KettuType.facts.copy(fontSize = 12.sp), color = colors.ink2)
                        }
                        Box(modifier = Modifier.width(0.5.dp).height(34.dp).background(colors.lineSubtle))
                        Column(modifier = Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(
                                text = formatCompactInstalls(totalInstalls),
                                style = KettuType.navTitle.copy(fontSize = 20.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            Text(text = KettuStrings.t("Installs"), style = KettuType.facts.copy(fontSize = 12.sp), color = colors.ink2)
                        }
                    }
                }
            }

            // Kind filter chips (only kinds present on this publisher's listings)
            val availableKinds = listOf(
                DiscoverKindFilter.Plugins to KettuStrings.t("Plugins"),
                DiscoverKindFilter.Skills to KettuStrings.t("Skills"),
                DiscoverKindFilter.Mcp to KettuStrings.t("MCP servers"),
                DiscoverKindFilter.Workflows to KettuStrings.t("Workflows"),
            ).filter { (k, _) -> entries.any { it.filterKind == k } }

            if (availableKinds.size > 1) {
                item(key = "pub_chips") {
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        MarketFilterChip(
                            label = KettuStrings.t("All"),
                            selected = selectedKind == DiscoverKindFilter.All,
                            count = entries.size,
                            onClick = { selectedKind = DiscoverKindFilter.All },
                        )
                        availableKinds.forEach { (k, label) ->
                            val cnt = entries.count { it.filterKind == k }
                            MarketFilterChip(
                                label = label,
                                selected = selectedKind == k,
                                count = cnt,
                                onClick = { selectedKind = k },
                            )
                        }
                    }
                }
            }

            if (loading && entries.isEmpty()) {
                item(key = "pub_loading") { MarketLoadingCard(KettuStrings.t("Loading listings…")) }
            } else if (visibleEntries.isEmpty()) {
                item(key = "pub_empty") {
                    MarketGroupedCard(padding = PaddingValues(16.dp)) {
                        Text(
                            text = KettuStrings.t("No public listings yet."),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                    }
                }
            } else {
                item(key = "pub_list") {
                    MarketGroupedCard {
                        visibleEntries.forEachIndexed { idx, entry ->
                            if (idx > 0) MarketCardDivider(startIndent = 74.dp)
                            MarketDiscoverRow(
                                entry = entry,
                                omitKindInMeta = selectedKind != DiscoverKindFilter.All,
                                installing = entry.key in installingKeys,
                                onOpen = {
                                    onNavigate(AppRoute.MarketItem(host.id, entry.itemKind, entry.itemId))
                                },
                                onInstallClick = {
                                    when (entry.filterKind) {
                                        DiscoverKindFilter.Skills -> {
                                            installingKeys = installingKeys + entry.key
                                            scope.launch {
                                                runCatching {
                                                    host.client.addSkill(SkillSource.Kettu(entry.itemId))
                                                    host.marketplaceState.markInstalledDirty()
                                                    app.showToast(KettuStrings.tf("%@ installed", entry.title))
                                                    reload()
                                                }.onFailure { error = it.message }
                                                installingKeys = installingKeys - entry.key
                                            }
                                        }
                                        DiscoverKindFilter.Workflows -> {
                                            installingKeys = installingKeys + entry.key
                                            scope.launch {
                                                runCatching {
                                                    host.client.addCommunityWorkflow(entry.itemId, approve = true)
                                                    host.marketplaceState.markInstalledDirty()
                                                    app.showToast(KettuStrings.tf("%@ installed", entry.title))
                                                    reload()
                                                }.onFailure { error = it.message }
                                                installingKeys = installingKeys - entry.key
                                            }
                                        }
                                        else -> onNavigate(AppRoute.MarketItem(host.id, entry.itemKind, entry.itemId))
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}
