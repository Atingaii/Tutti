package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeBackgroundLayer
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.model.KettuThemeBackgroundRegion

/**
 * Dedicated focused Bot panel screen (`Tasks`, `Memory`, or `Space`) unified on deskForm styling
 * with NO redundant top segmented switcher (matching iOS PRs #139 and #142).
 */
@Composable
fun BotPanelScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    section: BotPanelSection,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
    embedded: Boolean = false,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId)
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online

    var addMemoryTrigger by remember { mutableIntStateOf(0) }
    var canAddMemory by remember(host.id, botId) { mutableStateOf(true) }
    var uploadSpaceTrigger by remember { mutableIntStateOf(0) }

    val embeddedActions = if (bot != null) {
        val sectionAction = when (section) {
            BotPanelSection.Tasks -> TabletWorkbenchHeaderAction(
                id = "bot_tasks_history",
                icon = KettuIcon.History,
                contentDescription = KettuStrings.t("Work record"),
                onClick = { onNavigate(AppRoute.BotWorkRecord(host.id, botId)) },
            )
            BotPanelSection.Memory -> TabletWorkbenchHeaderAction(
                id = "bot_memory_add",
                icon = KettuIcon.Plus,
                contentDescription = KettuStrings.t("Add memory"),
                enabled = isOnline && canAddMemory,
                onClick = { addMemoryTrigger++ },
            )
            BotPanelSection.Space -> TabletWorkbenchHeaderAction(
                id = "bot_space_upload",
                icon = KettuIcon.Plus,
                contentDescription = KettuStrings.t("Upload"),
                enabled = isOnline,
                onClick = { uploadSpaceTrigger++ },
            )
        }
        listOf(
            sectionAction,
            TabletWorkbenchHeaderAction(
                id = "bot_settings",
                icon = KettuIcon.Settings,
                contentDescription = KettuStrings.t("Settings"),
                onClick = { onNavigate(AppRoute.BotSettings(host.id, botId, BotSettingsTab.Brain)) },
            ),
        )
    } else {
        emptyList()
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = hostState.name.takeIf { it.isNotBlank() },
        actions = embeddedActions,
    )

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        ThemeBackgroundLayer(region = KettuThemeBackgroundRegion.WINDOW)
        Column(modifier = Modifier.fillMaxSize()) {
            if (!embedded) {
                // Focused top bar
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .topSafeInsetPadding(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(54.dp)
                            .padding(horizontal = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        SessionBackButton(otherWaitingCount = 0, onClick = onBack)

                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                        ) {
                            Text(
                                text = section.localizedTitle(),
                                style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (bot != null) {
                                Text(
                                    text = "${bot.name} · ${hostState.name}",
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }

                        when (section) {
                            BotPanelSection.Tasks -> {
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .clickable { onNavigate(AppRoute.BotWorkRecord(host.id, botId)) },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.History, size = 19.dp, tint = colors.ink2)
                                }
                            }

                            BotPanelSection.Memory -> {
                                val canTapAdd = isOnline && canAddMemory
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .clickable(enabled = canTapAdd) { addMemoryTrigger++ },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(
                                        icon = KettuIcon.Plus,
                                        size = 19.dp,
                                        tint = if (canTapAdd) colors.ink2 else colors.faint,
                                    )
                                }
                            }

                            BotPanelSection.Space -> {
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .clickable(enabled = isOnline) { uploadSpaceTrigger++ },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(
                                        icon = KettuIcon.Plus,
                                        size = 19.dp,
                                        tint = if (isOnline) colors.ink2 else colors.faint,
                                    )
                                }
                            }
                        }

                        Box(
                            modifier = Modifier
                                .size(38.dp)
                                .clip(CircleShape)
                                .clickable { onNavigate(AppRoute.BotSettings(host.id, botId, BotSettingsTab.Brain)) },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Settings, size = 19.dp, tint = colors.ink2)
                        }
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                }
            }

            if (bot == null) {
                BotDetailEmptyStage(
                    icon = KettuIcon.Bot,
                    title = KettuStrings.t("Bot not found"),
                )
                return
            }

            when (section) {
                BotPanelSection.Tasks -> BotTasksView(
                    app = app,
                    host = host,
                    bot = bot,
                    onNavigate = onNavigate,
                )

                BotPanelSection.Memory -> BotMemoryView(
                    app = app,
                    host = host,
                    bot = bot,
                    addTrigger = addMemoryTrigger,
                    onNavigate = onNavigate,
                    onCanWriteChanged = { canAddMemory = it },
                )

                BotPanelSection.Space -> BotSpaceView(
                    app = app,
                    host = host,
                    bot = bot,
                    uploadTrigger = uploadSpaceTrigger,
                )
            }
        }
    }
}
