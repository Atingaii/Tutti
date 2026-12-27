package cn.sparkon.tutti.ui.settings

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.KettuAppIcon
import cn.sparkon.tutti.system.OemLiveEnvironment
import cn.sparkon.tutti.system.resolveLiveActivePlanStep
import sh.kettu.kit.model.PlanProgress
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard

/** Sample active plan shared by the Settings preview capsule, expanded card, and segmented bar. */
private val PREVIEW_RUNNING_PLAN = PlanProgress(
    done = 2,
    total = 5,
    current = PlanProgress.Step(index = 2, text = ""),
)

/** 设置页流体云双态实时预览支持切换的 4 个核心业务阶段。 */
internal enum class FluidCloudPreviewTab {
    WAITING,
    RUNNING,
    DONE,
    LIMIT,
}

/** Pure preview data spec kept aligned with live Fluid Cloud / Live Updates rendering. */
internal data class FluidCloudPreviewSpec(
    val tab: FluidCloudPreviewTab,
    val capsuleText: String,
    val subText: String,
    val timerText: String,
    val title: String,
    val body: String,
    val showAgentIcon: Boolean,
    val showSegmentedBar: Boolean,
    val showIndeterminateBar: Boolean,
    val showFullSuccessBar: Boolean,
    val showFullLimitBar: Boolean,
    val showApprovalActions: Boolean,
    val showAllowOnceAction: Boolean,
    val showOpenAction: Boolean = false,
    val showDismissAction: Boolean,
)

