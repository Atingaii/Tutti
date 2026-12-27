package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.failureWords
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.app.selectableModels
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.Dialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotAvatarPalette
import sh.kettu.kit.model.BotAvatarPreset
import sh.kettu.kit.model.BotLimits
import sh.kettu.kit.model.BotTargetMode
import sh.kettu.kit.model.BotTargetRef
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.PermissionScope
import sh.kettu.kit.model.menuAgents

/**
 * Full Bot create / edit sheet aligned with iOS BotEditorSheet:
 * - Create mode horizontal starter template strip (Dev Manager / PR Reviewer / CI On-Call / Blank);
 * - 8 origami animal preset avatar picker (preserving custom uploaded avatars on edit unless replaced);
 * - Identity card: Name, Handle (@mentions), One-line role, and Role instructions (ROLE.md);
 * - Runtime & scope card: Home computer, Harness & model, Managed projects, Permission ceiling + Web access;
 * - Sticky full-width primary submit button calling `bots.create` / `bots.update`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BotEditorSheet(
    app: AppModel,
    initialHost: HostModel,
    editingBot: BotView? = null,
    initialTemplate: BotStarterTemplate? = null,
    onSaved: (HostModel, BotView) -> Unit = { _, _ -> },
    onDismiss: () -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val isEditing = editingBot != null

    val appState by app.state.collectAsState()
    val allHostPairs = collectKeyedHostStates(appState.hosts)
    val availableHosts = remember(allHostPairs) {
        val online = allHostPairs.filter { it.second.linkVisual == HostLinkVisual.Online }
        if (online.isNotEmpty()) online else allHostPairs
    }

    var selectedHostId by remember(initialHost.id, editingBot?.id) {
        mutableStateOf(initialHost.id)
    }
    val targetHostPair = remember(selectedHostId, allHostPairs, initialHost, isEditing) {
        if (isEditing) {
            allHostPairs.firstOrNull { it.first.id == initialHost.id }
                ?: (initialHost to initialHost.state.value)
        } else {
            allHostPairs.firstOrNull { it.first.id == selectedHostId }
                ?: allHostPairs.firstOrNull { it.first.id == initialHost.id }
                ?: (initialHost to initialHost.state.value)
        }
    }
    val targetHost = targetHostPair.first
    val targetHostState = targetHostPair.second
    val targetHostOnline = targetHostState.linkVisual == HostLinkVisual.Online

    val availableAgents = remember(targetHostState.agents) {
        val ordered = targetHostState.agents.menuAgents()
        if (ordered.isNotEmpty()) ordered else targetHostState.agents
    }
    fun defaultAgentIdFor(agents: List<AgentStatus>): String {
        val menu = agents.menuAgents()
        return menu.firstOrNull()?.id ?: agents.firstOrNull()?.id ?: "claude-code"
    }

    val templates = remember(langVersion) { BotStarterTemplates.presets() }
    val editorKey = remember(editingBot?.id, initialTemplate?.id, initialHost.id) {
        "${editingBot?.id ?: "new"}:${initialTemplate?.id ?: "blank"}:${initialHost.id}"
    }

    var selectedTemplateId by remember(editorKey) {
        mutableStateOf(
            when {
                editingBot != null -> null
                initialTemplate != null -> initialTemplate.id
                else -> "blank"
            },
        )
    }
    val initialAvatar = remember(editorKey) {
        initialBotEditorAvatar(editingBot = editingBot, initialTemplate = initialTemplate)
    }
    var preset by remember(editorKey) { mutableStateOf(initialAvatar.preset) }
    var palette by remember(editorKey) { mutableStateOf(initialAvatar.palette) }
    var avatarEdited by remember(editorKey) { mutableStateOf(false) }

    var name by remember(editorKey) {
        mutableStateOf(
            editingBot?.name ?: initialTemplate?.name ?: "",
        )
    }
    var handle by remember(editorKey) {
        mutableStateOf(
            editingBot?.handle ?: initialTemplate?.handle ?: "",
        )
    }
    var handleEditedManually by remember(editorKey) {
        mutableStateOf(editingBot != null)
    }
    var descriptionText by remember(editorKey) {
        mutableStateOf(
            editingBot?.description ?: initialTemplate?.description ?: "",
        )
    }
    var roleMarkdown by remember(editorKey) {
        mutableStateOf(
            editingBot?.roleMarkdown ?: initialTemplate?.roleMarkdown ?: "",
        )
    }
    var agentId by remember(editorKey) {
        mutableStateOf(
            editingBot?.agentId ?: defaultAgentIdFor(targetHostState.agents),
        )
    }
    var model by remember(editorKey) {
        mutableStateOf(editingBot?.model?.takeIf { it.isNotBlank() })
    }
    var anyProject by remember(editorKey) {
        mutableStateOf(
            when {
                editingBot != null -> {
                    val auth = editingBot.authorizedHosts
                    if (auth != null) {
                        auth.any { it.projectMode == sh.kettu.kit.model.BotHostProjectMode.ALL_PROJECTS }
                    } else {
                        editingBot.targets.isEmpty() && editingBot.targetMode != BotTargetMode.Selected
                    }
                }
                else -> true
            },
        )
    }
    var targets by remember(editorKey) {
        mutableStateOf(editingBot?.targets ?: emptyList())
    }
    var projectsModified by remember(editorKey) { mutableStateOf(false) }
    var lastProjectSections by remember(editorKey) { mutableStateOf<List<BotProjectSection>>(emptyList()) }

    var permissionLevel by remember(editorKey) {
        mutableStateOf(
            editingBot?.scope?.level ?: initialTemplate?.scope?.level ?: PermissionScope.Level.COMMANDS,
        )
    }
    var webAllowed by remember(editorKey) {
        mutableStateOf(
            editingBot?.scope?.web ?: initialTemplate?.scope?.web ?: true,
        )
    }
    var limits by remember(editorKey) {
        mutableStateOf(
            editingBot?.limits ?: initialTemplate?.limits ?: BotLimits.STANDARD,
        )
    }

    var hostMenuExpanded by remember { mutableStateOf(false) }
    var harnessSheetOpen by remember { mutableStateOf(false) }
    var projectsSheetOpen by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    // Ensure agent model options are loaded for the active host.
    LaunchedEffect(targetHost.id, targetHostOnline) {
        if (targetHostOnline && targetHostState.agentOptions.isEmpty()) {
            targetHost.refreshAgentOptions()
        }
    }

    // Keep create-mode default agent aligned if host agent list arrives asynchronously.
    LaunchedEffect(targetHost.id, availableAgents) {
        if (!isEditing && availableAgents.isNotEmpty() && availableAgents.none { it.id == agentId }) {
            agentId = availableAgents.first().id
            model = null
        }
    }

    val agentDisplayName = remember(targetHostState.agents, agentId) {
        targetHostState.agents.firstOrNull { it.id == agentId }?.name ?: agentId
    }
    val harnessModelLabel = remember(agentDisplayName, model, agentId, targetHostState.agentOptions, targetHostState.providers) {
        targetHostState.formatModelChoiceLabel(agentId, model) ?: agentDisplayName
    }
    val projectsSummary = remember(editingBot, projectsModified, anyProject, targets, langVersion) {
        if (editingBot != null && !projectsModified) {
            botManagedProjectsSummary(editingBot)
        } else {
            draftProjectsSummary(anyProject = anyProject, targets = targets)
        }
    }

    val trimmedName = name.trim()
    val cleanHandleInput = sanitizeBotHandleInput(handle)
    val handleHasFormatError = cleanHandleInput.isNotEmpty() && !isValidBotHandle(cleanHandleInput)
    val canSubmit = trimmedName.isNotEmpty() && !handleHasFormatError && !saving && targetHostOnline

    fun applyTemplate(tpl: BotStarterTemplate) {
        selectedTemplateId = tpl.id
        preset = tpl.avatar.preset
        palette = tpl.avatar.palette
        avatarEdited = true
        name = tpl.name
        handle = tpl.handle
        handleEditedManually = false
        descriptionText = tpl.description
        permissionLevel = tpl.scope.level
        webAllowed = tpl.scope.web
        limits = tpl.limits
        roleMarkdown = tpl.roleMarkdown
        errorMessage = null
    }

    fun applyBlank() {
        selectedTemplateId = "blank"
        preset = BotAvatarPreset.Architect
        palette = BotAvatarPalette.FOX
        avatarEdited = true
        name = ""
        handle = ""
        handleEditedManually = false
        descriptionText = ""
        permissionLevel = PermissionScope.Level.COMMANDS
        webAllowed = true
        limits = BotLimits.STANDARD
        roleMarkdown = ""
        errorMessage = null
    }

    fun submit() {
        if (!canSubmit) return
        val selectedAvatar: BotAvatar = BotAvatar.Preset(preset = preset, palette = palette)
        val permissionScope = PermissionScope(level = permissionLevel, web = webAllowed)
        val submitHost = targetHost
        val submitHostName = targetHostState.name

        saving = true
        errorMessage = null
        scope.launch {
            val result = if (editingBot != null) {
                val changes = buildBotChanges(
                    existing = editingBot,
                    name = trimmedName,
                    handleInput = handle,
                    description = descriptionText,
                    selectedAvatar = selectedAvatar,
                    avatarEdited = avatarEdited,
                    agentId = agentId,
                    model = model,
                    projectsModified = projectsModified,
                    anyProject = anyProject,
                    selectedTargets = targets,
                    sections = lastProjectSections,
                    homeHostId = submitHost.id,
                    homeHostName = submitHostName,
                    scope = permissionScope,
                    limits = limits,
                    roleMarkdown = roleMarkdown,
                )
                submitHost.updateBot(editingBot.id, changes)
            } else {
                val draft = buildBotDraft(
                    name = trimmedName,
                    handleInput = handle,
                    description = descriptionText,
                    avatar = selectedAvatar,
                    agentId = agentId,
                    model = model,
                    anyProject = anyProject,
                    projectsCustomized = projectsModified,
                    selectedTargets = targets,
                    sections = lastProjectSections,
                    homeHostId = submitHost.id,
                    homeHostName = submitHostName,
                    scope = permissionScope,
                    limits = limits,
                    roleMarkdown = roleMarkdown,
                )
                submitHost.createBot(draft)
            }
            result
                .onSuccess { saved ->
                    saving = false
                    onSaved(submitHost, saved)
                    onDismiss()
                }
                .onFailure { err ->
                    saving = false
                    errorMessage = failureWords(err, submitHostName)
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
                .heightIn(max = 720.dp)
                .imePadding()
                .navigationBarsPadding(),
        ) {
            // Sheet header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 18.dp, end = 16.dp, top = 4.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = if (isEditing) KettuStrings.t("Edit Bot") else KettuStrings.t("New Bot"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = if (isEditing) {
                            KettuStrings.t("Update identity, runtime, and managed scope")
                        } else {
                            KettuStrings.t("Create an always-on coordinator on your computer")
                        },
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
                    .weight(1f, fill = false),
                contentPadding = PaddingValues(bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(0.dp),
            ) {
                // 1. Starter templates strip (create mode only)
                if (!isEditing) {
                    item(key = "template-strip") {
                        EditorSectionLabel(title = KettuStrings.t("Template"), topPadding = 4.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState())
                                .padding(horizontal = 16.dp, vertical = 2.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            templates.forEach { tpl ->
                                val selected = selectedTemplateId == tpl.id
                                TemplateChip(
                                    label = tpl.name,
                                    selected = selected,
                                    leading = {
                                        BotAvatarView(
                                            avatar = tpl.avatar,
                                            name = tpl.name,
                                            size = 22.dp,
                                        )
                                    },
                                    onClick = { applyTemplate(tpl) },
                                )
                            }
                            TemplateChip(
                                label = KettuStrings.t("Blank"),
                                selected = selectedTemplateId == "blank",
                                leading = null,
                                onClick = ::applyBlank,
                            )
                        }
                    }
                }

                // 2. Avatar picker (8 origami animal presets)
                item(key = "avatar-grid") {
                    EditorSectionLabel(
                        title = KettuStrings.t("Avatar"),
                        topPadding = if (isEditing) 4.dp else 14.dp,
                    )
                    val preservingCustomAvatar = editingBot != null &&
                        editingBot.avatar !is BotAvatar.Preset &&
                        !avatarEdited
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        cornerRadius = 18.dp,
                        padding = PaddingValues(11.dp),
                    ) {
                        if (preservingCustomAvatar) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(bottom = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                BotAvatarView(
                                    avatar = editingBot.avatar,
                                    name = editingBot.name,
                                    size = 34.dp,
                                    botId = editingBot.id,
                                    host = targetHost,
                                )
                                Text(
                                    text = KettuStrings.t("Custom avatar active. Tap a preset below to replace it."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                        val rows = remember { BotAvatarPreset.ALL_PRESETS.chunked(4) }
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            rows.forEach { rowPresets ->
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    rowPresets.forEach { item ->
                                        val isSelected = !preservingCustomAvatar && preset == item
                                        val itemPalette = defaultPaletteForPreset(item)
                                        AvatarPresetTile(
                                            preset = item,
                                            palette = itemPalette,
                                            isSelected = isSelected,
                                            onClick = {
                                                preset = item
                                                palette = itemPalette
                                                avatarEdited = true
                                            },
                                            modifier = Modifier.weight(1f),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Identity card: Name, Handle, One-line role, Role instructions
                item(key = "identity-card") {
                    EditorSectionLabel(title = KettuStrings.t("Identity"))
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        cornerRadius = 18.dp,
                        padding = PaddingValues(0.dp),
                    ) {
                        // Name
                        EditorFieldRow(label = KettuStrings.t("Name"), first = true) {
                            EditorTextInput(
                                value = name,
                                onValueChange = { next ->
                                    val clipped = next.take(BOT_NAME_MAX_CHARS)
                                    name = clipped
                                    if (!isEditing && !handleEditedManually) {
                                        handle = slugifyBotHandle(clipped)
                                    }
                                },
                                placeholder = KettuStrings.t("e.g. Release Coordinator"),
                                singleLine = true,
                                textStyle = KettuType.rowTitle.copy(
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.ink,
                                ),
                                keyboardOptions = KeyboardOptions(
                                    capitalization = KeyboardCapitalization.Words,
                                ),
                            )
                        }

                        // Handle
                        EditorFieldRow(label = KettuStrings.t("Handle (for @mentions)"), first = false) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = "@",
                                    style = KettuType.code.copy(fontFamily = KettuMonoFont, fontSize = 14.sp),
                                    color = colors.ink3,
                                )
                                EditorTextInput(
                                    value = handle,
                                    onValueChange = { next ->
                                        handle = sanitizeBotHandleInput(next)
                                        handleEditedManually = true
                                    },
                                    placeholder = "dev",
                                    singleLine = true,
                                    textStyle = KettuType.code.copy(
                                        fontFamily = KettuMonoFont,
                                        fontSize = 14.sp,
                                        color = colors.ink,
                                    ),
                                    keyboardOptions = KeyboardOptions(
                                        capitalization = KeyboardCapitalization.None,
                                        autoCorrectEnabled = false,
                                        keyboardType = KeyboardType.Ascii,
                                    ),
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            if (handleHasFormatError) {
                                Spacer(Modifier.height(4.dp))
                                SelectionContainer {
                                    Text(
                                        text = KettuStrings.t("Handle must start with a letter or number."),
                                        style = KettuType.tag,
                                        color = colors.danger,
                                    )
                                }
                            }
                        }

                        // One-line role (description)
                        EditorFieldRow(label = KettuStrings.t("One-line role"), first = false) {
                            EditorTextInput(
                                value = descriptionText,
                                onValueChange = { descriptionText = it.take(BOT_DESCRIPTION_MAX_CHARS) },
                                placeholder = KettuStrings.t("What this Bot coordinates or monitors"),
                                singleLine = false,
                                maxLines = 3,
                                textStyle = KettuType.body.copy(fontSize = 14.5.sp, color = colors.ink2),
                            )
                        }

                        // Role instructions (ROLE.md)
                        EditorFieldRow(label = KettuStrings.t("Role instructions (ROLE.md)"), first = false) {
                            EditorTextInput(
                                value = roleMarkdown,
                                onValueChange = { roleMarkdown = it.take(BOT_ROLE_MAX_CHARS) },
                                placeholder = KettuStrings.t("Role instructions, boundaries, and reporting style (optional)"),
                                singleLine = false,
                                minHeightDp = 64,
                                maxLines = 8,
                                textStyle = KettuType.facts.copy(
                                    fontSize = 13.5.sp,
                                    lineHeight = 19.sp,
                                    color = colors.ink2,
                                ),
                            )
                        }
                    }
                }

                // 4. Runtime & scope card
                item(key = "runtime-card") {
                    EditorSectionLabel(title = KettuStrings.t("Runtime & scope"))
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        cornerRadius = 18.dp,
                        padding = PaddingValues(0.dp),
                    ) {
                        // Home computer
                        val canPickHost = !isEditing && availableHosts.size > 1
                        Box(modifier = Modifier.fillMaxWidth()) {
                            EditorKvRow(
                                first = true,
                                onClick = if (canPickHost) {
                                    { hostMenuExpanded = true }
                                } else {
                                    null
                                },
                            ) {
                                Text(
                                    text = KettuStrings.t("Home computer"),
                                    style = KettuType.body.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                                Spacer(Modifier.weight(1f))
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    ConnectionStatusDot(targetHostState.linkVisual, size = 6.dp)
                                    Text(
                                        text = targetHostState.name,
                                        style = KettuType.body.copy(fontSize = 14.5.sp),
                                        color = if (canPickHost) colors.ink else colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (canPickHost) {
                                        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                                    }
                                }
                            }
                            if (canPickHost) {
                                DropdownMenu(
                                    expanded = hostMenuExpanded,
                                    onDismissRequest = { hostMenuExpanded = false },
                                    containerColor = colors.raised,
                                ) {
                                    availableHosts.forEach { (candidate, candidateState) ->
                                        DropdownMenuItem(
                                            text = {
                                                Row(
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                    modifier = Modifier.width(210.dp),
                                                ) {
                                                    HostSystemIcon(
                                                        system = candidateState.platform,
                                                        size = 16.dp,
                                                        tint = colors.ink2,
                                                    )
                                                    ConnectionStatusDot(candidateState.linkVisual, size = 6.dp)
                                                    Text(
                                                        text = candidateState.name,
                                                        style = KettuType.buttonSmall,
                                                        color = colors.ink,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                        modifier = Modifier.weight(1f),
                                                    )
                                                    if (candidate.id == targetHost.id) {
                                                        KettuIconView(
                                                            icon = KettuIcon.Check,
                                                            size = 14.dp,
                                                            tint = colors.control,
                                                        )
                                                    }
                                                }
                                            },
                                            onClick = {
                                                hostMenuExpanded = false
                                                selectedHostId = candidate.id
                                                agentId = defaultAgentIdFor(candidateState.agents)
                                                model = null
                                                targets = emptyList()
                                                anyProject = true
                                                projectsModified = false
                                                lastProjectSections = emptyList()
                                            },
                                        )
                                    }
                                }
                            }
                        }

                        // Harness & model
                        EditorKvRow(
                            first = false,
                            onClick = { harnessSheetOpen = true },
                        ) {
                            Text(
                                text = KettuStrings.t("Harness & model"),
                                style = KettuType.body.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                            Spacer(Modifier.weight(1f))
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AgentMark(agentId = agentId, size = 16.dp)
                                Text(
                                    text = harnessModelLabel,
                                    style = KettuType.body.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                            }
                        }

                        // Managed projects
                        EditorKvRow(
                            first = false,
                            onClick = { projectsSheetOpen = true },
                        ) {
                            Text(
                                text = KettuStrings.t("Managed projects"),
                                style = KettuType.body.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                            Spacer(Modifier.weight(1f))
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Text(
                                    text = projectsSummary,
                                    style = KettuType.body.copy(
                                        fontSize = 14.5.sp,
                                        fontWeight = FontWeight.Medium,
                                    ),
                                    color = colors.primaryInk,
                                    maxLines = 1,
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                            }
                        }

                        // Permission ceiling (3-segment control)
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = colors.lineSubtle,
                            modifier = Modifier.padding(start = 14.dp),
                        )
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Permission ceiling"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink3,
                            )
                            KettuSegmentedControl(
                                options = PermissionScope.Level.entries.map { level ->
                                    level to permissionSegmentLabel(level)
                                },
                                selected = permissionLevel,
                                onSelect = { permissionLevel = it },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            Text(
                                text = permissionCeilingDetail(permissionLevel),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }

                        // Web access toggle
                        EditorKvRow(
                            first = false,
                            onClick = null,
                            rowModifier = Modifier.kettuSwitchRow(
                                checked = webAllowed,
                                onCheckedChange = { webAllowed = it },
                            ),
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(1.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Web access"),
                                    style = KettuType.body.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Allow web search and fetches"),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = webAllowed,
                                onCheckedChange = { webAllowed = it },
                                decorative = true,
                            )
                        }
                    }
                }

                // Offline warning
                if (!targetHostOnline) {
                    item(key = "offline-warning") {
                        Spacer(Modifier.height(12.dp))
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 14.dp,
                            backgroundColor = colors.warningTint,
                            borderColor = colors.warning.copy(alpha = 0.35f),
                            padding = PaddingValues(12.dp),
                        ) {
                            SelectionContainer {
                                Text(
                                    text = KettuStrings.tf("%@ isn't connected. Try again once it's back.", targetHostState.name),
                                    style = KettuType.facts,
                                    color = colors.warning,
                                )
                            }
                        }
                    }
                }

                // Submission error
                errorMessage?.let { err ->
                    item(key = "submit-error") {
                        Spacer(Modifier.height(12.dp))
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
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

            // Sticky footer CTA
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.desk)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                BotPrimaryActionButton(
                    text = if (isEditing) KettuStrings.t("Save changes") else KettuStrings.t("Create Bot"),
                    loading = saving,
                    enabled = canSubmit,
                    onClick = ::submit,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }

    if (harnessSheetOpen) {
        BotHarnessModelPickerSheet(
            agents = availableAgents,
            hostState = targetHostState,
            selectedAgentId = agentId,
            selectedModel = model,
            onSelect = { nextAgentId, nextModel ->
                agentId = nextAgentId
                model = nextModel
                harnessSheetOpen = false
            },
            onDismiss = { harnessSheetOpen = false },
        )
    }

    if (projectsSheetOpen) {
        BotProjectsSheet(
            app = app,
            host = targetHost,
            mode = BotProjectsSheetMode.Draft(
                anyProject = anyProject,
                selected = targets,
                onApply = { nextAny, nextTargets, sections ->
                    anyProject = nextAny
                    targets = nextTargets
                    lastProjectSections = sections
                    projectsModified = true
                },
            ),
            onDismiss = { projectsSheetOpen = false },
        )
    }
}

/**
 * Confirmation dialog for deleting a Bot, letting the user choose whether historical work sessions
 * remain in their project lists (`keepSessions = true`) or are removed (`keepSessions = false`).
 */
