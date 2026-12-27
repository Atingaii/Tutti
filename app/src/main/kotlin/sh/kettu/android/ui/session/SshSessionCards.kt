package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import sh.kettu.kit.model.SshAccessEntry
import sh.kettu.kit.model.SshAccessLevel
import sh.kettu.kit.model.SshAccessOutcome
import sh.kettu.kit.model.SshAlertEntry
import sh.kettu.kit.model.SshAlertKind
import sh.kettu.kit.model.SshEntryTarget
import sh.kettu.kit.model.SshExecEntry
import sh.kettu.kit.model.SshExecNodeOutcome
import sh.kettu.kit.model.SshExecNodeStatus
import sh.kettu.kit.model.SshExecOutcome
import sh.kettu.kit.model.SshExecPhase
import sh.kettu.kit.model.SshServerTier
import kotlin.math.roundToInt
import cn.sparkon.tutti.ui.requests.ExpandableRequestText
import cn.sparkon.tutti.ui.requests.visibleRequestLine
import cn.sparkon.tutti.ui.requests.visibleRequestText

// ============================================================================
// 普通会话托管 SSH（Managed SSH）三类卡片与底部 RequestDock 交互体
// 包含：ssh_access（租约审批/已结算撤销）、ssh_exec（审批/运行中/试跑确认/结算展开）、ssh_alert（安全阻断）
// ============================================================================

private const val ACCESS_COLLAPSED_TARGETS = 5
private const val EXEC_COLLAPSED_TARGETS = 6
private val SSH_LEASE_DURATIONS = listOf(15, 30, 0)

/** 将默认租约时长归一化为支持的三个分段档位（15 分钟 / 30 分钟 / 0 本次会话）。 */
internal fun normalizeSshLeaseDuration(minutes: Int): Int =
    if (minutes in SSH_LEASE_DURATIONS) minutes else 30

/** 判断试跑结果是否视为失败（缺结果、状态非 ok 或退出码非 0）。 */
internal fun isSshCanaryFailed(canary: SshExecNodeOutcome?): Boolean =
    canary == null ||
        canary.status != SshExecNodeStatus.OK ||
        (canary.exitCode != null && canary.exitCode != 0)

/** 格式化 SSH 权限级别文案。 */
internal fun sshAccessLevelLabel(level: SshAccessLevel): String = when (level) {
    SshAccessLevel.READ -> KettuStrings.t("SSH read-only")
    SshAccessLevel.EXEC -> KettuStrings.t("Read + Exec")
}

/** 格式化 SSH 租约时长文案（0 表示本次会话）。 */
internal fun sshLeaseDurationLabel(minutes: Int): String =
    if (minutes == 0) {
        KettuStrings.t("SSH lease session")
    } else {
        KettuStrings.tf("%lld min", minutes)
    }

/** 供 RequestDock 头部及待办列表使用的 `ssh_access` 标题。 */
internal fun sshAccessHeadline(entry: SshAccessEntry, hostName: String? = null): String {
    val count = entry.targets.size
    return if (count == 1) {
        val alias = entry.targets.first().alias.ifBlank { entry.targets.first().endpoint }
        if (alias.isNotBlank()) {
            KettuStrings.tf("SSH access · %@", alias)
        } else {
            KettuStrings.t("SSH access request")
        }
    } else if (count > 1) {
        KettuStrings.tf("SSH access (%lld servers)", count)
    } else {
        KettuStrings.t("SSH access request")
    }
}

/** 供 RequestDock 头部及待办列表使用的 `ssh_exec` 标题。 */
internal fun sshExecHeadline(entry: SshExecEntry): String {
    val count = entry.targets.size.coerceAtLeast(1)
    return KettuStrings.tf("Run SSH command on ^[%lld server](inflect: true)", count)
}

/** 供 RequestDock 头部及待办列表使用的 `ssh_exec` 试跑确认标题。 */
internal fun sshRolloutHeadline(entry: SshExecEntry): String {
    val alias = entry.canaryResult?.alias?.takeIf { it.isNotBlank() }
        ?: entry.canaryTargetAlias.ifBlank { entry.targets.firstOrNull()?.alias.orEmpty() }
    return if (isSshCanaryFailed(entry.canaryResult)) {
        KettuStrings.tf("Canary failed on %@", alias)
    } else {
        KettuStrings.tf("Canary succeeded on %@", alias)
    }
}

// ============================================================================
// 1. `ssh_access` 时间轴条目与 Dock 交互体
// ============================================================================

/**
 * 会话时间轴中的 `ssh_access` 条目渲染器：
 * - 待审批态（`outcome == null`）：尊重 [answersInDock]，避免与底部 RequestDock 重复显示两套操作按钮；
 * - 已结算态（`outcome != null`）：展示紧凑摘要行 [SshAccessLine]，支持展开目标与撤销活跃租约。
 */
