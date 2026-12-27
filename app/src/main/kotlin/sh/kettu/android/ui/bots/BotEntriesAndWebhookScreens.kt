package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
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
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.copySensitiveText
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.secretFieldKeyboardOptions
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.model.BotChannelBindingPatch
import sh.kettu.kit.model.BotChannelGroupState
import sh.kettu.kit.model.BotChannelMode
import sh.kettu.kit.model.BotChannelProject
import sh.kettu.kit.model.BotChannelReplyModes
import sh.kettu.kit.model.BotChannelView
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotPairingCode
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BOT_WEBHOOK_AUTH_HEADER_MAX_CHARS
import sh.kettu.kit.model.BotWebhookAnswerStatus
import sh.kettu.kit.model.BotWebhookAuthMode
import sh.kettu.kit.model.BotWebhookInput
import sh.kettu.kit.model.BotWebhookSecretResult
import sh.kettu.kit.model.PluginSetting
import sh.kettu.kit.model.PluginText
import sh.kettu.kit.model.cleanBotWebhookAuthHeader
import sh.kettu.kit.model.isValidBotWebhookAuthHeaderInput
import java.util.Locale

// ============================================================================
// 1. BotChannelEntryScreen (1:1 & shared channel credentials, /pair, owners, groups, safety)
// ============================================================================

