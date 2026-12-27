package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.model.BotDispatchParams
import sh.kettu.kit.model.BotDispatchTargetOption
import sh.kettu.kit.model.BotPermissionCapInfo
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotTargetAuthorization
import sh.kettu.kit.model.BotView

/**
 * Cross-host Quick Dispatch sheet matching iOS `BotQuickDispatchSheet.swift`:
 * - Filters computers and projects via `BotTargetAuthorization.dispatchOptions`
 * - Shows offline queueing banner when targeting an offline paired computer
 * - Displays `BotPermissionCapInfo` guardrails & daily/pause blockers
 * - Supports optional worktree toggle and agent override
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotQuickDispatchSheet(
    app: AppModel,
    host: HostModel,
    bot: BotView,
    onDispatched: (BotRequest) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()

    var loadingTargets by remember { mutableStateOf(false) }
    LaunchedEffect(host.id, bot.id) {
        loadingTargets = true
        host.refreshBotTargets(bot.id)
        loadingTargets = false
    }

    val options = remember(bot, hostState.botTargets, host.id) {
        BotTargetAuthorization.dispatchOptions(bot, hostState.botTargets, host.id)
    }
    var selectedOptionId by remember(bot.id, options) {
        mutableStateOf(options.firstOrNull()?.id)
    }
    val selectedOption: BotDispatchTargetOption? = remember(options, selectedOptionId) {
        options.firstOrNull { it.id == selectedOptionId } ?: options.firstOrNull()
    }
    var targetMenuOpen by remember { mutableStateOf(false) }
    var titleText by remember(bot.id) { mutableStateOf("") }
    var promptText by remember(bot.id) { mutableStateOf("") }
    var useWorktree by remember(bot.id) { mutableStateOf(true) }
    var dispatching by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    val capInfo = remember(bot) { BotPermissionCapInfo(bot) }
    val derivedTitle = remember(titleText, promptText) {
        BotTargetAuthorization.derivedTaskTitle(titleText, promptText)
    }
    val canSubmit = host.isOnline &&
        capInfo.canDispatch &&
        selectedOption != null &&
        promptText.trim().isNotEmpty() &&
        !dispatching

    ModalBottomSheet(
        onDismissRequest = { if (!dispatching) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = 34.dp,
                    botId = bot.id,
                    host = host,
                )
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Quick dispatch"),
                        style = KettuType.navTitle.copy(fontSize = 17.sp),
                        color = colors.ink,
                    )
                    Text(text = bot.name, style = KettuType.tag, color = colors.ink3)
                }
                TextButton(enabled = !dispatching, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            }

            // Blocker banner (paused or daily limit)
            when (val blocker = capInfo.dispatchBlocker) {
                BotPermissionCapInfo.DispatchBlocker.Paused -> {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(12.dp),
                        color = colors.attTint,
                        border = BorderStroke(0.5.dp, colors.attRing),
                    ) {
                        Text(
                            text = KettuStrings.t("This Bot is paused. Resume it before dispatching new work."),
                            style = KettuType.facts,
                            color = colors.att,
                            modifier = Modifier.padding(12.dp),
                        )
                    }
                }
                is BotPermissionCapInfo.DispatchBlocker.DailyLimitReached -> {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(12.dp),
                        color = colors.dangerTint,
                        border = BorderStroke(0.5.dp, colors.dangerBorder),
                    ) {
                        Text(
                            text = KettuStrings.tf("Daily dispatch limit (%lld) reached.", blocker.limit.toLong()),
                            style = KettuType.facts,
                            color = colors.dangerStrong,
                            modifier = Modifier.padding(12.dp),
                        )
                    }
                }
                null -> Unit
            }

            // Target computer & project picker
            BotFormSectionCard(title = KettuStrings.t("Target project")) {
                if (loadingTargets && options.isEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(16.dp),
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        DotMatrix(size = 16.dp, color = colors.fox, animated = true)
                    }
                } else if (options.isEmpty()) {
                    Text(
                        text = KettuStrings.t("No authorized projects found. Grant access to a project in Settings › Resources."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(14.dp),
                    )
                } else {
                    Box {
                        val opt = selectedOption!!
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { targetMenuOpen = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            HostSystemIcon(system = opt.platform, size = 17.dp, tint = colors.ink2)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = opt.projectName,
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = "${opt.hostName} · ${BotV2Labels.shortenGrantPath(opt.projectPath)}",
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (!opt.online) {
                                BotMiniTag(
                                    text = KettuStrings.t("Offline · queues"),
                                    fg = colors.att,
                                    bg = colors.attTint,
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = targetMenuOpen,
                            onDismissRequest = { targetMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            options.forEach { choice ->
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Text(
                                                text = choice.projectName,
                                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                                color = colors.ink,
                                            )
                                            Text(
                                                text = if (choice.online) choice.hostName else "${choice.hostName} · ${KettuStrings.t("Offline")}",
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                            )
                                        }
                                    },
                                    trailingIcon = if (choice.id == selectedOption?.id) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        selectedOptionId = choice.id
                                        targetMenuOpen = false
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // Task title & prompt
            BotFormSectionCard(title = KettuStrings.t("Bot task")) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                    ) {
                        if (titleText.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Title (optional — derived from instructions)"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = titleText,
                            onValueChange = { titleText = it.take(160) },
                            singleLine = true,
                            textStyle = KettuType.facts.copy(color = colors.ink, fontWeight = FontWeight.Medium),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                    ) {
                        if (promptText.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Describe what the Bot should do…"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = promptText,
                            onValueChange = { promptText = it },
                            minLines = 4,
                            maxLines = 10,
                            textStyle = KettuType.body.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }

            // Worktree option + Permission Cap Info
            BotFormSectionCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .kettuSwitchRow(
                            checked = useWorktree,
                            onCheckedChange = { useWorktree = it },
                        )
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = KettuStrings.t("Isolate in git worktree"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("Keeps changes on a separate branch away from your working tree."),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    KettuSwitch(checked = useWorktree, onCheckedChange = { useWorktree = it }, decorative = true)
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Shield, size = 15.dp, tint = colors.ink3)
                    // 仅在用户主动设置限额时展示 `/ max` 与单次时限，默认无限制只展示权限级别与今日计数
                    val capSummary = buildList {
                        add(KettuStrings.t(capInfo.canonicalLevelTitle))
                        val dailyCap = capInfo.maxDaily
                        if (dailyCap != null) {
                            add(KettuStrings.tf("%lld/%lld today", capInfo.todayCount.toLong(), dailyCap.toLong()))
                        } else {
                            add(KettuStrings.tf("Today %lld", capInfo.todayCount.toLong()))
                        }
                        val timeCap = capInfo.timeLimitMinutes
                        if (timeCap != null) {
                            add(KettuStrings.tf("%lldm limit", timeCap.toLong()))
                        }
                    }.joinToString(" · ")
                    Text(
                        text = capSummary,
                        style = KettuType.tag,
                        color = colors.ink3,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.facts, color = colors.dangerStrong)
            }

            KettuButton(
                text = if (dispatching) KettuStrings.t("Dispatching…") else KettuStrings.t("Dispatch task"),
                icon = KettuIcon.Bolt,
                style = KettuButtonStyle.Primary,
                enabled = canSubmit,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    val opt = selectedOption ?: return@KettuButton
                    val cleanTitle = derivedTitle.ifBlank { KettuStrings.t("Bot task") }
                    dispatching = true
                    error = null
                    scope.launch {
                        host.dispatchBot(
                            BotDispatchParams(
                                botId = bot.id,
                                targetHostId = opt.hostId,
                                projectPath = opt.projectPath,
                                title = cleanTitle,
                                prompt = promptText.trim(),
                                worktree = useWorktree,
                            ),
                        ).onSuccess { req ->
                            dispatching = false
                            onDispatched(req)
                        }.onFailure { err ->
                            dispatching = false
                            error = err.message ?: KettuStrings.t("Dispatch failed")
                        }
                    }
                },
            )
        }
    }
}