@Composable
fun SshAccessTimelineItem(
    entry: SshAccessEntry,
    agentName: String,
    hostName: String?,
    connected: Boolean,
    activeLeaseIds: Set<String>,
    answersInDock: Boolean = true,
    onJumpToPending: (() -> Unit)? = null,
    onAnswer: ((decision: String, payload: Map<String, Any?>) -> Unit)? = null,
    onRevokeLease: (suspend (leaseId: String) -> Result<Int>)? = null,
    onToast: ((String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    if (entry.outcome == null) {
        SshAccessPendingTimelineCard(
            entry = entry,
            agentName = agentName,
            hostName = hostName,
            connected = connected,
            answersInDock = answersInDock,
            onJumpToPending = onJumpToPending,
            onAnswer = onAnswer,
            modifier = modifier,
        )
    } else {
        SshAccessLine(
            entry = entry,
            activeLeaseIds = activeLeaseIds,
            connected = connected,
            onRevokeLease = onRevokeLease,
            onToast = onToast,
            modifier = modifier,
        )
    }
}

/** 待审批态 `ssh_access` 时间轴卡片（当 [answersInDock] 为 true 时仅展示预览并点击聚焦底部 Dock）。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SshAccessPendingTimelineCard(
    entry: SshAccessEntry,
    agentName: String,
    hostName: String?,
    connected: Boolean,
    answersInDock: Boolean,
    onJumpToPending: (() -> Unit)?,
    onAnswer: ((decision: String, payload: Map<String, Any?>) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val hasProduction = entry.targets.any { it.tier == SshServerTier.PRODUCTION }
    val shape = RoundedCornerShape(14.dp)
    val a11yLabel = KettuStrings.t("SSH access request")

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { contentDescription = a11yLabel }
            .clip(shape)
            .then(
                if (answersInDock && onJumpToPending != null) {
                    Modifier.clickable(onClick = onJumpToPending)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, if (hasProduction) colors.dangerBorder else colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            // 卡片头部：图标 + 标题/徽标 + 副标题
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Box(
                    modifier = Modifier
                        .padding(top = 1.dp)
                        .size(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(if (hasProduction) colors.dangerTint else colors.attTint),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.ServerStack,
                        size = 15.dp,
                        tint = if (hasProduction) colors.dangerStrong else colors.attDot,
                    )
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = KettuStrings.tf("%@ requests SSH access", agentName.ifBlank { "Agent" }),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        SshAccessLevelTag(level = entry.requestedLevel)
                        if (!entry.groupLabel.isNullOrBlank()) {
                            SshMiniBadge(
                                text = entry.groupLabel!!,
                                fg = colors.ink2,
                                bg = colors.subtle,
                                mono = true,
                            )
                        }
                        if (hasProduction) {
                            SshProdBadge()
                        }
                    }
                    Text(
                        text = KettuStrings.tf(
                            "^[%lld server](inflect: true) on %@",
                            entry.targets.size,
                            hostName?.takeIf { it.isNotBlank() } ?: "localhost",
                        ),
                        style = KettuType.tag,
                        color = colors.threadMuted,
                    )
                }
            }

            if (answersInDock) {
                if (entry.reason.isNotBlank()) {
                    SshReasonBlock(reason = entry.reason)
                }
                SshTargetChipList(
                    targets = entry.targets,
                    collapsedLimit = ACCESS_COLLAPSED_TARGETS,
                    showEndpoint = true,
                )
                if (hasProduction) {
                    SshBannerNotice(
                        icon = KettuIcon.Shield,
                        text = KettuStrings.t(
                            "Includes production servers. Production commands require approval outside Full access mode.",
                        ),
                        fg = colors.dangerStrong,
                        bg = colors.dangerTint,
                        border = colors.dangerBorder,
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (onJumpToPending != null) {
                            KettuStrings.t("Waiting below")
                        } else {
                            KettuStrings.t("Needs approval")
                        },
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.att,
                    )
                }
            } else {
                SshAccessDockBody(
                    entry = entry,
                    hostName = hostName,
                    compact = false,
                    enabled = connected,
                    onAnswer = { decision, payload -> onAnswer?.invoke(decision, payload) },
                )
            }
        }
    }
}

/** 底部 RequestDock / Home 卡片共用的 `ssh_access` 交互区。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SshAccessDockBody(
    entry: SshAccessEntry,
    hostName: String?,
    compact: Boolean,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    enabled: Boolean = true,
) {
    val colors = Palette.colors
    val hasProduction = entry.targets.any { it.tier == SshServerTier.PRODUCTION }
    var duration by remember(entry.id) {
        mutableIntStateOf(normalizeSshLeaseDuration(entry.defaultDurationMinutes))
    }

    Column(verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 10.dp)) {
        // 权限级别、分组与生产标识
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            SshAccessLevelTag(level = entry.requestedLevel)
            if (!entry.groupLabel.isNullOrBlank()) {
                SshMiniBadge(
                    text = entry.groupLabel!!,
                    fg = colors.ink2,
                    bg = colors.subtle,
                    mono = true,
                )
            }
            if (hasProduction) {
                SshProdBadge()
            }
            if (!hostName.isNullOrBlank()) {
                SshMiniBadge(
                    text = KettuStrings.tf(
                        "^[%lld server](inflect: true) on %@",
                        entry.targets.size,
                        hostName,
                    ),
                    fg = colors.ink3,
                    bg = colors.subtle,
                )
            }
        }

        if (entry.reason.isNotBlank()) {
            SshReasonBlock(reason = entry.reason)
        }

        if (entry.targets.isNotEmpty()) {
            SshTargetChipList(
                targets = entry.targets,
                collapsedLimit = ACCESS_COLLAPSED_TARGETS,
                showEndpoint = true,
            )
        }

        if (hasProduction) {
            SshBannerNotice(
                icon = KettuIcon.Shield,
                text = KettuStrings.t(
                    "Includes production servers. Production commands require approval outside Full access mode.",
                ),
                fg = colors.dangerStrong,
                bg = colors.dangerTint,
                border = colors.dangerBorder,
            )
        }

        // 授权时长分段选择：15 分钟 / 30 分钟 / 本次会话
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = KettuStrings.t("Lease duration"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink3,
            )
            KettuSegmentedControl(
                options = SSH_LEASE_DURATIONS.map { opt -> opt to sshLeaseDurationLabel(opt) },
                selected = duration,
                onSelect = { if (enabled) duration = it },
                modifier = Modifier.fillMaxWidth(),
            )
        }

        // 操作按钮：仅当 requestedLevel == exec 时额外展示「仅允许只读」
        val allowPayload = mapOf<String, Any?>("durationMinutes" to duration)
        if (entry.requestedLevel == SshAccessLevel.EXEC) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                KettuButton(
                    text = KettuStrings.t("Allow access"),
                    icon = KettuIcon.Check,
                    style = KettuButtonStyle.Primary,
                    compact = compact,
                    enabled = enabled,
                    onClick = { onAnswer("allow", allowPayload) },
                    modifier = Modifier.fillMaxWidth(),
                )
                AnswerRow {
                    KettuButton(
                        text = KettuStrings.t("Deny"),
                        icon = KettuIcon.Close,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = enabled,
                        onClick = { onAnswer("deny", emptyMap()) },
                        modifier = Modifier.weight(1f),
                    )
                    KettuButton(
                        text = KettuStrings.t("Allow read-only"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = enabled,
                        onClick = { onAnswer("allow_readonly", allowPayload) },
                        modifier = Modifier.weight(1.2f),
                    )
                }
            }
        } else {
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Deny"),
                    icon = KettuIcon.Close,
                    style = KettuButtonStyle.Subtle,
                    compact = compact,
                    enabled = enabled,
                    onClick = { onAnswer("deny", emptyMap()) },
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Allow access"),
                    icon = KettuIcon.Check,
                    style = KettuButtonStyle.Primary,
                    compact = compact,
                    enabled = enabled,
                    onClick = { onAnswer("allow", allowPayload) },
                    modifier = Modifier.weight(1.3f),
                )
            }
        }
    }
}

/** 已结算 `ssh_access` 紧凑摘要行（支持点击展开服务器清单及撤销仍活跃的租约）。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SshAccessLine(
    entry: SshAccessEntry,
    activeLeaseIds: Set<String>,
    connected: Boolean,
    onRevokeLease: (suspend (leaseId: String) -> Result<Int>)? = null,
    onToast: ((String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val outcome = entry.outcome ?: return
    var expanded by remember(entry.id) { mutableStateOf(false) }
    var revoking by remember(entry.id) { mutableStateOf(false) }

    val granted = outcome as? SshAccessOutcome.Granted
    val leaseId = if (granted != null && granted.revoked != true && granted.leaseId.isNotBlank()) {
        granted.leaseId
    } else {
        null
    }
    val leaseStillActive = leaseId != null && leaseId in activeLeaseIds

    val isGrantedActive = granted != null && granted.revoked != true
    val count = entry.targets.size.coerceAtLeast(1)
    val summary = when (outcome) {
        is SshAccessOutcome.Granted -> if (outcome.revoked == true) {
            KettuStrings.tf("Revoked SSH access to ^[%lld server](inflect: true)", count)
        } else {
            KettuStrings.tf(
                "Granted %1\$@ SSH access to ^[%2\$lld server](inflect: true) (%3\$@)",
                sshAccessLevelLabel(outcome.level),
                count,
                sshLeaseDurationLabel(outcome.durationMinutes),
            )
        }
        SshAccessOutcome.Denied -> KettuStrings.tf("Denied SSH access to ^[%lld server](inflect: true)", count)
        SshAccessOutcome.Expired -> KettuStrings.t("SSH access request timed out")
        SshAccessOutcome.Ended -> KettuStrings.t("SSH access request cancelled")
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(8.dp))
                .clickable(enabled = entry.targets.isNotEmpty()) { expanded = !expanded }
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(
                icon = if (isGrantedActive) KettuIcon.CheckCircle else KettuIcon.XCircle,
                size = 15.dp,
                tint = if (isGrantedActive) colors.success else colors.threadFaint,
            )
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                Text(
                    text = summary,
                    style = KettuType.facts,
                    color = colors.threadMuted,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                val deviceName = entry.device?.name?.takeIf { it.isNotBlank() }
                if (deviceName != null) {
                    Text(
                        text = KettuStrings.tf("Approved on %@", deviceName),
                        style = KettuType.tag,
                        color = colors.threadFaint,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (leaseStillActive && onRevokeLease != null) {
                Surface(
                    shape = RoundedCornerShape(7.dp),
                    color = colors.dangerTint,
                    border = BorderStroke(0.5.dp, colors.dangerBorder),
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .clickable(enabled = connected && !revoking) {
                            val targetLease = leaseId ?: return@clickable
                            revoking = true
                            scope.launch {
                                val res = onRevokeLease(targetLease)
                                res.onSuccess {
                                    onToast?.invoke(KettuStrings.t("SSH access revoked and connections closed."))
                                }.onFailure { err ->
                                    onToast?.invoke(err.message ?: KettuStrings.t("Action failed"))
                                }
                                revoking = false
                            }
                        },
                ) {
                    Text(
                        text = if (revoking) KettuStrings.t("Working…") else KettuStrings.t("Revoke SSH lease"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.dangerStrong,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }
            if (entry.targets.isNotEmpty()) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                    size = 13.dp,
                    tint = colors.threadFaint,
                )
            }
        }

        if (expanded && entry.targets.isNotEmpty()) {
            FlowRow(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 22.dp, top = 4.dp, bottom = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                entry.targets.forEach { target ->
                    val label = if (target.endpoint.isNotBlank()) {
                        "${target.alias} (${target.endpoint})"
                    } else {
                        target.alias
                    }
                    SshMiniBadge(
                        text = label,
                        fg = colors.ink2,
                        bg = colors.subtle,
                        mono = true,
                    )
                }
            }
        }
    }
}

// ============================================================================
// 2. `ssh_exec` 时间轴条目（待审批 / 运行中 / 试跑确认 / 已结算）与 Dock 交互体
// ============================================================================

/**
 * 会话时间轴中的 `ssh_exec` 条目渲染器，按 [SshExecEntry.phase] 分发全部 5 个阶段。
 */
@Composable
fun SshExecTimelineItem(
    entry: SshExecEntry,
    agentName: String,
    hostName: String?,
    connected: Boolean,
    answersInDock: Boolean = true,
    onJumpToPending: (() -> Unit)? = null,
    onAnswer: ((decision: String, payload: Map<String, Any?>) -> Unit)? = null,
    onToast: ((String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    when (entry.phase) {
        SshExecPhase.PENDING_EXEC -> SshExecPendingTimelineCard(
            entry = entry,
            agentName = agentName,
            hostName = hostName,
            connected = connected,
            answersInDock = answersInDock,
            onJumpToPending = onJumpToPending,
            onAnswer = onAnswer,
            onToast = onToast,
            modifier = modifier,
        )
        SshExecPhase.CANARY_RUNNING,
        SshExecPhase.ROLLING,
        -> SshExecRunningCard(
            entry = entry,
            modifier = modifier,
        )
        SshExecPhase.PENDING_ROLLOUT -> SshRolloutPendingTimelineCard(
            entry = entry,
            connected = connected,
            answersInDock = answersInDock,
            onJumpToPending = onJumpToPending,
            onAnswer = onAnswer,
            modifier = modifier,
        )
        SshExecPhase.SETTLED -> SshExecSettledLine(
            entry = entry,
            modifier = modifier,
        )
    }
}

/** 待审批态 `ssh_exec`（`pending_exec`）时间轴卡片。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SshExecPendingTimelineCard(
    entry: SshExecEntry,
    agentName: String,
    hostName: String?,
    connected: Boolean,
    answersInDock: Boolean,
    onJumpToPending: (() -> Unit)?,
    onAnswer: ((decision: String, payload: Map<String, Any?>) -> Unit)?,
    onToast: ((String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val isHighRisk = entry.highRiskMatches.isNotEmpty()
    val danger = entry.hasProduction || isHighRisk
    val shape = RoundedCornerShape(14.dp)

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { contentDescription = KettuStrings.t("SSH command approval") }
            .clip(shape)
            .then(
                if (answersInDock && onJumpToPending != null) {
                    Modifier.clickable(onClick = onJumpToPending)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, if (danger) colors.dangerBorder else colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Box(
                    modifier = Modifier
                        .padding(top = 1.dp)
                        .size(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(if (danger) colors.dangerTint else colors.attTint),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.Terminal,
                        size = 15.dp,
                        tint = if (danger) colors.dangerStrong else colors.attDot,
                    )
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = sshExecHeadline(entry),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.tf(
                            "Requested by %1\$@ via %2\$@",
                            agentName.ifBlank { "Agent" },
                            hostName?.takeIf { it.isNotBlank() } ?: "localhost",
                        ),
                        style = KettuType.tag,
                        color = colors.threadMuted,
                    )
                }
            }

            if (answersInDock) {
                SshExecBadgesRow(entry = entry)
                if (isHighRisk) {
                    SshHighRiskWarningBanner(matches = entry.highRiskMatches)
                }
                SshCommandCodeBlock(
                    command = entry.command,
                    cwd = entry.cwd,
                    onCopied = { onToast?.invoke(KettuStrings.t("Command copied.")) },
                )
                SshTargetChipList(
                    targets = entry.targets,
                    collapsedLimit = EXEC_COLLAPSED_TARGETS,
                    showEndpoint = false,
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (onJumpToPending != null) {
                            KettuStrings.t("Waiting below")
                        } else {
                            KettuStrings.t("Needs approval")
                        },
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.att,
                    )
                }
            } else {
                SshExecDockBody(
                    entry = entry,
                    hostName = hostName,
                    compact = false,
                    enabled = connected,
                    onAnswer = { decision, payload -> onAnswer?.invoke(decision, payload) },
                    onToast = onToast,
                )
            }
        }
    }
}

/** 底部 RequestDock / Home 卡片共用的 `ssh_exec`（`pending_exec`）交互区。 */
@Composable
internal fun SshExecDockBody(
    entry: SshExecEntry,
    hostName: String?,
    compact: Boolean,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    enabled: Boolean = true,
    onToast: ((String) -> Unit)? = null,
) {
    val colors = Palette.colors
    val isHighRisk = entry.highRiskMatches.isNotEmpty()
    val canCanary = entry.targets.size >= 2
    var canary by remember(entry.id) { mutableStateOf(canCanary && entry.defaultCanary) }
    var canaryAlias by remember(entry.id) {
        mutableStateOf(
            entry.canaryTargetAlias.takeIf { it.isNotBlank() }
                ?: entry.targets.firstOrNull()?.alias.orEmpty(),
        )
    }
    var canaryMenuOpen by remember(entry.id) { mutableStateOf(false) }

    val primaryLabel = when {
        canCanary && canary -> KettuStrings.tf("Run canary on %@", visibleRequestText(canaryAlias))
        entry.targets.size > 1 -> KettuStrings.tf("Run on all %lld servers", entry.targets.size)
        else -> KettuStrings.t("Run SSH command action")
    }

    Column(verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 10.dp)) {
        SshExecBadgesRow(entry = entry, hostName = hostName)

        if (isHighRisk) {
            SshHighRiskWarningBanner(matches = entry.highRiskMatches)
        }

        SshCommandCodeBlock(
            command = entry.command,
            cwd = entry.cwd,
            maxLines = if (compact) 6 else 8,
            onCopied = { onToast?.invoke(KettuStrings.t("Command copied.")) },
        )

        if (entry.targets.isNotEmpty()) {
            SshTargetChipList(
                targets = entry.targets,
                collapsedLimit = EXEC_COLLAPSED_TARGETS,
                showEndpoint = false,
            )
        }

        // 多台目标时支持先试跑 1 台再确认全量执行
        if (canCanary) {
            Surface(
                shape = RoundedCornerShape(10.dp),
                color = colors.subtle,
                border = BorderStroke(0.5.dp, colors.lineSubtle),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = canary,
                                enabled = enabled,
                                onCheckedChange = { canary = it },
                            ),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Run on 1 canary server first, then confirm rollout"),
                            style = KettuType.facts,
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        KettuSwitch(
                            checked = canary,
                            onCheckedChange = { canary = it },
                            enabled = enabled,
                            decorative = true,
                        )
                    }
                    if (canary) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = KettuStrings.t("Canary server"),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                            Box {
                                Surface(
                                    shape = RoundedCornerShape(8.dp),
                                    color = colors.card,
                                    border = BorderStroke(0.5.dp, colors.lineStrong),
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable(enabled = enabled) { canaryMenuOpen = true },
                                ) {
                                    Row(
                                        modifier = Modifier.padding(horizontal = 9.dp, vertical = 5.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                                    ) {
                                        Text(
                                            text = canaryAlias,
                                            style = KettuType.tag.copy(
                                                fontFamily = KettuMonoFont,
                                                fontWeight = FontWeight.Medium,
                                            ),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        KettuIconView(
                                            icon = KettuIcon.ChevronDown,
                                            size = 12.dp,
                                            tint = colors.ink3,
                                        )
                                    }
                                }
                                DropdownMenu(
                                    expanded = canaryMenuOpen,
                                    onDismissRequest = { canaryMenuOpen = false },
                                    containerColor = colors.card,
                                ) {
                                    entry.targets.forEach { target ->
                                        DropdownMenuItem(
                                            text = {
                                                Row(
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                ) {
                                                    Text(
                                                        text = target.alias,
                                                        style = KettuType.facts.copy(
                                                            fontFamily = KettuMonoFont,
                                                            fontWeight = if (target.alias == canaryAlias) {
                                                                FontWeight.SemiBold
                                                            } else {
                                                                FontWeight.Normal
                                                            },
                                                        ),
                                                        color = colors.ink,
                                                    )
                                                    if (target.tier == SshServerTier.PRODUCTION) {
                                                        SshProdBadge()
                                                    }
                                                }
                                            },
                                            onClick = {
                                                canaryAlias = target.alias
                                                canaryMenuOpen = false
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Cancel"),
                icon = KettuIcon.Close,
                style = KettuButtonStyle.Subtle,
                compact = compact,
                enabled = enabled,
                onClick = { onAnswer("deny", emptyMap()) },
                modifier = Modifier.weight(0.9f),
            )
            KettuButton(
                text = primaryLabel,
                icon = KettuIcon.Check,
                style = if (isHighRisk) KettuButtonStyle.Danger else KettuButtonStyle.Primary,
                compact = compact,
                enabled = enabled,
                onClick = {
                    val payload = if (canCanary) {
                        mapOf<String, Any?>(
                            "canary" to canary,
                            "canaryAlias" to canaryAlias,
                        )
                    } else {
                        emptyMap()
                    }
                    onAnswer("run", payload)
                },
                modifier = Modifier.weight(1.4f),
            )
        }
    }
}

/** 运行中态 `ssh_exec` 卡片（`canary_running` / `rolling`），带点阵加载动画、进度条与命令单行预览。 */
@Composable
fun SshExecRunningCard(
    entry: SshExecEntry,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val total = (entry.progress?.total ?: entry.targets.size).coerceAtLeast(0)
    val completed = (entry.progress?.completed ?: 0).coerceAtLeast(0)
    val fraction = if (total > 0) (completed.toFloat() / total.toFloat()).coerceIn(0f, 1f) else 0f
    val pct = (fraction * 100f).roundToInt().coerceIn(0, 100)
    val isRolling = entry.phase == SshExecPhase.ROLLING
    val alias = entry.canaryTargetAlias.ifBlank { entry.targets.firstOrNull()?.alias.orEmpty() }
    val statusText = if (!isRolling) {
        KettuStrings.tf("Running canary on %@…", alias)
    } else {
        KettuStrings.tf("Running across servers (%1\$lld/%2\$lld, %3\$lld failed)…", completed, total, 0)
    }

    val shape = RoundedCornerShape(14.dp)
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(0.5.dp, colors.lineStrong),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 11.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = statusText,
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (entry.command.isNotBlank()) {
                        Text(
                            text = visibleRequestLine(entry.command),
                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                            color = colors.threadMuted,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (isRolling) {
                    Text(
                        text = "$pct%",
                        style = KettuType.tag.tabular.copy(fontFamily = KettuMonoFont),
                        color = colors.threadFaint,
                    )
                }
            }
            if (isRolling) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(5.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(colors.subtle),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(fraction)
                            .fillMaxHeight()
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.fox),
                    )
                }
            }
        }
    }
}

/** 待确认态 `ssh_exec` 试跑结果（`pending_rollout`）时间轴卡片。 */
@Composable
private fun SshRolloutPendingTimelineCard(
    entry: SshExecEntry,
    connected: Boolean,
    answersInDock: Boolean,
    onJumpToPending: (() -> Unit)?,
    onAnswer: ((decision: String, payload: Map<String, Any?>) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val canary = entry.canaryResult
    val failed = isSshCanaryFailed(canary)
    val remainingCount = (entry.targets.size - 1).coerceAtLeast(0)
    val shape = RoundedCornerShape(14.dp)

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { contentDescription = KettuStrings.t("SSH canary verification") }
            .clip(shape)
            .then(
                if (answersInDock && onJumpToPending != null) {
                    Modifier.clickable(onClick = onJumpToPending)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, if (failed) colors.dangerBorder else colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            SshRolloutHeaderRow(
                entry = entry,
                canary = canary,
                failed = failed,
                remainingCount = remainingCount,
            )

            if (answersInDock) {
                SshRolloutOutputPreview(canary = canary, failed = failed, maxHeightDp = 120)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (onJumpToPending != null) {
                            KettuStrings.t("Waiting below")
                        } else {
                            KettuStrings.t("Needs approval")
                        },
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.att,
                    )
                }
            } else {
                SshRolloutDockBody(
                    entry = entry,
                    compact = false,
                    enabled = connected,
                    onAnswer = { decision, payload -> onAnswer?.invoke(decision, payload) },
                )
            }
        }
    }
}

/** 底部 RequestDock / Home 卡片共用的 `pending_rollout` 试跑结果确认交互区（失败时安全反转按钮）。 */
@Composable
internal fun SshRolloutDockBody(
    entry: SshExecEntry,
    compact: Boolean,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    enabled: Boolean = true,
) {
    val canary = entry.canaryResult
    val failed = isSshCanaryFailed(canary)
    val remainingCount = (entry.targets.size - 1).coerceAtLeast(0)

    Column(verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 10.dp)) {
        SshRolloutHeaderRow(
            entry = entry,
            canary = canary,
            failed = failed,
            remainingCount = remainingCount,
        )

        // What Continue runs on the remaining servers.
        SshCommandCodeBlock(command = entry.command, cwd = entry.cwd, maxLines = if (compact) 6 else 8)

        SshRolloutOutputPreview(
            canary = canary,
            failed = failed,
            maxHeightDp = if (compact) 110 else 160,
        )

        // 失败时按钮安全反转：默认主按钮为「中止全量执行」，警示次按钮为「忽略失败并继续」
        if (failed) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                KettuButton(
                    text = KettuStrings.t("Abort rollout"),
                    icon = KettuIcon.Close,
                    style = KettuButtonStyle.Primary,
                    compact = compact,
                    enabled = enabled,
                    onClick = { onAnswer("stop", emptyMap()) },
                    modifier = Modifier.fillMaxWidth(),
                )
                KettuButton(
                    text = KettuStrings.tf("Continue anyway (^[%lld server](inflect: true))", remainingCount),
                    style = KettuButtonStyle.Danger,
                    compact = true,
                    enabled = enabled,
                    onClick = { onAnswer("continue", emptyMap()) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                KettuButton(
                    text = KettuStrings.tf("Continue on remaining ^[%lld server](inflect: true)", remainingCount),
                    icon = KettuIcon.Check,
                    style = KettuButtonStyle.Primary,
                    compact = compact,
                    enabled = enabled,
                    onClick = { onAnswer("continue", emptyMap()) },
                    modifier = Modifier.fillMaxWidth(),
                )
                KettuButton(
                    text = KettuStrings.tf("Abort (%lld skipped)", remainingCount),
                    icon = KettuIcon.Close,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = enabled,
                    onClick = { onAnswer("stop", emptyMap()) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun SshRolloutHeaderRow(
    entry: SshExecEntry,
    canary: SshExecNodeOutcome?,
    failed: Boolean,
    remainingCount: Int,
) {
    val colors = Palette.colors
    val codeLabel = canary?.exitCode?.toString() ?: "—"
    val ms = canary?.durationMs?.roundToInt() ?: 0

    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        Box(
            modifier = Modifier
                .padding(top = 1.dp)
                .size(28.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(if (failed) colors.dangerTint else colors.successTint),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = if (failed) KettuIcon.Alert else KettuIcon.CheckCircle,
                size = 15.dp,
                tint = if (failed) colors.dangerStrong else colors.success,
            )
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = sshRolloutHeadline(entry),
                style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Text(
                text = KettuStrings.tf("exit %1\$@ · %2\$lld ms · %3\$lld remaining", codeLabel, ms, remainingCount),
                style = KettuType.tag.tabular.copy(fontFamily = KettuMonoFont),
                color = colors.threadMuted,
            )
        }
    }
}

@Composable
private fun SshRolloutOutputPreview(
    canary: SshExecNodeOutcome?,
    failed: Boolean,
    maxHeightDp: Int,
) {
    val colors = Palette.colors
    val preview = listOfNotNull(
        canary?.stdout?.takeIf { it.isNotBlank() },
        canary?.stderr?.takeIf { it.isNotBlank() },
    ).joinToString("\n").trim()

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (!canary?.error.isNullOrBlank()) {
            Text(
                text = canary!!.error!!,
                style = KettuType.facts,
                color = colors.dangerStrong,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.dangerTint)
                    .padding(horizontal = 10.dp, vertical = 7.dp),
            )
        }
        if (preview.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = maxHeightDp.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.codeBlock)
                    .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(10.dp))
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            ) {
                SelectionContainer {
                    Text(
                        text = preview,
                        style = KettuType.code.copy(fontSize = 11.5.sp, lineHeight = 16.sp),
                        color = colors.ink,
                    )
                }
            }
        } else {
            Text(
                text = KettuStrings.t("Command produced no output."),
                style = KettuType.facts,
                color = colors.threadFaint,
            )
        }
        if (failed) {
            Row(
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Shield,
                    size = 14.dp,
                    tint = colors.dangerStrong,
                    modifier = Modifier.padding(top = 2.dp),
                )
                Text(
                    text = KettuStrings.t(
                        "The canary server failed. Aborting is recommended before affecting remaining servers.",
                    ),
                    style = KettuType.tag,
                    color = colors.dangerStrong,
                )
            }
        }
    }
}

/** 已结算 `ssh_exec` 紧凑摘要行，支持点击展开逐节点查看退出码、耗时与输出预览。 */
@Composable
fun SshExecSettledLine(
    entry: SshExecEntry,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var expanded by remember(entry.id) { mutableStateOf(false) }
    val outcome = entry.outcome
    val nodes = (outcome as? SshExecOutcome.Finished)?.nodes.orEmpty()
    val succeeded = nodes.count { it.status == SshExecNodeStatus.OK }
    val failed = nodes.count { it.status == SshExecNodeStatus.FAILED || it.status == SshExecNodeStatus.TIMEOUT }
    val skipped = nodes.count { it.status == SshExecNodeStatus.SKIPPED || it.status == SshExecNodeStatus.CANCELLED }

    val finishedKind = (outcome as? SshExecOutcome.Finished)?.kind
    val isOk = finishedKind == "done" && failed == 0
    val isPartial = finishedKind == "stopped_on_error" || (finishedKind == "done" && failed > 0)

    val label = when (outcome) {
        null -> KettuStrings.t("SSH command interrupted")
        is SshExecOutcome.Finished -> when (outcome.kind) {
            "done" -> if (failed == 0) {
                KettuStrings.tf("SSH command succeeded on ^[%lld server](inflect: true)", succeeded.coerceAtLeast(1))
            } else {
                KettuStrings.tf("SSH command finished: %1\$lld succeeded, %2\$lld failed", succeeded, failed)
            }
            "stopped_on_error" -> KettuStrings.tf(
                "Circuit breaker tripped: %1\$lld ok, %2\$lld failed, %3\$lld skipped",
                succeeded,
                failed,
                skipped,
            )
            "canary_stopped" -> KettuStrings.t("Aborted rollout after canary")
            else -> KettuStrings.t("SSH command interrupted")
        }
        SshExecOutcome.Denied -> KettuStrings.t("SSH command cancelled")
        SshExecOutcome.Expired -> KettuStrings.t("SSH command approval timed out")
        SshExecOutcome.Ended -> KettuStrings.t("SSH command interrupted")
    }

    val icon = when {
        isOk -> KettuIcon.CheckCircle
        isPartial -> KettuIcon.Alert
        else -> KettuIcon.XCircle
    }
    val iconTint = when {
        isOk -> colors.success
        isPartial -> colors.dangerStrong
        else -> colors.threadFaint
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(8.dp))
                .clickable(enabled = nodes.isNotEmpty()) { expanded = !expanded }
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(icon = icon, size = 15.dp, tint = iconTint)
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = label,
                    style = KettuType.facts,
                    color = colors.threadMuted,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (entry.command.isNotBlank()) {
                    Text(
                        text = visibleRequestLine(entry.command),
                        style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .clip(RoundedCornerShape(5.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    )
                }
            }
            if (nodes.isNotEmpty()) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                    size = 13.dp,
                    tint = colors.threadFaint,
                )
            }
        }

        if (expanded && nodes.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 22.dp, top = 4.dp, bottom = 4.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                nodes.forEach { item ->
                    SshNodeResultRow(item = item)
                }
            }
        }
    }
}