@Composable
fun BotChannelEntryScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    channelKey: String,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current

    val hostState by host.state.collectAsState()
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val bot = hostState.bot(botId)
    val channel = remember(hostState.botChannels, channelKey) {
        hostState.botChannels.firstOrNull { it.channelKey == channelKey }
    }

    LaunchedEffect(host.id, botId, channelKey, isOnline) {
        if (isOnline) {
            host.refreshBotChannels()
            host.refreshBot(botId)
        }
    }

    var connectSheetOpen by remember { mutableStateOf(false) }
    var testing by remember { mutableStateOf(false) }
    var testNotice by remember { mutableStateOf<Pair<Boolean, String>?>(null) }
    var pairingCode by remember { mutableStateOf<BotPairingCode?>(null) }
    var pairingBusy by remember { mutableStateOf(false) }
    var confirmDisconnect by remember { mutableStateOf(false) }
    var replyMenuOpen by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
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
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = channel?.localizedTitle(locale) ?: KettuStrings.t("Channel"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (bot != null) {
                        Text(text = bot.name, style = KettuType.tag, color = colors.ink3)
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        if (bot == null || channel == null) {
            BotDetailEmptyStage(
                icon = KettuIcon.Plug,
                title = KettuStrings.t("Channel unavailable"),
            )
            return
        }

        val isOneToOne = channel.effectiveMode == BotChannelMode.CONNECTIONS
        val conn = channel.connection(bot.id)
        val binding = bot.binding(channel.channelKey)
        val effectiveCode = pairingCode ?: conn?.pairingCode ?: channel.pairingCode
        val maxLevels = remember { BotGrantLevel.upTo(BotGrantLevel.FULL) }
        val currentLevel = binding?.maxLevel ?: BotGrantLevel.READ

        fun updateBinding(patch: BotChannelBindingPatch) {
            if (!isOnline) return
            scope.launch {
                host.bindBotChannel(bot.id, channel.channelKey, patch)
                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Save failed")) }
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Conflict warning banner
            if (conn?.conflict == true) {
                item(key = "ch_conflict") {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.dangerTint,
                        border = BorderStroke(0.5.dp, colors.dangerBorder),
                    ) {
                        Row(
                            modifier = Modifier.padding(12.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.Top,
                        ) {
                            KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.dangerStrong)
                            Text(
                                text = KettuStrings.t("Another Bot is already connected with these credentials. Update credentials to resolve the conflict."),
                                style = KettuType.facts,
                                color = colors.dangerStrong,
                            )
                        }
                    }
                }
            }

            // 1:1 Connection status & credentials
            if (isOneToOne) {
                item(key = "ch_conn") {
                    val noun = channel.connection?.shownNoun(locale) ?: channel.localizedTitle(locale)
                    BotFormSectionCard(
                        title = KettuStrings.t("Connection"),
                        footer = channel.connection?.shownHelp(locale),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                BotPluginIconTile(label = channel.displayShortLabel, size = 36.dp)
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        text = conn?.identity?.label ?: noun,
                                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = conn?.detail?.takeIf { it.isNotBlank() }
                                            ?: if (conn?.active == true) KettuStrings.t("Connected") else KettuStrings.t("Not connected"),
                                        style = KettuType.tag,
                                        color = if (conn?.active == true) colors.success else colors.ink3,
                                    )
                                }
                            }

                            testNotice?.let { (ok, msg) ->
                                Text(
                                    text = msg,
                                    style = KettuType.tag,
                                    color = if (ok) colors.success else colors.dangerStrong,
                                )
                            }

                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuButton(
                                    text = if (conn?.active == true) KettuStrings.t("Update credentials") else KettuStrings.t("Connect"),
                                    icon = KettuIcon.Key,
                                    style = KettuButtonStyle.Primary,
                                    compact = true,
                                    enabled = isOnline,
                                    modifier = Modifier.weight(1f),
                                    onClick = { connectSheetOpen = true },
                                )
                                if (conn?.active == true) {
                                    KettuButton(
                                        text = if (testing) KettuStrings.t("Testing connection…") else KettuStrings.t("Test"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = isOnline && !testing,
                                        onClick = {
                                            testing = true
                                            testNotice = null
                                            scope.launch {
                                                host.testBotChannel(channel.channelKey, bot.id)
                                                    .onSuccess { res ->
                                                        testing = false
                                                        testNotice = if (res.ok) {
                                                            true to (res.label?.let { KettuStrings.tf("Connected as %@", it) } ?: KettuStrings.t("Connection verified"))
                                                        } else {
                                                            false to (res.error ?: KettuStrings.t("Connection test failed"))
                                                        }
                                                    }
                                                    .onFailure { err ->
                                                        testing = false
                                                        testNotice = false to (err.message ?: KettuStrings.t("Test failed"))
                                                    }
                                            }
                                        },
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Disconnect"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        enabled = isOnline,
                                        onClick = { confirmDisconnect = true },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Owner pairing (/pair <code>) & paired owners list
            if (!isOneToOne || conn?.active == true) {
                item(key = "ch_owners") {
                    val owners = conn?.owners.orEmpty()
                    BotFormSectionCard(
                        title = KettuStrings.t("Owner pairing"),
                        footer = KettuStrings.t("Send the 6-digit code in a direct message to pair your account as owner."),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            if (effectiveCode != null) {
                                val cmd = "/pair ${effectiveCode.code}"
                                Surface(
                                    shape = RoundedCornerShape(12.dp),
                                    color = colors.subtle,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .clickable {
                                            clipboard.setText(AnnotatedString(cmd))
                                            app.showToast(KettuStrings.t("Copied"))
                                        },
                                ) {
                                    Row(
                                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            text = cmd,
                                            style = KettuType.navTitle.copy(fontFamily = KettuMonoFont, fontSize = 18.sp),
                                            color = colors.ink,
                                            modifier = Modifier.weight(1f),
                                        )
                                        KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.control)
                                    }
                                }
                            }

                            KettuButton(
                                text = if (pairingBusy) KettuStrings.t("Generating…") else KettuStrings.t("Generate /pair code"),
                                icon = KettuIcon.UserCheck,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                enabled = isOnline && !pairingBusy,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    pairingBusy = true
                                    scope.launch {
                                        host.startBotChannelPairing(
                                            channelKey = channel.channelKey,
                                            botId = if (isOneToOne) bot.id else null,
                                        ).onSuccess { code ->
                                            pairingCode = code
                                            pairingBusy = false
                                        }.onFailure { err ->
                                            pairingBusy = false
                                            app.showToast(err.message ?: KettuStrings.t("Action failed"))
                                        }
                                    }
                                },
                            )

                            owners.forEach { owner ->
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(text = owner.label, style = KettuType.facts.copy(fontWeight = FontWeight.Medium), color = colors.ink)
                                        Text(text = owner.id, style = KettuType.tag.copy(fontFamily = KettuMonoFont), color = colors.ink3)
                                    }
                                    if (isOnline && isOneToOne) {
                                        Text(
                                            text = KettuStrings.t("Unbind"),
                                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                            color = colors.dangerStrong,
                                            modifier = Modifier
                                                .clip(RoundedCornerShape(6.dp))
                                                .clickable {
                                                    scope.launch {
                                                        host.unbindBotChannelOwner(bot.id, channel.channelKey, owner.id)
                                                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                                    }
                                                }
                                                .padding(horizontal = 6.dp, vertical = 3.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Group admission list (approve / decline / remove)
            val groups = conn?.groups.orEmpty()
            if (groups.isNotEmpty()) {
                item(key = "ch_groups") {
                    BotFormSectionCard(title = KettuStrings.tf("Groups (%lld)", groups.size.toLong())) {
                        groups.forEachIndexed { idx, grp ->
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 11.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Users, size = 16.dp, tint = colors.ink2)
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = grp.title.ifBlank { grp.chatId },
                                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                            color = colors.ink,
                                        )
                                        grp.ask?.let { ask ->
                                            Text(
                                                text = "${ask.senderLabel}: ${ask.text}",
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                                maxLines = 2,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    BotMiniTag(
                                        text = when (grp.state) {
                                            BotChannelGroupState.JOINED -> KettuStrings.t("Joined")
                                            BotChannelGroupState.ASKING -> KettuStrings.t("Asking")
                                            BotChannelGroupState.DECLINED -> KettuStrings.t("Declined")
                                        },
                                        fg = when (grp.state) {
                                            BotChannelGroupState.JOINED -> colors.success
                                            BotChannelGroupState.ASKING -> colors.att
                                            BotChannelGroupState.DECLINED -> colors.ink3
                                        },
                                        bg = when (grp.state) {
                                            BotChannelGroupState.JOINED -> colors.successTint
                                            BotChannelGroupState.ASKING -> colors.attTint
                                            BotChannelGroupState.DECLINED -> colors.subtle
                                        },
                                    )
                                }
                                if (isOnline) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        if (grp.state == BotChannelGroupState.ASKING) {
                                            KettuButton(
                                                text = KettuStrings.t("Approve"),
                                                style = KettuButtonStyle.Primary,
                                                compact = true,
                                                onClick = {
                                                    scope.launch {
                                                        host.answerBotChannelGroup(bot.id, channel.channelKey, grp.chatId, join = true)
                                                    }
                                                },
                                            )
                                            KettuButton(
                                                text = KettuStrings.t("Decline"),
                                                style = KettuButtonStyle.Ghost,
                                                compact = true,
                                                onClick = {
                                                    scope.launch {
                                                        host.answerBotChannelGroup(bot.id, channel.channelKey, grp.chatId, join = false)
                                                    }
                                                },
                                            )
                                        } else {
                                            KettuButton(
                                                text = KettuStrings.t("Remove"),
                                                style = KettuButtonStyle.Danger,
                                                compact = true,
                                                onClick = {
                                                    scope.launch {
                                                        host.removeBotChannelGroup(bot.id, channel.channelKey, grp.chatId)
                                                    }
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                            if (idx < groups.lastIndex) {
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            }
                        }
                    }
                }
            }

            // Behavior & safety
            item(key = "ch_behavior") {
                BotFormSectionCard(
                    title = KettuStrings.t("Behavior & safety"),
                    footer = KettuStrings.t("Full access lets the owner’s messages act right away, without asking first."),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = binding?.enabled == true,
                                enabled = isOnline,
                                onCheckedChange = { updateBinding(BotChannelBindingPatch(enabled = it)) },
                            )
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = KettuStrings.t("Enabled for this Bot"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        KettuSwitch(
                            checked = binding?.enabled == true,
                            enabled = isOnline,
                            onCheckedChange = { updateBinding(BotChannelBindingPatch(enabled = it)) },
                            decorative = true,
                        )
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    // Group reply mode
                    Box {
                        val replyMode = binding?.replyMode ?: BotChannelReplyModes.REVIEW_FIRST
                        val replyLabel = when (replyMode) {
                            BotChannelReplyModes.REVIEW_FIRST -> KettuStrings.t("Review before sending")
                            BotChannelReplyModes.AUTO -> KettuStrings.t("Reply automatically")
                            BotChannelReplyModes.KETTU_ONLY -> KettuStrings.t("Keep in Kettu only")
                            else -> replyMode
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = isOnline) { replyMenuOpen = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(text = KettuStrings.t("Group replies"), style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.weight(1f))
                            Text(text = replyLabel, style = KettuType.facts.copy(fontWeight = FontWeight.Medium), color = colors.ink)
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = replyMenuOpen,
                            onDismissRequest = { replyMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            listOf(
                                BotChannelReplyModes.REVIEW_FIRST to KettuStrings.t("Review before sending"),
                                BotChannelReplyModes.AUTO to KettuStrings.t("Reply automatically"),
                                BotChannelReplyModes.KETTU_ONLY to KettuStrings.t("Keep in Kettu only"),
                            ).forEach { (key, label) ->
                                DropdownMenuItem(
                                    text = { Text(label, style = KettuType.facts, color = colors.ink) },
                                    trailingIcon = if (key == replyMode) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        replyMenuOpen = false
                                        updateBinding(BotChannelBindingPatch(replyMode = key))
                                    },
                                )
                            }
                        }
                    }

                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(text = KettuStrings.t("Maximum permission level"), style = KettuType.facts, color = colors.ink3)
                        KettuSegmentedControl(
                            options = maxLevels.map { it to BotV2Labels.grantLevelLabel(it) },
                            selected = currentLevel,
                            onSelect = { lvl ->
                                if (isOnline) updateBinding(BotChannelBindingPatch(maxLevel = lvl))
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }

        if (connectSheetOpen) {
            BotChannelConnectSheet(
                host = host,
                bot = bot,
                channel = channel,
                locale = locale,
                onConnected = {
                    connectSheetOpen = false
                    app.showToast(KettuStrings.t("Channel connected"))
                },
                onDismiss = { connectSheetOpen = false },
            )
        }

        if (confirmDisconnect) {
            AlertDialog(
                onDismissRequest = { confirmDisconnect = false },
                containerColor = colors.card,
                title = { Text(KettuStrings.t("Disconnect channel?"), style = KettuType.navTitle, color = colors.ink) },
                text = {
                    Text(
                        text = KettuStrings.t("Removes stored credentials and stops receiving messages from this channel."),
                        style = KettuType.body,
                        color = colors.ink2,
                    )
                },
                dismissButton = {
                    TextButton(onClick = { confirmDisconnect = false }) {
                        Text(KettuStrings.t("Cancel"), color = colors.ink2)
                    }
                },
                confirmButton = {
                    TextButton(
                        onClick = {
                            confirmDisconnect = false
                            scope.launch {
                                host.disconnectBotChannel(bot.id, channel.channelKey)
                                    .onSuccess { app.showToast(KettuStrings.t("Disconnected")) }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Disconnect"), color = colors.dangerStrong)
                    }
                },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotChannelConnectSheet(
    host: HostModel,
    bot: BotView,
    channel: BotChannelView,
    locale: String,
    onConnected: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val fields = channel.connection?.fields.orEmpty()
    val values = remember(channel.channelKey, bot.id) {
        mutableStateMapOf<String, String>().apply {
            channel.connection?.let { putAll(it.startingValues(channel.connection(bot.id))) }
        }
    }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = { if (!saving) onDismiss() },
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
            ) {
                Text(
                    text = KettuStrings.tf("Connect %@", channel.localizedTitle(locale)),
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(enabled = !saving, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            }

            fields.forEach { field ->
                val label = field.titles?.takeIf { it.isNotEmpty() }?.let { PluginText.pick(it, field.title, locale) }
                    ?: field.title
                val desc = field.descriptions?.takeIf { it.isNotEmpty() }?.let { PluginText.pick(it, field.description.orEmpty(), locale) }
                    ?: field.description
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = if (field.required == true) "$label *" else label,
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                    )
                    if (field.isSelect) {
                        ConnectionChoiceField(
                            field = field,
                            value = values[field.key].orEmpty(),
                            locale = locale,
                            onPick = { values[field.key] = it },
                        )
                    } else {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.card)
                                .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                        ) {
                            BasicTextField(
                                value = values[field.key].orEmpty(),
                                onValueChange = { values[field.key] = it },
                                singleLine = true,
                                visualTransformation = if (field.isSecret) PasswordVisualTransformation() else VisualTransformation.None,
                                keyboardOptions = secretFieldKeyboardOptions(field.isSecret),
                                textStyle = KettuType.code.copy(fontSize = 13.sp, color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                    if (!desc.isNullOrBlank()) {
                        Text(text = desc, style = KettuType.tag, color = colors.ink3)
                    }
                }
            }

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.facts, color = colors.dangerStrong)
            }

            KettuButton(
                text = if (saving) KettuStrings.t("Connecting…") else KettuStrings.t("Save & connect"),
                style = KettuButtonStyle.Primary,
                enabled = !saving,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    saving = true
                    error = null
                    scope.launch {
                        val cleaned = values.filterValues { it.isNotBlank() }
                        host.connectBotChannel(bot.id, channel.channelKey, cleaned)
                            .onSuccess {
                                saving = false
                                onConnected()
                            }
                            .onFailure { err ->
                                saving = false
                                error = err.message ?: KettuStrings.t("Connection failed")
                            }
                    }
                },
            )
        }
    }
}

/** A field whose plugin lists its values, such as the region a service runs in. */
@Composable
private fun ConnectionChoiceField(
    field: PluginSetting,
    value: String,
    locale: String,
    onPick: (String) -> Unit,
) {
    val colors = Palette.colors
    val options = field.options.orEmpty()
    val chosen = options.firstOrNull { it.value == value }
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(colors.card)
                .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                .clickable(role = Role.DropdownList) { open = true }
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = chosen?.shownTitle(locale) ?: KettuStrings.t("Choose"),
                style = KettuType.body.copy(fontSize = 13.sp),
                color = if (chosen == null) colors.ink3 else colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
        }
        DropdownMenu(
            expanded = open,
            onDismissRequest = { open = false },
            containerColor = colors.raised,
        ) {
            options.forEach { option ->
                DropdownMenuItem(
                    text = { Text(text = option.shownTitle(locale), style = KettuType.body, color = colors.ink) },
                    trailingIcon = if (option.value == value) {
                        { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                    } else {
                        null
                    },
                    onClick = {
                        open = false
                        onPick(option.value)
                    },
                )
            }
        }
    }
}

// ============================================================================
// 2. BotWebhookDetailScreen + BotNewWebhookSheet + BotWebhookSecretSheet
// ============================================================================

@Composable
fun BotWebhookDetailScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    webhookId: String,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val hostState by host.state.collectAsState()
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val bot = hostState.bot(botId)
    val webhook = remember(bot?.webhooks, webhookId) {
        bot?.webhooks?.firstOrNull { it.id == webhookId }
    }

    var name by remember(webhook?.id, webhook?.name) { mutableStateOf(webhook?.name.orEmpty()) }
    var instruction by remember(webhook?.id, webhook?.instruction) { mutableStateOf(webhook?.instruction.orEmpty()) }
    var callbackUrl by remember(webhook?.id, webhook?.callbackUrl) { mutableStateOf(webhook?.callbackUrl.orEmpty()) }
    var maxLevel by remember(webhook?.id, webhook?.maxLevel) { mutableStateOf(webhook?.maxLevel ?: BotGrantLevel.READ) }
    var authMode by remember(webhook?.id, webhook?.authMode) {
        mutableStateOf(webhook?.authMode ?: BotWebhookAuthMode.SIGNATURE)
    }
    var authHeader by remember(webhook?.id, webhook?.authHeader) {
        mutableStateOf(webhook?.authHeader.orEmpty())
    }
    var secretSheet by remember { mutableStateOf<BotWebhookSecretResult?>(null) }
    var confirmDelete by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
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
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = webhook?.name?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Webhook"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (bot != null) {
                        Text(text = bot.name, style = KettuType.tag, color = colors.ink3)
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        if (bot == null || webhook == null) {
            BotDetailEmptyStage(icon = KettuIcon.Bolt, title = KettuStrings.t("Webhook not found"))
            return
        }

        val endpointUrl = bot.webhookBaseUrl?.let { base -> "${base.trimEnd('/')}/${webhook.id}" }
        val deliveries = remember(bot.webhookDeliveries, webhook.id) {
            bot.webhookDeliveries.orEmpty().filter { it.webhookId == webhook.id }
        }
        val authHeaderValid = authMode != BotWebhookAuthMode.TOKEN || isValidBotWebhookAuthHeaderInput(authHeader)
        val normalizedHeaderForCompare = if (authMode == BotWebhookAuthMode.TOKEN) {
            cleanBotWebhookAuthHeader(authHeader) ?: authHeader.trim().lowercase(Locale.ROOT)
        } else {
            ""
        }
        val dirty = name.trim() != webhook.name ||
            instruction != webhook.instruction ||
            callbackUrl.trim() != webhook.callbackUrl.orEmpty() ||
            maxLevel != webhook.maxLevel ||
            authMode != webhook.authMode ||
            (authMode == BotWebhookAuthMode.TOKEN && normalizedHeaderForCompare != webhook.authHeader.orEmpty())

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(key = "wh_toggle") {
                BotFormSectionCard {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = webhook.enabled,
                                enabled = isOnline,
                                onCheckedChange = { on ->
                                    scope.launch {
                                        host.updateBotWebhook(bot.id, webhook.id, BotWebhookInput(enabled = on))
                                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Save failed")) }
                                    }
                                },
                            )
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Enabled"),
                            style = KettuType.rowTitle.copy(fontSize = 15.sp),
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        BotWebhookAuthModePill(webhook.authMode)
                        KettuSwitch(
                            checked = webhook.enabled,
                            enabled = isOnline,
                            onCheckedChange = { on ->
                                scope.launch {
                                    host.updateBotWebhook(bot.id, webhook.id, BotWebhookInput(enabled = on))
                                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Save failed")) }
                                }
                            },
                            decorative = true,
                        )
                    }
                    if (webhook.authMode == BotWebhookAuthMode.TOKEN && !webhook.authHeader.isNullOrBlank()) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Custom auth header"),
                                style = KettuType.tag,
                                color = colors.ink3,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = webhook.authHeader!!,
                                style = KettuType.code.copy(fontSize = 12.sp),
                                color = colors.ink,
                            )
                        }
                    }
                    if (!endpointUrl.isNullOrBlank()) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    clipboard.setText(AnnotatedString(endpointUrl))
                                    app.showToast(KettuStrings.t("Copied"))
                                }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(text = KettuStrings.t("Endpoint URL"), style = KettuType.tag, color = colors.ink3)
                                Text(
                                    text = endpointUrl,
                                    style = KettuType.code.copy(fontSize = 12.sp),
                                    color = colors.ink,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            KettuIconView(icon = KettuIcon.Copy, size = 15.dp, tint = colors.control)
                        }
                    }
                }
            }

            item(key = "wh_config") {
                BotFormSectionCard(title = KettuStrings.t("Configuration")) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        BotInlineField(
                            value = name,
                            onValueChange = { name = it.take(80) },
                            placeholder = KettuStrings.t("Webhook name"),
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.subtle)
                                .padding(horizontal = 11.dp, vertical = 9.dp),
                        ) {
                            if (instruction.isEmpty()) {
                                Text(
                                    text = KettuStrings.t("Instruction when triggered…"),
                                    style = KettuType.facts,
                                    color = colors.faint,
                                )
                            }
                            BasicTextField(
                                value = instruction,
                                onValueChange = { instruction = it },
                                minLines = 3,
                                maxLines = 10,
                                textStyle = KettuType.facts.copy(color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        BotInlineField(
                            value = callbackUrl,
                            onValueChange = { callbackUrl = it },
                            placeholder = KettuStrings.t("Callback URL (optional)"),
                            mono = true,
                        )
                        BotWebhookAuthSection(
                            authMode = authMode,
                            onAuthModeChange = { authMode = it },
                            authHeader = authHeader,
                            onAuthHeaderChange = { authHeader = it.take(BOT_WEBHOOK_AUTH_HEADER_MAX_CHARS) },
                        )
                        Text(text = KettuStrings.t("Maximum permission level"), style = KettuType.tag, color = colors.ink3)
                        KettuSegmentedControl(
                            options = BotGrantLevel.upTo(BotGrantLevel.FULL).map { it to BotV2Labels.grantLevelLabel(it) },
                            selected = maxLevel,
                            onSelect = { maxLevel = it },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        if (dirty && isOnline) {
                            KettuButton(
                                text = KettuStrings.t("Save changes"),
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                enabled = name.trim().isNotEmpty() && authHeaderValid,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    scope.launch {
                                        val cleanCb = callbackUrl.trim()
                                        val cleanedHeader = if (authMode == BotWebhookAuthMode.TOKEN) {
                                            cleanBotWebhookAuthHeader(authHeader)
                                        } else {
                                            null
                                        }
                                        val shouldClearHeader = when {
                                            authMode != BotWebhookAuthMode.TOKEN -> webhook.authHeader != null
                                            else -> cleanedHeader == null && webhook.authHeader != null
                                        }
                                        host.updateBotWebhook(
                                            botId = bot.id,
                                            webhookId = webhook.id,
                                            changes = BotWebhookInput(
                                                name = name.trim(),
                                                instruction = instruction,
                                                maxLevel = maxLevel,
                                                callbackUrl = cleanCb.takeIf { it.isNotEmpty() },
                                                clearCallbackUrl = cleanCb.isEmpty(),
                                                authMode = authMode,
                                                authHeader = cleanedHeader,
                                                clearAuthHeader = shouldClearHeader,
                                            ),
                                        ).onSuccess {
                                            app.showToast(KettuStrings.t("Saved"))
                                        }.onFailure { err ->
                                            app.showToast(err.message ?: KettuStrings.t("Save failed"))
                                        }
                                    }
                                },
                            )
                        }
                    }
                }
            }

            // Recent deliveries
            if (deliveries.isNotEmpty()) {
                item(key = "wh_deliveries") {
                    BotFormSectionCard(title = KettuStrings.t("Recent deliveries")) {
                        deliveries.take(15).forEachIndexed { idx, d ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        text = BotV2Labels.formatDateTime(d.at),
                                        style = KettuType.facts,
                                        color = colors.ink,
                                    )
                                    val detail = listOfNotNull(
                                        d.outcome?.rawValue,
                                        d.cause?.rawValue,
                                        d.reason?.takeIf { it.isNotBlank() },
                                    ).joinToString(" · ")
                                    if (detail.isNotBlank()) {
                                        Text(text = detail, style = KettuType.tag, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                BotMiniTag(
                                    text = when (d.status) {
                                        BotWebhookAnswerStatus.ACCEPTED -> KettuStrings.t("Accepted")
                                        BotWebhookAnswerStatus.INVALID_SIGNATURE -> KettuStrings.t("Bad signature")
                                        BotWebhookAnswerStatus.RATE_LIMITED -> KettuStrings.t("Rate limited")
                                        BotWebhookAnswerStatus.REJECTED -> KettuStrings.t("Rejected")
                                    },
                                    fg = if (d.status == BotWebhookAnswerStatus.ACCEPTED) colors.success else colors.dangerStrong,
                                    bg = if (d.status == BotWebhookAnswerStatus.ACCEPTED) colors.successTint else colors.dangerTint,
                                )
                            }
                            if (idx < minOf(deliveries.lastIndex, 14)) {
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            }
                        }
                    }
                }
            }

            // Rotate secret & Delete
            item(key = "wh_actions") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (webhook.authMode == BotWebhookAuthMode.NONE) {
                        Text(
                            text = KettuStrings.t("No-auth mode does not require a secret for incoming calls; the secret is only used to sign callback responses."),
                            style = KettuType.tag,
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                    }
                    val rotateLabel = when (webhook.authMode) {
                        BotWebhookAuthMode.SIGNATURE -> KettuStrings.t("Rotate signing secret")
                        BotWebhookAuthMode.TOKEN -> KettuStrings.t("Rotate webhook token")
                        BotWebhookAuthMode.NONE -> KettuStrings.t("Rotate callback secret")
                    }
                    KettuButton(
                        text = rotateLabel,
                        icon = KettuIcon.Rotate,
                        style = if (webhook.authMode == BotWebhookAuthMode.NONE) KettuButtonStyle.Ghost else KettuButtonStyle.Subtle,
                        enabled = isOnline,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            scope.launch {
                                host.rotateBotWebhook(bot.id, webhook.id)
                                    .onSuccess { secretSheet = it }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Rotate failed")) }
                            }
                        },
                    )
                    KettuButton(
                        text = KettuStrings.t("Delete webhook"),
                        icon = KettuIcon.Trash,
                        style = KettuButtonStyle.Danger,
                        enabled = isOnline,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = { confirmDelete = true },
                    )
                }
            }
        }

        secretSheet?.let { secret ->
            BotWebhookSecretSheet(
                result = secret,
                authMode = webhook.authMode,
                authHeader = webhook.authHeader,
                onCopied = { app.showToast(KettuStrings.t("Copied")) },
                onDismiss = { secretSheet = null },
            )
        }

        if (confirmDelete) {
            AlertDialog(
                onDismissRequest = { confirmDelete = false },
                containerColor = colors.card,
                title = { Text(KettuStrings.t("Delete webhook?"), style = KettuType.navTitle, color = colors.ink) },
                text = {
                    Text(
                        text = KettuStrings.t("Incoming requests to this endpoint will stop immediately."),
                        style = KettuType.body,
                        color = colors.ink2,
                    )
                },
                dismissButton = {
                    TextButton(onClick = { confirmDelete = false }) {
                        Text(KettuStrings.t("Cancel"), color = colors.ink2)
                    }
                },
                confirmButton = {
                    TextButton(
                        onClick = {
                            confirmDelete = false
                            scope.launch {
                                host.removeBotWebhook(bot.id, webhook.id)
                                    .onSuccess {
                                        app.showToast(KettuStrings.t("Webhook deleted"))
                                        onBack()
                                    }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Delete failed")) }
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                    }
                },
            )
        }
    }
}

@Composable
private fun BotWebhookAuthSection(
    authMode: BotWebhookAuthMode,
    onAuthModeChange: (BotWebhookAuthMode) -> Unit,
    authHeader: String,
    onAuthHeaderChange: (String) -> Unit,
) {
    val colors = Palette.colors
    val headerValid = authMode != BotWebhookAuthMode.TOKEN || isValidBotWebhookAuthHeaderInput(authHeader)

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(text = KettuStrings.t("Authentication"), style = KettuType.tag, color = colors.ink3)
        KettuSegmentedControl(
            options = BotWebhookAuthMode.entries.map { it to BotV2Labels.webhookAuthModeShortLabel(it) },
            selected = authMode,
            onSelect = onAuthModeChange,
            modifier = Modifier.fillMaxWidth(),
        )
        Text(
            text = BotV2Labels.webhookAuthModeDescription(authMode),
            style = KettuType.tag.copy(lineHeight = 16.sp),
            color = colors.ink3,
        )
        if (authMode == BotWebhookAuthMode.TOKEN) {
            BotInlineField(
                value = authHeader,
                onValueChange = onAuthHeaderChange,
                placeholder = KettuStrings.t("Custom header (optional, e.g. X-Codeup-Token)"),
                mono = true,
            )
            if (!headerValid) {
                Text(
                    text = KettuStrings.t("Header name may only contain letters, digits, and hyphens (max 64 characters)."),
                    style = KettuType.tag,
                    color = colors.dangerStrong,
                )
            } else {
                Text(
                    text = KettuStrings.t("Leave empty to accept built-in token headers, Authorization: Bearer, or ?token= / ?secret=."),
                    style = KettuType.tag.copy(lineHeight = 15.5.sp),
                    color = colors.faint,
                )
            }
        } else if (authMode == BotWebhookAuthMode.NONE) {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(12.dp),
                color = colors.attTint,
                border = BorderStroke(0.5.dp, colors.attRing),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 11.dp, vertical = 9.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.att)
                    Text(
                        text = KettuStrings.t("Anyone with this URL can trigger this Bot without a secret. Keep the maximum permission level as low as possible."),
                        style = KettuType.tag.copy(lineHeight = 16.sp),
                        color = colors.ink,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotNewWebhookSheet(
    host: HostModel,
    bot: BotView,
    onCreated: (BotWebhookSecretResult) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var instruction by remember { mutableStateOf("") }
    var maxLevel by remember { mutableStateOf(BotGrantLevel.READ) }
    var callbackUrl by remember { mutableStateOf("") }
    var authMode by remember { mutableStateOf(BotWebhookAuthMode.SIGNATURE) }
    var authHeader by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val authHeaderValid = authMode != BotWebhookAuthMode.TOKEN || isValidBotWebhookAuthHeaderInput(authHeader)

    ModalBottomSheet(
        onDismissRequest = { if (!busy) onDismiss() },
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
            ) {
                Text(
                    text = KettuStrings.t("New webhook"),
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(enabled = !busy, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            }

            BotInlineField(
                value = name,
                onValueChange = { name = it.take(80) },
                placeholder = KettuStrings.t("Webhook name (e.g. GitHub CI)"),
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                    .padding(horizontal = 11.dp, vertical = 9.dp),
            ) {
                if (instruction.isEmpty()) {
                    Text(
                        text = KettuStrings.t("What should the Bot do when this webhook fires?"),
                        style = KettuType.facts,
                        color = colors.faint,
                    )
                }
                BasicTextField(
                    value = instruction,
                    onValueChange = { instruction = it },
                    minLines = 3,
                    maxLines = 8,
                    textStyle = KettuType.facts.copy(color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            BotInlineField(
                value = callbackUrl,
                onValueChange = { callbackUrl = it },
                placeholder = KettuStrings.t("Callback URL (optional)"),
                mono = true,
            )
            BotWebhookAuthSection(
                authMode = authMode,
                onAuthModeChange = { authMode = it },
                authHeader = authHeader,
                onAuthHeaderChange = { authHeader = it.take(BOT_WEBHOOK_AUTH_HEADER_MAX_CHARS) },
            )
            Text(text = KettuStrings.t("Maximum permission level"), style = KettuType.tag, color = colors.ink3)
            KettuSegmentedControl(
                options = BotGrantLevel.upTo(BotGrantLevel.FULL).map { it to BotV2Labels.grantLevelLabel(it) },
                selected = maxLevel,
                onSelect = { maxLevel = it },
                modifier = Modifier.fillMaxWidth(),
            )

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.facts, color = colors.dangerStrong)
            }

            KettuButton(
                text = if (busy) KettuStrings.t("Creating…") else KettuStrings.t("Create webhook"),
                style = KettuButtonStyle.Primary,
                enabled = name.trim().isNotEmpty() && authHeaderValid && !busy,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    busy = true
                    error = null
                    scope.launch {
                        host.createBotWebhook(
                            botId = bot.id,
                            webhook = BotWebhookInput(
                                name = name.trim(),
                                instruction = instruction.trim(),
                                maxLevel = maxLevel,
                                callbackUrl = callbackUrl.trim().takeIf { it.isNotEmpty() },
                                enabled = true,
                                authMode = authMode,
                                authHeader = if (authMode == BotWebhookAuthMode.TOKEN) {
                                    cleanBotWebhookAuthHeader(authHeader)
                                } else {
                                    null
                                },
                            ),
                        ).onSuccess { result ->
                            busy = false
                            onCreated(result)
                        }.onFailure { err ->
                            busy = false
                            error = err.message ?: KettuStrings.t("Create failed")
                        }
                    }
                },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotWebhookSecretSheet(
    result: BotWebhookSecretResult,
    authMode: BotWebhookAuthMode? = null,
    authHeader: String? = null,
    onCopied: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val matchedWebhook = remember(result) {
        result.webhookId?.let { id -> result.bot.webhooks?.firstOrNull { it.id == id } }
    }
    val effectiveMode = authMode ?: matchedWebhook?.authMode ?: BotWebhookAuthMode.SIGNATURE
    val effectiveHeader = authHeader ?: matchedWebhook?.authHeader

    val sheetTitle = when (effectiveMode) {
        BotWebhookAuthMode.SIGNATURE -> KettuStrings.t("Save your signing secret")
        BotWebhookAuthMode.TOKEN -> KettuStrings.t("Save your webhook token")
        BotWebhookAuthMode.NONE -> KettuStrings.t("Webhook URL ready")
    }
    val sheetHint = when (effectiveMode) {
        BotWebhookAuthMode.SIGNATURE ->
            KettuStrings.t("This secret is shown only once. Copy it now to sign incoming webhook requests.")
        BotWebhookAuthMode.TOKEN -> if (!effectiveHeader.isNullOrBlank()) {
            KettuStrings.tf(
                "This token is shown only once. Send it in the %@ header, Authorization: Bearer, or ?token=.",
                effectiveHeader,
            )
        } else {
            KettuStrings.t("This token is shown only once. Send it in a supported token header, Authorization: Bearer, or ?token=.")
        }
        BotWebhookAuthMode.NONE ->
            KettuStrings.t("No-auth mode accepts requests to this URL without verification. Save the secret below only if you verify callback responses.")
    }
    val secretSectionTitle = when (effectiveMode) {
        BotWebhookAuthMode.SIGNATURE -> KettuStrings.t("Signing secret")
        BotWebhookAuthMode.TOKEN -> KettuStrings.t("Webhook token")
        BotWebhookAuthMode.NONE -> KettuStrings.t("Callback secret")
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = sheetTitle,
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                BotWebhookAuthModePill(effectiveMode)
            }
            Text(
                text = sheetHint,
                style = KettuType.facts,
                color = colors.ink2,
            )
            BotFormSectionCard(title = KettuStrings.t("Endpoint URL")) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            clipboard.setText(AnnotatedString(result.url))
                            onCopied()
                        }
                        .padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    SelectionContainer(modifier = Modifier.weight(1f)) {
                        Text(text = result.url, style = KettuType.code.copy(fontSize = 12.sp), color = colors.ink)
                    }
                    KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.control)
                }
            }
            BotFormSectionCard(title = secretSectionTitle) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            copySensitiveText(context, secretSectionTitle, result.secret)
                            onCopied()
                        }
                        .padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    SelectionContainer(modifier = Modifier.weight(1f)) {
                        Text(text = result.secret, style = KettuType.code.copy(fontSize = 12.5.sp), color = colors.ink)
                    }
                    KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.control)
                }
            }
            KettuButton(
                text = KettuStrings.t("Done"),
                style = KettuButtonStyle.Primary,
                modifier = Modifier.fillMaxWidth(),
                onClick = onDismiss,
            )
        }
    }
}