/** Builds the preview card model aligned with Home waiting counts and Fluid Cloud Deny / Allow once actions. */
internal fun resolveFluidCloudPreviewSpec(
    tab: FluidCloudPreviewTab,
    redacted: Boolean,
    requireBiometricForAllow: Boolean,
    isChinese: Boolean,
): FluidCloudPreviewSpec = when (tab) {
    FluidCloudPreviewTab.WAITING -> if (redacted) {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = if (isChinese) "3待批" else "3 wait",
            subText = if (isChinese) "MacBook Pro · 锁屏已隐藏详情" else "MacBook Pro · Details hidden",
            timerText = if (isChinese) "等待 01:12" else "01:12",
            title = if (isChinese) "3 项需要你" else "3 need you",
            body = if (isChinese) "敏感内容已隐藏 · 点击打开 Tutti 处理" else "Details hidden · Tap to answer in Tutti",
            showAgentIcon = false,
            showSegmentedBar = false,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showOpenAction = false,
            showDismissAction = false,
        )
    } else {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = if (isChinese) "3待批" else "3 wait",
            subText = "Claude Code · MacBook Pro",
            timerText = if (isChinese) "等待 01:12" else "01:12",
            title = if (isChinese) "3 项需要你" else "3 need you",
            body = if (isChinese) "修复午夜连续打卡重置 · pnpm test" else "Fix midnight streak reset · pnpm test",
            showAgentIcon = true,
            showSegmentedBar = true,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = true,
            showAllowOnceAction = !requireBiometricForAllow,
            showOpenAction = requireBiometricForAllow,
            showDismissAction = false,
        )
    }

    FluidCloudPreviewTab.RUNNING -> if (redacted) {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = "01:42",
            subText = if (isChinese) "MacBook Pro · 锁屏已隐藏详情" else "MacBook Pro · Details hidden",
            timerText = "01:42",
            title = "MacBook Pro",
            body = if (isChinese) "会话运行中 · 点击打开 Tutti 查看" else "Session running · Tap to open Tutti",
            showAgentIcon = false,
            showSegmentedBar = false,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showDismissAction = false,
        )
    } else {
        val previewStep = resolveLiveActivePlanStep(PREVIEW_RUNNING_PLAN)
        val stepRatio = previewStep?.ratioLabel ?: "3/5"
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = stepRatio,
            subText = if (isChinese) "MacBook Pro · 另有 1 个运行中" else "MacBook Pro · +1 running",
            timerText = "01:42",
            title = if (isChinese) "修复 OAuth 回调竞态" else "Fix OAuth callback race",
            body = if (isChinese) {
                "第 $stepRatio 步 · 补充单元测试与边界校验"
            } else {
                "Step $stepRatio · Add unit tests & edge cases"
            },
            showAgentIcon = true,
            showSegmentedBar = true,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showDismissAction = false,
        )
    }

    FluidCloudPreviewTab.DONE -> if (redacted) {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = if (isChinese) "完成" else "Done",
            subText = "MacBook Pro",
            timerText = if (isChinese) "刚刚" else "Now",
            title = "MacBook Pro",
            body = if (isChinese) "一轮会话已完成 · 30 秒后自动收起" else "Turn finished · Auto-dismisses in 30s",
            showAgentIcon = false,
            showSegmentedBar = false,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showDismissAction = true,
        )
    } else {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = if (isChinese) "完成" else "Done",
            subText = "Claude Code · MacBook Pro",
            timerText = if (isChinese) "刚刚" else "Now",
            title = if (isChinese) "修复 OAuth 回调竞态" else "Fix OAuth callback race",
            body = if (isChinese) "已修复竞态并补充 6 条单元测试，全部通过" else "Fixed race condition and added 6 unit tests",
            showAgentIcon = true,
            showSegmentedBar = false,
            showIndeterminateBar = false,
            showFullSuccessBar = true,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showDismissAction = true,
        )
    }

    FluidCloudPreviewTab.LIMIT -> if (redacted) {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = if (isChinese) "2时15分" else "2h15m",
            subText = "MacBook Pro",
            timerText = if (isChinese) "2时15分后重置" else "Resets 2h15m",
            title = "MacBook Pro",
            body = if (isChinese) "套餐限额已达 · 2 小时 15 分钟后重置" else "Plan limit reached · resets in 2h 15m",
            showAgentIcon = false,
            showSegmentedBar = false,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showDismissAction = true,
        )
    } else {
        FluidCloudPreviewSpec(
            tab = tab,
            capsuleText = if (isChinese) "2时15分" else "2h15m",
            subText = "Claude Code · MacBook Pro",
            timerText = if (isChinese) "2时15分后重置" else "Resets 2h15m",
            title = if (isChinese) "Claude Pro 5 小时限额已达" else "Claude Pro 5-hour limit reached",
            body = if (isChinese) "当前会话已暂停 · 点击查看用量详情" else "Session paused · Tap to inspect usage",
            showAgentIcon = true,
            showSegmentedBar = false,
            showIndeterminateBar = false,
            showFullSuccessBar = false,
            showFullLimitBar = false,
            showApprovalActions = false,
            showAllowOnceAction = false,
            showDismissAction = true,
        )
    }
}

/**
 * 设置页顶部温和引导横幅：仅当处于 ColorOS 16+ / OxygenOS 16+ 且系统流体云权限尚未授予时展示，
 * 提供一步直达流体云授权与后台保活核查入口。
 */
@Composable
internal fun ColorOsFluidCloudSetupBanner(
    onOpenFluidCloudSettings: () -> Unit,
    onOpenBatterySettings: () -> Unit,
) {
    val colors = Palette.colors
    val isZh = KettuStrings.isChinese()
    KettuCard(
        modifier = Modifier.fillMaxWidth(),
        backgroundColor = colors.attTint,
        borderColor = colors.attRing,
        cornerRadius = 15.dp,
        padding = PaddingValues(14.dp),
    ) {
        Row(
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.fox.copy(alpha = 0.14f)),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Cloud, size = 18.dp, tint = colors.fox)
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = if (isZh) "尚未开启 ColorOS 流体云权限" else "Fluid Cloud permission is off",
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                Text(
                    text = if (isZh) {
                        "请在系统设置中允许 Tutti 展示实时活动 / 流体云，开启后可在顶部居中胶囊与锁屏岛实时追踪会话与快捷审批。"
                    } else {
                        "Allow Tutti to post Live Updates in system settings to show sessions in the top Fluid Cloud capsule and Lock Screen."
                    },
                    style = KettuType.facts,
                    color = colors.ink2,
                )
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    KettuButton(
                        text = if (isZh) "前往开启流体云" else "Enable Fluid Cloud",
                        icon = KettuIcon.External,
                        compact = true,
                        onClick = onOpenFluidCloudSettings,
                    )
                    KettuButton(
                        text = if (isZh) "检查后台保活" else "Check background",
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = onOpenBatterySettings,
                    )
                }
            }
        }
    }
}