/** 单个节点执行结果卡片（展开于 [SshExecSettledLine] 内部）。 */
@Composable
private fun SshNodeResultRow(item: SshExecNodeOutcome) {
    val colors = Palette.colors
    val ok = item.status == SshExecNodeStatus.OK
    val skipped = item.status == SshExecNodeStatus.SKIPPED || item.status == SshExecNodeStatus.CANCELLED
    val preview = listOfNotNull(
        item.stdout?.takeIf { it.isNotBlank() },
        item.stderr?.takeIf { it.isNotBlank() },
        item.error?.takeIf { it.isNotBlank() },
    ).joinToString("\n").trim()

    val statusText = when {
        ok -> KettuStrings.tf("exit %lld", item.exitCode ?: 0)
        skipped -> KettuStrings.t("SSH node skipped")
        else -> KettuStrings.tf("failed (%@)", item.exitCode?.toString() ?: "err")
    }
    val (badgeFg, badgeBg) = when {
        ok -> colors.success to colors.successTint
        skipped -> colors.ink3 to colors.subtle
        else -> colors.dangerStrong to colors.dangerTint
    }

    Surface(
        shape = RoundedCornerShape(10.dp),
        color = colors.card,
        border = BorderStroke(0.5.dp, colors.lineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = item.alias.ifBlank { item.serverId },
                    style = KettuType.tag.copy(
                        fontFamily = KettuMonoFont,
                        fontWeight = FontWeight.SemiBold,
                    ),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                SshMiniBadge(text = statusText, fg = badgeFg, bg = badgeBg)
                Spacer(Modifier.weight(1f))
                Text(
                    text = "${item.durationMs.roundToInt()} ms",
                    style = KettuType.tag.tabular.copy(fontFamily = KettuMonoFont),
                    color = colors.threadFaint,
                )
            }
            if (preview.isNotEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 110.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.codeBlock)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                ) {
                    SelectionContainer {
                        Text(
                            text = preview,
                            style = KettuType.code.copy(fontSize = 11.sp, lineHeight = 15.sp),
                            color = colors.ink2,
                        )
                    }
                }
            }
        }
    }
}