@Composable
internal fun BotDeleteConfirmDialog(
    bot: BotView,
    host: HostModel,
    onDeleted: () -> Unit,
    onDismiss: () -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    var deleting by remember(bot.id) { mutableStateOf(false) }
    var errorMessage by remember(bot.id) { mutableStateOf<String?>(null) }

    fun performDelete(keepSessions: Boolean) {
        if (deleting) return
        deleting = true
        errorMessage = null
        scope.launch {
            host.deleteBot(bot.id, keepSessions = keepSessions)
                .onSuccess {
                    deleting = false
                    onDeleted()
                }
                .onFailure { err ->
                    deleting = false
                    errorMessage = failureWords(err, hostState.name)
                }
        }
    }

    Dialog(onDismissRequest = { if (!deleting) onDismiss() }) {
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(20.dp),
            color = colors.card,
            border = BorderStroke(0.5.dp, colors.line),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 18.dp, vertical = 18.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.dangerTint),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Trash, size = 18.dp, tint = colors.dangerStrong)
                    }
                    Text(
                        text = KettuStrings.tf("Delete %@?", bot.name),
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                }

                Text(
                    text = KettuStrings.t("Choose whether historical work sessions should stay in your project lists as normal sessions."),
                    style = KettuType.facts,
                    color = colors.ink2,
                )

                errorMessage?.let { err ->
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 12.dp,
                        backgroundColor = colors.dangerTint,
                        borderColor = colors.dangerBorder,
                        padding = PaddingValues(10.dp),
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

                if (deleting) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 8.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        DotMatrix(size = 16.dp, color = colors.dangerStrong)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = KettuStrings.t("Deleting…"),
                            style = KettuType.buttonSmall,
                            color = colors.ink2,
                        )
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        KettuButton(
                            text = KettuStrings.t("Delete Bot (Keep sessions)"),
                            style = KettuButtonStyle.Danger,
                            onClick = { performDelete(keepSessions = true) },
                            modifier = Modifier.fillMaxWidth(),
                            maxLines = 2,
                        )
                        KettuButton(
                            text = KettuStrings.t("Delete Bot & sessions"),
                            style = KettuButtonStyle.Danger,
                            onClick = { performDelete(keepSessions = false) },
                            modifier = Modifier.fillMaxWidth(),
                            maxLines = 2,
                        )
                        KettuButton(
                            text = KettuStrings.t("Cancel"),
                            style = KettuButtonStyle.Subtle,
                            onClick = onDismiss,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotHarnessModelPickerSheet(
    agents: List<AgentStatus>,
    hostState: cn.sparkon.tutti.app.HostUiState,
    selectedAgentId: String,
    selectedModel: String?,
    onSelect: (agentId: String, model: String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var activeAgentId by remember(selectedAgentId) { mutableStateOf(selectedAgentId) }

    val activeOfficialDisabled = hostState.isOfficialDisabled(activeAgentId)
    val modelChoices = remember(hostState.agentOptions, hostState.providers, hostState.agentProviders, activeAgentId) {
        hostState.selectableModels(activeAgentId)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 580.dp)
                .navigationBarsPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 18.dp, end = 16.dp, top = 4.dp, bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Harness & model"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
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
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink2)
                }
            }

            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 22.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // Agent selection card
                item(key = "agents-list") {
                    Text(
                        text = KettuStrings.t("Harness"),
                        style = KettuType.section,
                        color = colors.ink3,
                        modifier = Modifier.padding(start = 4.dp, bottom = 6.dp),
                    )
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 16.dp,
                        padding = PaddingValues(0.dp),
                    ) {
                        if (agents.isEmpty()) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(14.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("No agents installed on this computer"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        } else {
                            agents.forEachIndexed { idx, agent ->
                                if (idx > 0) {
                                    HorizontalDivider(
                                        thickness = 0.5.dp,
                                        color = colors.lineSubtle,
                                        modifier = Modifier.padding(start = 46.dp),
                                    )
                                }
                                val isChosenAgent = activeAgentId == agent.id
                                val hasModels = hostState.selectableModels(agent.id).isNotEmpty() ||
                                    hostState.isOfficialDisabled(agent.id)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable {
                                            activeAgentId = agent.id
                                            if (!hasModels) {
                                                onSelect(agent.id, null)
                                            }
                                        }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    AgentMark(agentId = agent.id, size = 20.dp)
                                    Text(
                                        text = agent.name,
                                        style = KettuType.body.copy(
                                            fontWeight = if (isChosenAgent) FontWeight.SemiBold else FontWeight.Normal,
                                        ),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    if (isChosenAgent) {
                                        KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                    }
                                }
                            }
                        }
                    }
                }

                // Model selection card for active agent
                if (modelChoices.isNotEmpty() || activeOfficialDisabled) {
                    item(key = "models-list") {
                        Text(
                            text = KettuStrings.t("Model"),
                            style = KettuType.section,
                            color = colors.ink3,
                            modifier = Modifier.padding(start = 4.dp, bottom = 6.dp),
                        )
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            cornerRadius = 16.dp,
                            padding = PaddingValues(0.dp),
                        ) {
                            if (activeOfficialDisabled && modelChoices.isEmpty()) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(14.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("No model sources enabled"),
                                        style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.t(
                                            "Official models are turned off and no Model API is enabled. Enable one in Agent Settings on your computer.",
                                        ),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            } else {
                                val isDefaultSelected = activeAgentId == selectedAgentId && selectedModel == null
                                ModelChoiceRow(
                                    label = KettuStrings.t("Default"),
                                    subtitle = KettuStrings.t("Use harness default model"),
                                    selected = isDefaultSelected,
                                    onClick = { onSelect(activeAgentId, null) },
                                )
                                modelChoices.forEach { choice ->
                                    HorizontalDivider(
                                        thickness = 0.5.dp,
                                        color = colors.lineSubtle,
                                        modifier = Modifier.padding(start = 14.dp),
                                    )
                                    ModelChoiceRow(
                                        label = choice.name,
                                        subtitle = choice.line,
                                        selected = activeAgentId == selectedAgentId && selectedModel == choice.value,
                                        onClick = { onSelect(activeAgentId, choice.value) },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ModelChoiceRow(
    label: String,
    subtitle: String?,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = label,
                style = KettuType.body.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                ),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (selected) {
            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
        }
    }
}

@Composable
private fun EditorSectionLabel(
    title: String,
    topPadding: androidx.compose.ui.unit.Dp = 14.dp,
) {
    val colors = Palette.colors
    Text(
        text = title,
        style = KettuType.section.copy(fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold),
        color = colors.ink3,
        modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = topPadding, bottom = 6.dp),
    )
}

@Composable
private fun TemplateChip(
    label: String,
    selected: Boolean,
    leading: (@Composable () -> Unit)?,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .height(34.dp)
            .clip(shape)
            .background(if (selected) colors.primaryBg else colors.card)
            .border(
                width = if (selected) 1.5.dp else 0.5.dp,
                color = if (selected) colors.control else colors.line,
                shape = shape,
            )
            .clickable(onClick = onClick)
            .padding(start = if (leading != null) 6.dp else 13.dp, end = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        leading?.invoke()
        Text(
            text = label,
            style = KettuType.buttonSmall.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
            color = if (selected) colors.primaryInk else colors.ink,
            maxLines = 1,
        )
    }
}

@Composable
private fun AvatarPresetTile(
    preset: BotAvatarPreset,
    palette: BotAvatarPalette,
    isSelected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val outerShape = RoundedCornerShape(15.dp)
    val innerShape = RoundedCornerShape(13.dp)
    val tileBg = avatarPresetTileBg(palette, colors.isDark)

    Box(
        modifier = modifier
            .semantics {
                contentDescription = preset.animalName
                role = Role.Button
                selected = isSelected
            }
            .clip(outerShape)
            .background(if (isSelected) colors.primaryBg else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(2.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f)
                .clip(innerShape)
                .background(tileBg)
                .border(
                    width = if (isSelected) 2.2.dp else 0.5.dp,
                    color = if (isSelected) colors.control else colors.line,
                    shape = innerShape,
                ),
            contentAlignment = Alignment.Center,
        ) {
            BotOrigamiFigureView(
                preset = preset,
                palette = palette,
                modifier = Modifier
                    .fillMaxSize()
                    .padding(4.dp),
            )
        }
    }
}

private fun avatarPresetTileBg(palette: BotAvatarPalette, isDark: Boolean): Color = when (palette) {
    BotAvatarPalette.FOX -> if (isDark) Color(0xFF3A241A) else Color(0xFFFFEFE6)
    BotAvatarPalette.SLATE -> if (isDark) Color(0xFF282C34) else Color(0xFFEEF0F4)
    BotAvatarPalette.SAGE -> if (isDark) Color(0xFF1E3128) else Color(0xFFEAF5EE)
    BotAvatarPalette.INDIGO -> if (isDark) Color(0xFF242744) else Color(0xFFEEF0FF)
    BotAvatarPalette.AMBER -> if (isDark) Color(0xFF352A17) else Color(0xFFFCF4DF)
    BotAvatarPalette.ROSE -> if (isDark) Color(0xFF3A2129) else Color(0xFFFDECF1)
    BotAvatarPalette.CYAN -> if (isDark) Color(0xFF1A3138) else Color(0xFFE8F7FA)
    BotAvatarPalette.PLUM -> if (isDark) Color(0xFF31223B) else Color(0xFFF5EEFC)
}

@Composable
private fun EditorFieldRow(
    label: String,
    first: Boolean,
    content: @Composable () -> Unit,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth()) {
        if (!first) {
            HorizontalDivider(
                thickness = 0.5.dp,
                color = colors.lineSubtle,
                modifier = Modifier.padding(start = 14.dp),
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Text(
                text = label,
                style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                color = colors.ink3,
            )
            content()
        }
    }
}

@Composable
private fun EditorTextInput(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    singleLine: Boolean,
    textStyle: androidx.compose.ui.text.TextStyle,
    modifier: Modifier = Modifier,
    minHeightDp: Int = 22,
    maxLines: Int = if (singleLine) 1 else 6,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
) {
    val colors = Palette.colors
    Box(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = minHeightDp.dp),
        contentAlignment = if (singleLine) Alignment.CenterStart else Alignment.TopStart,
    ) {
        if (value.isEmpty()) {
            Text(
                text = placeholder,
                style = textStyle.copy(color = colors.faint),
                maxLines = if (singleLine) 1 else 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            singleLine = singleLine,
            maxLines = maxLines,
            textStyle = textStyle,
            cursorBrush = SolidColor(colors.control),
            keyboardOptions = keyboardOptions,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun EditorKvRow(
    first: Boolean,
    onClick: (() -> Unit)?,
    rowModifier: Modifier = Modifier,
    content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth()) {
        if (!first) {
            HorizontalDivider(
                thickness = 0.5.dp,
                color = colors.lineSubtle,
                modifier = Modifier.padding(start = 14.dp),
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 46.dp)
                .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
                .then(rowModifier)
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            content = content,
        )
    }
}