/**
 * ColorOS 16+ 三项就绪状态自检清单：帮助用户一眼定位是通知权限、流体云权限还是后台保活未就绪。
 */
@Composable
internal fun ColorOsReadinessChecklistSection(
    systemGranted: Boolean,
    promotedGranted: Boolean,
    keepAliveEnabled: Boolean,
    onOpenNotificationSettings: () -> Unit,
    onOpenFluidCloudSettings: () -> Unit,
    onOpenBatterySettings: () -> Unit,
) {
    val colors = Palette.colors
    val isZh = KettuStrings.isChinese()
    val missingCount = listOf(systemGranted, promotedGranted, keepAliveEnabled).count { !it }
    SettingsGroupSection(
        header = if (isZh) "流体云三项就绪检查" else "Fluid Cloud readiness",
        headerTrailing = {
            if (missingCount > 0) {
                OemStatusBadge(
                    text = if (isZh) "还差 $missingCount 项" else "$missingCount remaining",
                    warning = true,
                )
            }
        },
    ) {
        SettingsItemRow(
            title = if (isZh) "1. 应用通知权限" else "1. App notifications",
            subtitle = if (isZh) "已开启横幅与锁屏提醒" else "Banners and Lock Screen alerts",
            icon = if (systemGranted) KettuIcon.CheckCircle else KettuIcon.AlertCircle,
            iconTint = if (systemGranted) colors.online else colors.attDot,
            trailing = {
                ReadinessTrail(ok = systemGranted, okLabel = if (isZh) "已允许" else "Allowed", badLabel = if (isZh) "未开启" else "Off")
            },
            showExternal = !systemGranted,
            onClick = onOpenNotificationSettings,
        )
        SettingsRowDivider()
        SettingsItemRow(
            title = if (isZh) "2. 系统流体云 / 实时更新权限" else "2. Fluid Cloud / Live Updates",
            subtitle = if (isZh) "路径：设置 › 通知与状态栏 › 流体云 › Tutti" else "Settings › Notifications & status bar › Live Alerts",
            icon = if (promotedGranted) KettuIcon.CheckCircle else KettuIcon.AlertCircle,
            iconTint = if (promotedGranted) colors.online else colors.attDot,
            trailing = {
                ReadinessTrail(ok = promotedGranted, okLabel = if (isZh) "已允许" else "Allowed", badLabel = if (isZh) "未开启" else "Off")
            },
            showExternal = true,
            onClick = onOpenFluidCloudSettings,
        )
        SettingsRowDivider()
        SettingsItemRow(
            title = if (isZh) "3. 后台按需保活与电池策略" else "3. Background link & battery",
            subtitle = if (isZh) "退入后台时保持连接，空闲后自动退出不耗电" else "Keeps links alive while active and stops when idle",
            icon = if (keepAliveEnabled) KettuIcon.CheckCircle else KettuIcon.AlertCircle,
            iconTint = if (keepAliveEnabled) colors.online else colors.attDot,
            trailing = {
                ReadinessTrail(ok = keepAliveEnabled, okLabel = if (isZh) "已开启" else "On", badLabel = if (isZh) "已关闭" else "Off")
            },
            showExternal = true,
            onClick = onOpenBatterySettings,
        )
    }
}

/**
 * ColorOS 15 及以下（Android <= 15）OPLUS 设备的透明兼容说明卡：不静默失效，不虚假承诺。
 */
