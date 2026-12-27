package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.failureWords
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import sh.kettu.kit.model.BotChanges
import sh.kettu.kit.model.BotTargetRef
import sh.kettu.kit.model.BotView

/** Persistence mode for [BotProjectsSheet]: live RPC update for an existing Bot, or draft callback for [BotEditorSheet]. */
internal sealed interface BotProjectsSheetMode {
    data class Live(
        val bot: BotView,
        val onSaved: (BotView) -> Unit = {},
    ) : BotProjectsSheetMode

    data class Draft(
        val anyProject: Boolean,
        val selected: List<BotTargetRef>,
        val onApply: (anyProject: Boolean, targets: List<BotTargetRef>, sections: List<BotProjectSection>) -> Unit,
    ) : BotProjectsSheetMode
}

/**
 * Managed projects picker sheet aligned with iOS BotProjectsSheet:
 * - Top `Any project on demand` switch card;
 * - Per-computer sections combining `bots.listTargets`, Home Host projects, and paired computer projects;
 * - Rounded square checkboxes with Select all / Clear per computer;
 * - Sticky footer action button with native 3x3 DotMatrix progress indicator while saving.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BotProjectsSheet(
    app: AppModel,
    host: HostModel,
    mode: BotProjectsSheetMode,
    onDismiss: () -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val appState by app.state.collectAsState()
    val hostState by host.state.collectAsState()
    val allHostPairs = collectKeyedHostStates(appState.hosts)
    val isOnline = hostState.linkVisual == HostLinkVisual.Online
    val liveBot = when (mode) {
        is BotProjectsSheetMode.Live -> hostState.bots.firstOrNull { it.id == mode.bot.id } ?: mode.bot
        is BotProjectsSheetMode.Draft -> null
    }

    val peerHosts = remember(allHostPairs, host.id) {
        allHostPairs
            .filter { it.first.id != host.id }
            .map { (peer, peerState) ->
                PeerHostProjects(
                    hostId = peer.id,
                    name = peerState.name,
                    online = peerState.linkVisual == HostLinkVisual.Online,
                    projects = peerState.projects,
                )
            }
    }

    val initialRefs = remember(mode, liveBot) {
        when (mode) {
            is BotProjectsSheetMode.Live -> (liveBot ?: mode.bot).targets
            is BotProjectsSheetMode.Draft -> mode.selected
        }
    }

    val sections = remember(
        host.id,
        hostState.name,
        isOnline,
        hostState.projects,
        hostState.botTargets,
        peerHosts,
        initialRefs,
    ) {
        buildBotProjectSections(
            homeHostId = host.id,
            homeHostName = hostState.name,
            homeHostOnline = isOnline,
            homeHostProjects = hostState.projects,
            discoveredTargets = hostState.botTargets,
            peerHosts = peerHosts,
            initialTargets = initialRefs,
        )
    }

    val initialSelection = remember(mode) {
        when (mode) {
            is BotProjectsSheetMode.Live -> initialBotProjectsSelection(mode.bot, host.id, sections)
            is BotProjectsSheetMode.Draft -> InitialBotProjectsSelection(
                anyProject = mode.anyProject,
                selectedKeys = mode.selected.mapTo(linkedSetOf()) { targetKeyOf(it, host.id) },
            )
        }
    }

    var anyProject by remember(mode) { mutableStateOf(initialSelection.anyProject) }
    var selectedKeys by remember(mode) { mutableStateOf(initialSelection.selectedKeys) }
    var hydratedTargets by remember(mode) { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(host.id, isOnline) {
        if (isOnline) {
            host.refreshBotTargets()
        }
    }

    // Re-hydrate ALL_PROJECTS selections once bots.listTargets populates sections for a Live Bot.
    LaunchedEffect(sections, liveBot) {
        if (!hydratedTargets && mode is BotProjectsSheetMode.Live && liveBot?.authorizedHosts != null && sections.isNotEmpty()) {
            hydratedTargets = true
            val rehydrated = initialBotProjectsSelection(liveBot, host.id, sections)
            anyProject = rehydrated.anyProject
            selectedKeys = rehydrated.selectedKeys
        }
    }

    val effectiveSelectedCount = if (anyProject) 0 else selectedKeys.size
    val subtitle = if (anyProject) {
        KettuStrings.tf("Any project on demand · ^[%lld computer](inflect: true)", sections.size)
    } else {
        KettuStrings.tf("%lld selected · ^[%lld computer](inflect: true)", effectiveSelectedCount, sections.size)
    }
    val isLiveMode = mode is BotProjectsSheetMode.Live
    val ctaLabel = when {
        anyProject && isLiveMode -> KettuStrings.t("Save scope (Any project)")
        anyProject -> KettuStrings.t("Use any project")
        isLiveMode -> KettuStrings.tf("Save scope (^[%lld project](inflect: true))", selectedKeys.size)
        else -> KettuStrings.tf("Done (^[%lld project](inflect: true))", selectedKeys.size)
    }

    fun toggleProject(key: BotProjectTargetKey) {
        if (anyProject) {
            anyProject = false
            selectedKeys = setOf(key)
            return
        }
        selectedKeys = if (key in selectedKeys) selectedKeys - key else selectedKeys + key
    }

    fun toggleAll(section: BotProjectSection, selectAll: Boolean) {
        val keys = section.projects.map { BotProjectTargetKey(section.hostId, it.path) }.toSet()
        if (selectAll) {
            anyProject = false
            selectedKeys = selectedKeys + keys
        } else {
            selectedKeys = selectedKeys - keys
        }
    }

    fun save() {
        val resolvedTargets = resolveTargetsFromSelection(
            anyProject = anyProject,
            selectedKeys = selectedKeys,
            sections = sections,
        )
        when (mode) {
            is BotProjectsSheetMode.Draft -> {
                mode.onApply(anyProject, resolvedTargets, sections)
                onDismiss()
            }
            is BotProjectsSheetMode.Live -> {
                val targetBot = liveBot ?: mode.bot
                saving = true
                errorMessage = null
                val changes = if (targetBot.authorizedHosts != null) {
                    BotChanges(
                        authorizedHosts = resolveAuthorizedHostsFromSelection(
                            anyProject = anyProject,
                            selectedKeys = selectedKeys,
                            sections = sections,
                            homeHostName = hostState.name,
                        ),
                    )
                } else {
                    BotChanges(targets = resolvedTargets)
                }
                scope.launch {
                    host.updateBot(targetBot.id, changes)
                        .onSuccess { updated ->
                            saving = false
                            mode.onSaved(updated)
                            onDismiss()
                        }
                        .onFailure { err ->
                            saving = false
                            errorMessage = failureWords(err, hostState.name)
                        }
                }
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = { if (!saving) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 660.dp)
                .navigationBarsPadding(),
        ) {
            // Sheet header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 18.dp, end = 16.dp, top = 4.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(11.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(colors.primaryBg),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Folder, size = 18.dp, tint = colors.folder)
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Managed projects"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = subtitle,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                val closeLabel = KettuStrings.t("Close")
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .semantics {
                            contentDescription = closeLabel
                            role = Role.Button
                        }
                        .clip(CircleShape)
                        .background(colors.card)
                        .border(0.5.dp, colors.line, CircleShape)
                        .clickable(enabled = !saving, onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink2)
                }
            }

            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .sheetProtectedBody(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 18.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // Any project on demand toggle card
                item(key = "any-project-card") {
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 18.dp,
                        padding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = anyProject,
                                    onCheckedChange = { anyProject = it },
                                ),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Any project on demand"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Let this Bot dispatch into any folder you name"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = anyProject,
                                onCheckedChange = { anyProject = it },
                                decorative = true,
                            )
                        }
                    }
                }

                // Computer project sections
                sections.forEach { section ->
                    item(key = "section:${section.id}") {
                        val selectedInSection = section.projects.count { project ->
                            !anyProject && BotProjectTargetKey(section.hostId, project.path) in selectedKeys
                        }
                        val allSelected = !anyProject && section.projects.isNotEmpty() &&
                            selectedInSection == section.projects.size
                        val statusWord = if (section.online) KettuStrings.t("Online") else KettuStrings.t("Offline")

                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 4.dp, vertical = 2.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = section.name,
                                    style = KettuType.section,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                                Text(
                                    text = "$statusWord · $selectedInSection/${section.projects.size}",
                                    style = KettuType.tag,
                                    color = colors.faint,
                                    maxLines = 1,
                                )
                                Spacer(Modifier.weight(1f))
                                if (section.projects.isNotEmpty()) {
                                    Text(
                                        text = if (allSelected) KettuStrings.t("Clear") else KettuStrings.t("Select all"),
                                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium),
                                        color = colors.primaryInk,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(6.dp))
                                            .clickable { toggleAll(section, selectAll = !allSelected) }
                                            .padding(horizontal = 6.dp, vertical = 2.dp),
                                    )
                                }
                            }

                            if (section.projects.isEmpty()) {
                                KettuCard(
                                    modifier = Modifier.fillMaxWidth(),
                                    cornerRadius = 18.dp,
                                    padding = PaddingValues(horizontal = 14.dp, vertical = 14.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("No projects listed on this computer yet."),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            } else {
                                KettuCard(
                                    modifier = Modifier.fillMaxWidth(),
                                    cornerRadius = 18.dp,
                                    padding = PaddingValues(0.dp),
                                ) {
                                    section.projects.forEachIndexed { index, project ->
                                        if (index > 0) {
                                            HorizontalDivider(
                                                thickness = 0.5.dp,
                                                color = colors.lineSubtle,
                                                modifier = Modifier.padding(start = 47.dp),
                                            )
                                        }
                                        val key = BotProjectTargetKey(section.hostId, project.path)
                                        val isSelected = !anyProject && key in selectedKeys
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { toggleProject(key) }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(11.dp),
                                        ) {
                                            ProjectCheckbox(selected = isSelected)
                                            Column(
                                                modifier = Modifier.weight(1f),
                                                verticalArrangement = Arrangement.spacedBy(2.dp),
                                            ) {
                                                Text(
                                                    text = project.name.ifBlank {
                                                        project.path.trimEnd('/', '\\').substringAfterLast('/')
                                                    },
                                                    style = KettuType.rowTitle.copy(
                                                        fontSize = 14.5.sp,
                                                        fontWeight = FontWeight.Medium,
                                                    ),
                                                    color = colors.ink,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                Text(
                                                    text = compactBotProjectPath(project.path),
                                                    style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                                                    color = colors.ink3,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                errorMessage?.let { err ->
                    item(key = "projects-error") {
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            cornerRadius = 14.dp,
                            backgroundColor = colors.dangerTint,
                            borderColor = colors.dangerBorder,
                            padding = PaddingValues(12.dp),
                        ) {
                            SelectionContainer {
                                Text(
                                    text = err,
                                    style = KettuType.facts,
                                    color = colors.danger,
                                )
                            }
                        }
                    }
                }
            }

            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.desk)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                val canSave = !saving && (!isLiveMode || isOnline)
                BotPrimaryActionButton(
                    text = ctaLabel,
                    loading = saving,
                    enabled = canSave,
                    onClick = ::save,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun ProjectCheckbox(selected: Boolean) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(7.dp)
    Box(
        modifier = Modifier
            .size(22.dp)
            .clip(shape)
            .then(
                if (selected) {
                    Modifier.background(colors.control)
                } else {
                    Modifier.border(1.5.dp, colors.lineStrong, shape)
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        if (selected) {
            KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = Color.White)
        }
    }
}

/** Full-width primary action button using Kettu's native 3x3 DotMatrix while busy. */
@Composable
internal fun BotPrimaryActionButton(
    text: String,
    loading: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: KettuIcon? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    val interactive = enabled && !loading
    val alpha = if (enabled) 1f else 0.45f

    Surface(
        modifier = modifier
            .heightIn(min = 46.dp)
            .clip(shape)
            .clickable(enabled = interactive, onClick = onClick),
        shape = shape,
        color = colors.control.copy(alpha = alpha),
        border = BorderStroke(0.5.dp, colors.control.copy(alpha = alpha * 0.6f)),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 11.dp),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (loading) {
                DotMatrix(size = 16.dp, color = Color.White)
            } else {
                if (icon != null) {
                    KettuIconView(icon = icon, size = 17.dp, tint = Color.White)
                    Spacer(Modifier.width(7.dp))
                }
                Text(
                    text = text,
                    style = KettuType.button.copy(fontWeight = FontWeight.SemiBold),
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}