// ============================================================================
// 3. `ssh_alert` 硬阻断安全告警卡（公钥指纹变更 / 未验证主机）
// ============================================================================

/** 会话时间轴中的 `ssh_alert` 安全告警卡片。 */
@Composable
fun SshAlertCard(
    entry: SshAlertEntry,
    hostName: String?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val computerLabel = hostName?.takeIf { it.isNotBlank() } ?: KettuStrings.t("your computer")

    if (entry.alertKind == SshAlertKind.HOST_KEY_MISMATCH) {
        Surface(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            shape = RoundedCornerShape(14.dp),
            color = colors.dangerTint,
            border = BorderStroke(1.dp, colors.dangerBorder),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(13.dp),
                verticalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(
                        icon = KettuIcon.Alert,
                        size = 18.dp,
                        tint = colors.dangerStrong,
                        modifier = Modifier.padding(top = 1.dp),
                    )
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = KettuStrings.tf("Blocked: SSH host key changed for %@", entry.alias),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.dangerStrong,
                        )
                        Text(
                            text = KettuStrings.t(
                                "The remote host presented a different SSH public key than pinned. Connection aborted to protect against MITM attacks.",
                            ),
                            style = KettuType.facts,
                            color = colors.dangerStrong.copy(alpha = 0.9f),
                        )
                    }
                }

                // 主机、已固定指纹与实际收到指纹对比块
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = colors.card,
                    border = BorderStroke(0.5.dp, colors.dangerBorder),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    SelectionContainer {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 10.dp, vertical = 9.dp),
                            verticalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            SshFingerprintRow(
                                label = KettuStrings.t("SSH host"),
                                value = "${entry.alias} (${entry.endpoint})",
                                valueColor = colors.ink2,
                            )
                            if (!entry.expectedFingerprint.isNullOrBlank()) {
                                val expectedValue = listOfNotNull(
                                    entry.expectedAlgorithm?.takeIf { it.isNotBlank() },
                                    entry.expectedFingerprint,
                                ).joinToString(" ")
                                SshFingerprintRow(
                                    label = KettuStrings.t("Expected fingerprint"),
                                    value = expectedValue,
                                    valueColor = colors.ink2,
                                )
                            }
                            if (!entry.receivedFingerprint.isNullOrBlank()) {
                                val receivedValue = listOfNotNull(
                                    entry.receivedAlgorithm?.takeIf { it.isNotBlank() },
                                    entry.receivedFingerprint,
                                ).joinToString(" ")
                                SshFingerprintRow(
                                    label = KettuStrings.t("Received fingerprint"),
                                    value = receivedValue,
                                    valueColor = colors.dangerStrong,
                                )
                            }
                        }
                    }
                }

                Text(
                    text = KettuStrings.tf("Inspect this host in Settings › SSH servers on %@.", computerLabel),
                    style = KettuType.tag,
                    color = colors.dangerStrong.copy(alpha = 0.88f),
                )
            }
        }
        return
    }

    // 未验证主机警告卡
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = RoundedCornerShape(14.dp),
        color = colors.warningTint,
        border = BorderStroke(0.5.dp, colors.warning.copy(alpha = 0.35f)),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 11.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(
                icon = KettuIcon.Shield,
                size = 16.dp,
                tint = colors.warning,
                modifier = Modifier.padding(top = 2.dp),
            )
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = KettuStrings.tf("Blocked: unverified SSH host %@", entry.alias),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.warning,
                )
                Text(
                    text = KettuStrings.tf(
                        "Verify and trust the fingerprint of %1\$@ in Settings › SSH servers on %2\$@ before agents can connect.",
                        entry.endpoint.ifBlank { entry.alias },
                        computerLabel,
                    ),
                    style = KettuType.tag,
                    color = colors.warning.copy(alpha = 0.92f),
                )
            }
        }
    }
}