@Composable
internal fun ColorOsLegacyCompatibilityCard() {
    val colors = Palette.colors
    val isZh = KettuStrings.isChinese()
    KettuCard(
        modifier = Modifier.fillMaxWidth(),
        backgroundColor = colors.card,
        cornerRadius = 15.dp,
        padding = PaddingValues(14.dp),
    ) {
        Row(
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.controlTint),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Info, size = 18.dp, tint = colors.control)
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = if (isZh) "顶部流体云胶囊需要 ColorOS 16（Android 16）" else "Top Fluid Cloud requires ColorOS 16 (Android 16)",
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                Text(
                    text = if (isZh) {
                        "OPPO 从 ColorOS 16 起向第三方应用开放标准实时活动接口。当前系统将自动以常驻等待通知与快捷审批横幅为你提醒，升级系统后无需重新配置即可自动点亮流体云。"
                    } else {
                        "OPPO opened standard Live Updates for Fluid Cloud starting in ColorOS 16. Until then, Tutti keeps an ongoing waiting notification with quick approval actions."
                    },
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
        }
    }
}

/** 设置页分组头右侧展示的 ColorOS / OxygenOS / realme UI 状态徽章。 */
@Composable
internal fun OemStatusBadge(
    text: String,
    warning: Boolean = false,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .background(if (warning) colors.attTint else colors.controlTint)
            .padding(horizontal = 8.dp, vertical = 2.dp),
    ) {
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.SemiBold),
            color = if (warning) colors.att else colors.primaryInk,
            maxLines = 1,
        )
    }
}

/**
 * 可交互的流体云 / 实时更新双态预览卡（1:1 对齐高保真 Canvas 4）：
 * 支持切换 4 个生命周期阶段，实时联动「锁屏隐藏敏感内容」与「允许前需生物验证」开关。
 */
@Composable
internal fun FluidCloudInteractivePreviewCard(
    oemEnv: OemLiveEnvironment,
    appIcon: KettuAppIcon,
    hideLockScreenContent: Boolean,
    requireBiometricForAllow: Boolean,
) {
    val colors = Palette.colors
    val isZh = KettuStrings.isChinese()
    var selectedTab by remember { mutableStateOf(FluidCloudPreviewTab.WAITING) }
    val spec = remember(selectedTab, hideLockScreenContent, requireBiometricForAllow, isZh) {
        resolveFluidCloudPreviewSpec(
            tab = selectedTab,
            redacted = hideLockScreenContent,
            requireBiometricForAllow = requireBiometricForAllow,
            isChinese = isZh,
        )
    }

    val accentColor = when (selectedTab) {
        FluidCloudPreviewTab.WAITING -> colors.attDot
        FluidCloudPreviewTab.RUNNING -> colors.control
        FluidCloudPreviewTab.DONE -> colors.ok
        FluidCloudPreviewTab.LIMIT -> colors.dangerStrong
    }
    val capsuleInk = when (selectedTab) {
        FluidCloudPreviewTab.WAITING -> Color(0xFFFF8B54)
        FluidCloudPreviewTab.RUNNING -> Color(0xFF84B8FF)
        FluidCloudPreviewTab.DONE -> Color(0xFF56DF9F)
        FluidCloudPreviewTab.LIMIT -> Color(0xFFFF7A75)
    }

    KettuCard(
        modifier = Modifier.fillMaxWidth(),
        backgroundColor = colors.card,
        cornerRadius = 15.dp,
        padding = PaddingValues(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = when {
                    oemEnv.supportsNativeFluidCloud && isZh -> "流体云实时预览"
                    oemEnv.supportsNativeFluidCloud -> "Fluid Cloud preview"
                    isZh -> "实时更新预览"
                    else -> "Live updates preview"
                },
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
            )
            Text(
                text = if (hideLockScreenContent) {
                    if (isZh) "已隐藏敏感内容" else "Details hidden"
                } else {
                    if (isZh) "显示详情" else "Details shown"
                },
                style = KettuType.tag,
                color = colors.ink3,
            )
        }

        Spacer(Modifier.height(9.dp))

        // 4 态可点击切换芯片栏
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            val tabItems = listOf(
                FluidCloudPreviewTab.WAITING to (if (isZh) "待审批" else "Waiting"),
                FluidCloudPreviewTab.RUNNING to (if (isZh) "运行中" else "Running"),
                FluidCloudPreviewTab.DONE to (if (isZh) "已完成" else "Done"),
                FluidCloudPreviewTab.LIMIT to (if (isZh) "已限额" else "Limit"),
            )
            for ((tab, label) in tabItems) {
                val active = selectedTab == tab
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(if (active) colors.ink else colors.subtle)
                        .border(
                            width = 0.5.dp,
                            color = if (active) colors.ink else colors.line,
                            shape = RoundedCornerShape(8.dp),
                        )
                        .clickable { selectedTab = tab },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = label,
                        style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold),
                        color = if (active) colors.app else colors.ink2,
                        maxLines = 1,
                    )
                }
            }
        }

        Spacer(Modifier.height(10.dp))

        // 顶部居中挖孔黑底流体云胶囊预览槽
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(44.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(if (colors.isDark) Color(0xFF14161B) else Color(0xFFEEF2F8))
                .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(12.dp)),
            contentAlignment = Alignment.Center,
        ) {
            Row(
                modifier = Modifier
                    .height(29.dp)
                    .clip(RoundedCornerShape(15.dp))
                    .background(Color(0xFF0A0B0E))
                    .border(0.5.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(15.dp))
                    .padding(start = 9.dp, end = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (spec.showAgentIcon) {
                    AgentMark(agentId = "claude-code", size = 15.dp)
                } else {
                    KettuBrandIcon(size = 15.dp, appIcon = appIcon, elevated = false)
                }
                // 物理前置镜头挖孔视觉点
                Box(
                    modifier = Modifier
                        .size(14.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.radialGradient(
                                colors = listOf(Color(0xFF242B42), Color(0xFF0A0C10), Color.Black),
                            ),
                        )
                        .border(0.5.dp, Color.White.copy(alpha = 0.12f), CircleShape),
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (selectedTab == FluidCloudPreviewTab.WAITING || selectedTab == FluidCloudPreviewTab.RUNNING) {
                        Box(
                            modifier = Modifier
                                .size(5.5.dp)
                                .clip(CircleShape)
                                .background(accentColor),
                        )
                    } else if (selectedTab == FluidCloudPreviewTab.DONE) {
                        KettuIconView(icon = KettuIcon.Check, size = 11.dp, tint = capsuleInk)
                    }
                    Text(
                        text = spec.capsuleText,
                        style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold).tabular,
                        color = capsuleInk,
                        maxLines = 1,
                    )
                }
            }
        }

        Spacer(Modifier.height(10.dp))

        // 下方流体云展开卡片预览
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(18.dp))
                .background(if (colors.isDark) Color(0xFF1A1B20) else colors.app)
                .border(0.5.dp, colors.line, RoundedCornerShape(18.dp))
                .padding(13.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuBrandIcon(size = 16.dp, appIcon = appIcon, elevated = false)
                Text(
                    text = "Tutti · ${spec.subText}",
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = spec.timerText,
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                    color = accentColor,
                    maxLines = 1,
                )
            }

            Spacer(Modifier.height(9.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(
                        text = spec.title,
                        style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = spec.body,
                        style = KettuType.facts,
                        color = colors.ink2,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                // 40dp 圆形 largeIcon 徽章预览
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .border(0.75.dp, colors.line, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    if (spec.showAgentIcon) {
                        AgentMark(agentId = "claude-code", size = 22.dp)
                    } else {
                        KettuBrandIcon(size = 40.dp, appIcon = appIcon, elevated = false)
                    }
                }
            }

            if (spec.showSegmentedBar || spec.showIndeterminateBar || spec.showFullSuccessBar || spec.showFullLimitBar) {
                Spacer(Modifier.height(11.dp))

                // ProgressStyle preview bar shown only when step progress exists.
                when {
                    spec.showSegmentedBar -> {
                        PreviewSegmentedProgressBar(
                            doneCount = PREVIEW_RUNNING_PLAN.done,
                            total = PREVIEW_RUNNING_PLAN.total,
                            activeColor = accentColor,
                            completedColor = colors.ok,
                            trackColor = colors.track,
                            cardBg = if (colors.isDark) Color(0xFF1A1B20) else colors.app,
                        )
                    }
                    spec.showIndeterminateBar -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(5.5.dp)
                                .clip(CircleShape)
                                .background(colors.track),
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth(0.42f)
                                    .fillMaxHeight()
                                    .padding(start = 36.dp)
                                    .clip(CircleShape)
                                    .background(accentColor),
                            )
                        }
                    }
                    spec.showFullSuccessBar -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(5.5.dp)
                                .clip(CircleShape)
                                .background(colors.ok),
                        )
                    }
                    spec.showFullLimitBar -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(5.5.dp)
                                .clip(CircleShape)
                                .background(colors.dangerStrong),
                        )
                    }
                }
            }

            // Expanded card quick action pills (Deny first, then Kettu blue Allow once / Open).
            if (spec.showApprovalActions) {
                Spacer(Modifier.height(10.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    PreviewPillAction(
                        label = KettuStrings.t("Deny"),
                        primaryBlue = false,
                        modifier = Modifier.weight(1f),
                    )
                    if (spec.showAllowOnceAction) {
                        PreviewPillAction(
                            label = KettuStrings.t("Allow once"),
                            primaryBlue = true,
                            modifier = Modifier.weight(1f),
                        )
                    } else if (spec.showOpenAction) {
                        PreviewPillAction(
                            label = KettuStrings.t("Open"),
                            primaryBlue = false,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            } else if (spec.showDismissAction) {
                Spacer(Modifier.height(10.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                ) {
                    PreviewPillAction(
                        label = KettuStrings.t("Got it"),
                        primaryBlue = false,
                        modifier = Modifier.width(86.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun PreviewSegmentedProgressBar(
    doneCount: Int,
    total: Int,
    activeColor: Color,
    completedColor: Color,
    trackColor: Color,
    cardBg: Color,
) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(6.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            for (i in 0 until total) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(if (i < doneCount) completedColor else trackColor),
                ) {
                    if (i == doneCount) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(0.6f)
                                .fillMaxHeight()
                                .clip(CircleShape)
                                .background(activeColor),
                        )
                    }
                }
            }
        }
        // 精确按 k/total 在段间交界绘制里程碑圆点
        Canvas(modifier = Modifier.fillMaxWidth().height(10.dp)) {
            val cy = size.height / 2f
            for (k in 1 until total) {
                val cx = size.width * (k.toFloat() / total.toFloat())
                val dotColor = when {
                    k <= doneCount -> completedColor
                    k == doneCount + 1 -> activeColor
                    else -> trackColor
                }
                val outerR = if (k == doneCount + 1) 4.8.dp.toPx() else 4.2.dp.toPx()
                val innerR = if (k == doneCount + 1) 3.4.dp.toPx() else 2.8.dp.toPx()
                drawCircle(color = cardBg, radius = outerR, center = Offset(cx, cy))
                drawCircle(color = dotColor, radius = innerR, center = Offset(cx, cy))
            }
        }
    }
}

@Composable
private fun PreviewPillAction(
    label: String,
    primaryBlue: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val kettuBlue = if (colors.isDark) Color(0xFF4D8DFF) else Color(0xFF3C85E9)
    val blueTint = kettuBlue.copy(alpha = if (colors.isDark) 0.20f else 0.12f)
    val blueBorder = kettuBlue.copy(alpha = if (colors.isDark) 0.36f else 0.24f)
    Box(
        modifier = modifier
            .height(32.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(if (primaryBlue) blueTint else colors.subtle)
            .then(
                if (primaryBlue) {
                    Modifier.border(0.75.dp, blueBorder, RoundedCornerShape(16.dp))
                } else {
                    Modifier
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold),
            color = if (primaryBlue) colors.primaryInk else colors.ink,
            maxLines = 1,
        )
    }
}

@Composable
private fun ReadinessTrail(
    ok: Boolean,
    okLabel: String,
    badLabel: String,
) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        ConnectionStatusDot(
            state = if (ok) HostLinkVisual.Online else HostLinkVisual.Failed,
            size = 7.dp,
        )
        Text(
            text = if (ok) okLabel else badLabel,
            style = KettuType.facts,
            color = if (ok) colors.ink2 else colors.danger,
        )
    }
}