@Composable
private fun SshFingerprintRow(
    label: String,
    value: String,
    valueColor: Color,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
        )
        Text(
            text = value,
            style = KettuType.code.copy(fontSize = 11.sp, lineHeight = 15.sp),
            color = valueColor,
        )
    }
}

// ============================================================================
// 共享视觉子组件
// ============================================================================

@Composable
private fun SshAccessLevelTag(level: SshAccessLevel) {
    val colors = Palette.colors
    val isExec = level == SshAccessLevel.EXEC
    SshMiniBadge(
        text = sshAccessLevelLabel(level),
        fg = if (isExec) colors.warning else colors.success,
        bg = if (isExec) colors.warningTint else colors.successTint,
    )
}

@Composable
private fun SshProdBadge() {
    val colors = Palette.colors
    SshMiniBadge(
        text = KettuStrings.t("PROD"),
        fg = colors.dangerStrong,
        bg = colors.dangerTint,
        border = colors.dangerBorder,
    )
}

@Composable
private fun SshMiniBadge(
    text: String,
    fg: Color,
    bg: Color,
    border: Color? = null,
    mono: Boolean = false,
) {
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = Modifier
            .clip(shape)
            .background(bg)
            .then(if (border != null) Modifier.border(0.5.dp, border, shape) else Modifier)
            .padding(horizontal = 6.dp, vertical = 2.dp),
    ) {
        Text(
            text = text,
            style = KettuType.tag.copy(
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
                fontFamily = if (mono) KettuMonoFont else KettuType.tag.fontFamily,
            ),
            color = fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun SshReasonBlock(reason: String) {
    val colors = Palette.colors
    SelectionContainer {
        Text(
            text = reason,
            style = KettuType.facts,
            color = colors.ink,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(9.dp))
                .background(colors.subtle)
                .padding(horizontal = 10.dp, vertical = 8.dp),
        )
    }
}

@Composable
private fun SshBannerNotice(
    icon: KettuIcon,
    text: String,
    fg: Color,
    bg: Color,
    border: Color,
) {
    val shape = RoundedCornerShape(10.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(bg)
            .border(0.5.dp, border, shape)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 15.dp,
            tint = fg,
            modifier = Modifier.padding(top = 1.dp),
        )
        Text(
            text = text,
            style = KettuType.tag,
            color = fg,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun SshHighRiskWarningBanner(matches: List<sh.kettu.kit.model.SshHighRiskMatch>) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    val labels = matches.mapNotNull { it.label.takeIf { l -> l.isNotBlank() } }.joinToString(" · ")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.dangerTint)
            .border(0.5.dp, colors.dangerBorder, shape)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.Alert,
            size = 15.dp,
            tint = colors.dangerStrong,
            modifier = Modifier.padding(top = 1.dp),
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = KettuStrings.t("Potentially destructive command detected — review carefully before running."),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.dangerStrong,
            )
            if (labels.isNotEmpty()) {
                Text(
                    text = labels,
                    style = KettuType.tag,
                    color = colors.dangerStrong.copy(alpha = 0.9f),
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SshExecBadgesRow(
    entry: SshExecEntry,
    hostName: String? = null,
) {
    val colors = Palette.colors
    val isHighRisk = entry.highRiskMatches.isNotEmpty()
    if (!entry.hasProduction && !isHighRisk && !entry.fullAccessOverride && hostName.isNullOrBlank()) return

    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (entry.hasProduction) {
            SshProdBadge()
        }
        if (isHighRisk) {
            SshMiniBadge(
                text = KettuStrings.t("High risk"),
                fg = colors.dangerStrong,
                bg = colors.dangerTint,
                border = colors.dangerBorder,
            )
        }
        if (entry.fullAccessOverride) {
            SshMiniBadge(
                text = KettuStrings.t("Full Access guard"),
                fg = colors.ink2,
                bg = colors.subtle,
            )
        }
        if (!hostName.isNullOrBlank()) {
            SshMiniBadge(
                text = hostName,
                fg = colors.ink3,
                bg = colors.subtle,
            )
        }
    }
}

/** 命令代码块（支持长按选择、一键复制剪贴板及可选 cwd 工作目录展示）。 */
@Composable
private fun SshCommandCodeBlock(
    command: String,
    cwd: String?,
    maxLines: Int = 8,
    onCopied: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    var copied by remember(command) { mutableStateOf(false) }

    LaunchedEffect(copied) {
        if (copied) {
            delay(1500L)
            copied = false
        }
    }

    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.codeBlock)
            .border(0.5.dp, colors.lineSubtle, shape),
    ) {
        Box(modifier = Modifier.fillMaxWidth()) {
            // Not a scroll box: one that is cut must say so. The copy button takes the text as sent.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 10.dp, top = 9.dp, end = 36.dp, bottom = 9.dp),
            ) {
                ExpandableRequestText(
                    text = command,
                    maxLines = maxLines,
                    style = KettuType.code.copy(fontSize = 12.sp, lineHeight = 17.sp),
                    color = colors.ink,
                    offersCopy = false,
                )
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(6.dp)
                    .size(26.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(enabled = command.isNotBlank()) {
                        clipboard.setText(AnnotatedString(command))
                        copied = true
                        onCopied?.invoke()
                    },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    size = 14.dp,
                    tint = if (copied) colors.success else colors.ink3,
                )
            }
        }

        if (!cwd.isNullOrBlank()) {
            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = KettuStrings.t("cwd"),
                    style = KettuType.tag.copy(fontFamily = KettuMonoFont, fontWeight = FontWeight.Medium),
                    color = colors.ink3,
                )
                Text(
                    text = visibleRequestText(cwd),
                    style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                    color = colors.ink2,
                )
            }
        }
    }
}

/** 目标服务器芯片流（超出 [collapsedLimit] 台自动折叠，支持点击展开/收起）。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SshTargetChipList(
    targets: List<SshEntryTarget>,
    collapsedLimit: Int,
    showEndpoint: Boolean,
) {
    val colors = Palette.colors
    var expanded by remember(targets) { mutableStateOf(false) }
    val shown = if (expanded || targets.size <= collapsedLimit) targets else targets.take(collapsedLimit)
    val hiddenCount = (targets.size - shown.size).coerceAtLeast(0)

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            shown.forEach { target ->
                val isProd = target.tier == SshServerTier.PRODUCTION
                val chipShape = RoundedCornerShape(8.dp)
                Row(
                    modifier = Modifier
                        .clip(chipShape)
                        .background(if (isProd) colors.dangerTint else colors.subtle)
                        .border(
                            width = 0.5.dp,
                            color = if (isProd) colors.dangerBorder else colors.lineSubtle,
                            shape = chipShape,
                        )
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = target.alias.ifBlank { target.endpoint },
                        style = KettuType.tag.copy(
                            fontFamily = KettuMonoFont,
                            fontWeight = FontWeight.SemiBold,
                        ),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (showEndpoint && target.endpoint.isNotBlank() && target.endpoint != target.alias) {
                        Text(
                            text = target.endpoint,
                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (showEndpoint && !target.jumpAlias.isNullOrBlank()) {
                        Text(
                            text = KettuStrings.tf("via %@", target.jumpAlias!!),
                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                            color = colors.ink3,
                            maxLines = 1,
                        )
                    }
                    if (isProd) {
                        Text(
                            text = KettuStrings.t("PROD"),
                            style = KettuType.tag.copy(
                                fontSize = 10.sp,
                                fontWeight = FontWeight.SemiBold,
                            ),
                            color = colors.dangerStrong,
                        )
                    }
                }
            }
        }

        if (targets.size > collapsedLimit) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { expanded = !expanded }
                    .padding(vertical = 2.dp, horizontal = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                    size = 13.dp,
                    tint = colors.ink2,
                )
                Text(
                    text = if (expanded) {
                        KettuStrings.t("Show fewer")
                    } else {
                        KettuStrings.tf("Show ^[%lld more server](inflect: true)", hiddenCount)
                    },
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                )
            }
        }
    }
}
